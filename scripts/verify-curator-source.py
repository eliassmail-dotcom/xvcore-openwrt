#!/usr/bin/env python3
"""Verify the vendored, non-secret Curator R07 source against GLM's pinned manifest."""
import csv, hashlib, pathlib, re, subprocess

ROOT = pathlib.Path(__file__).resolve().parents[1]
manifest = ROOT / "curator/MANIFEST.tsv"
lock = (ROOT / "curator/source.lock").read_text()
assert "commit=9347872c0f423e48e745c5ce311df3f56ea24f8a" in lock
expected_blob = re.search(r"^manifest_blob_sha=([0-9a-f]{40})$", lock, re.M).group(1)
manifest_bytes = manifest.read_bytes()
git_blob = hashlib.sha1(b"blob " + str(len(manifest_bytes)).encode() + b"\0" + manifest_bytes).hexdigest()
assert git_blob == expected_blob, f"Curator manifest blob mismatch: {git_blob}"
assert "private_config_included=false" in lock
assert "factory_config_enabled=false" in lock

package = ROOT / "packaging/vless-node-curator"
files_root = package / "files"
rows = list(csv.DictReader(manifest.open(newline=""), delimiter="\t", quotechar='"'))
assert len(rows) == 16, f"expected 16 production files, got {len(rows)}"
seen = set()
for row in rows:
    source_path = row["path"].lstrip("/")
    expected = row["published_sha256"]
    local = files_root / source_path
    assert local.is_file(), f"missing packaged source: {source_path}"
    actual = hashlib.sha256(local.read_bytes()).hexdigest()
    assert actual == expected, f"Curator source mismatch: {source_path}: {actual} != {expected}"
    seen.add(source_path)
assert len(seen) == 16

default = (files_root / "etc/config/vless-node-curator").read_text()
assert re.search(r"option enabled '0'", default), "factory default must be disabled"
assert re.search(r"option version '2\.6\.2'", default), "stale live version metadata must be corrected"
for private_key in ("tv_mac", "upstream_gateway", "exclude_substrings"):
    assert not re.search(r"^\s*(?:option|list)\s+" + private_key + r"\b", default, re.M), f"private value leaked: {private_key}"
for secret_marker in ("AA:BB:CC", "example-word-", "GruVPN"):
    assert secret_marker not in default, f"private placeholder/token present: {secret_marker}"

makefile = (package / "Makefile").read_text()
for required in (
    "vless-node-curator-r07-guard",
    "vless-node-curator-r07-topology",
    "vless-node-curator-vless-activity",
    "luci-app-xvcore",
    "xvcore",
):
    assert required in makefile, f"package omits required component/dependency: {required}"
for forbidden in ("+xray-core", "+sing-box", "+tailscale", "+v2ray-geoip", "+v2ray-geosite"):
    assert forbidden not in makefile, f"forbidden package dependency: {forbidden}"
assert "enable" not in makefile and "start" not in makefile, "package must not enable/start Curator"

shell_files = [
    "etc/init.d/vless-node-curator",
    "usr/libexec/vless-node-curator",
    "usr/libexec/vless-node-curator-current-node",
    "usr/libexec/vless-node-curator-r07-guard",
    "usr/libexec/vless-node-curator-reset",
    "usr/libexec/vless-node-curator-speed-policy",
    "usr/libexec/vless-node-curator-vless-activity",
]
for relative in shell_files:
    subprocess.run(["sh", "-n", str(files_root / relative)], check=True)
lua_files = [
    "usr/libexec/vless-node-curator-policy",
    "usr/libexec/vless-node-curator-r07-topology",
    "usr/libexec/vless-node-curator-tx",
    "usr/lib/lua/vless_curator_policy.lua",
    "usr/lib/lua/vless_curator_tx.lua",
    "usr/lib/lua/luci/controller/vless_node_curator.lua",
    "usr/lib/lua/luci/model/cbi/vless-node-curator/settings.lua",
]
for relative in lua_files:
    subprocess.run(["luac5.1", "-p", str(files_root / relative)], check=True)
print("Curator R07 source manifest: 16/16 SHA256 PASS")
print("Curator factory config: disabled, private values omitted, version 2.6.2 PASS")
print("Curator package dependencies: xvcore/PassWall integration; no excluded cores PASS")
