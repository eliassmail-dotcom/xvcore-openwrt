# Dedicated VLESS router core candidate

No changes to GeoView, firmware, routing lists, firewall, subscription selection, or Curator policy. Original R0.1 core lock remains valid only for R0.1. This branch fixes the final-config IP Race/detour incompatibility; dedicated core packaging must receive its own lock once CI produces the artifact.

The handoff confirms VLESS, transparent REDIRECT/TPROXY, SOCKS probes, three-node balancing, DNS and mark 255. It explicitly excludes actual user UCI and subscription. The dedicated registry therefore supports VLESS outbound only plus SOCKS/HTTP/direct/block, selector/URLTest and needed local inbounds, DNS transports and SRS support. Reject unknown protocol types; no silent fallback. QUIC is retained for VLESS transport/XHTTP and DNS, not standalone Hysteria/TUIC/MASQUE.

The final-config adapter translates only the stock marked direct carrier into the equivalent marked socket for IP Race. Non-stock detours are rejected instead of silently changing the route.

Before installation, Minis must privately inventory actual node transports and parameter presence, compare actual generated JSON and run candidate check on device; no credentials are to be uploaded. XHTTP import in R0.1 and unsupported FinalMask/ML-DSA cases remain limitations. Do not install if existing active route is incompatible. Check actual overlay consumption with 10 MiB reserve and native runtime memory, keep verified Xray rollback, avoid automatic package removal. No production install by CI.
