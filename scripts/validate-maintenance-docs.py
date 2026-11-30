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
    if values.get("inventory_completeness") != "partial":
        errors.append("runtime inventory must remain marked partial until full hashes are captured")
    for key, value in values.items():
        if key.endswith("_sha256_prefix16") and not re.fullmatch(r"[0-9a-f]{16}", value):
            errors.append(f"invalid 16-hex SHA prefix: {key}")
    for key in ("runtime_xvcore_sha256", "runtime_curator_reset_sha256",
                "runtime_curator_current_node_sha256", "runtime_curator_luci_controller_sha256",\n                "runtime_passwall_app_sh_sha256"):
        if values.get(key) != "NOT_CAPTURED":
            errors.append(f"{key} must remain explicitly NOT_CAPTURED until measured on target")

if errors:
    print("\n".join(f"ERROR: {item}" for item in errors), file=sys.stderr)
    raise SystemExit(1)
print(f"R05 maintenance documentation validated ({len(REQUIRED)} required files).")
