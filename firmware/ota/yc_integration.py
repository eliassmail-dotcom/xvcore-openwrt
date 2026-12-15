#!/usr/bin/env python3
"""C2 disposable YC integration harness. No automatic cloud execution in CI."""
import argparse
import concurrent.futures
import json
import os
import pathlib
import re
import stat
import subprocess
import sys
import tempfile
import threading
import urllib.parse
import xml.etree.ElementTree as ET
import manifest
import publisher as p
import publication as tx
import test_publisher as cli
from yc_storage import YC,HOST

def private_dir(path):
    s=path.lstat()
    p.need(stat.S_ISDIR(s.st_mode) and s.st_uid==os.getuid() and stat.S_IMODE(s.st_mode)==0o700,"private directory")

def write_new(path,data):
    fd=os.open(path,os.O_WRONLY|os.O_CREAT|os.O_EXCL|os.O_NOFOLLOW,0o600)
    with os.fdopen(fd,"wb") as f:
        f.write(data);f.flush();os.fsync(f.fileno())

def json_bytes(x):
    return (json.dumps(x,sort_keys=True,indent=2)+"\n").encode("ascii")

def fixture(root,e,secret,public,seq,variant):
    # Never accept an arbitrary image input. Every uploaded image is generated
    # here, intentionally not a bootable image, with synthetic provenance.
    bundle=root/("release-"+str(seq)+"-"+variant)
    bundle.mkdir(mode=0o700)
    image=("XVCORE TEST ONLY NOT A FIRMWARE IMAGE\n"+str(seq)+" "+variant+"\n").encode()
    sha=p.digest(image)
    m=dict(manifest.FIXED,channel="test",status="candidate",release_id="R09",
           release_seq=str(seq),source_builds="R08-"+"a"*40,target_build="R09-"+"b"*40,
           openwrt_release="25.12.6",core_sha256="c"*64,image_bytes=str(len(image)),
           image_sha256=sha,source_commit="b"*40,ci_run_id="1",artifact_id="1",
           image_key=manifest.PREFIX+"R09-"+str(seq)+"-"+sha+"/sysupgrade.bin")
    evidence={k:m[k] for k in ("source_commit","ci_run_id","artifact_id","image_sha256","image_bytes",
              "target_build","release_seq","core_sha256")}
    evidence.update(schema="1",status="TEST_ONLY",target_acceptance="FIXTURE",owner_approval="TEST",
                    bucket=e["bucket"],public_key_sha256=e["public_key_sha256"])
    data=json_bytes(evidence);m["evidence_sha256"]=p.digest(data)
    raw=manifest.encode(m)
    with tempfile.TemporaryDirectory() as td:
        work=pathlib.Path(td)
        write_new(work/"raw",raw)
        subprocess.run(["usign","-S","-s",str(secret),"-m",str(work/"raw"),"-x",str(work/"sig")],
                       check=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=10)
        env=manifest.envelope(raw,p.bounded(work/"sig",512))
    write_new(bundle/"sysupgrade.bin",image)
    write_new(bundle/"release.json",env)
    write_new(bundle/"acceptance.json",data)
    return bundle

