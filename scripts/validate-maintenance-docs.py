#!/usr/bin/env python3
"""Validate the R05 maintenance documentation and its local links."""
from pathlib import Path
import re
import sys
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parents[1]
REQUIRED = [
    "docs/MAINTENANCE-R05.md",
    "docs/PASSWALL2-UPSTREAM-R05.md",
    "docs/XVCORE-UPDATE-R05.md",
    "docs/CURATOR-UPDATE-R05.md",
    "docs/ROTATION-UPDATE-R05.md",
    "docs/HEALTH-AND-RECOVERY-R05.md",
    "docs/SUBSCRIPTION-ROTATION-R05.md",
    "deployment/r05-runtime-inventory.lock",
]
errors = []
for rel in REQUIRED:
    if not (ROOT / rel).is_file():
        errors.append(f"missing required file: {rel}")

link_re = re.compile(r"(?<!!)\[[^\]]+\]\(([^)]+)\)")
secret_re = re.compile(
    r"(?i)\b(?:vless|vmess|trojan|ss)://|https?://[^\s/@:]+:[^\s/@]+@"
)
for path in ROOT.rglob("*.md"):
    if ".git" in path.parts:
        continue
    text = path.read_text(encoding="utf-8")
    for raw in link_re.findall(text):
        target = raw.strip().split()[0].strip("<>")
        parsed = urlsplit(target)
        if parsed.scheme or target.startswith("#"):
            continue
        relpath = parsed.path
        if not relpath:
            continue
        resolved = (path.parent / relpath).resolve()
        try:
            resolved.relative_to(ROOT)
        except ValueError:
            errors.append(f"{path.relative_to(ROOT)}: link escapes repository: {target}")
            continue
        if not resolved.exists():
            errors.append(f"{path.relative_to(ROOT)}: broken local link: {target}")
    if secret_re.search(text):
        errors.append(f"{path.relative_to(ROOT)}: possible credential/subscription URI found")

inventory = ROOT / "deployment/r05-runtime-inventory.lock"
if inventory.exists():
    values = {}
    for line in inventory.read_text(encoding="utf-8").splitlines():
        if line and not line.startswith("#") and "=" in line:
            key, value = line.split("=", 1)
            values[key] = value
    if not values.get("inventory_completeness", "").startswith("partial-"):
        errors.append("runtime inventory must remain explicitly partial until package manifests/provenance are complete")
    required_runtime_hashes = (
        "runtime_subscribe_sha256",
        "runtime_passwall_init_sha256",
        "runtime_curator_worker_sha256",
        "runtime_rotation_module_sha256",
        "runtime_rotation_refresh_sha256",
        "runtime_rotation_verify_sha256",
        "runtime_xvcore_sha256",
        "runtime_curator_reset_sha256",
        "runtime_curator_current_node_sha256",
        "runtime_curator_luci_controller_sha256",
        "runtime_passwall_app_sh_sha256",
        "runtime_curator_policy_sha256",
        "runtime_curator_speed_policy_sha256",
        "runtime_curator_tx_sha256",
        "runtime_vless_activity_guard_sha256",
    )
    for key in required_runtime_hashes:
        if not re.fullmatch(r"[0-9a-f]{64}", values.get(key, "")):
            errors.append(f"{key} must contain a full 64-character SHA-256 digest")
    if values.get("runtime_file_owner") != "root:root" or values.get("runtime_modes_status") != "operator-confirmed-as-documented":
        errors.append("runtime file ownership/mode confirmation must remain recorded")
    if values.get("passwall2_package_name") != "luci-app-passwall2":
        errors.append("installed PassWall package name must be recorded")
    if values.get("passwall2_previous_lock_value") != "26.11.23-r1":
        errors.append("the stale previous PassWall lock value must remain documented as r1")
    if values.get("passwall2_version_at_r05_deployment") != "26.11.23-r2":
        errors.append("R05 deployment must be recorded as having run over PassWall package r2")
    if values.get("passwall2_installed_version_after_r05") != "26.11.23-r2":
        errors.append("post-R05 PassWall installed package version must be r2")
    if values.get("xray_core_package_version") != "26.11.9-r1" or values.get("xray_core_runtime_status") != "installed-but-unused":
        errors.append("known inactive xray-core package state must remain documented")
    curator_doc = (ROOT / "docs/CURATOR-UPDATE-R05.md").read_text(encoding="utf-8")
    health_doc = (ROOT / "docs/HEALTH-AND-RECOVERY-R05.md").read_text(encoding="utf-8")
    if "preserves" not in curator_doc or "pool-status.tsv" not in curator_doc or "preserved" not in health_doc:
        errors.append("Curator reset documentation must state that pool-status.tsv is preserved")

# Keep the future TV acceptance requirement in both entry points.
for rel in ("docs/MAINTENANCE-R05.md", "docs/ROTATION-UPDATE-R05.md"):
    path = ROOT / rel
    if path.is_file() and "at least 10 minutes of continuous high-quality YouTube" not in path.read_text(encoding="utf-8"):
        errors.append(f"{rel}: missing future TV acceptance duration")
if errors:
    print("\n".join(f"ERROR: {item}" for item in errors), file=sys.stderr)
    raise SystemExit(1)
print(f"R05 maintenance documentation validated ({len(REQUIRED)} required files).")
