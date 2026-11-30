# VLESS Node Curator update — R05

This runbook covers Curator code updates and the offline xvcore compatibility patch. Curator owns node measurement, scoring, candidate selection, pool transactions, recovery and reset. Do not change those policies as an incidental part of a worker update.

## 1. Patch provenance and affected files

The integration patcher `scripts/patch-curator.py` is applied to an **offline copy** of the exact supported Curator v2.6.2 source/install tree. It is not a live patch and it does not produce a CI worker artifact.

The patcher modifies four files:

| Installed path | Purpose |
|---|---|
| `/usr/libexec/vless-node-curator` | Main worker: backend-aware probing, URLTest pool support, xvcore process/config/mark validation and fingerprinting |
| `/usr/libexec/vless-node-curator-current-node` | Reads the correct member list for `_balancing` or `_urltest` |
| `/usr/libexec/vless-node-curator-reset` | Preserves reset behavior while recognizing Xray, sing-box and xvcore processes |
| `/usr/lib/lua/luci/controller/vless_node_curator.lua` | LuCI controller reads the backend-appropriate pool field |

The R05 rotation patcher then applies the rotation-specific worker changes to the already adapted worker. It expects the R0.4.1 integration markers and must not be applied to an arbitrary Curator version.

The reset command remains the Curator reset entry point, but its installed integration copy is not necessarily byte-identical to upstream stock: `patch-curator.py` changes the process-detection checks. Preserve that patch when updating Curator.

## 2. Important distinction: worker is not a CI artifact

The six-file R05 rotation set includes the Curator worker, but the CI overlay contains only five files:

- patched `subscribe.lua`;
- patched `/etc/init.d/passwall2`;
- `xvcore_rotation.lua`;
- `xvcore-refresh-rotation`;
- `xvcore-verify-rotation-pool`.

The worker is generated offline from the exact Curator source using the reviewed patchers. Never copy a worker from a rotation CI artifact or infer that the artifact contains the current installed worker.

## 3. Offline update procedure

1. Identify and pin the exact upstream Curator version/source revision. The current patcher requires the v2.6.2 source marker; a different version is a new porting task.
2. Obtain the exact stock files and prepare a protected offline root matching the install paths.
3. Save the current worker, current-node helper, reset utility, LuCI controller, all six rotation files, Curator configuration and state directory. Preserve file modes and owners.
4. Apply `scripts/patch-curator.py <offline-root>`.
5. Apply `scripts/patch-subscription-rotation.py <offline-root>` to the same offline root to generate the R05 rotation-aware worker and corresponding PassWall integration output. Follow [ROTATION-UPDATE-R05.md](ROTATION-UPDATE-R05.md) for the complete overlay comparison.
6. Review every diff. The patchers must finish successfully; any context mismatch or unsupported source version is a hard stop.
7. Run BusyBox `ash -n` against all modified shell scripts: worker, current-node helper, reset utility and refresh/init scripts. Run Lua syntax/load checks against the modified LuCI controller, rotation module, subscription Lua and verifier with the target-compatible Lua interpreter.
8. Compare the generated worker with the operator's installed worker and approved patch output. Capture its full SHA-256, not only the 16-character inventory prefix.
9. Confirm the patch does not change Curator ranking thresholds, speed methodology, flow count, confirm-run policy, exclusions or state schema unless those changes were separately reviewed and approved.

Do not use the patchers against `/` or directly against live paths.

## 4. Target installation

1. Confirm independent router access and sufficient resources.
2. Back up every file that will be replaced, with ownership and mode, plus the full Curator state directory. Copy the backup off-device.
3. Stop Curator cleanly.
4. Inspect the process list and confirm no active subscription refresh, probe or Curator transaction remains. Do not kill unrelated core processes.
5. Install the offline-generated files, preserving `root:root` ownership and expected modes. Shell executables must remain executable; Lua modules/controllers are non-executable source files.
6. Verify all hashes, modes and syntax **before** restarting Curator.
7. Start Curator and inspect its first cycle in `/tmp/vless-node-curator.log`.
8. Confirm the state directory is intact, the worker can identify the active xvcore process, and the managed URLTest pool is read correctly.
9. Run a normal supervised measurement/rotation cycle. Confirm the worker uses the pinned core, validates the expected routing mark and does not accidentally probe a different selected node.
10. Verify the pool and YouTube health, then perform the TV acceptance where the change can affect playback.

A successful shell syntax check is not proof that the live UCI transaction, process detection or network probe works.

## 5. State and reset policy

The Curator state directory is `/etc/vless-node-curator/`. Known files include `state.tsv`, `last_run`, `fallback-last` and `pool-status.tsv`. The log is `/tmp/vless-node-curator.log`.

A code update must preserve state by default. Do not clear measurements merely because the worker was replaced. Curator fingerprints include the backend/settings/core identity, so changed connection fingerprints are reconciled by the existing logic; do not copy old Xray measurements into a new backend.

If a deliberate measurement reset is required, use only:

```sh
/usr/libexec/vless-node-curator-reset
```

The accepted reset behavior clears `state.tsv`, `last_run`, `fallback-last`, `last_scope` and the Curator log. It preserves configuration, the live pool and emergency hold. The reset utility refuses to proceed when there are unsaved UCI changes or an unfinished transaction. Its status is reported in `/tmp/vless-node-curator-reset.status`.

The inventory also lists `pool-status.tsv`; it is not among the explicitly documented reset targets. Do not assume it is cleared. Check the installed reset source before making any claim about that file.

Never manually delete or truncate Curator state files, lock files or transaction markers.

## 6. Additional Curator files still needing a complete inventory

The supplied R05 packet contains a reference SHA prefix for the worker only. Before a Curator package update, capture the full installed SHA-256 and version/provenance for:

- `vless-node-curator-current-node`;
- `vless-node-curator-reset`;
- `luci/controller/vless_node_curator.lua`;
- all other package-owned Curator files that the selected package upgrade may replace.

Until these are inventoried and the package's complete file list is understood, a full Curator package update is not approved by this runbook.

## 7. Rollback

1. Stop Curator and confirm no worker/probe transaction is active.
2. Restore the exact backed-up worker, current-node helper, reset utility and LuCI controller with original owner/mode.
3. Restore the original Curator configuration/state only if the update changed it. Do not restore an old state snapshot over a newer valid transaction.
4. Start Curator and verify the original process/pool behavior and logs.
5. If the state schema changed unexpectedly, stop and recover from the protected matching backup; do not attempt ad hoc file edits.
