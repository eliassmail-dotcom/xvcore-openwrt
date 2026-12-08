# PassWall 2 upstream and package maintenance — R05

**Critical risk:** installing/upgrading the PassWall 2 package replaces package-owned files. At minimum, the patched `subscribe.lua` and `/etc/init.d/passwall2` can revert to stock behavior. The package also owns `app.sh`; inspect its installed version and any local delta rather than assuming it is untouched. A reverted `subscribe.lua` can silently remove managed rotation behavior even while the router and PassWall continue to work.

## 1. Current source pins

Read `passwall2/upstream.lock` before any work. The currently documented pins are:

| Component | Pin |
|---|---|
| PassWall 2 repository | `Openwrt-Passwall/openwrt-passwall2` |
| PassWall 2 tag | `26.11.23-1` |
| PassWall 2 commit | `8900ebcb1daeffce1aabe069b6b5af96901e5ffc` |
| PassWall packages feed commit | `1ad22706a9377880628a6fd334c6a20298d1281e` |
| Previous value in upstream.lock | `26.11.23-r1` (stale lock value) |
| Package installed when R05 was deployed / current live package | `luci-app-passwall2 26.11.23-r2` (operator-confirmed 2026-12-01) |
| OpenWrt / target | `24.10.7` / `mediatek/filogic` |
| Architecture / package | `aarch64_cortex-a53` / IPK |

The upstream source tag remains `26.11.23-1`; R05 was deployed on the router while `luci-app-passwall2 26.11.23-r2` was installed, and that is still the reported live package revision. The earlier `26.11.23-r1` value in `upstream.lock` was stale and has been retained only as the previous lock value, not as the package version used by R05. Do not confuse the upstream tag, the package revision and the integration commit.

The package-feed commit is a source pin, not proof that a package built from it reproduces the official release dependencies. The exact installed IPK SHA-256 and complete package file manifest have not yet been captured; record them before any future package upgrade.

Do not use a moving `main` branch as a production source. Do not run a broad `opkg upgrade` to follow upstream. Prefer an explicitly selected, locally verified IPK and update only the intended package.

### Installed but inactive Xray package

The target still has `xray-core 26.11.9-r1` installed. This is a known package-hygiene state, not the active transport backend: PassWall 2 is running the xvcore binary at `/usr/bin/xvcore`. Do not automatically remove, replace, upgrade or otherwise "repair" `xray-core` as part of routine maintenance. Any later cleanup must be a separate reviewed change after checking reverse dependencies, package scripts, rollback needs and whether any Xray-managed groups/configuration still rely on it.

## 2. Mandatory pre-update checks

1. Confirm the current installed package version, package origin and installed file provenance.
2. Fetch the exact upstream tag/commit in `upstream.lock`; verify `git rev-parse HEAD`.
3. Compare the package's pristine stock files with the pinned upstream source. If the installed package differs from the expected pin, stop and reconcile the difference before patching.
4. Save a protected backup of:
   - all six R05 rotation runtime files;
   - `/etc/config/passwall2`;
   - relevant xvcore and Curator UCI files if the package operation may touch them;
   - installed package metadata and the original rollback IPK;
   - any locally modified PassWall files, including `app.sh`, if present.
5. Keep a second copy of the backup and rollback IPK off the router.
6. Stop/quiesce Curator and confirm no active subscription operation. Arrange independent LAN management access and a maintenance window: a package install may restart services and interrupt traffic.
7. Check `MemAvailable` and `/overlay` space; retain the 40 MiB RAM and 10 MiB flash floors.

Do not proceed if the backup is incomplete, a writer is active, the package source cannot be established or the installed tree has unexplained modifications.

## 3. Rebuild the integration against a new upstream pin

A PassWall upstream update is a source-integration task, not just an IPK replacement.

1. Select a stable upstream tag and compatible OpenWrt SDK/ABI.
2. Update the candidate source pin in a working branch only. Do not change production `upstream.lock` yet.
3. Apply the integration patchers to a clean offline source tree in the order used by CI:
   - `scripts/patch-passwall.py <clean-upstream-tree>`;
   - `scripts/patch-node-compat.py --upstream <clean-upstream-tree>`;
   - `scripts/patch-subscription-rotation.py --upstream <clean-upstream-tree>`.
4. Run all relevant transport, subscription, rotation, lock-order and packaging tests. Review the complete upstream diff, not just the patched files.
5. Verify the generated artifact contains the expected patched files and checksums. Compare the CI overlay byte-for-byte with the output generated from the exact pinned source.
6. Review `app.sh` separately. The current `scripts/patch-passwall.py` modifies `util_sing-box.lua` and adds the xvcore module; it does not currently patch `app.sh`. Do not invent or carry forward an `app.sh` patch unless an actual required delta is identified and tested.
7. Build the target IPK against OpenWrt 24.10.7 mediatek/filogic and verify dependencies, package scripts, ABI and package contents.
8. Obtain independent review before target installation.

