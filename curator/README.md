# Production-safe Curator R07 source tree (v2.6.2 + R07)

Reconstructed from the live router (Xiaomi AX3000T, OpenWrt 24.10.7) on
2026-12-12 by GLM as part of the R08 custom-firmware work (Issue #10).

## What this is

The complete portable source set of the vless-node-curator component as
deployed and accepted in production (R05 base + R05 rotation work + R07
breaker/cooldown/topology guard). This is the blocking deliverable of the
R08 handoff: a complete, reviewed, non-secret source tree suitable for
inclusion into the custom OpenWrt image.

## Layout

- `src/` — 15 files, exact production layout (`/usr/libexec/...`,
  `/usr/lib/lua/...`, `/etc/init.d/...`).
- `config/vless-node-curator.template` — sanitized UCI config
  (personal values replaced with placeholders; see PRIVATE-CONFIG.md).
- `MANIFEST.tsv` — for every file: size, mode, live SHA-256 (as measured
  on the router on 2026-12-12), published SHA-256, substitution count.
- `PRIVATE-CONFIG.md` — what is NOT published and how to restore it.

## Verification (how this tree was checked)

1. Live files pulled read-only from the router via tar stream
   (channel byte-accuracy proven with hash-matched test file first).
2. Extracted local copies re-hashed and compared against the on-router
   SHA-256 audit — all 15 match.
3. Secret scan (UUID, IPv4, MAC, URLs, password/token/key patterns,
   domains, subscription names): only public endpoints
   (youtube.com, speedtest.net, generate_204) and generic defaults
   (127.0.0.1, 192.168.0.1 fallback, AA:BB:CC example MACs) are present.
4. The ONLY personal token found was the subscription group name
   ("GruVPN"), always as a UCI fallback default (`uci get ... or
   "GruVPN"` style). It was mechanically substituted with "Nodes" in the
   published files; 10 of 15 files are byte-identical to live, the other
   6 differ ONLY in this token (substitution counts per file are listed
   in MANIFEST.tsv; a diff of published vs live shows no other changes).
5. The runtime state directory `/etc/vless-node-curator/` is NOT part of
   this tree (runtime state, see PRIVATE-CONFIG.md).

## Provenance lineage

- v2.5.3 full package (2026-11-04 backup tarball on device)
- v2.6.0 merge draft (`/root/v260-merge`, 2026-11-04)
- live v2.6.2 lineage: R05 rotation set (2026-11-30/12-01), R07
  breaker/cooldown/topology guard + r07 files (2026-12-09),
  2026-12-12 regression state accepted (breaker 0 0 0 0 after reboot).
- LuCI controller/model/view and the two `vless_curator_*.lua` libraries
  are included; no separate rpcd ACL file is used by this component
  (verified: nothing curator-related in /usr/share/rpcd/acl.d/).

## Known cosmetic issues (observed, not fixed here)

- `/etc/config/vless-node-curator` on the live device still carries
  `option version '2.5.2'` while the deployed lineage is v2.6.2 —
  stale metadata field, tracked for the R08 packaging step.

## Install (for reference; do NOT run on the live router without a GO)

```
# copy src/ contents to / preserving paths and modes from MANIFEST.tsv
# install config from template + private values, then:
/etc/init.d/vless-node-curator enable && /etc/init.d/vless-node-curator start
```

This tree is for the R08 image build. The live router was not modified
in any way during this work.
