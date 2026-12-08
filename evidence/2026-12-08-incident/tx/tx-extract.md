# Transaction archive extract (tx-pending, 2026-12-07)

Source file: `/root/incident-20261208/tx-pending.archived-20261207-221956-27108` (95158 bytes, raw not published)

## Fields present in the record
| field | value |
|---|---|
| created | 1796669732 (epoch) = 2026-12-07T21:55:32+03:00 (router local, UTC+3) |
| version | 1 |
| before_hash | `d198cd91fb0ba5f1e4ce5976fa7b11dd78436b98d78d44197ca91088dd7bf65b` |
| after_hash | `a526f01a8710343c64e6c86ccf1869b8ce7ec0d8826a8c56880209a015b023c3` |
| before | full uci config snapshot (passwall2), 44195 chars |
| after | full uci config snapshot (passwall2), 44135 chars |

**Important:** the record contains NO phase / stage field, NO timestamp of last state
transition, NO pid / restart confirmation. The transaction component cannot determine
from the record alone at which stage the tx stopped. (Filename suggests archive time
2026-12-07 22:19:56, ~24 min after `created`.)

## Unified diff before -> after (sanitized)
```diff
--- before
+++ after
@@ -870,5 +870,5 @@
 	option expected '1'
 	option tolerance '10'
-	option fallback_node 'HyEQXLS6'
+	option fallback_node 'aSf315Ku'
 	option urltest_tolerance '200'
 	option urltest_interrupt_exist_connections '1'
@@ -876,7 +876,5 @@
 	option urltest_interval '5m'
 	option urltest_idle_timeout '30m'
-	list urltest_node 'HyEQXLS6'
 	list urltest_node 'aSf315Ku'
-	list urltest_node '4Frb1LVu'
 
 config nodes 'VYZphYA7'
```

## What changed (summary)
- See diff above; sections/options only, all node addresses/UUIDs replaced with placeholders.
