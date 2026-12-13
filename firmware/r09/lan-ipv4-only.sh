#!/bin/sh
# R09: LAN has no working IPv6 uplink. Also callable after private restore.
# Runs after upstream odhcpd.defaults (which may enable RA on static LAN).
set -eu
# Staging uses explicit isolated config and delta directories. No live UCI writes.
verify_only=0
if [ "$#" -eq 0 ]; then
    uc() { command uci "$@"; }
elif [ "$#" -eq 1 ] && [ "$1" = --verify ]; then
    verify_only=1
    uc() { command uci "$@"; }
elif [ "$#" -eq 3 ] && [ "$1" = --staging ]; then
    UCI_CONFIG_DIR=$2; UCI_SAVE_DIR=$3
    case "$UCI_CONFIG_DIR:$UCI_SAVE_DIR" in /tmp/xvcore-r09-stage-*/etc/config:/tmp/xvcore-r09-stage-*/delta) ;; *) exit 64;; esac
    base=${UCI_CONFIG_DIR%/etc/config}
    [ "$UCI_SAVE_DIR" = "$base/delta" ] && [ -d "$UCI_CONFIG_DIR" ] && [ -d "$UCI_SAVE_DIR" ] || exit 64
    if [ -d /etc/config ]; then changes=$(uci changes) || exit 65; [ -z "$changes" ] || exit 65; fi
    for p in /tmp/.uci/* /tmp/run/rpcd/uci-*/*; do [ ! -e "$p" ] || [ ! -s "$p" ] || exit 65; done
    uc() { command uci -c "$UCI_CONFIG_DIR" -C "$UCI_CONFIG_DIR" -P "$UCI_SAVE_DIR" "$@"; }
else exit 64; fi
[ "$(uc -q get dhcp.lan)" = dhcp ]
[ "$(uc -q get dhcp.lan.interface)" = lan ]
if [ "$(uc -q get dhcp.lan.ra || :)" = disabled ] && [ "$(uc -q get dhcp.lan.dhcpv6 || :)" = disabled ] && ! uc -q get dhcp.lan.ra_slaac >/dev/null && ! uc -q get dhcp.lan.ra_flags >/dev/null; then exit 0; fi
[ "$verify_only" = 0 ] || exit 1
uc set dhcp.lan.ra=disabled
uc set dhcp.lan.dhcpv6=disabled
for opt in ra_slaac ra_flags; do
    if uc -q get "dhcp.lan.$opt" >/dev/null; then
        uc delete "dhcp.lan.$opt"
    fi
done
uc commit dhcp
[ "$(uc -q get dhcp.lan.ra)" = disabled ]
[ "$(uc -q get dhcp.lan.dhcpv6)" = disabled ]
if uc -q get dhcp.lan.ra_slaac >/dev/null; then exit 1; fi
if uc -q get dhcp.lan.ra_flags >/dev/null; then exit 1; fi
