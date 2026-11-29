# Static rules / no GeoIP and GeoSite — experimental R0.2 variant

Base: R0.2 f8b779c260ced512212d778989c1da777932bfc8, official PassWall 2 26.11.23-1. Do not merge or install until Minis validates actual rules. No router changes authorized.

Remove only mandatory v2ray-geoip and v2ray-geosite dependencies; retain geoview binary and enable_geoview_ip value, because both stock firewalls gate literal IP preloading on geoview presence. The UI describes this as static IP preload. No changes to the actual firewall, static address lists, subscription filters, Curator or route generators (except the existing R0.2 transport hook). Hide geodata-only UI and stop updater downloads even for existing cron calls. Existing UCI flags are preserved until an explicit installer-approved migration (geoip_update=0, geosite_update=0, update_week_mode disabled for geodata). No automatic deletion or conversion of rules.

## Preflight and acceptance
- Before installation, run read-only preflight.lua alongside static_rules.lua using original UCI and direct_ip. It rejects references even in dormant shunt rules, including geoip:private, geosite:, ext:, rule-set:, rs:. No user rule is silently dropped. Inspect other applications, active Xray JSON, DNS/firewall state, custom rule sources and actual package dependencies as well. This static scan is not a complete runtime proof. If any category is in use, stop and explicitly approve expansion into equivalent literal rules before removal. Do not remove GeoView.
- Compare actual installed UI/package provenance with pinned upstream; preserve all existing local modifications. Compare cold-start generated JSON, nft/ipset members and effective routing before/after on real sanitized config. Keep existing enable_geoview_ip setting. Confirm explicit YouTube domains and CIDRs, default direct route, Xray rollback, Curator, DNS, TV playback. No firewall restart during evidence collection.
- Build an IPK on the matching OpenWrt SDK, verify package dependency metadata and opkg dry runs. Do not use force or autoremove. Keep protected original PassWall and both geodata IPKs and files off router. Ensure Xray is correctly registered. Only remove geodata after independent confirmation that package dependencies and active rules permit it.
- Rollback: restore original geodata packages/files, original PassWall package and local files/UCI, verify DNS/routing/TV. Core R0.2 remains unchanged.
- Measure df before and after; no claimed UBIFS saving without measurement.

CI publishes a source-patch candidate, not an installable IPK. No actual UCI, opkg status or installed UI tree provided in this turn; device acceptance remains blocked. Keep production and develop untouched.
