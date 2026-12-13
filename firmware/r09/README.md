# R09 — staged offline development

Baseline: accepted R08 final 49053205381 / 464b4e5d, with live owner-approved
mDNS hotfix documented in Issue #10. Issue #11 defines the full R09 scope.

## P0: mDNS hotfix in image

The GPL-2.0-or-later package init is vendored verbatim from openwrt/packages
commit 093d551675b1119a06ef224d419905e8d6b2af1a,
net/mdns-repeater/files/mdns-repeater.init, Git blob
1726ee512076b84f14dfafdf078a292ade79be9b. The pinned source does not contain
logical lan/wwan interface triggers. The overlay contains only the approved
two trigger calls and explanatory comment. CI verifies the exact delta,
shell syntax and byte equality of the final SquashFS init.

No package/core changes: the P0 image reuses the accepted SDK artifact
49049731311 with explicit provenance and an overlay-only source-diff gate.
The original R08 branch and artifact remain frozen. If the artifact expires,
rebuild the SDK from the pinned sources; never substitute unverified APKs.

This is a P0-only development candidate, NOT a completed or deployable R09
release. Remaining gates: production private restore driver and durable
restore-complete lifecycle; private inventory and firewall merge;
signed firmware OTA verification/preflight; recovery/failure tests; independent
GLM review; actual device acceptance and explicit owner GO. No live operations
are authorized. Existing R08 stays installed.