class Evidence:
    def __init__(self,path,bucket,*,offline=False):
        self.path=path;self.bucket=bucket;self.lock=threading.Lock()
        self.offline=offline
        self.rows=[];self.checks=[]
        self.save("RUNNING")
    def save(self,status):
        if self.offline: status="OFFLINE_FIXTURE_"+status
        data=json_bytes({"schema":1,"status":status,"scope":"DISPOSABLE_TEST_ONLY","source":"OFFLINE_FIXTURE" if self.offline else "LIVE_YC","bucket":self.bucket,
                         "checks":self.checks,"http":self.rows,
                         "admin_probes":"SEPARATE_OWNER_APPROVED_DISPOSABLE_RUNBOOK",
                         "version_history":"OWNER_READBACK_REQUIRED","isolation":"OWNER_EFFECTIVE_IAM_REVIEW_REQUIRED"})
        fd,tmp=tempfile.mkstemp(prefix=".evidence-",dir=self.path.parent)
        try:
            with os.fdopen(fd,"wb") as f:
                f.write(data);f.flush();os.fsync(f.fileno())
            os.replace(tmp,self.path)
            fd=os.open(self.path.parent,os.O_DIRECTORY|os.O_RDONLY)
            try: os.fsync(fd)
            finally: os.close(fd)
        finally:
            if os.path.exists(tmp): os.unlink(tmp)
    def event(self,method,key,public,status,headers):
        # Record only bounded, known response metadata; never body/request
        # headers/Authorization/credentials. Unknown header grammar is omitted.
        safe={k:v for k,v in headers.items() if isinstance(v,str) and len(v)<=256 and
              re.fullmatch(r"[\x20-\x7e]+",v)}
        with self.lock:
            self.rows.append(dict(method=method,key=key,public=public,status=status,headers=safe))
            self.save("RUNNING")
    def check(self,name,result="PASS",**details):
        with self.lock:
            self.checks.append(dict(name=name,result=result,**details));self.save("RUNNING")

class Fault:
    """Explicit local injection, never described as a real YC error."""
    def __init__(self,store,mode):
        self.store=store;self.mode=mode;self.fired=False
    def get(self,key,max_bytes,public=False):
        if self.mode=="public-after" and self.fired and key==p.LATEST and public:
            raise tx.StorageError(0,"InjectedPublicReadFailure")
        return self.store.get(key,max_bytes,public=public)
    def put(self,key,data,**kw):
        if key==p.LATEST and not self.fired:
            self.fired=True
            if self.mode=="before": raise tx.Unconfirmed("injected before PUT")
            if self.mode=="409": raise tx.StorageError(409,"InjectedConflict")
            self.store.put(key,data,**kw)
            if self.mode=="after": raise tx.Unconfirmed("injected lost response")
            return
        self.store.put(key,data,**kw)

def rejected(fn,types):
    try: fn()
    except types as ex: return ex
    raise AssertionError("unexpected acceptance")

def expect_http(fn,statuses):
    ex=rejected(fn,(tx.StorageError,))
    p.need(ex.status in statuses,"unexpected HTTP status")
    if ex.status==403: p.need(ex.code=="AccessDenied","not an authorization denial")
    return ex

def same(store,prepared):
    a=tx.exact(store,p.LATEST,prepared.envelope)
    b=tx.exact(store,p.LATEST,prepared.envelope,public=True)
    p.need(a.etag==tx.exact(store,p.LATEST,prepared.envelope).etag,"pointer changed")
    return dict(auth_etag=a.etag,public_etag=b.etag,auth_version=a.version,
                public_version=b.version,sha256=p.digest(a.data),bytes=len(a.data))

def list_probe(store,e,prefix,public,evidence):
    # Deliberately only this bucket; no general-purpose S3 path input.
    params={"list-type":"2","max-keys":"5"}
    if prefix is not None: params["prefix"]=prefix
    path="/"+e["bucket"]+"/?"+urllib.parse.urlencode(params,quote_via=urllib.parse.quote)
    headers={"Host":HOST,"Accept-Encoding":"identity"}
    if not public: headers=store.sign("GET",path,headers,None)
    conn=store.connection()
    try:
        conn.request("GET",path,headers=headers)
        r=conn.getresponse()
        evidence.event("GET","bucket-list:"+("none" if prefix is None else prefix),public,r.status,
                       {k:r.getheader(k) for k in ("x-amz-request-id","Content-Length")})
        data=r.read(65537)
        p.need(len(data)<=65536,"list response bound")
        if r.status==200:
            root=ET.fromstring(data)
            keys=[v.text for v in root.iter() if v.tag.rsplit("}",1)[-1]=="Key"]
            p.need(prefix==p.LATEST and all(k==p.LATEST for k in keys),"unexpected listing content")
        if r.status==403:
            error=ET.fromstring(data)
            codes=[v.text for v in error.iter() if v.tag.rsplit("}",1)[-1]=="Code"]
            p.need(codes==["AccessDenied"],"not a listing authorization denial")
        return r.status
    finally: conn.close()

