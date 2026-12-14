#!/usr/bin/env python3
"""B deterministic conditional-store/fault tests; no cloud credentials/network."""
import hashlib
import pathlib
import tempfile
import subprocess
import sys
import os
import json
from dataclasses import replace
root=pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0,str(root/"firmware/ota"))
import manifest
import publisher as p
import publication as tx
from yc_storage import YC
os.umask(0o077)

class Store:
    def __init__(self):
        self.objects={};self.calls=[];self.hook=None;self.counter=0
    def get(self,key,max_bytes,public=False):
        self.calls.append(("get",key,public))
        if self.hook: self.hook("get",key,public)
        if key not in self.objects: raise tx.StorageError(404,"NoSuchKey")
        x=self.objects[key]
        p.need(len(x.data)<=max_bytes,"oversize")
        return x
    def put(self,key,data,match=None,none_match=None,cache=None):
        self.calls.append(("put",key,match,none_match))
        if self.hook: self.hook("before",key,False)
        existing=self.objects.get(key)
        if (none_match=="*" and existing is not None) or (match is not None and (existing is None or existing.etag!=match)):
            raise tx.StorageError(412,"PreconditionFailed")
        assert (match is None)!=(none_match is None)
        self.counter+=1
        self.objects[key]=tx.Object(data,'"etag'+str(self.counter)+'"')
        if self.hook: self.hook("after",key,False)

def reject(label,fn,cls=Exception):
    try: fn()
    except cls: print("REJECT:",label)
    else: raise AssertionError("accepted "+label)
