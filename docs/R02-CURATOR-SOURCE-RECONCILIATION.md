# R0.2 Curator source reconciliation

the operator provided the current worker file. The original source in router-handoff.zip has SHA-256 6b079b068550cbd503560412a8786616207151b0b097d5e172e32ac59b96c067. The current worker SHA-256 is 4aba9c873ec291c05b8d19741ae38493e4ed862fb82829d6d0275f55ee23733d.

Local byte comparison: exactly two changed lines, both due to redaction of default TV MAC and upstream gateway. Restoring those two placeholders in the current file yields the exact original hash. No operational code difference. Do not publish the live file or the actual address values.

The existing R0.2 installed-source.patch (SHA-256 b022e8708c8e409b87f933b09fbafd1658423086c6268a387e98a43be67f5859) applied without errors to an offline copy containing the current worker and the other four original files. BusyBox ash -n passed for worker/current-node/reset. Both current defaults were preserved; patched worker SHA-256 6d75bd04fddd1ee5770a37974ac8a7c4e5b5d68afa94c97121b77eb0bb50dfe0. No source patch changes required. Only correct the worker checksum in INSTALLED-SOURCE-SHA256SUMS for this exact device snapshot; never bypass checksum checks for future differences. Other four checksums are unchanged and must still be verified on device. No full live file or private addresses committed.

the operator reported successful isolated SOCKS HTTP 204 for one VLESS node, approximately 3 s startup, VmHWM 48.1 MiB, minimum sampled MemAvailable 47.7 MiB, flash free 21.8 MiB, Xray remained active. Packet path and DNS not independently verified; throughput, TV playback, two concurrent xvcore processes, transaction and rollback tests still pending. Do not assume these results establish production readiness. No router changes from this reconciliation.
