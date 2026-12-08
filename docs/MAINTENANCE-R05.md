# R05 maintenance and operations runbook

**Purpose:** one operational entry point for maintaining the live xv. Core / OpenWrt R05 installation: PassWall 2, xvcore, VLESS Node Curator and the R05 subscription-rotation layer.

**Target verified by Operator:** Xiaomi AX3000T, OpenWrt 24.10.7, mediatek/filogic, aarch64 Cortex-A53. The live rotation acceptance was completed on 2026-12-01. This documents the accepted target-router configuration; it is not a claim that every candidate package or core build in this repository is a general-purpose release.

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
| Installed PassWall package | `luci-app-passwall2 26.11.23-r2` (installed when R05 was deployed; `26.11.23-r1` was the stale previous lock value) |
| PassWall packages feed pin | `1ad22706a9377880628a6fd334c6a20298d1281e` |
| Repository snapshot for accepted R05 rotation | `7585401740397571773bef9a16ac93dd40388a2e` |
| Live R05 rotation / TV acceptance | Operator-confirmed 2026-12-01 |
| Critical runtime SHA-256 inventory | Full hashes captured for the named live files; complete package manifest/provenance remains partial. See [runtime inventory](../deployment/r05-runtime-inventory.lock) |
| Installed but inactive Xray package | `xray-core 26.11.9-r1` remains installed; PassWall 2 uses `/usr/bin/xvcore`. Do not automatically remove or upgrade it. |

The PassWall and core lock files record source/build pins, not proof by themselves of the bytes currently installed on the router. In particular, do not treat the existing `core/source.lock` binary SHA as the live binary SHA until it has been compared with `sha256sum /usr/bin/xvcore` from the target. Likewise, the PassWall lock does not prove which package payload is currently installed.

The R05 live acceptance confirms the subscription-rotation behavior and TV traffic path. It does not automatically accept an unrelated experimental no-geodata package, a new core binary, a new PassWall upstream, or unverified Curator files.

## 3. Runtime component inventory

### 3.1 Six-file R05 rotation set

There are six runtime files in the rotation set. Five are delivered in the CI overlay; the Curator worker is generated offline and must **not** be copied from the CI artifact.

| Runtime path | Role / provenance | Full SHA-256 (live router, 2026-12-01 ~01:10) |
|---|---|---|
| `/usr/share/passwall2/subscribe.lua` | PassWall subscription importer; patched from the pinned stock source | `1537b04e0fc974c5a4f6bbc0acb402aac7dc672920a6a38f8c5b3bb08a061b9c` |
| `/etc/init.d/passwall2` | PassWall service; adds managed restart behavior while retaining stock subscription-lock wait | `e2d216f18f93646398f33130f65388a0da92ccd7b89694bd778dcd79506b61b0` |
| `/usr/libexec/vless-node-curator` | Curator worker; patched offline, not supplied by CI | `f28657c2cdff5b5eed0cb515549be588396fd96d66dc5b63689a8af2df2d4660` |
| `/usr/lib/lua/luci/passwall2/xvcore_rotation.lua` | Native UCI staging/rotation adapter; CI overlay | `494dbf5adb30b376ccb41f9f54967f56a5719c72b6182bb6e735cfa6e0161980` |
| `/usr/libexec/xvcore-refresh-rotation` | Serialized refresh, staged apply, restart, verify and rollback; CI overlay | `7f11ce057df53af6065dd9a2c553a133ac439c056ce30aa546a754633736a104` |
| `/usr/libexec/xvcore-verify-rotation-pool` | Lua verifier for the live URLTest pool; CI overlay | `352ccf2781b9728d92551bf137267b0ca67f08001f71f1cb0943adb2ff7c6ed4` |

These are the operator-reported **full 64-character SHA-256 digests from the live router**, captured 2026-12-01 at approximately 01:10 after acceptance. They identify the installed bytes at that time; they do not independently prove source provenance or byte identity with the CI artifact. Before automated deployment, compare the CI artifact digests and offline patch outputs against these accepted runtime hashes.

For the live files captured in sections 3.1–3.2, the operator confirms `root:root` ownership and modes consistent with the relevant file-type procedures. The inventory stores hashes and this confirmation, not a per-file numeric mode manifest; verify exact modes again with `stat` before any replacement.

Expected ownership is `root:root`. Expected modes:

- Executables and init script: `0755`.
- Lua modules and Lua source files: `0644`.
- Preserve the existing executable mode of `/etc/init.d/passwall2`; the accepted R05 mode is `0755`.

### 3.2 Related runtime files outside the six-file rotation set

