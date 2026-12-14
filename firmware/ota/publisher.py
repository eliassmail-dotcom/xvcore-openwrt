#!/usr/bin/env python3
"""P1.2 A: local owner-operated release preflight. No storage or network calls."""
import argparse
import hashlib
import io
import json
import os
import pathlib
import re
import stat
import subprocess
import tarfile
import tempfile
from dataclasses import dataclass
import manifest

BASE = "firmware/openwrt/ax3000t/stock/"
LATEST = BASE + "latest.json"
ENDPOINT = "https://storage.yandexcloud.net"
ENROLL_FIELDS = {"schema","environment","bucket","origin","owner_id",
                 "publisher_id","public_key_sha256","minimum_seq","versioning"}
EVIDENCE_FIELDS = {"schema","status","target_acceptance","owner_approval",
                   "source_commit","ci_run_id","artifact_id","image_sha256",
                   "image_bytes","target_build","release_seq","core_sha256",
                   "public_key_sha256","bucket"}
LOCAL_FILES = {"sysupgrade.bin","release.json","acceptance.json"}

def need(ok, msg):
    if not ok:
        raise ValueError(msg)

def digest(data):
    return hashlib.sha256(data).hexdigest()

def bounded(path, limit, private=False):
    # Snapshot exact bytes once. No symlink, special file or hardlink inputs.
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as f:
        s = os.fstat(f.fileno())
        need(stat.S_ISREG(s.st_mode) and s.st_nlink == 1, "regular single-link input required")
        if private:
            need(s.st_uid == os.getuid() and stat.S_IMODE(s.st_mode) == 0o600,
                 "local control file must be owner-only 0600")
        need(0 < s.st_size <= limit, "input size")
        data = f.read(limit + 1)
        end = os.fstat(f.fileno())
        need(len(data) == s.st_size <= limit and
             (s.st_size,s.st_mtime_ns,s.st_ctime_ns) ==
             (end.st_size,end.st_mtime_ns,end.st_ctime_ns), "input changed while reading")
        return data

def obj(data, fields):
    x = json.loads(data.decode("ascii"), object_pairs_hook=manifest.strict_object)
    need(type(x) is dict and set(x) == fields, "control file schema")
    need(all(type(v) is str and 0 < len(v) <= 512 and
             re.fullmatch(r"[\x21-\x7e]+", v) for v in x.values()), "control field grammar")
    return x

def enrollment(path, environment):
    e = obj(bounded(path,8192,True),ENROLL_FIELDS)
    need(e["schema"]=="1" and e["environment"]==environment and
         environment in ("test","production"), "enrollment environment")
    b=e["bucket"]
    # Dedicated DNS-compatible bucket name with explicit firmware namespace.
    need(re.fullmatch(r"xvcore-firmware-"+environment+r"-[a-z0-9](?:[a-z0-9-]{0,30}[a-z0-9])?",b),
         "dedicated firmware bucket name")
    need(e["origin"]==ENDPOINT+"/"+b and e["versioning"]=="Enabled","origin/versioning contract")
    for k in ("owner_id","publisher_id"):
        need(re.fullmatch(r"[a-z0-9]{10,64}",e[k]),"principal ID grammar")
    need(e["owner_id"]!=e["publisher_id"],"separate publisher identity")
    need(manifest.HEX.fullmatch(e["public_key_sha256"]),"trust fingerprint")
    manifest.uint(e["minimum_seq"],2147483647)
    return e

