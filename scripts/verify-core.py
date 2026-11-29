#!/usr/bin/env python3
"""Verify the exact core ZIP paired with this integration. No network needed."""
import argparse, hashlib, pathlib, zipfile
p=argparse.ArgumentParser()
p.add_argument("archive",type=pathlib.Path)
p.add_argument("--lock",type=pathlib.Path,default=pathlib.Path(__file__).resolve().parents[1]/"core/source.lock")
a=p.parse_args()
lock=dict(line.split("=",1) for line in a.lock.read_text().splitlines() if line and not line.startswith("#"))
def digest(data): return hashlib.sha256(data).hexdigest()
def require(value,expected,label):
    if value!=expected: raise SystemExit("Core verification failed: "+label)
require(digest(a.archive.read_bytes()),lock["artifact_sha256"],"ZIP SHA256")
with zipfile.ZipFile(a.archive) as z:
    require(sorted(z.namelist()),["BUILD-MANIFEST.txt","SHA256SUMS","SIZES.txt","UPX-VERSION.txt","sing-box"],"ZIP member list")
    manifest=z.read("BUILD-MANIFEST.txt")
    binary=z.read("sing-box")
    require(digest(manifest),lock["manifest_sha256"],"manifest SHA256")
    require(digest(binary),lock["binary_sha256"],"binary SHA256")
    m=dict(line.split("=",1) for line in manifest.decode().splitlines())
    require(m["core"],lock["commit"],"build commit")
    require(m["variant"],lock["variant"],"variant")
    require(len(binary),int(lock["binary_size"]),"binary size")
    require(digest(z.read("SIZES.txt")),lock["sizes_sha256"],"sizes SHA256")
    require(digest(z.read("UPX-VERSION.txt")),lock["upx_version_sha256"],"UPX version SHA256")
    sums=dict((path,sha) for sha,path in (line.split() for line in z.read("SHA256SUMS").decode().splitlines()))
    require(sums,{"sing-box":lock["binary_sha256"],"BUILD-MANIFEST.txt":lock["manifest_sha256"],"SIZES.txt":lock["sizes_sha256"],"UPX-VERSION.txt":lock["upx_version_sha256"]},"internal checksums")
    require(binary[:5],b"\x7fELF\x02","ELF64")
    require(binary[18:20],b"\xb7\x00","AArch64 ELF machine")
print("Core artifact verified: "+lock["commit"])
