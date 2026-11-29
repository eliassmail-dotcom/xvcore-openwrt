# Integration candidate — do not install on the production router yet

Use together with core artifact from sing-box/platform/openwrt-xvcore:
https://github.com/eliassmail-dotcom/sing-box/actions/runs/46286795042/artifacts/15320292853

The integration artifact contains a patched generator based on official PassWall 2 tag 26.11.23-1, LuCI/UCI overlay, and an offline Curator patch tool. It is not an IPK or an approved installer. No changes to firewall, subscription policy, speed algorithms, or existing UCI are automatically performed. Preserve original Xray.

Minis: on a workstation, save private copies of actual installed Curator files and original PassWall config and files; run scripts/patch-curator.py on an offline staging root (never /); inspect diff and syntax. Do not overwrite real config or silently omit unsupported transport fields. Check actual disk use and core size, free RAM, independent access and rollback prior to testing. Configure a temporary SOCKS probe only, compare it against Xray. Confirm TLS FinalMask, root lx.sniff_guard, packet mark 255, correct leaf and actual kernel process. Then plan controlled migration of the existing pool (_balancing -> _urltest, type sing-box and existing eligible nodes) and keep Xray for rollback. The Curator fallback_node stays as metadata for membership tracking; URLTest is not Xray leastLoad and needs behavior testing.

No live router access here; do not mark production-ready until real acceptance. XHTTP import, unsupported mask combinations, ML-DSA and the full original subscription inventory require further work. Do not enable xvcore.enabled until tested.