Patchers are fail-closed. A context mismatch, unexpected match count, unsupported stock version or nonzero exit is a stop condition. Never skip a failed patcher and package a partial integration.

## 4. Target-router package update

After the candidate package and patch set have passed offline/CI review:

1. Take the backups from section 2. Include all six rotation files even though some are not owned by the PassWall package; this gives one consistent restore point.
2. Stop Curator and verify that no subscription refresh is running. Preserve the existing PassWall configuration and package rollback path.
3. Install the explicitly pinned candidate IPK using the approved package procedure. Do not use force options, edit `/usr/lib/opkg/status`, run `autoremove` or allow an unrelated bulk upgrade.
4. Verify the package version, package metadata and stock file hashes against the selected upstream pin. If any file differs unexpectedly, stop before patching.
5. Reapply the integration patchers to protected offline copies of the exact source/install tree. Never run a source patcher against `/` or directly against live files.
6. Reinstall/restore the complete R05 rotation set according to [ROTATION-UPDATE-R05.md](ROTATION-UPDATE-R05.md):
   - five files from the verified CI overlay;
   - worker generated by the offline Curator/rotation patchers, not copied from CI.
7. Check the actual installed `app.sh` against the reviewed package/integration version. Preserve any required, proven local behavior; do not copy unexplained differences from an old installation.
8. Verify SHA-256, owner, mode and syntax for every affected file before starting services.
9. Start/restart services in the approved order. Confirm the managed subscription path, active pool, YouTube health, Curator cycle and TV playback.
10. Keep the backup until the complete acceptance checklist has passed.

The package update can alter more than the two known patched files through its package lifecycle scripts. Inspect the package's full file inventory and install scripts, and verify firewall, DNS, LuCI and direct routing after the update.

## 5. Post-update acceptance

- Installed PassWall package version and IPK SHA match the approved candidate.
- Stock upstream source pin and package provenance match the candidate.
- Patched `subscribe.lua` and init script match the reviewed CI overlay exactly.
- The other three CI overlay files are present with expected hashes, modes and ownership.
- Offline-generated Curator worker matches the approved patch output.
- No active subscription, Curator or PassWall lock remains stuck.
- Manual subscription refresh returns zero and does not emit `Failed or timed out`.
- Managed URLTest pool passes the rotation verifier; pool IDs and subscription MD5 are consistent.
- Curator resumes normal cycles; no unexplained process multiplication or resource-floor breach.
- YouTube returns HTTP 204 and the owner confirms TV playback against the [common acceptance criteria](MAINTENANCE-R05.md#6-standard-update-lifecycle).
- Direct traffic, DNS, firewall and management access remain healthy.

Only after all checks pass may the accepted source/package pins be written to `passwall2/upstream.lock` and the runtime inventory.

## 6. Rollback

If patching, package installation or acceptance fails:

1. Stop further updates. Do not try another upstream or patcher on top of a partially updated tree.
2. Restore the backed-up runtime files with metadata preserved.
3. Restore `/etc/config/passwall2` only if the operation changed it, after checking that no concurrent configuration writer is active.
4. If the package payload itself is incompatible, reinstall the preserved original IPK and restore the corresponding package-owned local modifications from backup.
5. Restart PassWall and Curator in the previously recorded service state.
6. Verify the original pool, DNS, direct route, YouTube and TV. Keep failed-update evidence until the cause is understood.

Restoring only `subscribe.lua` and `init.d/passwall2` is not a complete package rollback if the package lifecycle scripts or other files changed. The original IPK and full relevant configuration backup are required.

## 7. Historical integration defects to guard against

- **Native UCI API mismatch:** LuCI's UCI cursor does not provide the assumed `:section()` helper. The accepted adapter uses native named-section creation via `set(package, stable_id, "nodes")`, then sets options with the native API and passes list values as a table. Do not reintroduce the old helper assumption.
- **Subscription/service lock cycle:** the subscription child must close the stock `_sub_rule.lock` before invoking synchronous managed apply. The init script retains the normal subscription-lock wait. A busy PassWall service lock returns explicit status 75; the parent retries only that status, for a bounded period. Do not remove either lock or treat a skipped restart as success.

See [SUBSCRIPTION-ROTATION-R05.md](SUBSCRIPTION-ROTATION-R05.md) for the full lock and transaction contract.
