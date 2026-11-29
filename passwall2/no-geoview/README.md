# PassWall 2 without geoview — blocked installation candidate

Base: official 26.11.23-1 / 8900ebcb1daeffce1aabe069b6b5af96901e5ffc. OpenWrt 24.10.7, ARM64, IPK. Source-only variant, PKG_RELEASE 2. No router installation authorization. No package built or installed by this patch workflow.

## Audit and stop condition

- Makefile: remove only mandatory +geoview; retain v2ray-geoip and v2ray-geosite.
- Controller and dedicated Geo View form/template: remove page and query handler only.
- shunt_options.lua: hide only geoview preload control. Keep route rules/address list editing, GeoIP/GeoSite syntax, Rule Manage.
- com.order: hide geoview in App Update/path controls; retain registry for optional runtime discovery.
- utils.sh:get_geoip reads cached output or extracts GeoIP via geoview. Missing binary returns empty. Both firewall scripts call it for direct_ip geoip: entries regardless of flag.
- Both firewall scripts: gen_shunt_list disables all preload if binary absent; enable_geoview_ip=1 gates even static IPv4/IPv6 entries, not just geo expansion. Thus removal can alter effective routing even with no GeoIP tokens.
- util_sing-box.lua: converts geoip.dat/geosite.dat to SRS via geoview; missing binary prevents conversion; existing cache is not a guarantee across restart/update.
- rule_update.lua downloads and validates geodata independently of geoview. Preserve it, geodata, Xray, Curator, config, firewall and existing local modifications.
- No runtime, default config, user UCI, firewall or data changes in the patch. No automatic migration or disable of enable_geoview_ip.

## Required installer evidence (read-only first)

1. Run `lua /tmp/no-geoview/preflight.lua` with its check.lua adjacent, on the original configuration and binary present. This intentionally checks ALL shunts (including dormant) and mapped geo rules, plus direct_ip. BLOCK (exit 2) means stop, no uninstall or flag changes. It is conservative, not proof of actual route use. Report which active TCP/UDP/ACL shunt uses the flag locally, redact values. Do not upload actual subscription/UUID/keys.
2. Compare actual installed UI files and source patch contexts; verify actual package provenance. The sanitized handoff only includes differing files, not original config and not all touched UI files. Do not overwrite local runtime files by using a clean package blindly.
3. In isolated staging on matching 24.10.7 SDK/device copy, compare generated Xray JSON, DNS, nft/ipset sets and routing before/after with actual config and cold cache, including flag=1. Test R0.1 generator and future sing-box GeoIP/GeoSite dependencies. Any rule change => stop.
4. If all checks pass, build IPK from patched source with preserved installed differences. Save original IPK, geoview IPK, backup UCI, files and independent access. Verify package metadata dependency list and `opkg --noaction install /tmp/luci-app-passwall2_26.11.23-r2_all.ipk`, then removal simulation after candidate dependency metadata is staged. Never use --force-depends, --autoremove, --force-removal-of-dependent-packages; preserve both geodata packages, Xray and Curator. Package operations may restart services; production installation needs separate authorization.
5. Rollback: reinstall original geoview and original PassWall IPKs (explicit downgrade if required), restore exact backup of local modified files/config, validate service and routes from independent admin session. No router changes yet.

Expected maximum logical saving from geoview alone is ~5.8 MiB as reported by installer; UBIFS compressed actual free space will be less/variable. Source patch size is not installed package size. Measure df before/after only after approval.

CI tests source patch scope, Lua syntax, mocked stock firewall generation and R0.1 patch compatibility. No real active UCI is supplied, so actual config comparison, opkg dry-run, SDK IPK and installation are blocked/not demonstrated. Never label artifact production-ready.
