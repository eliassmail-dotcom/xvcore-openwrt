#!/usr/bin/env python3
"""P1.2 B conditional publication transaction. No production CLI until enrollment."""
import fcntl
import json
import os
import pathlib
import re
import stat
import tempfile
from dataclasses import dataclass
import manifest
import publisher as p

ATTEMPTS=3

class Conflict(Exception):
    pass
class Unconfirmed(Exception):
    """Pointer may have committed; never blindly overwrite or downgrade."""
    pass
class StorageError(Exception):
    def __init__(self,status,code):
        super().__init__("storage operation failed: "+str(status)+" "+code)
        self.status=status
        self.code=code

@dataclass(frozen=True)
class Object:
    data: bytes
    etag: str
    version: str=""
    def __post_init__(self):
        p.need(re.fullmatch(r'"[!-~]{1,128}"',self.etag) and
               '"' not in self.etag[1:-1] and '\\' not in self.etag,"invalid ETag")

def signed(data,key,environment):
    with tempfile.TemporaryDirectory() as td:
        pub=pathlib.Path(td)/"trusted.pub"
        pub.write_bytes(key)
        m=manifest.verify(data,pub,environment=="production")
    p.need((m["channel"],m["status"])==(
        ("production","approved") if environment=="production" else ("test","candidate")),
        "remote manifest channel")
    return m

def identity(obj,key,environment):
    if obj is None: return None
    m=signed(obj.data,key,environment)
    return {"sequence":int(m["release_seq"]),"sha256":p.digest(obj.data),"etag":obj.etag}

class Ledger:
    """One local owner-only directory per enrolled bucket, never auto-reset."""
    def __init__(self,dir,e):
        self.dir=pathlib.Path(dir);self.e=e
        self.path=self.dir/"publication.json"
    def __enter__(self):
        s=self.dir.lstat()
        p.need(stat.S_ISDIR(s.st_mode) and s.st_uid==os.getuid() and stat.S_IMODE(s.st_mode)==0o700,"ledger directory")
        self.fd=os.open(self.dir/"lock",os.O_RDWR|os.O_CREAT|os.O_NOFOLLOW|os.O_NONBLOCK,0o600)
        try:
            s=os.fstat(self.fd)
            p.need(stat.S_ISREG(s.st_mode) and s.st_uid==os.getuid() and s.st_nlink==1 and stat.S_IMODE(s.st_mode)==0o600,"ledger lock")
            fcntl.flock(self.fd,fcntl.LOCK_EX|fcntl.LOCK_NB)
            return self
        except BaseException:
            os.close(self.fd);raise
    def __exit__(self,*args): os.close(self.fd)
    def load(self):
        try: raw=p.bounded(self.path,16384,True)
        except FileNotFoundError: return None
        x=json.loads(raw.decode("ascii"),object_pairs_hook=manifest.strict_object)
        p.need(type(x) is dict and set(x)=={"schema","bucket","key_sha256","current","pending","last_receipt"} and
               x["schema"]==1 and x["bucket"]==self.e["bucket"] and
               x["key_sha256"]==self.e["public_key_sha256"],"ledger enrollment/schema")
        def ident(y,etag):
            p.need(type(y) is dict and set(y)==({"sequence","sha256","etag"} if etag else {"sequence","sha256"}) and
                   type(y["sequence"]) is int and 0<y["sequence"]<=2147483647 and
                   type(y["sha256"]) is str and manifest.HEX.fullmatch(y["sha256"]),"ledger identity")
            if etag: Object(b"",y["etag"])
        if x["current"] is not None: ident(x["current"],True)
        if x["pending"] is not None:
            y=x["pending"]
            p.need(type(y) is dict and set(y)=={"predecessor","target"} and y["predecessor"]==x["current"],"ledger pending")
            ident(y["target"],False)
            p.need(x["current"] is None or y["target"]["sequence"]>x["current"]["sequence"],"ledger monotonic")
        rec=x["last_receipt"]
        if x["current"] is None:
            p.need(rec is None,"receipt without committed pointer")
        else:
            p.need(type(rec) is dict and set(rec)=={"schema","status","bucket","sequence","manifest_sha256","image_sha256","evidence_sha256","image_key","release_key","latest_key","previous_etag","latest_etag","envelope_sha256","version_id","readback"},"receipt schema")
            p.need(rec["schema"]=="1" and rec["status"]=="PUBLISHED_VERIFIED" and rec["bucket"]==self.e["bucket"] and rec["sequence"]==x["current"]["sequence"] and rec["latest_etag"]==x["current"]["etag"] and rec["envelope_sha256"]==x["current"]["sha256"] and rec["readback"]=="AUTHENTICATED_AND_PUBLIC_EXACT" and rec["latest_key"]==p.LATEST,"receipt binding")
            for k in ("manifest_sha256","image_sha256","evidence_sha256"):
                p.need(type(rec[k]) is str and manifest.HEX.fullmatch(rec[k]),"receipt digest")
            p.need(type(rec["image_key"]) is str and rec["image_key"].startswith(manifest.PREFIX) and rec["image_key"].endswith("/sysupgrade.bin") and rec["release_key"]==rec["image_key"].rsplit("/",1)[0]+"/release.json","receipt paths")
            if rec["previous_etag"] is not None: Object(b"",rec["previous_etag"])
            p.need(type(rec["version_id"]) is str and len(rec["version_id"])<=256 and not re.search(r"[^!-~]",rec["version_id"]),"receipt version")
        return x
    def save(self,x):
        data=(json.dumps(x,sort_keys=True,separators=(",",":"))+"\n").encode("ascii")
        fd,tmp=tempfile.mkstemp(prefix=".publication-",dir=self.dir)
        try:
            with os.fdopen(fd,"wb") as f:
                f.write(data);f.flush();os.fsync(f.fileno())
            os.replace(tmp,self.path)
            fd=os.open(self.dir,os.O_RDONLY|os.O_DIRECTORY)
            try: os.fsync(fd)
            finally: os.close(fd)
        finally:
            if os.path.exists(tmp): os.unlink(tmp)
    def fresh(self):
        return {"schema":1,"bucket":self.e["bucket"],"key_sha256":self.e["public_key_sha256"],"current":None,"pending":None,"last_receipt":None}

