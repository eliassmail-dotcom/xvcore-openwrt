#!/usr/bin/env python3
"""Actual pinned botocore SigV4 with fake credentials and no network."""
import hashlib
import hmac
import json
import os
import pathlib
import sys
import tempfile
from unittest.mock import patch
root=pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0,str(root/"firmware/ota"))
import publisher as p
import test_publisher as cli
from yc_storage import YC
os.umask(0o077)
def reject(label,fn):
    try: fn()
    except Exception: print("REJECT:",label)
    else: raise AssertionError("accepted "+label)
def put(path,data):
    path.write_bytes(data);path.chmod(0o600)
def js(o): return (json.dumps(o,sort_keys=True)+"\n").encode()
cli.runtime()
with tempfile.TemporaryDirectory() as td:
    d=pathlib.Path(td)
    e=dict(schema="1",environment="test",bucket="xvcore-firmware-test-fixture",origin=p.ENDPOINT+"/xvcore-firmware-test-fixture",
           owner_id="ownerfixture123",publisher_id="publisherfixture123",public_key_sha256="a"*64,minimum_seq="9",versioning="Enabled")
    config=d/"enroll";put(config,js(e))
    creds=d/"credentials"
    c=dict(schema="1",bucket=e["bucket"],publisher_id=e["publisher_id"],access_key_id="fixtureaccesskey000",secret_access_key="fixturesecretkey000000000000000")
    put(creds,js(c))
    r=dict(schema="1",bucket=e["bucket"],publisher_id=e["publisher_id"],
           enrollment_sha256=p.digest(config.read_bytes()),policy_sha256=p.digest(cli.policy_bytes(e)),
           iam_scope="BUCKET_ONLY",versioning="Enabled",policy_readback="MATCH",
           ios_to_firmware="NO_PRIVILEGED_ACCESS",firmware_to_ios="NO_PRIVILEGED_ACCESS",
           acl_review="PASS",owner_go="TEST_ONLY")
    review=d/"review";put(review,js(r))
    assert cli.review(review,e,config,cli.policy_bytes(e))==r
    for field in ("ios_to_firmware","firmware_to_ios","iam_scope","owner_go","policy_readback","policy_sha256"):
        put(review,js(dict(r,**{field:"OPEN"})))
        reject("review "+field,lambda:cli.review(review,e,config,cli.policy_bytes(e)))
    put(review,js(r))
    for k in ("bucket","publisher_id"):
        put(creds,js(dict(c,**{k:"wrong"})));reject("credential "+k,lambda:cli.credentials(creds,e))
    put(creds,js(c));creds.chmod(0o644);reject("credential permissions",lambda:cli.credentials(creds,e));creds.chmod(0o600)
    # Verify actual signer against independently computed HMAC from signed
    # headers, canonical URI and exact body, not a mock of the signer.
    adapter=YC(e,cli.credentials(creds,e))
    data=b"synthetic release envelope"
    path=adapter.path(p.LATEST)
    headers={"Host":"storage.yandexcloud.net","Accept-Encoding":"identity","Cache-Control":"no-store,max-age=0","Content-Length":str(len(data)),"Content-Type":"application/json","If-Match":'"previous"'}
    signed=adapter.sign("PUT",path,headers,data)
    h={k.lower():v for k,v in signed.items()}
    auth=h["authorization"]
    algorithm,rest=auth.split(" ",1)
    parts=dict(x.strip().split("=",1) for x in rest.split(","))
    credential,scope=parts["Credential"].split("/",1)
    date,region,service,terminal=scope.split("/")
    assert algorithm=="AWS4-HMAC-SHA256" and credential==c["access_key_id"]
    assert (region,service,terminal)==("ru-central1","s3","aws4_request")
    names=parts["SignedHeaders"].split(";")
    assert {"if-match","host","x-amz-content-sha256","x-amz-date"}<=set(names)
    body_sha=hashlib.sha256(data).hexdigest()
    assert h["x-amz-content-sha256"]==body_sha
    canonical="PUT\n"+path+"\n\n"+"".join(k+":"+" ".join(h[k].split())+"\n" for k in names)+"\n"+parts["SignedHeaders"]+"\n"+body_sha
    sts=algorithm+"\n"+h["x-amz-date"]+"\n"+scope+"\n"+hashlib.sha256(canonical.encode()).hexdigest()
    mac=lambda k,v:hmac.new(k,v.encode(),hashlib.sha256).digest()
    derived=mac(mac(mac(mac(("AWS4"+c["secret_access_key"]).encode(),date),region),service),terminal)
    assert hmac.compare_digest(mac(derived,sts).hex(),parts["Signature"])
    second=adapter.sign("PUT",path,dict(headers,**{"If-None-Match":"*"}),data)
    assert "if-none-match" in second["Authorization"].split("SignedHeaders=")[1].split(",")[0]
    # No production CLI, no default credential-provider chain and no network
    # creation from offline commands or failure of any local gate.
    args=cli.parser().parse_args(["--enrollment",str(config),"enrollment"])
    with patch.object(YC,"__init__",side_effect=AssertionError("network adapter constructed")):
        assert cli.run(args)["status"]=="LOCAL_ENROLLMENT_CHECK_ONLY"
        put(config,js(dict(e,environment="production",bucket="xvcore-firmware-production-fixture",origin=p.ENDPOINT+"/xvcore-firmware-production-fixture")))
        reject("production enrollment in test CLI",lambda:cli.run(args))
    put(config,js(e))
print("P1.2 C1 pinned SigV4 and test enrollment fixtures PASS")
