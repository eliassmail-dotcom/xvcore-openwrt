#!/usr/bin/env python3
"""Verify the exact pinned package init and minimal approved hotfix."""
import hashlib
from pathlib import Path
import subprocess
import sys

root = Path(__file__).resolve().parents[1]
src = (root / "firmware/r09/mdns-repeater.upstream.init").read_bytes()
actual = (root / "firmware/r09/mdns-repeater.init").read_bytes()
blob = hashlib.sha1(b"blob " + str(len(src)).encode() + b"\0" + src).hexdigest()
assert blob == "1726ee512076b84f14dfafdf078a292ade79be9b", blob
anchor = b'\tprocd_add_reload_trigger "mdns_repeater"\n'
delta = (b'\t# Reload triggers use logical netifd interface names, not device names.\n'
         b'\tprocd_add_reload_interface_trigger "lan"\n'
         b'\tprocd_add_reload_interface_trigger "wwan"\n')
assert src.count(anchor) == 1
assert actual == src.replace(anchor, anchor + delta, 1)
for iface in (b"lan", b"wwan"):
    assert actual.count(b'procd_add_reload_interface_trigger "' + iface + b'"') == 1
subprocess.run(["sh", "-n", str(root / "firmware/r09/mdns-repeater.init")], check=True)
if len(sys.argv) > 1:
    assert Path(sys.argv[1]).read_bytes() == actual, "rootfs init differs"
print("PASS: pinned mDNS init, exact reviewed delta, shell syntax and optional rootfs equality")
