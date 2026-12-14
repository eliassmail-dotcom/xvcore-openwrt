#!/usr/bin/env python3
"""Compare host and target parsers with exact bytes and native usign."""
import importlib.util
import pathlib
import tempfile
import subprocess
import hashlib

root=pathlib.Path(__file__).resolve().parents[1]
code=root/"firmware/ota"
spec=importlib.util.spec_from_file_location("manifest",code/"manifest.py")
m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)

with tempfile.TemporaryDirectory() as d:
    p=pathlib.Path(d)
    for name in ("trusted","other"):
        subprocess.run(["usign","-G","-p",str(p/(name+".pub")),"-s",str(p/(name+".sec"))],check=True)
    sha=hashlib.sha256(b"firmware").hexdigest()
    a="R09-"+"a"*40
    b="R10-"+"b"*40
    metadata=dict(m.FIXED,channel="production",status="approved",release_id="R10",release_seq="10",
           source_builds=a,target_build=b,openwrt_release="25.12.6",core_sha256="c"*64,
           image_bytes="8",image_sha256=sha,source_commit="b"*40,ci_run_id="123",artifact_id="456",
           evidence_sha256="d"*64,image_key=m.PREFIX+"R10-10-"+sha+"/sysupgrade.bin")
    raw=m.encode(metadata)
    def sign(data,key="trusted"):
        (p/"input").write_bytes(data)
        subprocess.run(["usign","-S","-s",str(p/(key+".sec")),"-m",str(p/"input"),"-x",str(p/"sig")],check=True)
        return (p/"sig").read_bytes()
    sig=sign(raw)
    (p/"mtd").write_text('dev:    size   erasesize  name\nmtd8: 02200000 00020000 "ubi_kernel"\nmtd9: 04e00000 00020000 "ubi"\n')
    def lua(*args):
        return subprocess.run(["lua5.1",str(code/"manifest-cli.lua"),str(code/"manifest.lua"),*map(str,args)],
                              stdout=subprocess.PIPE,stderr=subprocess.PIPE)
    def verified(data,signature,success=True):
        (p/"latest").write_bytes(m.envelope(data,signature))
        r=subprocess.run(["sh",str(code/"verify-envelope.sh"),str(code),str(p/"latest"),str(p/"trusted.pub"),str(p)],
                         stdout=subprocess.PIPE,stderr=subprocess.PIPE)
        assert (r.returncode==0)==success,r.stderr
        if success: assert (p/"manifest").read_bytes()==data
    def compatible(board=m.FIXED["board"],profile=m.FIXED["profile"],target=m.FIXED["target"],boot="stock",schema="1",release="25.12.6",build=a,ok=True):
        r=lua("compatible",p/"manifest",board,profile,target,boot,p/"mtd",schema,release,build)
        assert (r.returncode==0)==ok,r.stderr
        return r.stdout
    verified(raw,sig)
    assert compatible().splitlines()[0]==b"update"
    assert compatible(build=b).splitlines()[0]==b"installed"
    compatible(board="other",ok=False);compatible(profile="other",ok=False)
    compatible(target="other",ok=False);compatible(boot="ubootmod",ok=False)
    compatible(schema="2",ok=False);compatible(release="24.10.7",ok=False)
    compatible(build="R08-"+"a"*40,ok=False)
    old=(p/"mtd").read_text();(p/"mtd").write_text(old.replace("04e00000","03000000"))
    compatible(ok=False);(p/"mtd").write_text(old)
    verified(raw,sign(raw,"other"),False)
    verified(raw+b"extra=x\n",sig,False)
    for label,bad in [
        ("unknown",raw+b"extra=x\n"),
        ("duplicate",raw+b"schema=1\n"),
        ("schema",raw.replace(b"schema=1",b"schema=2")),
        ("board",raw.replace(b"board=xiaomi,",b"board=other,")),
        ("profile",raw.replace(b"profile=xiaomi_",b"profile=other_")),
        ("layout",raw.replace(b"layout_id=ax3000t-stock-nmbm-v1",b"layout_id=other")),
        ("traversal",raw.replace(b"/sysupgrade.bin",b"/../sysupgrade.bin")),
        ("status",raw.replace(b"status=approved",b"status=candidate")),
        ("sequence",raw.replace(b"release_seq=10",b"release_seq=010")),
        ("control",raw.replace(b"release_seq=10",b"release_seq=10\r")),
        ("source-list",raw.replace(a.encode(),(a+",").encode())),
    ]:
        verified(bad,sign(bad))
        assert lua("validate",p/"manifest","production").returncode!=0,label
    verified(raw,sig)
    assert lua("validate",p/"manifest","production").returncode==0
    env=m.envelope(raw,sig)
    for bad in (env[:-1],env+b"\n",env.replace(b'"manifest_b64":',b'"extra":"" ,"manifest_b64":'),b"x"*8193):
        (p/"latest").write_bytes(bad)
        assert lua("envelope",p/"latest",p).returncode!=0
print("P1.1 B target parser/signature/compatibility fixtures PASS")
