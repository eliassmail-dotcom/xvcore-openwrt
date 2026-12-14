#!/usr/bin/env python3
"""Offline firmware release manifest v1. No network, publication or flash."""
import argparse
import base64
import hashlib
import json
import pathlib
import re
import subprocess
import tempfile

MAX_MANIFEST = 4096
MAX_ENVELOPE = 8192
MAX_IMAGE = 32 * 1024 * 1024
FIELDS = (
    "schema", "product", "channel", "status", "release_id", "release_seq",
    "board", "profile", "target", "bootloader", "layout_id", "source_builds",
    "target_build", "openwrt_release", "restore_schema", "core_sha256",
    "image_key", "image_bytes", "image_sha256", "source_commit",
    "ci_run_id", "artifact_id", "evidence_sha256",
)
FIXED = {
    "schema": "1", "product": "xvcore-openwrt",
    "board": "xiaomi,mi-router-ax3000t", "profile": "xiaomi_mi-router-ax3000t",
    "target": "mediatek/filogic", "bootloader": "stock",
    "layout_id": "ax3000t-stock-nmbm-v1", "restore_schema": "1",
}
PREFIX = "firmware/openwrt/ax3000t/stock/releases/"
HEX = re.compile(r"[0-9a-f]{64}")
BUILD = re.compile(r"R[0-9]{2,6}-[0-9a-f]{40}")
REL = re.compile(r"R[0-9]{2,6}")
VERSION = re.compile(r"[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}")

def require(ok, message):
    if not ok:
        raise ValueError(message)

def uint(s, limit):
    require(re.fullmatch(r"[1-9][0-9]{0,15}", s) is not None, "integer grammar")
    n = int(s)
    require(n <= limit, "integer bound")
    return n

def validate(m, production=False):
    require(set(m) == set(FIELDS), "manifest fields")
    for k in FIELDS:
        require(type(m[k]) is str and 0 < len(m[k]) <= 1024 and
                re.fullmatch(r"[\x21-\x7e]+", m[k]) is not None, "field grammar")
    for k,v in FIXED.items():
        require(m[k] == v, "unsupported " + k)
    require((m["channel"], m["status"]) in
            (("test", "candidate"), ("production", "approved")), "channel/status")
    if production:
        require(m["channel"] == "production" and m["status"] == "approved",
                "not a production release")
    require(REL.fullmatch(m["release_id"]) is not None, "release id")
    uint(m["release_seq"], 2147483647)
    require(BUILD.fullmatch(m["target_build"]) is not None, "target build")
    require(m["target_build"] == m["release_id"] + "-" + m["source_commit"],
            "target build provenance")
    source = m["source_builds"].split(",")
    require(1 <= len(source) <= 8 and len(set(source)) == len(source) and
            all(BUILD.fullmatch(s) for s in source) and
            m["target_build"] not in source, "source builds")
    require(VERSION.fullmatch(m["openwrt_release"]) is not None, "openwrt release")
    for k in ("core_sha256", "image_sha256", "evidence_sha256"):
        require(HEX.fullmatch(m[k]) is not None, "hash grammar")
    require(re.fullmatch(r"[0-9a-f]{40}", m["source_commit"]) is not None, "source commit")
    require(m["image_key"] == PREFIX + m["release_id"] + "-" + m["release_seq"] +
            "-" + m["image_sha256"] + "/sysupgrade.bin", "immutable image key")
    uint(m["image_bytes"], MAX_IMAGE)
    for k in ("ci_run_id", "artifact_id"):
        uint(m[k], 9007199254740991)
    return m

def encode(m):
    validate(m)
    data = "".join(k + "=" + m[k] + "\n" for k in FIELDS).encode("ascii")
    require(len(data) <= MAX_MANIFEST, "manifest limit")
    return data

def decode(data, production=False):
    require(0 < len(data) <= MAX_MANIFEST and data.endswith(b"\n"), "manifest size")
    rows = data.decode("ascii").split("\n")[:-1]
    require(len(rows) == len(FIELDS), "manifest field count")
    m = {}
    for expected, line in zip(FIELDS, rows):
        k, sep, v = line.partition("=")
        require(sep and k == expected, "manifest order/unknown field")
        m[k] = v
    validate(m, production)
    require(encode(m) == data, "noncanonical manifest")
    return m

def strict_object(pairs):
    obj = {}
    for k,v in pairs:
        require(k not in obj, "duplicate JSON field")
        obj[k] = v
    return obj

