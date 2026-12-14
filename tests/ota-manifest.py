#!/usr/bin/env python3
"""Real usign fixtures; only ephemeral test signing keys."""
import importlib.util
import pathlib
import subprocess
import tempfile
import hashlib
import json
import base64

root=pathlib.Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location("manifest",root/"firmware/ota/manifest.py")
m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)

def reject(label,fn):
    try:
        fn()
    except (ValueError,TypeError,UnicodeError,subprocess.CalledProcessError):
        print("REJECT:",label)
    else:
        raise AssertionError("accepted "+label)

with tempfile.TemporaryDirectory() as tmp:
    p=pathlib.Path(tmp)
    for name in ("trusted","other"):
        subprocess.run(["usign","-G","-p",str(p/(name+".pub")),"-s",str(p/(name+".sec"))],
                       check=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    def sign(raw,key="trusted"):
        (p/"manifest").write_bytes(raw)
        subprocess.run(["usign","-S","-s",str(p/(key+".sec")),"-m",str(p/"manifest"),
                        "-x",str(p/"sig")],check=True)
        return (p/"sig").read_bytes()
    def verify(raw,signature,production=False):
        return m.verify(m.envelope(raw,signature),p/"trusted.pub",production)
    image=p/"image";image.write_bytes(b"synthetic firmware")
    sha=hashlib.sha256(image.read_bytes()).hexdigest()
    d=dict(m.FIXED,channel="test",status="candidate",release_id="R09",release_seq="9",
           source_builds="R08-"+"a"*40,target_build="R09-"+"b"*40,
           openwrt_release="25.12.6",core_sha256="c"*64,image_bytes=str(image.stat().st_size),
           image_sha256=sha,source_commit="b"*40,ci_run_id="123",artifact_id="456",
           evidence_sha256="d"*64,image_key=m.PREFIX+"R09-9-"+sha+"/sysupgrade.bin")
    raw=m.encode(d);sig=sign(raw);env=m.envelope(raw,sig)
    assert verify(raw,sig)==d
    m.verify_image(d,image)
    reject("modified signed bytes",lambda:verify(raw.replace(b"release_seq=9",b"release_seq=8"),sig))
    reject("wrong signing key",lambda:verify(raw,sign(raw,"other")))
    reject("truncated signature",lambda:verify(raw,sig[:-30]))
    reject("production channel with candidate",lambda:verify(raw,sig,True))
    # Re-sign deliberately malformed bytes: parser, not crypto, must reject.
    for label,bad in (
        ("valid signature unknown field",raw+b"unknown=x\n"),
        ("valid signature duplicate field",raw+b"schema=1\n"),
        ("valid signature unknown schema",raw.replace(b"schema=1",b"schema=2")),
        ("valid signature wrong product",raw.replace(b"xvcore-openwrt",b"xvcore-windows")),
        ("valid signature wrong board",raw.replace(b"board=xiaomi,",b"board=other,")),
        ("valid signature wrong profile",raw.replace(b"profile=xiaomi_",b"profile=other_")),
        ("valid signature wrong bootloader",raw.replace(b"bootloader=stock",b"bootloader=ubootmod")),
        ("valid signature wrong layout",raw.replace(b"layout_id=ax3000t-stock-nmbm-v1",b"layout_id=other")),
        ("valid signature wrong restore schema",raw.replace(b"restore_schema=1",b"restore_schema=2")),
        ("valid signature bad sequence",raw.replace(b"release_seq=9",b"release_seq=09")),
        ("valid signature path traversal",raw.replace(b"/sysupgrade.bin",b"/../sysupgrade.bin")),
        ("valid signature arbitrary URL",raw.replace(m.PREFIX.encode(),b"https://other.invalid/")),
        ("valid signature wrong status",raw.replace(b"status=candidate",b"status=approved")),
        ("valid signature wrong target build",raw.replace(b"target_build=R09-",b"target_build=R10-")),
        ("valid signature CRLF",raw.replace(b"\n",b"\r\n")),
    ):
        reject(label,lambda bad=bad:verify(bad,sign(bad)))
    reject("unknown field with invalid signature",lambda:verify(raw+b"unknown=x\n",sig))
    reject("oversized envelope",lambda:m.unpack(b"x"*8193))
    reject("oversized manifest",lambda:m.decode(b"x"*4097))
    reject("duplicate envelope key",lambda:m.unpack(env.replace(b'{"manifest_b64":',b'{"manifest_b64":"eA==","manifest_b64":')))
    reject("unknown envelope key",lambda:m.unpack(env[:-2]+b',"extra":"x"}\n'))
    reject("invalid base64",lambda:m.unpack(env.replace(b"manifest_b64\":\"",b"manifest_b64\":\"!")))
    image.write_bytes(b"corrupt")
    reject("incorrect image size",lambda:m.verify_image(d,image))
    image.write_bytes(b"x"*int(d["image_bytes"]))
    reject("incorrect image hash",lambda:m.verify_image(d,image))
    # Valid production metadata alone is not a trusted production key; target
    # release key enrollment and channel enforcement are covered in batch B.
    prod=dict(d,channel="production",status="approved")
    pp=m.encode(prod);assert verify(pp,sign(pp),True)==prod
print("P1.1 A real-usign manifest fixtures PASS")
