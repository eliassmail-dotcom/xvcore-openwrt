# xv. OpenWrt Edition R08

Approved 2026-12-12 (R10.1 repin 2026-12-20). Build target: official OpenWrt 25.12.7, mediatek/filogic,
Xiaomi AX3000T stock bootloader/layout. OpenWrt 26 is a later migration target
only after an official stable release and a separate compatibility review.

## Approved package policy

Exclude Xray, stock sing-box, Tailscale, GeoIP/GeoSite, plain dnsmasq,
standalone Shadowsocks/SSR, HAProxy, simple-obfs/V2Ray-plugin,
Attended Sysupgrade/owut and unnecessary translations after dependency checks.
Retain GeoView, dnsmasq-full, official base networking, recovery and Russian UI.
Keep rollback firmware and private configuration off-device. Never remove
packages or modify UCI on the live router during this build.

The approved image explicitly retains:
- `mdns-repeater` for the production AirPlay discovery bridge between
  `br-lan` and `phy1-sta0`;
- `luci-ssl` for HTTPS LuCI, including its `px5g-mbedtls`,
  `libustream-mbedtls` and package-manager dependencies;
- `iwinfo` and the LuCI status dependencies for wireless status;
- `curl` plus the default `ca-bundle` for subscription HTTPS/TLS;
- `wpad-basic-mbedtls` (SAE/WPA3) and the nftables modules used by PassWall:
  `kmod-nft-core`, `kmod-nft-fib`, `kmod-nft-nat`, `kmod-nft-offload`,
  `kmod-nft-socket` and `kmod-nft-tproxy`.

The package-policy manifest separately gates the transitive HTTPS/Wi-Fi
dependencies in the resolved package list and the final SquashFS APK database.

The sanitized Curator factory config is also not the live config: the private
`/etc/config/vless-node-curator` must be restored as an `F` replacement (not a
snapshot-only `S` entry), together with the private state tree. Keep the payload
off GitHub. The first-boot guard keeps Curator disabled until this restore is
complete; then explicitly enable/start it.

The stock `mdns_repeater` config is only a package default and must NOT
replace the private live config. During migration, restore the backed-up
`/etc/config/mdns_repeater` (the approved interface pair is
`br-lan` ↔ `phy1-sta0`), then explicitly enable/start
`/etc/init.d/mdns-repeater`. Validate AirPlay discovery and playback on the
TV and soundbar after the bridge is active.

HTTPS administration is also a preserved live function. Restore the private
`/etc/config/uhttpd`, `/etc/uhttpd.crt` and `/etc/uhttpd.key` from the
off-device backup; the live config uses HTTPS on `0.0.0.0:443` and EC
certificate defaults. Never place the certificate private key in GitHub or
the firmware image. The migration plan snapshots the existing firewall file
but does not blindly replace the 25.12 firewall4 defaults with the old 24.10
file. Reapply the reviewed `Admin` rule from the private backup as a
rule-level merge: first-router source network `192.168.1.0/24`, TCP ports
`22, 80, 443`. Verify HTTPS LuCI and SSH/HTTP(S) reachability from the first
router after migration. Keep the exact source-zone/interface from the live
rule; do not infer or broaden it.

## Verified inputs

- Image Builder and SDK archives are SHA-256 pinned in `package-policy.json`.
- Core source lock points to B107 narrow no-UPX, source `bf88207`, exact binary
  SHA-256 `09283e62dcdfe99ae7ed4d0d10a0d69fa0344fc0311192b70db0a5d47cfee1c0`.
- PassWall2 26.12.1 source is pinned to commit
  `73964c0cc6e7adddfa96a728515c5a7eb936dd0c`; DNS, subscription, rotation,
  R06 firewall and node-compatibility gates are run in CI.
- Curator R07 production sources are pinned to
  `9347872c0f423e48e745c5ce311df3f56ea24f8a`. All 15 source files are
  vendored and checked against the published SHA-256 manifest. The package
  factory config is disabled; private MAC, gateway, filters, credentials and
  runtime state are not included. The service is not enabled at image build.

## Build evidence

Official Image Builder sizing proof #38 completed PASS (run
`49033044498`, source commit `2ef1a397`):
- sysupgrade image: 18,882,848 bytes (SHA-256
  `9b536960a5a4bb10d950fb7d26cd1be2a79e7371a9bc2041aafdc0804c74968a`);
- kernel payload: 4,351,800 bytes;
- SquashFS root payload: 14,522,368 bytes (115 LEB);
- 194 resolved base packages; all 21 `required_base` packages present,
  including `curl` and the default `ca-bundle`;
- mDNS, HTTPS LuCI, EC certificate defaults and Wi-Fi status dependencies
  present; `iwinfo` executable is in the rootfs;
- first-boot guard verified in SquashFS: mDNS, uhttpd and Curator auto-start
  links are removed before their services can start;
- no private uhttpd certificate/key is embedded in the image;
- B107 hash extracted from SquashFS matches the source lock.

This proof deliberately omits PassWall and Curator APKs and is NOT a deployable
R08 firmware. The target SDK workflow is building real APK candidates. The
final image gate must include all packages in `required_final`, verify package
signatures, ownership/modes, factory configuration, rootfs and UBI sizing.

## UBI and overlay budget — provisional

GLM's read-only live geometry: 624 PEB total, 19 reserved, 605 allocatable,
LEB 126,976 bytes. Current rootfs/rootfs_data use 38+561=599 LEB, leaving
6 unallocated. The 14,522,368-byte proof rootfs rounds to 115 LEB. Preserving
the 6-LEB reserve implies 484 LEB (58.61 MiB; 61,456,384 bytes) for rootfs_data
before restoring private configuration. This must be confirmed against the actual sysupgrade
UBI volume sizing.

B107 no-UPX is 28,442,750 bytes (27.1 MiB). If Core OTA replaces the SquashFS
binary with an overlay copy, the provisional remaining space after that copy
is about 31.5 MiB before private restore, or 21.5 MiB above the mandatory
10 MiB floor. This is only a capacity calculation; GLM must confirm the actual
update method, private backup size, package metadata and post-restore margin.

## Release gate

No flash, sysupgrade, package installation, UCI change or service restart on
the live router is authorized. The final image remains non-deployable until:
1. all real APKs compile and a complete Image Builder image passes;
2. package/signature/manifest and UBI size checks pass;
3. GLM completes B107 runtime compatibility and resource gates;
4. selective private configuration restore and full rollback are independently
   verified, including private Curator config/state, mDNS/AirPlay, HTTPS certificate/config and the reviewed
   first-router Admin firewall rule, with at least 10 MiB overlay free at every
   persistent-write stage;
5. the owner gives a separate GO for device migration.
