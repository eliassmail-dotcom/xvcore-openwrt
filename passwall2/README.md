# PassWall 2 upstream integration

Use clean official source at the verified pins in upstream.lock, not the sanitized handoff tree. Track upstream deliberately; no automatic runtime updates. Apply narrowly scoped xv. Core integration patches; check patch applicability and transport schema at every update. Do not wholesale replace source files with installed copies.

## Inventory comparison (2026-11-29)
The handoff comparison reports 77 SHA-256 matches, 27 differences and two absent uci-defaults for the 2026-11-29 package snapshot 26.11.23-r1 versus official commit 47d9e284. It does not prove package provenance or authorship of differences. The archive sanitizes both installed and upstream files, and not every installed file is available as bytes. Official commit and key functional differences independently confirmed via GitHub:
- nftables.sh: upstream has batch cleanup, installed has older per-rule cleanup plus four explicit PSW2_TS_BYPASS rules for tailscale0 (not in selected upstream).
- iptables.sh: upstream batch cleanup vs installed per-rule cleanup.
- util_sing-box.lua: upstream add_ech_dns and resolver fixes; installed uses earlier ech_domain tracking.
- api.lua and LuCI global/other: upstream transparent-proxy capability helper; installed uses lsmod checks.
- Many LuCI templates differ only in copyright attribution; JS appears minified. Do not carry these differences forward.
- subscribe.lua, app.sh, util_xray.lua reported identical in handoff comparison. Official subscribe.lua imports fm, and official util_sing-box.lua does not consume finalmask. Confirmed against official source.

Preserve Tailscale bypass behavior via stock configuration if feasible, otherwise a separate narrowly scoped patch. Preserve current router config, test direct access independently, and test actual firewall before any switch. No blanket preservation of old cleanup/ECH/UI variants. Do not attribute changes to the operator without proof. If exact installed package provenance is needed, have installer compare pristine installed bytes and package build metadata against upstream history.

## Update process
Choose a tested upstream commit, verify provenance, apply patches, validate config schema with pinned core, exercise subscription import and Curator transactions, package, and perform router acceptance/rollback checks. Pin the accepted combination. Never upgrade router automatically just because upstream changes.

## Stable release selection (2026-11-29)
Use official tag 26.11.23-1 (8900ebcb1daeffce1aabe069b6b5af96901e5ffc, published 2026-11-24), not the moving main branch (47d9e284, six commits ahead). Official README supports OpenWrt >=21.02; IPK exists for this release. The 2026-11-29 comparison recorded package revision 26.11.23-r1. The operator has since confirmed that R05 was deployed over IPK revision 26.11.23-r2; that is the current live package state recorded below. The comparison above was against main, not release tag: redo byte-level comparison against the tag before attributing differences. Verified release subscribe.lua retains finalmask and util_sing-box.lua does not consume it; no PSW2_TS_BYPASS marker in release nftables.sh. Build against OpenWrt 24.10.7 mediatek/filogic SDK and target aarch64_cortex-a53, IPK/opkg; no firmware upgrade. Validate dependency availability, kernel module ABI and actual router behavior. The package feed SHA is a candidate, not a proven release build pin. Select latest compatible stable release at integration/update time and pin it after tests; never move production automatically.


## Live package state after R05 (2026-12-01)

The operator confirms that R05 was deployed while `luci-app-passwall2 26.11.23-r2` was installed, and that remains the live package revision. The older `26.11.23-r1` value in the 2026-11-29 comparison and previous `upstream.lock` was stale by the time R05 was deployed; it is not the package revision used for R05. The upstream source tag remains `26.11.23-1`; package revision and upstream tag are different identifiers.

The router also retains `xray-core 26.11.9-r1` as an installed but inactive package. PassWall 2 currently uses `/usr/bin/xvcore`; do not automatically remove or upgrade the Xray package during routine maintenance. Treat any cleanup as a separate reviewed package-hygiene task.
