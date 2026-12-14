#!/usr/bin/env python3
"""P1.2 A: signed local input fixtures. No cloud or network."""
import hashlib
import io
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import tarfile

root=pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0,str(root/"firmware/ota"))
import manifest
import publisher as p

os.umask(0o077)
def reject(label,fn):
    try:
        fn()
    except (ValueError,OSError,TypeError,subprocess.CalledProcessError):
        print("REJECT:",label)
    else:
        raise AssertionError("accepted "+label)
def put(path,data):
    path.write_bytes(data)
    path.chmod(0o600)
def js(o):
    return (json.dumps(o,sort_keys=True,separators=(",",":"))+"\n").encode()

with tempfile.TemporaryDirectory() as td:
    d=pathlib.Path(td)
    bundle=d/"bundle";bundle.mkdir(mode=0o700)
    for k in ("trusted","other"):
        subprocess.run(["usign","-G","-p",str(d/(k+".pub")),"-s",str(d/(k+".sec"))],check=True)
    key=d/"trusted.pub";fp=p.digest(key.read_bytes())
    config=d/"enrollment.json"
    e=dict(schema="1",environment="test",bucket="xvcore-firmware-test-fixture",
           origin=p.ENDPOINT+"/xvcore-firmware-test-fixture",owner_id="ownerfixture123",
           publisher_id="publisherfixture123",public_key_sha256=fp,minimum_seq="9",versioning="Enabled")
    image=b"synthetic test image"
    sha=p.digest(image)
    core=b"synthetic core fixture"
    def render(env="test",evidence_changes=None,manifest_changes=None,signer="trusted",image_bytes=image,signed_image=None):
        expected=image if signed_image is None else signed_image
        signed_sha=p.digest(expected)
        en=dict(e,environment=env,bucket="xvcore-firmware-"+env+"-fixture",
                origin=p.ENDPOINT+"/xvcore-firmware-"+env+"-fixture")
        put(config,js(en))
        meta=dict(manifest.FIXED,channel=env,status="candidate" if env=="test" else "approved",
            release_id="R09",release_seq="9",source_builds="R08-"+"a"*40,
            target_build="R09-"+"b"*40,openwrt_release="25.12.6",core_sha256=p.digest(core),
            image_bytes=str(len(expected)),image_sha256=signed_sha,source_commit="b"*40,
            ci_run_id="123",artifact_id="456",image_key=manifest.PREFIX+"R09-9-"+signed_sha+"/sysupgrade.bin")
        a={k:meta[k] for k in ("source_commit","ci_run_id","artifact_id","image_sha256","image_bytes","target_build","release_seq","core_sha256")}
        a.update(schema="1",status="TEST_ONLY" if env=="test" else "APPROVED",
                 target_acceptance="FIXTURE" if env=="test" else "PASS",
                 owner_approval="TEST" if env=="test" else "GO",bucket=en["bucket"],public_key_sha256=fp)
        a.update(evidence_changes or {})
        data=js(a);meta["evidence_sha256"]=p.digest(data)
        meta.update(manifest_changes or {})
        raw=manifest.encode(meta)
        put(d/"raw",raw)
        subprocess.run(["usign","-S","-s",str(d/(signer+".sec")),"-m",str(d/"raw"),"-x",str(d/"sig")],check=True)
        put(bundle/"release.json",manifest.envelope(raw,(d/"sig").read_bytes()))
        put(bundle/"acceptance.json",data)
        put(bundle/"sysupgrade.bin",image_bytes)
        return en
    def check(env="test"): return p.prepare(bundle,config,key,env)
    render()
    plan=check()
    assert set(plan.objects())=={plan.image_key,plan.release_key}
    assert plan.objects()[plan.release_key]==(bundle/"release.json").read_bytes()
    assert "acceptance.json" not in str(plan.receipt())
    pol=p.policy(p.enrollment(config,"test"))
    rules={x["Sid"]:x for x in pol["Statement"]}
    assert rules["DenyUnconditionalLatest"]["Condition"]=={"Null":{"s3:if-match":"true","s3:if-none-match":"true"}}
    assert rules["DenyNonCreateReleaseWrite"]["Condition"]=={"Null":{"s3:if-none-match":"true"}}
    assert {"s3:PutBucketVersioning","s3:DeleteBucketWebsite"} <= set(rules["DenyPublisherBucketMutations"]["Action"])
    assert not {"s3:PutBucketPolicy","s3:DeleteBucketPolicy","s3:DeleteBucket"} & set(rules["DenyPublisherBucketMutations"]["Action"])
    assert "s3:ListBucket" in rules["DenyUnscopedListing"]["Action"]
    assert rules["PublicReadFirmwareOnly"]["Action"]=="s3:GetObject"
    assert rules["DenyPublisherOtherListing"]["Condition"]=={"StringNotEqualsIfExists":{"s3:prefix":p.LATEST}}
    assert rules["DenyPublisherOtherListing"]["Effect"]=="Deny"
    for field,value in (("origin","https://example.invalid"),("bucket","ios-ota"),
                        ("versioning","Suspended"),("public_key_sha256","0"*64),
                        ("minimum_seq","10"),("publisher_id",e["owner_id"])):
        render();bad=dict(e);bad[field]=value;put(config,js(bad))
        reject("enrollment "+field,check)
    render();reject("test vs production",lambda:check("production"))
    render(signer="other");reject("wrong signature",check)
    render(image_bytes=b"wrong");reject("bad image size",check)
    render(image_bytes=b"x"*len(image));reject("bad image hash",check)
    render();put(bundle/"acceptance.json",b'{}');reject("unsigned evidence change",check)
    for field,value in (("ci_run_id","987"),("artifact_id","987"),("bucket","other"),
                        ("public_key_sha256","0"*64),("status","P0_ONLY"),("owner_approval","NO")):
        render(evidence_changes={field:value});reject("signed evidence "+field,check)
    render();put(bundle/"private-backup.tar",b"fixture");reject("extra private file",check);(bundle/"private-backup.tar").unlink()
    render();(bundle/"release.json").unlink();reject("missing envelope",check)
    render();(bundle/"sysupgrade.bin").unlink();(bundle/"sysupgrade.bin").symlink_to(d/"raw");reject("symlink image",check);(bundle/"sysupgrade.bin").unlink()
    render();os.link(bundle/"sysupgrade.bin",d/"hardlink");reject("hardlink image",check);(d/"hardlink").unlink()
    render();config.chmod(0o644);reject("unsafe enrollment permissions",check)
    render("production",evidence_changes={"target_acceptance":"OPEN"});reject("production runtime gates open",lambda:check("production"))
    render("production",evidence_changes={"owner_approval":"NO"});reject("production GO missing",lambda:check("production"))
    # Synthetic sysupgrade tar and real SquashFS: a valid signature over a
    # mislabeled candidate must still be rejected. No production trust in CI.
    rootfs=d/"fixture-root"
    trust=rootfs/"usr/share/xvcore/firmware-keys";trust.mkdir(parents=True)
    identity=trust.parent/"firmware-identity"
    binary=rootfs/"usr/bin/xvcore";binary.parent.mkdir(parents=True)
    binary.write_bytes(core)
    def firmware(channel="production",pub=key):
        identity.write_text("R09-"+"b"*40+" "+("9" if channel=="production" else "0")+" "+channel+"\n")
        (trust/"release.pub").write_bytes(pub.read_bytes())
        sq=d/"fixture.sq";sq.unlink(missing_ok=True)
        subprocess.run(["mksquashfs",str(rootfs),str(sq),"-noappend","-processors","1","-quiet"],check=True)
        data=io.BytesIO()
        board="sysupgrade-xiaomi_mi-router-ax3000t"
        with tarfile.open(fileobj=data,mode="w") as a:
            head=tarfile.TarInfo(board);head.type=tarfile.DIRTYPE;a.addfile(head)
            for name,value in (("CONTROL",b"BOARD=xiaomi_mi-router-ax3000t\n"),("kernel",b"fixture kernel"),("root",sq.read_bytes())):
                head=tarfile.TarInfo(board+"/"+name);head.size=len(value);a.addfile(head,io.BytesIO(value))
        return data.getvalue()
    for label,artifact in (("signed candidate image",firmware("candidate")),
                           ("signed wrong embedded public key",firmware(pub=d/"other.pub"))):
        render("production",image_bytes=artifact,signed_image=artifact)
        reject(label,lambda:check("production"))
    artifact=firmware()
    render("production",image_bytes=artifact,signed_image=artifact,manifest_changes={"core_sha256":"0"*64},
           evidence_changes={"core_sha256":"0"*64})
    reject("signed core provenance mismatch",lambda:check("production"))
    render("production",image_bytes=artifact,signed_image=artifact)
    assert check("production").sequence==9
    # Template and generator must not diverge.
    example=dict(e,bucket="xvcore-firmware-test-example",origin=p.ENDPOINT+"/xvcore-firmware-test-example",
                 owner_id="ownerexample123",publisher_id="publisherexample123",public_key_sha256="0"*64)
    assert p.policy(example)==json.loads((root/"firmware/ota/P1.2-BUCKET-POLICY.json").read_text())
print("P1.2 A publication preflight and policy fixtures PASS")