| Runtime component | Live SHA-256 | Operational note |
|---|---|---|
| `/usr/bin/xvcore` | `89b47b9e516a7aadfd9d09da46f1b1d65a127de5cccf177076da489bb03b7ef4` | Active transport binary |
| `/usr/libexec/vless-node-curator-reset` | `2bdcad9f9b2cfcc81bd1972077b332da45bf80e058bd3f987b0a25c24ff11fba` | Reset entry point; recognizes Xray / sing-box / xvcore process names |
| `/usr/libexec/vless-node-curator-current-node` | `90d5b663fa259c4636db6c56a70e85ca86aa7f7e47f8efd760234e38530e9fc2` | Reads backend-appropriate pool membership |
| `/usr/lib/lua/luci/controller/vless_node_curator.lua` | `99ef87718777a812687b02f094f1db18272d49f865ed0054fe067c7fded71c12` | Curator LuCI controller |
| PassWall `app.sh` | `39d439a69ef46f84b38cf881584c668adb90fca467cbae0700f5f539a0b27a8d` | Installed PassWall package file; inspect on every package update |

Additional installed Curator components were also present in the live inventory:

| Component name | Live SHA-256 |
|---|---|
| `vless-node-curator-policy` | `23a3a8dba122371ecca2e1d3f183ac4c00e6158fa54d8f95c724bed11b1b1e05` |
| `vless-node-curator-speed-policy` | `ed4eac65ba7e3252ec01b6859bb7cc763a3dead828cc4663a963180c4b8fa8a8` |
| `vless-node-curator-tx` | `576445ae8841fde79c7b62124f17c4c15772cfccc889de895844619779ca5d1d` |
| `vless-node-curator-vless-activity` (guard) | `e1c0660da6bc4e244fc53956ef9fefa30a5650c8ff2f31dd33656a7f78b9965d` |

The handoff supplied names and hashes for these four Curator components, but not their exact installed paths, package ownership or source revisions. Do not assume that `scripts/patch-curator.py` modifies them. Before a Curator package update, identify their paths and owning package from the target package manifest, back them up, and compare the candidate package's complete file list. Do not overwrite or rebuild these components merely because the worker patcher has run.

The target also has `xray-core 26.11.9-r1` installed but unused. PassWall 2 currently runs `/usr/bin/xvcore`. Keep the Xray package state visible during package hygiene; do not automatically remove or upgrade it.

The hashes above complete the critical live-file SHA capture requested for this R05 snapshot. The inventory remains partial at package level until exact package/IPK digests, package ownership, complete installed file manifests and source revisions are recorded.

### 3.3 State, logs, evidence and backups

| Purpose | Location |
|---|---|
| Curator state directory | `/etc/vless-node-curator/` |
| Known state files | `state.tsv`, `last_run`, `fallback-last`, `last_scope`, `needs-confirm`, PIDFILE, `phase`, `pool-status.tsv` |
| Curator log | `/tmp/vless-node-curator.log` |
| PassWall log | `/tmp/log/passwall2.log` |
| Failed/incomplete rotation apply evidence | `/tmp/xvcore-refresh.*` |
| Reset status | `/tmp/vless-node-curator-reset.status` |
| Backup convention | `/root/backup-<topic>-<YYYYMMDD-HHMM>/` |

A successful rotation refresh removes its temporary workspace through the exit trap. An apply that began but did not complete or restore retains its evidence directory and logs the location. Do not delete retained evidence before the failure is understood and recovery is complete.

Back up files with metadata, relevant `/etc/config/*` files, package IPKs and any local package modifications as appropriate. Keep a second copy off the router. The directory naming convention is not a substitute for checking backup contents and hashes.

The reset utility clears `state.tsv`, `last_run`, `fallback-last`, `last_scope`, `needs-confirm`, PIDFILE and `phase`, and clears the Curator log. It preserves `pool-status.tsv`, Curator configuration, the active pool and emergency hold. This exact behavior was confirmed against code and by a live reset; see [Curator update](CURATOR-UPDATE-R05.md) and [health/recovery](HEALTH-AND-RECOVERY-R05.md).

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
9. Perform live checks, resource monitoring, Curator cycle and TV playback where applicable. For every update affecting TV traffic, require at least 10 minutes of continuous high-quality YouTube playback (target 10–15 minutes), without stalls, unexpected buffering or unplanned core restarts. Record actual duration, quality and result; confirm DNS, HTTP 204 and resource floors.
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

## 9. Remaining package-level inventory work

The critical runtime file SHA-256 values supplied from the live router on 2026-12-01 at approximately 01:10 are recorded in `deployment/r05-runtime-inventory.lock`. The named runtime hash capture is complete for this handoff.

The inventory intentionally remains partial at package level. Before declaring a complete package lock, capture:

- exact installed paths, owners/modes and owning package for `vless-node-curator-policy`, `vless-node-curator-speed-policy`, `vless-node-curator-tx` and `vless-node-curator-vless-activity`;
- Curator and PassWall package provenance, exact package versions and IPK SHA-256 digests;
- complete package-owned file manifests and package install/upgrade scripts;
- exact source revisions for the four additional Curator components and any other package-owned runtime files.

The installed `xray-core 26.11.9-r1` is recorded as present but inactive; do not remove or upgrade it automatically.
