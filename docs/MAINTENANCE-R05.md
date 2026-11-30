# R05 maintenance and operations runbook

**Purpose:** one operational entry point for maintaining the live xv. Core / OpenWrt R05 installation: PassWall 2, xvcore, VLESS Node Curator and the R05 subscription-rotation layer.

**Target verified by the operator:** Xiaomi AX3000T, OpenWrt 24.10.7, mediatek/filogic, aarch64 Cortex-A53. The live rotation acceptance was completed on 2026-12-01. This documents the accepted target-router configuration; it is not a claim that every candidate package or core build in this repository is a general-purpose release.

## 1. Operating principles

1. Production is a pinned, tested combination. Never follow upstream automatically.
2. Back up every file and configuration object that an operation can change **before** the first change. Use `cp -p` when restoring files so permissions and timestamps are retained.
3. Quiesce Curator before replacing Curator or rotation code. Confirm there is no active subscription refresh before replacing PassWall subscription components.
4. Verify artifact provenance, checksums, ownership, permissions and syntax before restarting services.
5. Keep an independent management path to the router. Do not start a risky operation if access depends exclusively on the tunnel being changed.
6. Do not run overlapping updates, probes or configuration writers. Respect Curator, reset, subscription and PassWall service locks; never remove a lock file to force progress.
7. Do not publish live UCI files, subscriptions, UUIDs, endpoint addresses, credentials, private backups, raw command lines or logs containing secrets.

## 2. Current target and acceptance boundary

| Item | Reference |
|---|---|
| Device / OS | Xiaomi AX3000T / OpenWrt 24.10.7 |
| Target / ABI | mediatek/filogic / aarch64 Cortex-A53 / musl |
| PassWall 2 upstream pin | Tag `26.11.23-1`, commit `8900ebcb1daeffce1aabe069b6b5af96901e5ffc` |
| PassWall packages feed pin | `1ad22706a9377880628a6fd334c6a20298d1281e` |
| Repository snapshot for accepted R05 rotation | `7585401740397571773bef9a16ac93dd40388a2e` |
| Live R05 rotation / TV acceptance | Operator-confirmed 2026-12-01 |
| Current full runtime SHA-256 inventory | Incomplete; see [runtime inventory](../deployment/r05-runtime-inventory.lock) |

The PassWall and core lock files record source/build pins, not proof by themselves of the bytes currently installed on the router. In particular, do not treat the existing `core/source.lock` binary SHA as the live binary SHA until it has been compared with `sha256sum /usr/bin/xvcore` from the target. Likewise, the PassWall lock does not prove which package payload is currently installed.

The R05 live acceptance confirms the subscription-rotation behavior and TV traffic path. It does not automatically accept an unrelated experimental no-geodata package, a new core binary, a new PassWall upstream, or unverified Curator files.

## 3. Runtime component inventory

### 3.1 Six-file R05 rotation set

There are six runtime files in the rotation set. Five are delivered in the CI overlay; the Curator worker is generated offline and must **not** be copied from the CI artifact.

| Runtime path | Role / provenance | Reference SHA-256 prefix (16 hex) |
|---|---|---|
| `/usr/share/passwall2/subscribe.lua` | PassWall subscription importer; patched from the pinned stock source | `1537b04e0fc974c5` |
| `/etc/init.d/passwall2` | PassWall service; adds managed restart behavior while retaining stock subscription-lock wait | `e2d216f18f936463` |
| `/usr/libexec/vless-node-curator` | Curator worker; patched offline, not supplied by CI | `f28657c2cdff5b5e` |
| `/usr/lib/lua/luci/passwall2/xvcore_rotation.lua` | Native UCI staging/rotation adapter; CI overlay | `494dbf5adb30b376` |
| `/usr/libexec/xvcore-refresh-rotation` | Serialized refresh, staged apply, restart, verify and rollback; CI overlay | `7f11ce057df53af6` |
| `/usr/libexec/xvcore-verify-rotation-pool` | Lua verifier for the live URLTest pool; CI overlay | `352ccf2781b9728d` |

These are operator-reported **16-character SHA-256 prefixes** for the accepted repository snapshot above, not full SHA-256 digests. They are useful for quick identification only. Capture and record all 64 hexadecimal characters from the router and CI artifact before using this inventory as an automated integrity lock.

Expected ownership is `root:root`. Expected modes:

- Executables and init script: `0755`.
- Lua modules and Lua source files: `0644`.
- Preserve the existing executable mode of `/etc/init.d/passwall2`; the accepted R05 mode is `0755`.

### 3.2 Related runtime files outside the six-file rotation set

- `/usr/bin/xvcore` — active transport binary.
- `/usr/libexec/vless-node-curator-reset` — Curator reset entry point. The integration patcher also adjusts its process detection to recognize `sing-box` / `xvcore`; do not replace it with an unpatched stock copy.
- `/usr/libexec/vless-node-curator-current-node` — Curator helper patched by `scripts/patch-curator.py`.
- `/usr/lib/lua/luci/controller/vless_node_curator.lua` — Curator LuCI controller patched by `scripts/patch-curator.py`.
- Other installed PassWall 2 / xvcore Lua and LuCI files are governed by the integration overlay and package-specific procedure. Inventory them before changing the corresponding package.

The current packet does not contain reference hashes for the reset utility, current-node helper, LuCI controller or active xvcore binary. A Curator package update is blocked until their installed versions and hashes are captured and reconciled with the exact offline patch output.

### 3.3 State, logs, evidence and backups