def exercise(store,e,key,releases,ledger,evidence,list_fn):
    a,b,c,d,e1,f,g,h=releases
    p.need(tx.get_optional(store,p.LATEST,manifest.MAX_ENVELOPE) is None,"fresh test bucket required")
    with ledger: p.need(ledger.load() is None,"fresh test ledger required")
    evidence.check("authoritative_missing_latest",http=404,code="NoSuchKey")
    # Do not run probes if listing constraints fail. No mutations yet.
    for name,prefix,public,expected in (
        ("anonymous_list",None,True,403),("publisher_list_no_prefix",None,False,403),
        ("publisher_list_other_prefix",manifest.PREFIX,False,403),
        ("publisher_list_latest",p.LATEST,False,200)):
        actual=list_fn(prefix,public)
        p.need(actual==expected,"listing policy mismatch")
        evidence.check(name,http=actual)
    # Server policy probes intentionally bypass client-side PUT validation,
    # only on exact agreed disposable keys and with synthetic bytes.
    for label,k,v in (("server_denies_unconditional_latest",p.LATEST,a.envelope),
                      ("server_denies_unconditional_release",a.image_key,a.image)):
        ex=expect_http(lambda:store.request("PUT",k,0,v,{"Content-Length":str(len(v))}),(403,))
        evidence.check(label,http=ex.status,code=ex.code)
    p.need(tx.get_optional(store,p.LATEST,manifest.MAX_ENVELOPE) is None,"unexpected latest mutation")
    r=tx.publish(a,e,key,store,ledger,True)
    evidence.check("bootstrap",receipt=r,**same(store,a))
    r=tx.publish(b,e,key,store,ledger)
    evidence.check("advance",receipt=r,**same(store,b))
    prior=store.get(p.LATEST,manifest.MAX_ENVELOPE)
    # Valid signed same envelope as body, but deliberately stale precondition.
    ex=expect_http(lambda:store.put(p.LATEST,b.envelope,match=r["previous_etag"]),(409,412))
    evidence.check("server_stale_etag",http=ex.status,code=ex.code)
    ex=expect_http(lambda:store.put(b.image_key,b.image+b"x",none_match="*"),(409,412))
    evidence.check("server_immutable_collision",http=ex.status,code=ex.code)
    tx.exact(store,b.image_key,b.image)
    p.need(store.get(p.LATEST,manifest.MAX_ENVELOPE).etag==prior.etag,"negative probe mutated pointer")
    before=len(evidence.rows)
    r=tx.publish(b,e,key,store,ledger)
    p.need(r["status"]=="IDEMPOTENT_VERIFIED" and not any(x["method"]=="PUT" for x in evidence.rows[before:]),"idempotence")
    evidence.check("idempotence",receipt=r)
    rejected(lambda:tx.publish(a,e,key,store,ledger),(ValueError,tx.Conflict))
    evidence.check("downgrade_rejected")
    rejected(lambda:tx.publish(c,e,key,Fault(store,"before"),ledger),(tx.Unconfirmed,))
    same(store,b)
    r=tx.publish(c,e,key,store,ledger)
    evidence.check("injected_before_put_resume",injected=True,receipt=r)
    r=tx.publish(d,e,key,Fault(store,"after"),ledger)
    evidence.check("injected_lost_response_after_real_put",injected=True,receipt=r)
    rejected(lambda:tx.publish(e1,e,key,Fault(store,"public-after"),ledger),(tx.Unconfirmed,))
    with ledger: p.need(ledger.load()["pending"] is not None,"pending lost")
    r=tx.publish(e1,e,key,store,ledger)
    evidence.check("injected_public_readback_resume",injected=True,receipt=r)
    r=tx.publish(f,e,key,Fault(store,"409"),ledger)
    evidence.check("injected_409_retry",injected=True,receipt=r)
    same(store,f)
    # Last operation: race two signed, staged test envelopes against the
    # same predecessor. Do not adopt winner into the normal local ledger.
    # This is a deliberately terminal service-level CAS probe.
    for candidate in (g,h):
        for k,v in candidate.objects().items(): tx.immutable(store,k,v)
    old=store.get(p.LATEST,manifest.MAX_ENVELOPE)
    evidence.check("ledger_before_terminal_probe","RETIRED_DO_NOT_REUSE")
    barrier=threading.Barrier(2,timeout=10)
    def contender(candidate):
        barrier.wait()
        try:
            store.put(p.LATEST,candidate.envelope,match=old.etag)
            return "SUCCESS"
        except tx.StorageError as ex:
            return ex.status
    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
        outcomes=list(pool.map(contender,(g,h)))
    p.need(outcomes.count("SUCCESS")==1 and all(x in ("SUCCESS",409,412) for x in outcomes),"CAS race failed")
    winner=(g,h)[outcomes.index("SUCCESS")]
    evidence.check("server_concurrent_cas",outcomes=outcomes,winner_sha256=p.digest(winner.envelope),**same(store,winner))
    observed=any(x["status"]==409 for x in evidence.rows)
    evidence.check("live_409_observation","PASS" if observed else "NOT_OBSERVED",injected_test_passed=True)
    evidence.check("ledger_after_terminal_probe","RETIRED_DO_NOT_REUSE")
    # Do not emit cloud acceptance: owner admin and history review remain.
    evidence.save("DATA_PLANE_PASS_ADMIN_AND_HISTORY_OPEN")