def policy(e):
    bucket="arn:aws:s3:::"+e["bucket"]
    latest=bucket+"/"+LATEST
    releases=bucket+"/"+manifest.PREFIX+"*"
    owner={"CanonicalUser":e["owner_id"]}
    publisher={"CanonicalUser":e["publisher_id"]}
    # All conditions in one Null block are AND. No unconditional writes.
    return {"Version":"2012-10-17","Statement":[
        {"Sid":"DenyInsecureTransport","Effect":"Deny","Principal":"*","Action":"*",
         "Resource":[bucket,bucket+"/*"],"Condition":{"Bool":{"aws:SecureTransport":"false"}}},
        {"Sid":"DenyUnconditionalLatest","Effect":"Deny","Principal":"*","Action":"s3:PutObject",
         "Resource":latest,"Condition":{"Null":{"s3:if-match":"true","s3:if-none-match":"true"}}},
        {"Sid":"DenyNonCreateReleaseWrite","Effect":"Deny","Principal":"*","Action":"s3:PutObject",
         "Resource":releases,"Condition":{"Null":{"s3:if-none-match":"true"}}},
        {"Sid":"DenyUnscopedListing","Effect":"Deny",
         "NotPrincipal":{"CanonicalUser":[e["owner_id"],e["publisher_id"]]},
         "Action":["s3:ListBucket","s3:ListBucketVersions","s3:ListBucketMultipartUploads"],"Resource":bucket},
        {"Sid":"DenyPublisherDestructiveObjectOps","Effect":"Deny","Principal":publisher,
         "Action":["s3:DeleteObject","s3:DeleteObjectVersion","s3:PutObjectAcl","s3:PutObjectVersionAcl"],
         "Resource":bucket+"/*"},
        {"Sid":"DenyPublisherBucketMutations","Effect":"Deny","Principal":publisher,
         "Action":["s3:DeleteBucketWebsite","s3:PutBucketVersioning","s3:PutBucketAcl","s3:PutLifecycleConfiguration",
                   "s3:PutEncryptionConfiguration","s3:PutBucketWebsite","s3:PutBucketCORS"],"Resource":bucket},
        {"Sid":"OwnerAdministration","Effect":"Allow","Principal":owner,"Action":"*",
         "Resource":[bucket,bucket+"/*"]},
        {"Sid":"PublicReadFirmwareOnly","Effect":"Allow","Principal":"*","Action":"s3:GetObject",
         "Resource":[latest,releases]},
        {"Sid":"PublisherReadWriteFirmwareOnly","Effect":"Allow","Principal":publisher,
         "Action":["s3:GetObject","s3:PutObject"],"Resource":[latest,releases]},
        {"Sid":"DenyPublisherOtherListing","Effect":"Deny","Principal":publisher,
         "Action":"s3:ListBucket","Resource":bucket,
         "Condition":{"StringNotEqualsIfExists":{"s3:prefix":LATEST}}},
        {"Sid":"PublisherInspectLatestOnly","Effect":"Allow","Principal":publisher,"Action":"s3:ListBucket",
         "Resource":bucket,"Condition":{"StringEquals":{"s3:prefix":LATEST}}}
    ]}

def inspect_production_image(image, m, key):
    # The signed metadata is not sufficient if a candidate image was mislabeled.
    # Parse the bounded stock sysupgrade tar in memory; never extract member paths.
    board="sysupgrade-xiaomi_mi-router-ax3000t"
    expected={board,board+"/CONTROL",board+"/kernel",board+"/root"}
    with tarfile.open(fileobj=io.BytesIO(image),mode="r:") as archive:
        members=archive.getmembers()
        need(len(members)==len(expected) and {x.name for x in members}==expected,
             "stock sysupgrade member inventory")
        for member in members:
            need(member.isdir() if member.name==board else
                 member.isfile() and 0<member.size<=manifest.MAX_IMAGE,
                 "stock sysupgrade member type")
        with archive.extractfile(board+"/CONTROL") as control:
            need(control.read(1024)==b"BOARD=xiaomi_mi-router-ax3000t\n","stock sysupgrade CONTROL")
        with tempfile.TemporaryDirectory() as td:
            root=pathlib.Path(td)/"root.squashfs"
            with archive.extractfile(board+"/root") as source:
                data=source.read(manifest.MAX_IMAGE+1)
                need(0<len(data)<=manifest.MAX_IMAGE,"rootfs size")
                root.write_bytes(data)
            def extract(name,limit):
                # Linux/WSL host: bound child file output even for an invalid
                # compressed image. Do not execute anything from the image.
                import resource
                def limit_output():
                    resource.setrlimit(resource.RLIMIT_FSIZE,(limit+1,limit+1))
                with tempfile.TemporaryFile() as output:
                    subprocess.run(["unsquashfs","-cat",str(root),name],
                                   stdout=output,stderr=subprocess.DEVNULL,
                                   check=True,timeout=60,preexec_fn=limit_output)
                    output.seek(0)
                    value=output.read(limit+1)
                    need(0<len(value)<=limit,"rootfs member size")
                    return value
            identity=(m["target_build"]+" "+m["release_seq"]+" production\n").encode("ascii")
            need(extract("usr/share/xvcore/firmware-identity",128)==identity,
                 "image is not enrolled production identity")
            need(extract("usr/share/xvcore/firmware-keys/release.pub",1024)==key,
                 "image production trust root mismatch")
            need(digest(extract("usr/bin/xvcore",manifest.MAX_IMAGE))==m["core_sha256"],
                 "image core provenance mismatch")