def get_optional(store,key,max_bytes):
    try: return store.get(key,max_bytes)
    except StorageError as ex:
        if ex.status==404 and ex.code=="NoSuchKey": return None
        raise

def exact(store,key,data,public=False):
    obj=store.get(key,len(data),public=public)
    p.need(obj.data==data,"read-back bytes differ")
    return obj

def immutable(store,key,data):
    # Never overwrite: an existing identical object can be reused.
    for attempt in range(ATTEMPTS):
        try:
            store.put(key,data,none_match="*",cache="public,max-age=31536000,immutable")
        except (StorageError,Unconfirmed) as ex:
            if isinstance(ex,StorageError) and ex.status not in (409,412): raise
            existing=get_optional(store,key,len(data))
            if existing is not None:
                p.need(existing.data==data,"immutable object collision")
                break
            if isinstance(ex,StorageError) and ex.status==409 and attempt+1<ATTEMPTS: continue
            raise
        else: break
    exact(store,key,data)
    exact(store,key,data,public=True)

def publish(prepared,e,key,store,ledger,bootstrap=False):
    # Only caller-prepared bytes; never re-read original bundle after preflight.
    p.need(prepared.bucket==e["bucket"] and prepared.origin==e["origin"] and
           p.digest(key)==e["public_key_sha256"],"publisher enrollment mismatch")
    m=signed(prepared.envelope,key,e["environment"])
    p.need(prepared.sequence==int(m["release_seq"])>=int(e["minimum_seq"]) and
           prepared.image_key==m["image_key"] and
           prepared.release_key==m["image_key"].rsplit("/",1)[0]+"/release.json" and
           prepared.image_sha256==m["image_sha256"] and prepared.evidence_sha256==m["evidence_sha256"] and
           prepared.manifest_sha256==p.digest(manifest.unpack(prepared.envelope)[0]) and
           len(prepared.image)==int(m["image_bytes"]) and p.digest(prepared.image)==m["image_sha256"],
           "prepared object binding")
    target={"sequence":prepared.sequence,"sha256":p.digest(prepared.envelope)}
    with ledger:
        old=get_optional(store,p.LATEST,manifest.MAX_ENVELOPE)
        old_id=identity(old,key,e["environment"])
        record=ledger.load()
        if record is None:
            p.need(bootstrap and old is None,"explicit empty-bucket bootstrap required; no ledger reset")
            record=ledger.fresh()
        if record["pending"] is not None:
            p.need(record["pending"]["target"]==target,"unfinished publication requires same release")
        elif record["current"]!=old_id:
            raise Conflict("remote latest differs from durable ledger")
        if old is not None:
            p.need(target["sequence"]>=old_id["sequence"],"older release")
            if target["sequence"]==old_id["sequence"]:
                p.need(old.data==prepared.envelope,"same sequence different envelope")
                # Already committed: do not mutate any cloud object, even on resume.
                try:
                    for k,v in prepared.objects().items():
                        exact(store,k,v);exact(store,k,v,public=True)
                    exact(store,p.LATEST,prepared.envelope,public=True)
                    final=exact(store,p.LATEST,prepared.envelope)
                    p.need(final.etag==old.etag,"latest changed during verification")
                    if record["pending"] is not None:
                        finish(record,prepared,final,key,e["environment"],ledger)
                    else:
                        p.need(record["last_receipt"]["manifest_sha256"]==prepared.manifest_sha256 and
                               record["last_receipt"]["image_sha256"]==prepared.image_sha256 and
                               record["last_receipt"]["evidence_sha256"]==prepared.evidence_sha256,
                               "stored receipt conflicts with verified release")
                except Exception as ex:
                    raise Unconfirmed("existing pointer not fully confirmed") from ex
                return dict(record["last_receipt"],status="IDEMPOTENT_VERIFIED")
        if record["pending"] is None:
            p.need(old is not None or bootstrap,"missing latest requires explicit bootstrap")
            record["pending"]={"predecessor":old_id,"target":target}
            ledger.save(record)
        else:
            p.need(record["pending"]["predecessor"]==old_id,"pending predecessor changed")
        # No pointer writes until both objects have passed full private/public GET.
        for k,v in prepared.objects().items(): immutable(store,k,v)
        for attempt in range(ATTEMPTS):
            current=get_optional(store,p.LATEST,manifest.MAX_ENVELOPE)
            current_id=identity(current,key,e["environment"])
            if current is not None and current.data==prepared.envelope: break
            if current_id!=old_id: raise Conflict("latest predecessor changed")
            try:
                store.put(p.LATEST,prepared.envelope,
                          match=old.etag if old is not None else None,
                          none_match="*" if old is None else None,
                          cache="no-store,max-age=0")
            except (StorageError,Unconfirmed) as ex:
                # A lost response cannot be interpreted as a failed write.
                try:
                    observed=get_optional(store,p.LATEST,manifest.MAX_ENVELOPE)
                    observed_id=identity(observed,key,e["environment"])
                except Exception as read_error:
                    raise Unconfirmed("cannot resolve pointer write") from read_error
                if observed is not None and observed.data==prepared.envelope: break
                if observed_id!=old_id: raise Conflict("concurrent pointer change") from ex
                if isinstance(ex,StorageError) and ex.status==409 and attempt+1<ATTEMPTS: continue
                if isinstance(ex,Unconfirmed): raise Unconfirmed("write outcome unresolved; resume exact release") from ex
                raise
            else: break
        try:
            final=exact(store,p.LATEST,prepared.envelope)
            exact(store,p.LATEST,prepared.envelope,public=True)
            # Detect replacement during public readback as well.
            again=exact(store,p.LATEST,prepared.envelope)
            p.need(again.etag==final.etag,"latest changed during final readback")
            finish(record,prepared,again,key,e["environment"],ledger)
        except Exception as ex:
            raise Unconfirmed("pointer commit/read-back not fully confirmed") from ex
        return dict(record["last_receipt"])

def finish(record,prepared,final,key,environment,ledger):
    p.need(record["pending"] is not None,"missing publication intent")
    previous=record["pending"]["predecessor"]
    current=identity(final,key,environment)
    out=prepared.receipt()
    p.need(type(final.version) is str and len(final.version)<=256 and not re.search(r"[^!-~]",final.version),"invalid version id")
    out.update(status="PUBLISHED_VERIFIED",previous_etag=previous["etag"] if previous else None,
               latest_etag=current["etag"],envelope_sha256=current["sha256"],
               version_id=final.version,readback="AUTHENTICATED_AND_PUBLIC_EXACT")
    record["current"]=current
    record["last_receipt"]=out
    record["pending"]=None
    # Receipt and current high-water are one fsynced atomic ledger replacement.
    ledger.save(record)
