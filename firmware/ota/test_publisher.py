#!/usr/bin/env python3
"""C1: explicit, owner-local TEST-only CLI. Offline by default."""
import argparse
import importlib.metadata
import json
import os
import pathlib
import re
import shutil
import stat
import sys
import publisher as p
import publication as tx
from yc_storage import YC

def runtime():
    p.need(sys.version_info[:2]==(3,12),"Python 3.12 required")
    lock=pathlib.Path(__file__).with_name("requirements-publisher.txt")
    for line in lock.read_text().splitlines():
        name,version=line.split("==")
        p.need(importlib.metadata.version(name)==version,"dependency version mismatch: "+name)
    for tool in ("usign","unsquashfs"):
        p.need(shutil.which(tool) is not None,"missing host tool: "+tool)

def credentials(path,e):
    from botocore.credentials import Credentials
    c=p.obj(p.bounded(path,4096,True),{"schema","bucket","publisher_id","access_key_id","secret_access_key"})
    p.need(c["schema"]=="1" and c["bucket"]==e["bucket"] and c["publisher_id"]==e["publisher_id"],"credential enrollment binding")
    p.need(re.fullmatch(r"[A-Za-z0-9_-]{10,128}",c["access_key_id"]) and
           re.fullmatch(r"[A-Za-z0-9/+=_-]{16,256}",c["secret_access_key"]),"credential grammar")
    return Credentials(c["access_key_id"],c["secret_access_key"]).get_frozen_credentials()

def review(path,e,enrollment_path,policy):
    fields={"schema","bucket","publisher_id","enrollment_sha256","policy_sha256","iam_scope",
            "versioning","policy_readback","ios_to_firmware","firmware_to_ios","acl_review","owner_go"}
    r=p.obj(p.bounded(path,8192,True),fields)
    p.need(r["schema"]=="1" and r["bucket"]==e["bucket"] and r["publisher_id"]==e["publisher_id"],"review binding")
    p.need(r["enrollment_sha256"]==p.digest(p.bounded(enrollment_path,8192,True)) and
           r["policy_sha256"]==p.digest(policy),"review hash mismatch")
    expected={"iam_scope":"BUCKET_ONLY","versioning":"Enabled","policy_readback":"MATCH",
              "ios_to_firmware":"NO_PRIVILEGED_ACCESS","firmware_to_ios":"NO_PRIVILEGED_ACCESS",
              "acl_review":"PASS","owner_go":"TEST_ONLY"}
    p.need(all(r[k]==v for k,v in expected.items()),"review gate open")
    return r

def policy_bytes(e):
    return (json.dumps(p.policy(e),indent=2,sort_keys=True)+"\n").encode("ascii")

def run(a,store_factory=YC):
    runtime()
    e=p.enrollment(a.enrollment,"test")
    policy=policy_bytes(e)
    if a.command=="policy":
        return p.policy(e)
    if a.command=="enrollment":
        return {"status":"LOCAL_ENROLLMENT_CHECK_ONLY","bucket":e["bucket"],
                "enrollment_sha256":p.digest(p.bounded(a.enrollment,8192,True)),
                "policy_sha256":p.digest(policy),"public_key_sha256":e["public_key_sha256"]}
    prepared=p.prepare(a.bundle,a.enrollment,a.public_key,"test")
    if a.command=="check":
        return prepared.receipt()
    p.need(a.confirm_test_bucket==e["bucket"],"exact test bucket confirmation required")
    # These are reviewed local assertions, not a substitute for real C3 tests.
    review(a.review,e,a.enrollment,policy)
    key=p.bounded(a.public_key,1024)
    p.need(p.digest(key)==e["public_key_sha256"],"public key enrollment")
    c=credentials(a.credentials,e)
    ledger=tx.Ledger(a.ledger,e)
    return tx.publish(prepared,e,key,store_factory(e,c),ledger,a.bootstrap)

def parser():
    a=argparse.ArgumentParser(description=__doc__)
    a.add_argument("--enrollment",required=True,type=pathlib.Path)
    sub=a.add_subparsers(dest="command",required=True)
    sub.add_parser("policy")
    sub.add_parser("enrollment")
    for cmd in ("check","publish-test"):
        s=sub.add_parser(cmd)
        s.add_argument("bundle",type=pathlib.Path)
        s.add_argument("public_key",type=pathlib.Path)
        if cmd=="publish-test":
            s.add_argument("--review",required=True,type=pathlib.Path)
            s.add_argument("--credentials",required=True,type=pathlib.Path)
            s.add_argument("--ledger",required=True,type=pathlib.Path)
            s.add_argument("--confirm-test-bucket",required=True)
            s.add_argument("--bootstrap",action="store_true")
    return a

def main():
    os.umask(0o077)
    try:
        result=run(parser().parse_args())
        print(json.dumps(result,sort_keys=True,indent=2))
    except tx.Unconfirmed:
        print("UNCONFIRMED: resume exact release; do not reset ledger",file=sys.stderr)
        return 3
    except tx.Conflict:
        print("CONFLICT: stop; review remote pointer and local ledger",file=sys.stderr)
        return 4
    except (Exception,) as ex:
        # Never echo credential content, arbitrary server body or traceback.
        print("REJECTED: "+type(ex).__name__+"; inspect local preflight and review contract",file=sys.stderr)
        return 2
    return 0
if __name__=="__main__":
    sys.exit(main())
