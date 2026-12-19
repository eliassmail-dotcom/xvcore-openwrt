# xv. OpenWrt Edition R10

Approved 2026-12-19. R10 = the approved R08 image recipe with the transport
core pin advanced from B107 to B112. No other package-policy, feed or layout
change.

## What changes from R08

- Transport core: B107 narrow no-UPX (`bf88207`, binary SHA-256
  `09283e62dcdfe99ae7ed4d0d10a0d69fa0344fc0311192b70db0a5d47cfee1c0`,
  28,442,750 bytes) -> B112 narrow no-UPX (`08d8b23`, binary SHA-256
  `3a814733b137fc7c8e945afc20c62b8689724200c227aea4156c6f1694df847b`,
  28,508,286 bytes).
- `xvcore` APK: `1.14.8-r107` -> `1.14.8-r112`.
- B112 is the exact binary the live router already runs since 2026-12-19
  (installed from the same verified artifact and accepted after an 8-hour
  watch), so R10 realigns the firmware with the accepted live state rather
  than introducing a new core.
- PassWall2 `26.12.1-1`, Curator R07 (`2.6.2`), package policy, feed pins and
  baked UCI defaults: unchanged from R08.

## Provenance

- Core artifact: `eliassmail-dotcom/sing-box` run `50418458183`, artifact
  `xvcore-r08-b112-narrow-no-upx` (id `17279184979`), ZIP SHA-256
  `c6a8f2d5b2878726a976b63a3ae1eb4ed93c5930086a8f227a2956f4a4f75c1e`.
- Built from `CORE_SOURCE_SHA` `08d8b23e1d39e6070cec37c5791d12766f64eeca`
  (B112 core line, green gate "B112 core regression and WireGuard recovery",
  run `50244349790`); source baseline `82ba3e12` (B105 reviewed source).
- Packaging workflow commit `cd2c2a0555fac75e616c6603d93ceabc7c2c0d29` on
  branch `build/openwrt-r08-b112-narrow-no-upx`.
- `core/source.lock` pins the same values; `scripts/verify-core.py` validates
  the ZIP against that lock.

## Status

NON-DEPLOYABLE until R10 CI is green and the owner gives GO. Flashing R10 is
a separate decision from building it: the live router already runs B112 from
the same verified artifact, so there is no live-state urgency.
