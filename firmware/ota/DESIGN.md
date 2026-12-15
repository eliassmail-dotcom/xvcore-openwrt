# P1.1 firmware OTA contract (approved design, batch A)

P0 baseline: 715463d0813111d8f029ceeb9dbc48001255d637,
run 49340700296, image SHA256 843a94a7cd9d1f348268e23f932113de6e1afbf5125ab1fa4f1b4b3e4fcc622b.
Offline acceptance only; do not publish or install this image.

## Trust and bootstrap
Use the existing usign Ed25519 tool with explicit pinned public key.
First OTA-capable image must bake verifier and production public key into
SquashFS, invoked via /rom paths; no overlay trust or TOFU. Install that
first image through separately authorized, offline verified bootstrap.
R08/P0 cannot bootstrap via OTA. Choose offline owner-controlled signing;
production secret key never enters CI, repository, bucket, logs or artifact.
CI uses ephemeral test keys only. No production trust root yet enrolled;
absence is a hard stop, not a fallback. Key rotation is a separate procedure.

## Wire v1
Single canonical JSON envelope, exact ordered keys manifest_b64 then
signature_b64, compact ASCII JSON and one terminal LF; canonical base64.
Maximum 8192 bytes envelope, 4096 bytes decoded manifest, 512 bytes signature.
Manifest is fixed ordered ASCII key=value lines with terminal LF. The
schema is defined in manifest.py, every value is a nonempty ASCII token.
Sign exact bytes before parsing, no reserialization before verification.
Unknown/duplicate/reordered fields, unknown schema and ambiguous encoding
fail closed, even when validly signed. Test channel/candidate distinct
from production/approved. The host tooling validates structure; it does
not independently confer production authorization.

Build identity assigned before build: release ID plus full source commit.
Image digest/size assigned only after final image build. Immutable image
key derived from release ID, sequence and full SHA256. No free-form URL,
shell fragments or path traversal. Hardcoded HTTPS origin/base path will
be enrolled before P1.2; no redirects. Source build list explicitly binds
compatibility; board/profile/target/bootloader/layout/restore schema are
also checked locally. Layout ID is a proposed contract label, not evidence
of measured NAND geometry. Device validation is required in B/P1.3.

## State
Root-only /etc/xvcore-ota (0700), state 0600, atomic rename + sync.
Explicit carry-through via validated bootstrap archive, not reliance on
default sysupgrade backup (R09 uses -f). Keep separate from exact 30-file
restore scope; add sentinel regression that restore cannot overwrite it.
High-water sequence + manifest digest; equal identical idempotent, equal
different/lower rejected, missing/corrupt enrolled state blocks. Installed
immutable floor cannot decrease. Persist across authorized firmware update;
emergency wired rollback preserves highest observed state. No hardware
anti-rollback/freeze guarantees. State and compatibility tests in B/C.

## Delivery
A: strict host schema, exact-byte envelope, offline tool and real usign
negative tests. B: immutable target verifier and local compatibility.
C: durable state and interruption/regression tests. D: image integration
and review. P1.2 separate immutable router namespace and single-object
latest commit after read-back. No iOS changes, no live router operations.

## Batch C implementation

The immutable check command accepts a local envelope and optionally a local
image; verifies signed metadata/compatibility before state access, and exact
image length/SHA before state mutation when image supplied. No download or
sysupgrade in this command. P1.1 initially allowed metadata-only advance; superseded by P1.3 A below. The
state file is exactly R09-OTA-STATE-1, sequence, manifest SHA256. A dedicated
root-owned lock serializes updates; atomic replacement and sync, missing or
corrupt enrolled state fails closed. The offline bootstrap-state host command
requires an approved signed envelope, image and pinned public key, and creates
an exclusive 0600 state file; no automatic recovery/reset of lost state.
The authorized sysupgrade bootstrap archive must explicitly carry this state
(P1.3). P0 restore plan stays identical; sentinel and forbidden-plan/payload
cases prove the private restore does not touch the OTA state.

## Batch D candidate image

Embed the verifier and its modules as SquashFS files, invoked using /rom paths.
Candidate identity is R09-<full source commit> 0 candidate. The trust directory
contains NOT_ENROLLED only, never CI-generated test keys or private keys. Both
lack of enrolled trust and candidate identity independently block authorization.
Production enrollment requires a reviewed public-key fingerprint and assigned
sequence before the first offline verified trusted image; no private key in CI.
The host bootstrap-state command does not create device trust or permit OTA.
See P1.1-CHECKLIST.md for remaining enrollment and target gates.

## P1.3 A clarification (approved design)
Discovery calls verify only, followed by state --inspect (read-only lock;
lock must be created during trusted bootstrap). check now requires an image
argument; the preparation controller invokes it once after full download and
fresh latest comparison. No metadata-only advance. Discovered vs verified
are distinct; reboot loses tmpfs preparation but not high-water. Candidate
images remain NOT_ENROLLED. P1.3 A has no sysupgrade or backup/restore action.
Existing curl and ca-bundle are required by package policy; use immutable
/rom CA bundle, TLS validation, no redirect/proxy/curlrc, bounded time and
streamed tmpfs bytes with RAM reserve, no second image copy. Host real loopback TLS fixtures cover trusted chain, untrusted CA, wrong
hostname, expired certificate, redirect and oversized body. Actual target
curl options/CA/clock and tmpfs behavior are separate acceptance checks.
B requires fresh read-only R09 capture inventory (including rollback-shunt,
rc.local, cron, other changed durable files), no automatic allowlist expansion.
Exact sysupgrade -f verified bootstrap archive (explicit config carrier,
not the ordinary backup list; -f is NOT -n), never -F; -T required. Hash
bootstrap again immediately before dispatch. Include image and all concurrent
copies in RAM/tmpfs budget and verify actual carrier capacity. If full transfer
unsafe, use minimal SSH/state bootstrap and owner local restore, gated services.
C owner confirmation TTL 600 seconds monotonic, boot/session/manifest/image/
backup-bound, expire and invalidate on drift; no automatic retry/flash.
C3 cloud enrollment and owner on-device GO remain separate blockers.

Preparation wraps each complete fetch process group in timeout -k 5 190
in addition to curl's own 180s deadline; all fetch FIFO/status files live
under the private per-job work directory. A later lock holder removes only
private stale work directories. Actual target timeout semantics remain in
P0.6/P1.3 device checks. No unbounded FIFO wait or background update daemon.