@dataclass(frozen=True)
class Prepared:
    bucket: str
    origin: str
    image_key: str
    release_key: str
    sequence: int
    manifest_sha256: str
    image_sha256: str
    evidence_sha256: str
    envelope: bytes
    image: bytes
    # Evidence is deliberately excluded from upload object set.
    def objects(self):
        return {self.image_key:self.image,self.release_key:self.envelope}
    def receipt(self):
        return {"schema":"1","status":"LOCAL_PREFLIGHT_ONLY","bucket":self.bucket,
                "sequence":self.sequence,"manifest_sha256":self.manifest_sha256,
                "image_sha256":self.image_sha256,"evidence_sha256":self.evidence_sha256,
                "image_key":self.image_key,"release_key":self.release_key,"latest_key":LATEST}

def prepare(bundle, enrollment_file, public_file, environment):
    e=enrollment(enrollment_file,environment)
    need(bundle.is_dir() and not bundle.is_symlink(),"bundle directory")
    s=bundle.stat()
    need(s.st_uid==os.getuid() and stat.S_IMODE(s.st_mode)==0o700,"bundle must be owner-only 0700")
    need({p.name for p in bundle.iterdir()}==LOCAL_FILES,"exact local bundle inventory")
    key=bounded(public_file,1024)
    need(digest(key)==e["public_key_sha256"],"public key fingerprint mismatch")
    env=bounded(bundle/"release.json",manifest.MAX_ENVELOPE)
    image=bounded(bundle/"sysupgrade.bin",manifest.MAX_IMAGE)
    evidence=bounded(bundle/"acceptance.json",8192,True)
    with tempfile.TemporaryDirectory() as td:
        p=pathlib.Path(td)/"trusted.pub"
        p.write_bytes(key)
        m=manifest.verify(env,p,environment=="production")
    channel,status=("production","approved") if environment=="production" else ("test","candidate")
    need((m["channel"],m["status"])==(channel,status),"channel separation")
    seq=int(m["release_seq"])
    need(seq>=int(e["minimum_seq"]),"below publication enrollment floor")
    need(len(image)==int(m["image_bytes"]) and digest(image)==m["image_sha256"],"image hash/size")
    need(digest(evidence)==m["evidence_sha256"],"acceptance evidence not signed by manifest")
    a=obj(evidence,EVIDENCE_FIELDS)
    required=("APPROVED","PASS","GO") if environment=="production" else ("TEST_ONLY","FIXTURE","TEST")
    need(a["schema"]=="1" and (a["status"],a["target_acceptance"],a["owner_approval"])==required,
         "release not eligible")
    for k in ("source_commit","ci_run_id","artifact_id","image_sha256","image_bytes",
              "target_build","release_seq","core_sha256"):
        need(a[k]==m[k],"evidence provenance mismatch: "+k)
    need(a["bucket"]==e["bucket"] and a["public_key_sha256"]==e["public_key_sha256"],"evidence enrollment mismatch")
    if environment=="production":
        inspect_production_image(image,m,key)
    raw,_=manifest.unpack(env)
    need({p.name for p in bundle.iterdir()}==LOCAL_FILES,"bundle inventory changed")
    return Prepared(e["bucket"],e["origin"],m["image_key"],m["image_key"].rsplit("/",1)[0]+"/release.json",
                    seq,digest(raw),m["image_sha256"],m["evidence_sha256"],env,image)

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--environment",required=True,choices=["test","production"])
    p.add_argument("--enrollment",required=True,type=pathlib.Path)
    sub=p.add_subparsers(dest="cmd",required=True)
    sub.add_parser("policy")
    check=sub.add_parser("check")
    check.add_argument("bundle",type=pathlib.Path)
    check.add_argument("public_key",type=pathlib.Path)
    a=p.parse_args()
    if a.cmd=="policy":
        out=policy(enrollment(a.enrollment,a.environment))
    else:
        out=prepare(a.bundle,a.enrollment,a.public_key,a.environment).receipt()
    print(json.dumps(out,indent=2,sort_keys=True))

if __name__=="__main__":
    os.umask(0o077)
    main()
