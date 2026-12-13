#!/bin/sh
# R09: LAN has no working IPv6 uplink. Also callable after private restore.
# Runs after upstream odhcpd.defaults (which may enable RA on static LAN).
set -eu
[ "$(uci -q get dhcp.lan)" = dhcp ]
[ "$(uci -q get dhcp.lan.interface)" = lan ]
uci set dhcp.lan.ra=disabled
uci set dhcp.lan.dhcpv6=disabled
for opt in ra_slaac ra_flags; do
    if uci -q get "dhcp.lan.$opt" >/dev/null; then
        uci delete "dhcp.lan.$opt"
    fi
done
uci commit dhcp
[ "$(uci -q get dhcp.lan.ra)" = disabled ]
[ "$(uci -q get dhcp.lan.dhcpv6)" = disabled ]
! uci -q get dhcp.lan.ra_slaac >/dev/null
! uci -q get dhcp.lan.ra_flags >/dev/null