| Purpose | Location |
|---|---|
| Curator state directory | `/etc/vless-node-curator/` |
| Known state files | `state.tsv`, `last_run`, `fallback-last`, `pool-status.tsv` |
| Curator log | `/tmp/vless-node-curator.log` |
| PassWall log | `/tmp/log/passwall2.log` |
| Failed/incomplete rotation apply evidence | `/tmp/xvcore-refresh.*` |
| Reset status | `/tmp/vless-node-curator-reset.status` |
| Backup convention | `/root/backup-<topic>-<YYYYMMDD-HHMM>/` |

A successful rotation refresh removes its temporary workspace through the exit trap. An apply that began but did not complete or restore retains its evidence directory and logs the location. Do not delete retained evidence before the failure is understood and recovery is complete.

Back up files with metadata, relevant `/etc/config/*` files, package IPKs and any local package modifications as appropriate. Keep a second copy off the router. The directory naming convention is not a substitute for checking backup contents and hashes.

## 4. Resource and safety gates

- R05 maintenance acceptance floor: `MemAvailable >= 40 MiB`.
- Early stop / defer threshold for memory-intensive testing: `MemAvailable < 50 MiB`.
- Rotation helper preflight: at least `51200 KiB` MemAvailable and at least `10240 KiB` free on `/overlay`; it checks resources during the operation as well.
- Flash reserve: at least `10 MiB` free on `/overlay`.
- Exactly one production core process is expected: `pidof xvcore` must resolve to one PID.
- Do not start a second core or a second probe process unless a separately reviewed experiment explicitly permits it.

The RAM sampler is read-only and reports a warning below 50 MiB and failure below 40 MiB. It is not a complete safety interlock and cannot guarantee capture of sub-sample peaks. An operator must supervise tests and stop them at the early-warning threshold.

## 5. Update decision table

| Component being updated | Required procedure | Important coupling |
|---|---|---|
| PassWall 2 package / upstream | [PassWall 2 upstream update](PASSWALL2-UPSTREAM-R05.md) | Package upgrade overwrites patched subscription/service files; reapply and verify integration |
| xvcore binary | [xvcore update](XVCORE-UPDATE-R05.md) | JSON schema and runtime behavior must match the pinned integration |
| Curator worker / Curator package | [Curator update](CURATOR-UPDATE-R05.md) | Offline patching only; state must be preserved |
| R05 rotation layer | [Rotation update](ROTATION-UPDATE-R05.md) | Five CI files plus one offline-patched worker |
| Routine health / reset / recovery | [Health and recovery](HEALTH-AND-RECOVERY-R05.md) | Never clear state files manually |

## 6. Standard update lifecycle

Every production update follows this sequence:

1. Identify the exact source tag/commit and target ABI.
2. Fetch the source and build artifact from the pinned repository/workflow.
3. Verify artifact digest, embedded `COMMIT`, `SHA256SUMS`, file inventory and build manifest.
4. Apply the documented patchers to a protected offline copy of the exact supported stock version. Never patch the live root.
5. Compare the resulting files byte-for-byte with the CI overlay where the artifact supplies those files. Review offline-generated files separately.
6. Run syntax checks with the correct interpreter: BusyBox `ash -n` for shell, Lua `loadfile`/compiler for Lua. Do not run `ash -n` against the Lua verifier.
7. Run CI and isolated tests. CI does not replace target-router acceptance.
8. Back up the target, quiesce writers, install only the approved component set and verify hashes, modes and ownership before restarting services.
9. Perform live checks, resource monitoring, Curator cycle and TV playback where applicable.
10. Update source pins / runtime inventory only after acceptance. Record the accepted commit, full hashes, device, date and test evidence.

A failed patch context, unknown upstream delta, hash mismatch, syntax error, resource threshold violation, unexpected active writer or missing rollback copy is a **STOP** condition. Do not skip a failed patch step or continue with a partially patched package.

## 7. Secret-handling rules

Documentation and public CI artifacts may contain source commits, package versions, hashes, paths and sanitized test outcomes. They must not contain subscription URLs, VLESS URIs, UUIDs, endpoint addresses, credentials, private UCI files, live generated JSON, private backups or raw diagnostic logs. Use placeholders such as `<subscription-section>` and `<runtime-json>` in examples.

## 8. Related documentation

- [Architecture](ARCHITECTURE.md)
- [R0.4 installation and guarded migration](INSTALL-R04.md)
- [R05 no-geodata candidate constraints](NO-GEODATA-R05.md)
- [R05 subscription rotation and acceptance](SUBSCRIPTION-ROTATION-R05.md)
- [R05 RAM protocol and results](RAM-R05.md)
- [PassWall 2 source pins and integration notes](../passwall2/README.md)
- [PassWall 2 upstream lock](../passwall2/upstream.lock)
- [Core source lock](../core/source.lock)
- [Operator runtime inventory snapshot](../deployment/r05-runtime-inventory.lock)

## 9. Known documentation gaps

Before calling the runtime inventory complete, capture full 64-character SHA-256 values and exact installed versions for:

- `/usr/bin/xvcore`;
- `/usr/libexec/vless-node-curator-reset`;
- `/usr/libexec/vless-node-curator-current-node`;
- `/usr/lib/lua/luci/controller/vless_node_curator.lua`;
- all installed PassWall / xvcore integration files affected by the installed package version.

Also record the exact Curator package/source revision, package checksums, and the precise state/evidence backup contents. Until then, this runbook is operationally useful but the inventory lock remains explicitly partial.
