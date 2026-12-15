#!/usr/bin/env python3
"""C2 harness execution with deterministic in-memory storage; no sockets."""
import pathlib,sys,tempfile,os,subprocess,threading,json
from unittest.mock import patch
root=pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0,str(root/"firmware/ota"))
import publisher as p
import publication as tx
import yc_integration as c
import manifest
os.umask(0o077)

class Fake:
    def __init__(self,ev):
        self.ev=ev;self.objects={};self.lock=threading.Lock();self.counter=0
    def get(self,k,n,public=False):
        with self.lock:
            x=self.objects.get(k)
            self.ev.event("GET",k,public,200 if x else 404,{})
            if x is None: raise tx.StorageError(404,"NoSuchKey")
            assert len(x.data)<=n
            return x
    def request(self,*args,**kwargs):
        self.ev.event("PUT",args[1],False,403,{})
        raise tx.StorageError(403,"AccessDenied")
    def put(self,k,data,match=None,none_match=None,**kwargs):
        with self.lock:
            x=self.objects.get(k)
            if (none_match=="*" and x is not None) or (match is not None and (x is None or match!=x.etag)):
                self.ev.event("PUT",k,False,412,{})
                raise tx.StorageError(412,"PreconditionFailed")
            assert (match is None)!=(none_match is None)
            self.counter+=1
            self.objects[k]=tx.Object(data,'"e'+str(self.counter)+'"',str(self.counter))
            self.ev.event("PUT",k,False,200,{})

with tempfile.TemporaryDirectory() as td:
    d=pathlib.Path(td)
    subprocess.run(["usign","-G","-p",str(d/"pub"),"-s",str(d/"sec")],check=True)
    key=(d/"pub").read_bytes()
    e=dict(schema="1",environment="test",bucket="xvcore-firmware-test-fixture",origin=p.ENDPOINT+"/xvcore-firmware-test-fixture",
           owner_id="ownerfixture123",publisher_id="publisherfixture123",public_key_sha256=p.digest(key),minimum_seq="9",versioning="Enabled")
    c.write_new(d/"enroll",c.json_bytes(e))
    releases=[]
    for i,variant in [(n,"fixture") for n in range(7)]+[(6,"contender")]:
        b=c.fixture(d,e,d/"sec",key,9+i,variant)
        x=p.prepare(b,d/"enroll",d/"pub","test")
        assert x.image.startswith(b"XVCORE TEST ONLY NOT A FIRMWARE IMAGE")
        releases.append(x)
    ev=c.Evidence(d/"evidence.json",e["bucket"],offline=True);s=Fake(ev)
    folder=d/"ledger";folder.mkdir(mode=0o700)
    with patch("socket.create_connection",side_effect=AssertionError("network forbidden")):
        c.exercise(s,e,key,releases,tx.Ledger(folder,e),ev,
                   lambda prefix,public:200 if prefix==p.LATEST and not public else 403)
    data=json.loads((d/"evidence.json").read_text())
    assert data["status"]=="OFFLINE_FIXTURE_DATA_PLANE_PASS_ADMIN_AND_HISTORY_OPEN"
    assert data["source"]=="OFFLINE_FIXTURE"
    assert any(x["result"]=="NOT_OBSERVED" for x in data["checks"])
    assert s.objects[p.LATEST].data in {x.envelope for x in releases[-2:]}
    assert releases[-1].envelope!=releases[-2].envelope
    assert "secret_access_key" not in (d/"evidence.json").read_text()
    assert any(x["name"]=="server_concurrent_cas" for x in data["checks"])
    ev2=c.Evidence(d/"blocked.json",e["bucket"],offline=True);s2=Fake(ev2)
    folder2=d/"ledger2";folder2.mkdir(mode=0o700)
    try:
        c.exercise(s2,e,key,releases,tx.Ledger(folder2,e),ev2,lambda *_:200)
    except ValueError: pass
    else: raise AssertionError("bad policy accepted")
    assert not any(x["method"]=="PUT" for x in ev2.rows)
print("P1.2 C2 harness offline execution and fail-closed listing gate PASS")