def b64(s):
    require(type(s) is str and len(s) <= MAX_ENVELOPE, "base64 type/size")
    data = base64.b64decode(s, validate=True)
    require(base64.b64encode(data).decode("ascii") == s, "base64 canonical")
    return data

def envelope(manifest, signature):
    require(0 < len(manifest) <= MAX_MANIFEST and 0 < len(signature) <= 512,
            "envelope payload bounds")
    return (json.dumps({"manifest_b64": base64.b64encode(manifest).decode("ascii"),
                        "signature_b64": base64.b64encode(signature).decode("ascii")},
                       separators=(",", ":")) + "\n").encode("ascii")

def unpack(data):
    require(0 < len(data) <= MAX_ENVELOPE, "envelope size")
    o = json.loads(data.decode("ascii"), object_pairs_hook=strict_object)
    require(type(o) is dict and set(o) == {"manifest_b64", "signature_b64"},
            "envelope fields")
    m,s = b64(o["manifest_b64"]),b64(o["signature_b64"])
    require(envelope(m,s) == data, "noncanonical envelope")
    return m,s

def verify(data, public, production=False):
    m,s = unpack(data)
    with tempfile.TemporaryDirectory() as d:
        p = pathlib.Path(d)
        (p/"manifest").write_bytes(m)
        (p/"signature").write_bytes(s)
        subprocess.run(["usign","-V","-p",str(public),"-m",str(p/"manifest"),
                        "-x",str(p/"signature")],check=True,
                        stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    return decode(m, production)

def verify_image(m, image):
    h = hashlib.sha256()
    size = 0
    with image.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            size += len(chunk)
            require(size <= int(m["image_bytes"]), "image size")
            h.update(chunk)
    require(size == int(m["image_bytes"]) and h.hexdigest() == m["image_sha256"],
            "image hash/size")

def main():
    p = argparse.ArgumentParser(description=__doc__)
    sub = p.add_subparsers(dest="cmd", required=True)
    g = sub.add_parser("generate")
    g.add_argument("metadata",type=pathlib.Path)
    g.add_argument("image",type=pathlib.Path)
    g.add_argument("output",type=pathlib.Path)
    v = sub.add_parser("verify")
    v.add_argument("envelope",type=pathlib.Path)
    v.add_argument("public_key",type=pathlib.Path)
    v.add_argument("image",type=pathlib.Path)
    v.add_argument("--production",action="store_true")
    b = sub.add_parser("bootstrap-state")
    b.add_argument("envelope",type=pathlib.Path)
    b.add_argument("public_key",type=pathlib.Path)
    b.add_argument("image",type=pathlib.Path)
    b.add_argument("output",type=pathlib.Path)
    e = sub.add_parser("envelope")
    e.add_argument("manifest",type=pathlib.Path)
    e.add_argument("signature",type=pathlib.Path)
    e.add_argument("output",type=pathlib.Path)
    a = p.parse_args()
    if a.cmd == "generate":
        m=json.loads(a.metadata.read_text(),object_pairs_hook=strict_object)
        require(type(m) is dict, "metadata object")
        require(not {"image_bytes","image_sha256","image_key"} & set(m),
                "image fields generated from file only")
        size=a.image.stat().st_size
        require(0 < size <= MAX_IMAGE,"image limit")
        m["image_bytes"]=str(size)
        m["image_sha256"]=hashlib.sha256(a.image.read_bytes()).hexdigest()
        m["image_key"]=PREFIX+m["release_id"]+"-"+m["release_seq"]+"-"+m["image_sha256"]+"/sysupgrade.bin"
        data=encode(m)
        verify_image(m,a.image)
        a.output.write_bytes(data)
    elif a.cmd == "envelope":
        data=a.manifest.read_bytes()
        decode(data)
        a.output.write_bytes(envelope(data,a.signature.read_bytes()))
    elif a.cmd == "bootstrap-state":
        data=a.envelope.read_bytes()
        m=verify(data,a.public_key,True)
        verify_image(m,a.image)
        raw,_=unpack(data)
        # Explicit offline bootstrap only. Never replace an existing state file.
        import os
        fd=os.open(a.output,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
        with os.fdopen(fd,"w") as out:
            out.write("R09-OTA-STATE-1 "+m["release_seq"]+" "+hashlib.sha256(raw).hexdigest()+"\n")
            out.flush();os.fsync(out.fileno())
    else:
        m=verify(a.envelope.read_bytes(),a.public_key,a.production)
        verify_image(m,a.image)
        print("firmware envelope and image verified")
if __name__ == "__main__":
    main()
