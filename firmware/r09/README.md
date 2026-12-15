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

## P0: IPv4-only LAN defaults (field regression)

Derive /etc/config/dhcp from the actual stock package-produced rootfs, change
only the named LAN DHCP section (RA and DHCPv6 disabled, remove stale RA flags
and SLAAC option), and verify byte equality in the final SquashFS. Upstream
OpenWrt v25.12.6 odhcpd.defaults can set RA/DHCPv6 to server on first boot;
the late 99-r09-lan-ipv4-only uci-defaults guard reapplies the policy. Full
restore must separately call/verify this policy before activating networking
and private-dependent services (P0.3–P0.5, not implemented by this candidate).
No kernel IPv6 disablement or changes to other DHCP interfaces. Target RA
packet/route and client data-path verification remain mandatory.

## P0.3 input validation (incremental, not production restore)

`validate-payload.sh` validates an already staged directory against exactly 30
reviewed private files (16 configs, 8 Curator durable files, 6 private files).
It requires an externally trusted local SHA-256 of the canonical manifest,
root-only staging permissions, rejects extra/missing paths, symlinks, hardlinks,
nonregular files, and verifies all content hashes. No file values are logged.
The staging producer, safe archive handling, actual transaction integration,
configuration validation/merge, service driver and reboot recovery are still
required. This script alone never authorizes or performs restoration.

Private archive transport v1: pack a validated local staging directory and
unpack into a new root-owned /tmp staging directory via a bounded, ordered
binary stream (not tar extraction). Only the exact policy paths can be created;
manifest digest must come from the trusted local backup, not the stream.
Limit: 8 MiB aggregate file bytes, preflight at least 59 MiB MemAvailable and
9 MiB free /tmp. No encryption is provided by this framing: store the archive
locally under the owner's protected storage and transfer only via secure SSH.
Invalid input removes only the newly created staging directory. This is not a
live backup/restore or firmware installation command.

## P0.3 staging and firewall merge (batch B)

The approved R08 firewall delta is validated semantically against the stock
R09 /rom firewall. Only the wwan zone membership, approved masquerade exception,
four named rules and exact duplicate LAN-to-WAN forwarding are handled;
package-managed PassWall includes are not imported. Any unknown change,
ambiguous match or widened rule aborts. The original source is unchanged.
Both config and delta directories are isolated; refuse live UCI changes
because libuci retains its standard delta path. Use the same LAN IPv4-only
policy script in staging and boot. Wireless is copied as-is (both SAE sections
already have OCV disabled); r07-tx-stage is preserved verbatim. Actual fw4
nft check must run before firewall reload in the transaction driver, followed
by real path checks. Host policy fixtures do not prove native target UCI or
fw4 integration. Restore execution remains gated pending batch C and D.

## Batch C1: durable transaction foundation

The existing R08 engine/watchdog retain the original fixture profile. R09
adds an exact ordered 23-entry plan (30 files including the dedicated
8-file state tree), private persistent path /etc/xvcore-r09/restore/txn,
independent before/payload seals, aggregate resource preflight, durable
per-file intent/completion, boot-ID-aware expiration and explicit recovery.
Rollback revokes the startup permit and stops new services before restoring
verified before files. Old driver compatibility is maintained for R08.
Host tests simulate partial writes, old boot identity and idempotent recovery;
physical power interruption, production services and boot integration remain
open. No production restore is permitted by this intermediate image.

## Batch C2: production restore lifecycle

The one-shot restore controller uses the existing sealed transaction engine,
checks SSH bootstrap continuity and aggregate peak overlay before mutation,
and starts a detached worker so network reload does not abort migration.
Private service startup is admitted only by a current-boot restore-verified
record and ordered activation phase, or an accepted persistent receipt.
Early S12 recovery rolls back incomplete transactions before normal startup;
no automatic firmware/NAND operations. An accepted restore clears local
transaction copies only after a durable receipt; a failed/rolled-back
transaction requires explicit cleanup. The permanent IPv4-only helper is
reused before network activation. Network readiness requires distinct actual
LAN/WWAN devices, IPv4 addresses and WWAN default route. Runtime checks
include R07 topology/pool, HTTPS file identity and handshake, IGMP membership,
DNS, and YouTube HTTP; independent actual certificate fingerprint, cross-network
mDNS and client path verification remain target gates. This is still an offline
candidate until fault-injection and target acceptance, not a flash authorization.

