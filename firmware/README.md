# xv. OpenWrt Edition R08

Approved 2026-12-12: exclude Xray, stock sing-box, Tailscale, GeoIP/GeoSite,
plain dnsmasq, standalone Shadowsocks/SSR, HAProxy, simple-obfs/v2ray-plugin,
Attended Sysupgrade/owut and unnecessary translations **after dependency checks**.
Retain GeoView, full dnsmasq, official base networking, recovery, Russian UI.
Keep rollback firmware/packages off-device. Do not remove anything from the live router.

This branch starts with a **non-deployable Image Builder sizing proof**, using
official packages and the verified B107 binary via FILES. It deliberately omits
PassWall and Curator until their real package sources and dependencies are
reconciled. A sizing proof is NOT a complete R08 distribution.
The final distribution requires package-managed APKs and exact accepted runtime
source, not the sanitized incident worker fixture. The existing R07 inventory
is partial; ask GLM for complete non-secret package/file inventory and a
production-safe Curator source with personal defaults moved into private UCI.
Never commit live configs, credentials or subscription URLs. Do not flash proof.
Release target is pinned 25.12.6 for initial development; replace lock only
after review of a new official stable release.