def hash_(s): return p.digest(s)
with tempfile.TemporaryDirectory() as td:
    d=pathlib.Path(td)
    subprocess.run(["usign","-G","-p",str(d/"pub"),"-s",str(d/"sec")],check=True)
    key=(d/"pub").read_bytes()
    e=dict(bucket="xvcore-firmware-test-fixture",origin=p.ENDPOINT+"/xvcore-firmware-test-fixture",environment="test",public_key_sha256=hash_(key),minimum_seq="9")
    def release(seq,variant="a"):
        image=("fixture"+str(seq)+variant).encode()
        sha=hash_(image)
        m=dict(manifest.FIXED,channel="test",status="candidate",release_id="R09",release_seq=str(seq),
            source_builds="R08-"+"a"*40,target_build="R09-"+"b"*40,
            openwrt_release="25.12.6",core_sha256="c"*64,image_bytes=str(len(image)),
            image_sha256=sha,source_commit="b"*40,ci_run_id="123",artifact_id="456",
            evidence_sha256="d"*64,image_key=manifest.PREFIX+"R09-"+str(seq)+"-"+sha+"/sysupgrade.bin")
        raw=manifest.encode(m);(d/"raw").write_bytes(raw)
        subprocess.run(["usign","-S","-s",str(d/"sec"),"-m",str(d/"raw"),"-x",str(d/"sig")],check=True)
        return p.Prepared(e["bucket"],e["origin"],m["image_key"],m["image_key"].rsplit("/",1)[0]+"/release.json",seq,hash_(raw),sha,"d"*64,manifest.envelope(raw,(d/"sig").read_bytes()),image)
    a,b,c=release(9),release(10),release(11)
    def scenario(name,initial=True):
        folder=d/name;folder.mkdir(mode=0o700)
        ledger=tx.Ledger(folder,e);s=Store()
        if initial: assert tx.publish(a,e,key,s,ledger,True)["status"]=="PUBLISHED_VERIFIED"
        return s,ledger
    s,l=scenario("normal",False)
    reject("no implicit bootstrap",lambda:tx.publish(a,e,key,s,l))
    assert not any(x[0]=="put" for x in s.calls)
    assert tx.publish(a,e,key,s,l,True)["status"]=="PUBLISHED_VERIFIED"
    assert ("put",p.LATEST,None,"*") in s.calls
    previous=s.objects[p.LATEST].etag
    done=tx.publish(b,e,key,s,l)
    assert done["status"]=="PUBLISHED_VERIFIED"
    assert done["previous_etag"]==previous and done["latest_etag"]==s.objects[p.LATEST].etag
    assert done["readback"]=="AUTHENTICATED_AND_PUBLIC_EXACT"
    with l: assert l.load()["last_receipt"]==done
    assert s.objects[p.LATEST].data==b.envelope
    assert s.objects[b.release_key].data==b.envelope
    n=len([x for x in s.calls if x[0]=="put"])
    assert tx.publish(b,e,key,s,l)["status"]=="IDEMPOTENT_VERIFIED"
    assert len([x for x in s.calls if x[0]=="put"])==n
    with l: assert l.load()["last_receipt"]==done
    reject("prepared receipt digest mismatch",lambda:tx.publish(replace(b,evidence_sha256="0"*64),e,key,s,l))
    reject("older sequence",lambda:tx.publish(a,e,key,s,l))
    reject("same sequence different",lambda:tx.publish(release(10,"x"),e,key,s,l))
    for label,status,code in (("forbidden",403,"AccessDenied"),("bucket missing",404,"NoSuchBucket"),("network",0,"TransportError")):
        s,l=scenario(label,False)
        def hook(op,k,public):
            if k==p.LATEST: raise tx.StorageError(status,code)
        s.hook=hook;reject(label,lambda:tx.publish(a,e,key,s,l,True))
        assert not any(x[0]=="put" for x in s.calls)
    for name in ("image","envelope","public"):
        s,l=scenario(name)
        def hook(op,k,public):
            if (name=="image" and op=="before" and k==b.image_key) or (name=="envelope" and op=="before" and k==b.release_key) or (name=="public" and op=="get" and k==b.image_key and public):
                raise tx.StorageError(503,"Unavailable")
        s.hook=hook;reject("precommit "+name,lambda:tx.publish(b,e,key,s,l))
        assert s.objects[p.LATEST].data==a.envelope
        s.hook=None;assert tx.publish(b,e,key,s,l)["status"]=="PUBLISHED_VERIFIED"
    s,l=scenario("immutable collision")
    s.objects[b.image_key]=tx.Object(b"x",'"bad"')
    reject("immutable collision",lambda:tx.publish(b,e,key,s,l))
    assert s.objects[p.LATEST].data==a.envelope
    for status in (409,412):
        s,l=scenario("retry"+str(status))
        count=[0]
        def hook(op,k,public):
            if op=="before" and k==p.LATEST and count[0]==0:
                count[0]+=1;raise tx.StorageError(status,"Conflict")
        s.hook=hook
        if status==409: assert tx.publish(b,e,key,s,l)["status"]=="PUBLISHED_VERIFIED"
        else:
            reject("412 stops",lambda:tx.publish(b,e,key,s,l))
            assert s.objects[p.LATEST].data==a.envelope
    s,l=scenario("bounded409")
    def hook(op,k,public):
        if op=="before" and k==p.LATEST: raise tx.StorageError(409,"OperationAborted")
    s.hook=hook
    reject("bounded 409",lambda:tx.publish(b,e,key,s,l))
    assert len([x for x in s.calls if x[0]=="put" and x[1]==p.LATEST])==4
    s,l=scenario("concurrent")
    def hook(op,k,public):
        if op=="before" and k==p.LATEST:
            s.objects[k]=tx.Object(c.envelope,'"concurrent"')
            raise tx.StorageError(412,"PreconditionFailed")
    s.hook=hook;reject("concurrent newer writer",lambda:tx.publish(b,e,key,s,l),tx.Conflict)
    assert s.objects[p.LATEST].data==c.envelope
    s,l=scenario("lost")
    def hook(op,k,public):
        if op=="after" and k==p.LATEST: raise tx.Unconfirmed("lost response")
    s.hook=hook;assert tx.publish(b,e,key,s,l)["status"]=="PUBLISHED_VERIFIED"
    s,l=scenario("lost-before")
    def hook(op,k,public):
        if op=="before" and k==p.LATEST: raise tx.Unconfirmed("lost response")
    s.hook=hook;reject("ambiguous unchanged predecessor",lambda:tx.publish(b,e,key,s,l),tx.Unconfirmed)
    assert s.objects[p.LATEST].data==a.envelope
    s.hook=None;assert tx.publish(b,e,key,s,l)["status"]=="PUBLISHED_VERIFIED"
    s,l=scenario("public latest")
    def hook(op,k,public):
        if op=="get" and k==p.LATEST and public: raise tx.StorageError(503,"Unavailable")
    s.hook=hook;reject("postcommit unconfirmed",lambda:tx.publish(b,e,key,s,l),tx.Unconfirmed)
    assert s.objects[p.LATEST].data==b.envelope
    with l: assert l.load()["pending"] is not None and l.load()["last_receipt"]["sequence"]==9
    s.hook=None;assert tx.publish(b,e,key,s,l)["status"]=="IDEMPOTENT_VERIFIED"
    with l: assert l.load()["pending"] is None and l.load()["last_receipt"]["sequence"]==10
    s,l=scenario("missing ledger")
    l.path.unlink();reject("missing ledger with remote",lambda:tx.publish(b,e,key,s,l,True))
    s,l=scenario("corrupt ledger")
    l.path.write_bytes(b"corrupt");reject("corrupt ledger",lambda:tx.publish(b,e,key,s,l))
    s,l=scenario("lock")
    with l: reject("concurrent local ledger lock",lambda:tx.publish(b,e,key,s,tx.Ledger(l.dir,e)),BlockingIOError)
    assert s.objects[p.LATEST].data==a.envelope
    s,l=scenario("remote rollback")
    tx.publish(b,e,key,s,l)
    s.objects[p.LATEST]=tx.Object(a.envelope,'"old"')
    reject("remote rollback",lambda:tx.publish(c,e,key,s,l),tx.Conflict)
    # Exercise exact HTTP adapter request shape and no redirect handling.
    class Response:
        status=200
        def __init__(self,body=b"x",status=200):
            self.body=body;self.status=status
        def read(self,n): return self.body[:n]
        def getheader(self,k): return {"Content-Length":str(len(self.body)),"ETag":'"opaque"'}.get(k)
    class Connection:
        def request(self,*a,**kw): requests.append((a,kw))
        def getresponse(self): return responses.pop(0)
        def close(self): pass
    requests=[];responses=[Response(),Response(),Response(b"",302)]
    adapter=YC(e,None,connection=Connection,signer=lambda method,path,headers,data:dict(headers,Authorization="fixture"))
    adapter.put(p.LATEST,b.envelope,match='"old"')
    adapter.get(b.image_key,1,public=True)
    assert requests[0][1]["headers"]["If-Match"]=='"old"'
    assert "Authorization" not in requests[1][1]["headers"]
    reject("redirect",lambda:adapter.get(p.LATEST,8192),tx.StorageError)
    reject("wrong namespace",lambda:adapter.put("ios/latest.json",b"x",none_match="*"))
    reject("unconditional PUT",lambda:adapter.put(p.LATEST,b"x"))
    reject("release overwrite",lambda:adapter.put(b.image_key,b"x",match='"old"'))
print("P1.2 B conditional publication transaction fixtures PASS")