## Batch D: capture, native UCI and fault-injection gates

Local capture uses nonblocking Curator/PassWall/subscription writer locks,
rejects pending transaction/UCI deltas, double-hashes the exact source
under the locks, and writes private 0700/0600 staging only. The SSH bootstrap
stream contains only authorized_keys and both original host keys. Both
streams must remain in protected local storage; no GitHub uploads. The host
CI builds pinned native libuci/libubox, exercises the actual Lua adapter,
checks idempotent merge/conflict and staged IPv4-only settings. Fixture-only
SIGKILL hooks cover each file intent, temp-copy, replacement, completion and
service checkpoint; recovery must reproduce every before file. Metrics
record peak persistent transaction size and minimum free/RAM. Cleanup after
acceptance atomically retires the transaction before deleting private copies.
Target physical power interruption and actual network data path remain
independent acceptance gates, not inferred from host fixtures.

Additional native isolation: pin both confdir and conf2dir (-c/-C or native
set_conf2dir), plus separate delta dir, refuse CLI/RPCD live deltas. A
private fw4 module copy replaces the exact cursor constructor for staged
render with a sentinel; nft -c checks the rendered rules without applying
anything. Repeat fw4 check before live activation. Target native fw4 check
must be exercised independently. Host fault harness kills pinned libuci at
its actual commit rename boundary before/after; original staging input is
untouched, incomplete derivative has no manifest. Bootstrap tar file list
is tested, and rootfs is scanned for SSH state, private restore state and
unchanged stock shadow (shadow contents never published).

Restore also checks exact target board/release and compares the two board-specific
UCI packages (ubootenv/ubihealthd) against fresh target semantics before writing;
no bootloader/NAND operations. The source contract, target/profile and derived
SHA are sealed with the journal. Rollback may replace newly created Curator
state after all writers have stopped; unknown UCI deltas fail closed. No-op
rollback does not reload services when no mutation occurred. Accepted receipt
is finalized only after revalidating the independent transaction seal.

## Native UCI commit correction and complete IPv4-only policy

Pinned libuci 66127cd7 CLI -P enables NOCOMMIT; use -t with -c/-C
for actual staging commits. Verify the raw DHCP and network files after
removing staging deltas and before producing the derived manifest. The same
late first-boot guard and restore policy disable LAN RA/DHCPv6, remove stale
RA flags/SLAAC plus network.globals.ula_prefix and network.lan.ip6assign.
Network is generated by OpenWrt config_generate, so do not substitute a
hard-coded board network config in SquashFS. Apply policy after generation,
before normal network service start; other interfaces and settings unchanged.
Native tests cover both files and actual SIGKILL before/after commit rename.

## P0.6 review gate

The start-new driver intentionally checks both the shared lan-ipv4-only
--verify (effective and raw-file policy) and its local ipv4_policy predicate
as defense in depth; do not remove either without equivalent test coverage.
The target-applets probe validates actual timeout/pidof semantics on the
AX3000T without touching configuration or stopping production services.
See P0.6-CHECKLIST.md for offline vs separately authorized target acceptance.

## ImageBuilder ABI parser backport (C2 regression)

The pinned 25.12.6 ImageBuilder can misparse an APK query result with multiple
tags on a single line, passing openwrt:section into the package solver.
Observed failure run 49495469405, job 152372413684, before any image produced.
Backport exactly OpenWrt 5f889eaacd901ee74a44da07a28abfb6fbbbbf87 after verifying
the original archive SHA256; assert exact original macro and test the patched
GNU make expansion on multi-tag lines, including no ABI tag. No package policy,
SDK, core, release or package verification changes. All existing checks remain.
