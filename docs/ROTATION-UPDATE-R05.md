# R05 subscription-rotation update and acceptance

**Status:** live rotation acceptance completed on the target router on 2026-12-01. This procedure describes how to reproduce and maintain that accepted six-file runtime set.

## 1. Runtime set and delivery model

The rotation runtime set contains six files:

| Runtime file | Delivery |
|---|---|
| `/usr/share/passwall2/subscribe.lua` | CI overlay, generated from the pinned PassWall source and patchers |
| `/etc/init.d/passwall2` | CI overlay, patched managed-restart mode |
| `/usr/lib/lua/luci/passwall2/xvcore_rotation.lua` | CI overlay |
| `/usr/libexec/xvcore-refresh-rotation` | CI overlay |
| `/usr/libexec/xvcore-verify-rotation-pool` | CI overlay; Lua program with `#!/usr/bin/lua`, not a shell script |
| `/usr/libexec/vless-node-curator` | Generated offline from the supported Curator integration; **not** copied from CI |

The CI artifact contains five overlay files. The worker is patched offline and compared independently. Do not describe the artifact as containing all six files.

Reference 16-character SHA-256 prefixes for repository snapshot `7585401740397571773bef9a16ac93dd40388a2e`:

| File | Prefix |
|---|---|
| `subscribe.lua` | `1537b04e0fc974c5` |
| `init.d/passwall2` | `e2d216f18f936463` |
| `xvcore_rotation.lua` | `494dbf5adb30b376` |
| `xvcore-refresh-rotation` | `7f11ce057df53af6` |
| `xvcore-verify-rotation-pool` | `352ccf2781b9728d` |
| `vless-node-curator` | `f28657c2cdff5b5e` |

These prefixes are retained as a quick visual cross-check against the original R05 acceptance snapshot. The full 64-character live-router digests for all six files are now recorded in [deployment/r05-runtime-inventory.lock](../deployment/r05-runtime-inventory.lock). Before automated deployment, still compare the CI artifact digests and offline patch outputs byte-for-byte with the accepted runtime files; a live hash alone does not establish source provenance.

## 2. Verify the CI artifact on the workstation

1. Identify the successful R05 subscription-rotation workflow run and exact source commit.
2. Download the artifact using GitHub CLI/API. Verify the artifact archive digest against the digest supplied by GitHub, when available.
3. Extract the archive without text conversion. Confirm the embedded `COMMIT` matches the intended source commit.
4. Verify every file listed in `SHA256SUMS`; reject missing, extra or mismatched files.
5. Inspect the artifact file inventory. It must contain the five CI overlay files and the documented support material; it must not be treated as the source of the Curator worker.
6. Prepare an offline copy of the exact supported installed R0.4.1 integration. Run the offline patcher and compare the resulting `subscribe.lua` and `/etc/init.d/passwall2` byte-for-byte with the CI overlay. Review the worker diff separately.
7. Normalize checkout line endings to LF before byte comparisons. A CRLF working-tree copy is not a valid reference for comparing the LF-generated patch output.

### Windows workstation notes

- Do not use PowerShell text redirection (`>`) to save a binary artifact; PowerShell may encode/transform the output. Use a binary-safe GitHub CLI/API download. If using the documented `gh api` stdout-redirection workflow, execute the redirection through `cmd.exe /c`, not PowerShell.
- Use `scp -O` for the supported legacy SCP transfer path.
- For long SSH commands with nested quoting, write a script file locally and transfer it with SCP rather than embedding complex quoting in a PowerShell one-liner.
- Verify the local file SHA-256 after transfer and again on the router.

## 3. Pre-install safety

1. Confirm the target is on the expected PassWall/Curator integration baseline.
2. Confirm independent LAN management access.
3. Record a complete backup of all six runtime files, including file absence where a file is newly introduced, ownership and permissions.
4. Back up `/etc/config/passwall2` and relevant Curator/xvcore configuration. Keep a second copy off-device.
5. Stop Curator using its installed service control.
6. Inspect the process list and confirm no active `subscribe.lua` request, `xvcore-refresh-rotation` operation, probe or Curator transaction remains. Do not proceed while a writer is active.
7. Confirm no pending UCI changes or transaction marker exists.
8. Check resources. The managed rotation helper requires at least 50 MiB MemAvailable and 10 MiB free overlay; acceptance must never breach the 40 MiB RAM / 10 MiB flash floors.
9. Keep PassWall available unless the package-update procedure explicitly requires a controlled service stop. Do not make manual LuCI/UCI edits during the refresh.

## 4. Install the six-file set

Install the five verified CI files and the separately generated offline worker:

- CI overlay: `subscribe.lua`, `/etc/init.d/passwall2`, `xvcore_rotation.lua`, `xvcore-refresh-rotation`, `xvcore-verify-rotation-pool`.
- Offline patch output: `vless-node-curator`.

Set ownership to `root:root`. Expected modes:

| File type | Mode |
|---|---:|
| `/etc/init.d/passwall2` | `0755` |
| `xvcore-refresh-rotation` | `0755` |
| `xvcore-verify-rotation-pool` | `0755` |
| `vless-node-curator` | `0755` |
| `subscribe.lua` | `0644` |
| `xvcore_rotation.lua` | `0644` |