def main():
    os.umask(0o077)
    a=argparse.ArgumentParser(description=__doc__)
    for k in ("enrollment","review","credentials","public-key","test-signing-key","work"):
        a.add_argument("--"+k,required=True,type=pathlib.Path)
    a.add_argument("--confirm-test-bucket",required=True)
    a.add_argument("--confirm-disposable",required=True,choices=["I_APPROVE_TEST_MUTATIONS"])
    args=a.parse_args()
    ev=None
    try:
        cli.runtime()
        e=p.enrollment(args.enrollment,"test")
        p.need(args.confirm_test_bucket==e["bucket"],"test bucket confirmation")
        cli.review(args.review,e,args.enrollment,cli.policy_bytes(e))
        key=p.bounded(args.public_key,1024)
        p.need(p.digest(key)==e["public_key_sha256"],"key fingerprint")
        secret=p.bounded(args.test_signing_key,4096,True)
        p.need(int(e["minimum_seq"])<=2147483640,"test sequence range")
        private_dir(args.work)
        p.need(not any(args.work.iterdir()),"fresh empty workspace")
        cred=cli.credentials(args.credentials,e)
        ev=Evidence(args.work/"evidence.json",e["bucket"])
        # Snapshot signing key locally; remove temporary copy before networking.
        releases=[]
        with tempfile.TemporaryDirectory() as td:
            sk=pathlib.Path(td)/"test.sec";write_new(sk,secret)
            for n,variant in [(i,"fixture") for i in range(7)]+[(6,"contender")]:
                bundle=fixture(args.work,e,sk,key,int(e["minimum_seq"])+n,variant)
                releases.append(p.prepare(bundle,args.enrollment,args.public_key,"test"))
        del secret
        folder=args.work/"ledger";folder.mkdir(mode=0o700)
        store=YC(e,cred,observer=ev.event)
        exercise(store,e,key,releases,tx.Ledger(folder,e),ev,
                 lambda prefix,public:list_probe(store,e,prefix,public,ev))
        print("DATA_PLANE_PASS_ADMIN_AND_HISTORY_OPEN")
        return 0
    except Exception as ex:
        if ev is not None: ev.save("BLOCKED_OR_FAILED")
        print("STOP: "+type(ex).__name__+"; retain evidence and ledger; do not reset",file=sys.stderr)
        return 2

if __name__=="__main__":
    sys.exit(main())
