# R10.1 flash runbook (live router, R08 line)

Owner-approved procedure for flashing the R10.1 candidate
(`backup/r101-candidate/`, kernel 6.12.122, xvcore B112) onto the live
AX3000T that already runs the custom R08 image (OpenWrt 25.12.6) with the
R09 shunt configuration.

This runbook exists so that the two R08-flash regressions are not repeated.
Any future flash of this router must follow the same rules unless the image
bakes the fixes (see "Requirements for future image lines").

## R08 lessons (why this runbook exists)

1. **IPv6 black hole (2026-12-13).** After the R08 clean flash, RA/DHCPv6
   with a ULA prefix was active on br-lan while wwan has no IPv6 uplink.
   LAN clients (the TV) preferred v6 and hung (YouTube dead). Live fix:
   `dhcp.lan.ra='disabled'`, `dhcp.lan.dhcpv6='disabled'`,
   `network.globals.ula_prefix` and `network.lan.ip6assign` removed.
   The R10/R10.1 image still ships STOCK defaults (v6 server on) plus the
   stock `12_network-generate-ula` first-boot script, so a clean flash
   would re-introduce the bug. Tracked in Issue #11.
2. **mDNS repeater trigger bug.** Fixed and baked into the image
   (`/etc/init.d/mdns-repeater` uses `procd_add_reload_interface_trigger`
   on logical interface names). Verified in the R10.1 candidate artifact.

## Method: config-preserving sysupgrade

Flash R10.1 with a **plain `sysupgrade`** (keep config). Do NOT use
`sysupgrade -n`, do NOT wipe, do NOT restore from an old archive:

- the live router already runs this custom line, so there is nothing to
  migrate away from (unlike the stock-24.10 → R08 transition that required
  a clean flash);
- all custom state lives in /etc (sysupgrade conffiles) and survives:
  - `/etc/config/passwall2` — shunt rules incl. **ipcidr `ip_list`**
    (Youtube, Streaming, JBL_TIDAL, Adult, Lampa, LG_System_Direct,
    LG_Services, Shared), `youtube_leastload` urltest group, node pool,
    JBL soundbar acl_rule;
  - `/etc/config/dhcp` — **v6-off state** (ra/dhcpv6 disabled);
  - `/etc/dnsmasq.conf` — `minis/passwall-dns` block
    (`no-resolv`, `server=127.0.0.1#2003`, 2026-12-18);
  - wireless, firewall, uhttpd, dropbear keys, crontabs, rc.local.

**NOT preserved by sysupgrade (verified on the 2026-12-20 R10.1 flash):**
`/etc/vless-node-curator/` (curator persistent state) is NOT in the
sysupgrade conffiles list and is wiped by any reflash. It MUST be restored
from the pre-flash backup — see the post-flash section.
- with config preservation there is no first-boot window where v6 is
  re-enabled, and no risk of restoring a stale config.

## Pre-flight

1. Offline backup of live state (pattern: `backup/router-pre-r101/`):
   `tar czf /tmp/pre-flash.tgz /etc/config /etc/vless-node-curator
   /etc/dnsmasq.conf /etc/nftables.d /etc/rc.local /etc/crontabs
   /etc/profile.d /etc/hosts /etc/dropbear/authorized_keys` + copy offline.
2. Verify the candidate image sha256 against `size-report.txt` /
   `package-policy.json` from `backup/r101-candidate/`.
3. Record enabled services:
   `ls /etc/rc.d/` — expect S50mdns-repeater, S50uhttpd, S99passwall2,
   S99passwall2_server, S99vless-node-curator.
4. Announce the downtime window (~3 min, whole LAN loses internet).

## Flash

```
scp -O <image>.bin root@192.168.0.250:/tmp/
ssh root@192.168.0.250 'sysupgrade /tmp/<image>.bin'   # keep config
```

Wait for reboot (~3 min), then reconnect via SSH key.

## Post-flash (MANDATORY for R10.1 and older images)

The image first-boot script `98-r10-disable-private-services` removes the
autostart symlinks of mdns-repeater, uhttpd and vless-node-curator
(deliberate: safe pre-restore boot for clean flashes). Restore them:

```
for s in mdns-repeater uhttpd vless-node-curator; do
  /etc/init.d/$s enable && /etc/init.d/$s start
done
```

Then restore the curator persistent state from the pre-flash backup
(verified missing after the 2026-12-20 R10.1 flash):

```
scp -O pre-flash.tgz root@192.168.0.250:/tmp/
ssh root@192.168.0.250 'tar -xzf /tmp/pre-flash.tgz etc/vless-node-curator -C / && chmod 700 /etc/vless-node-curator && /etc/init.d/vless-node-curator restart'
```

Verify `/etc/vless-node-curator/state.tsv` and `last_run` are updating
again after a minute (curator tick).

(passwall2 / passwall2_server are not touched by the script.)

### R10.2 and newer images

R10.2 removes the `98-r10-disable-private-services` first-boot script:

- mdns-repeater, uhttpd and vless-node-curator keep their package-postinst
  autostart links, so a config-preserving reflash boots them automatically —
  the manual enable loop above is NOT needed anymore;
- Curator remains gated by its factory `enabled='0'` UCI default, so a
  config-less clean flash still boots it disabled (safety preserved);
- the Curator package now ships `/lib/upgrade/keep.d/vless-node-curator`,
  so `/etc/vless-node-curator/` (persistent state) is preserved by
  config-preserving sysupgrades performed from an R10.2+ system. NOTE: the
  R10.2 flash itself is the LAST flash that needs the manual state restore
  above, because the running (pre-R10.2) system has no keep.d entry yet.

Note: the stock `12_network-generate-ula` first-boot script may (re)generate
`network.globals.ula_prefix`. With `dhcp.lan.ra/dhcpv6` preserved as
`disabled` the prefix is never announced — harmless, but see the acceptance
check below.

## Acceptance checklist

1. **v6-off guard (R08 regression):** `uci get dhcp.lan.ra` and
   `uci get dhcp.lan.dhcpv6` return `disabled`;
   `ip -6 addr show br-lan` shows only `fe80::` (no ULA / global v6).
2. dnsmasq block `minis/passwall-dns` still present in `/etc/dnsmasq.conf`.
3. passwall2 running; shunt rules present incl. Youtube `ip_list`
   (`uci show passwall2 | grep -c shunt_rules` = 8).
4. Curator alive: service running, `/etc/vless-node-curator/state.tsv`
   intact and updating.
5. AirPlay discovery works (mdns-repeater).
6. TV: YouTube starts; Lampa → JAC → TorrServer chain works.
7. SSH key access works.

## Rollback

`sysupgrade` the previous verified image (R08/R10 candidate from
`backup/`) with config preservation, then repeat the post-flash
re-enable step. Same checks.

## Requirements for future image lines (R11+)

So that clean flashes become safe regardless of procedure:

1. **Bake v6-off defaults** into the image FILES overlay (uci-defaults):
   `dhcp.lan.ra='disabled'`, `dhcp.lan.dhcpv6='disabled'`, drop
   `network.globals.ula_prefix` / `network.lan.ip6assign`. Tracked in
   Issue #11; R10/R10.1 do NOT include this yet.
2. Keep the mDNS init fix baked (already in since the R08 rework).
3. Keep `98-*-disable-private-services` only together with a runbook
   step that re-enables the services after any flash.