Verify every full SHA-256, owner and mode before restarting Curator or PassWall. A hash mismatch is a stop condition.

## 5. Syntax verification

Use the correct parser for each file:

- BusyBox `ash -n`: `/etc/init.d/passwall2`, `xvcore-refresh-rotation` and the shell Curator worker.
- Lua load/syntax check: `subscribe.lua`, `xvcore_rotation.lua`, `xvcore-verify-rotation-pool`.

The verifier is Lua despite living under `/usr/libexec`; its shebang is `#!/usr/bin/lua`. Do not run `ash -n` against it.

Example syntax-check pattern (use the actual target paths):

```sh
ash -n /etc/init.d/passwall2
ash -n /usr/libexec/xvcore-refresh-rotation
ash -n /usr/libexec/vless-node-curator
lua -e 'assert(loadfile("/usr/share/passwall2/subscribe.lua"))'
lua -e 'assert(loadfile("/usr/lib/lua/luci/passwall2/xvcore_rotation.lua"))'
lua -e 'assert(loadfile("/usr/libexec/xvcore-verify-rotation-pool"))'
```

A successful parser check is necessary but not sufficient. It does not validate native libuci behavior, service locking, live JSON or network reachability.

## 6. Start and live acceptance

1. Start Curator using its installed service control.
2. Confirm it is running and no old worker or probe is left behind.
3. Invoke the normal manual subscription refresh for the actual configured source section:

```sh
lua /usr/share/passwall2/subscribe.lua start <subscription-section> manual
```

Replace the placeholder locally; never publish the real section or subscription details.

Expected behavior on the accepted live path:

- the log reports `staged rotation seed verified`;
- the command returns `rc=0`;
- the managed PassWall restart completes in less than one minute (the accepted observation was approximately six seconds);
- the rotation operation completes in approximately 23 seconds under the tested conditions;
- the active URLTest pool is valid and the verifier returns `rc=0`;
- the Curator worker resumes normal cycles;
- no `Failed or timed out`, stuck lock, orphaned process or unexplained restart remains.
- future acceptance requires at least 10 minutes of continuous high-quality YouTube TV playback (target 10–15 minutes), without stalls, unexpected buffering or unplanned core restarts; record actual duration, quality and outcome. See [the common acceptance criteria](MAINTENANCE-R05.md#6-standard-update-lifecycle).

The standalone verifier accepts the active generated runtime JSON path and pool section as arguments:

```sh
lua /usr/libexec/xvcore-verify-rotation-pool <active-runtime-json> <pool-section>
```

The paths/section are private target values. The worker's `rotation-context` and `rotation-verify` commands also exercise the integrated checks; use the actual installed worker interface when verifying the active runtime.

During the test, supervise RAM and flash. Rotation's own resource gate requires at least 50 MiB MemAvailable and 10 MiB free overlay. Keep the 40 MiB absolute acceptance floor and 10 MiB flash floor. Do not treat a successful final sample as proof that no short-lived peak occurred.

After a failed apply, preserve `/tmp/xvcore-refresh.*` evidence. A successful operation normally removes its temporary workspace automatically.

## 7. Rollback

- Restore all six files from the protected backup with `cp -p` or the equivalent metadata-preserving method.
- Restore files that did not previously exist to their original absent state.
- Restore `/etc/config/passwall2` only if the failed operation changed it and no concurrent writer is active.
- Restart PassWall and Curator in the previously recorded service state.
- Verify the old pool, MD5, YouTube health, TV playback and resource floors.
- Preserve failed-apply evidence if rollback did not complete.

The refresh helper performs its own configuration rollback after a failed runtime validation when it can prove that the live file has not been concurrently edited. If it reports manual recovery required, do not overwrite the retained evidence or blindly retry. This mechanism is not power-loss-proof and does not replace an independent backup.

## 8. Accepted live result (2026-12-01)

The operator confirmed the following on the target router:

- TV YouTube playback passed (exact duration was not recorded). During playback the stream used the tunnel/WWAN uplink; the observed burst reached approximately 7.2 MiB/s (about 58 Mbit/s), with approximately 21 Mbit/s average.
- Curator correctly deferred work while traffic was active.
- MemAvailable was approximately 94 MiB under the reported TV workload; YouTube health returned HTTP 204 in approximately 0.23 seconds.
- After the full measurement reset, Curator rebuilt fresh history: 31/31 nodes OK, 21 nodes above 40 Mbit/s, and top measured values of 172/172/162 Mbit/s.
- The pool was rebuilt from verified YouTube candidates: Sweden at 172 Mbit/s and Lithuania at 133 Mbit/s, each with three confirmations.
- The Albania seed later degraded to 32 Mbit/s. Curator detected `SPEED_DEGRADED`, switched the pool after one confirmation, then rebuilt it when the node recovered.
- Four live transactions completed: one successful rotation and three pool updates. No traffic interruption and no manual intervention after installation were reported.
- nftables was checked: two tables, no duplicate chains.

This is evidence for the accepted R05 rotation behavior on this target and test window. It does not certify a different PassWall pin, core binary, Curator revision or router model.
