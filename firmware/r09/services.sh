#!/bin/sh
# Production driver used only by the sealed R09 transaction on the actual root.
set -eu
umask 077
LC_ALL=C; export LC_ALL
self=/usr/libexec/xvcore-r09
base=/etc/xvcore-r09/restore
txn="$base/txn"
[ "$#" = 3 ] && [ "$2" = / ] && [ "$3" = "$txn" ] && [ "$(id -u)" = 0 ] || exit 64
fail(){ echo "r09 services: $1" >&2; exit 1; }
bounded(){ local seconds; seconds=$1; shift; timeout -k 5 "$seconds" "$@" >/dev/null 2>&1; }
resource(){
    local mem free
    mem=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)
    free=$(df -k /overlay | awk 'END {print $4}')
    [ "${mem:-0}" -ge 51200 ] && [ "${free:-0}" -ge 10240 ]
}
wait_for(){
    local n; n=$1; shift
    while [ "$n" -gt 0 ]; do
        resource || return 1
        "$@" && return 0
        n=$((n-1)); [ "$n" -eq 0 ] || sleep 2
    done
    return 1
}
device(){
    local json dev addr
    json=$(ubus call "network.interface.$1" status 2>/dev/null) || return 1
    [ "$(printf '%s' "$json" | jsonfilter -e '@.up')" = true ] || return 1
    dev=$(printf '%s' "$json" | jsonfilter -e '@.l3_device')
    addr=$(printf '%s' "$json" | jsonfilter -e '@["ipv4-address"][0].address')
    case "$dev" in ''|*[!A-Za-z0-9_.-]*) return 1;; esac
    [ -n "$addr" ] && ip -4 addr show dev "$dev" | grep -Fq "inet $addr/" || return 1
    printf '%s\n' "$dev"
}
network_ready(){
    local lan wan
    lan=$(device lan) && wan=$(device wwan) && [ "$lan" != "$wan" ] || return 1
    ip -4 route show default | awk -v d="$wan" '{for(i=1;i<NF;i++) if($i=="dev"&&$(i+1)==d) ok=1} END{exit !ok}'
}
igmp_member(){
    awk -v d="$1" '$3==":" {matchdev=($2==d)} matchdev && $1=="FB0000E0" {ok=1} END{exit !ok}' /proc/net/igmp
}
mdns_ready(){
    local lan wan
    lan=$(device lan) && wan=$(device wwan) && [ "$lan" != "$wan" ] &&
      pidof mdns-repeater >/dev/null && igmp_member "$lan" && igmp_member "$wan"
}
ipv4_policy(){
    [ "$(uci -q get dhcp.lan.ra)" = disabled ] && [ "$(uci -q get dhcp.lan.dhcpv6)" = disabled ] &&
      ! uci -q get dhcp.lan.ra_slaac >/dev/null && ! uci -q get dhcp.lan.ra_flags >/dev/null &&
      ! uci -q get network.globals.ula_prefix >/dev/null && ! uci -q get network.lan.ip6assign >/dev/null
}
getcfg(){ local v; v=$(uci -q get "vless-node-curator.main.$1") || v=; printf '%s\n' "${v:-$2}"; }
. /usr/libexec/vless-node-curator-r07-guard
passwall_ready(){
    local snap
    snap=$(r07_snapshot) || return 1
    case "$snap" in ACTIVE\|*) ;; *) return 1;; esac
    r07_pool_verified
}
https_ready(){
    local p ok code
    cmp -s /etc/uhttpd.crt "$txn/payload/etc/uhttpd.crt" && cmp -s /etc/uhttpd.key "$txn/payload/etc/uhttpd.key" || return 1
    ok=0
    for p in $(pidof uhttpd 2>/dev/null); do
        [ "$(readlink "/proc/$p/exe" 2>/dev/null)" = /usr/sbin/uhttpd ] || continue
        if tr '\000' '\n' <"/proc/$p/cmdline" | grep -qxF /etc/uhttpd.crt &&
           tr '\000' '\n' <"/proc/$p/cmdline" | grep -qxF /etc/uhttpd.key; then ok=1; fi
    done
    [ "$ok" = 1 ] || return 1
    code=$(curl -k -sS -o /dev/null --max-time 5 -w '%{http_code}' https://127.0.0.1/cgi-bin/luci 2>/dev/null) || return 1
    case "$code" in 200|301|302|303|307|308) return 0;; *) return 1;; esac
}
curator_ready(){
    local json instance
    json=$(ubus call service list '{"name":"vless-node-curator"}' 2>/dev/null) || return 1
    for instance in scheduler health tv; do
        [ "$(printf '%s' "$json" | jsonfilter -e "@[\"vless-node-curator\"].instances.$instance.running")" = true ] || return 1
    done
    [ ! -e /etc/vless-node-curator/tx-pending ] || return 1
}
dns_ready(){
    # Check the regression-specific direct per-domain override, not all DNS upstreams.
    if uci -q show dhcp | grep -Eq "/[^']+/8[.]8[.]8[.]8([#']|$)|[.]dnsmasq_servers="; then return 1; fi
    if uci -q show passwall2 | grep -q '[.]dnsmasq_servers='; then return 1; fi
    nft list ruleset 2>/dev/null | grep -qi 'PSW2' || return 1
    bounded 10 nslookup www.youtube.com 127.0.0.1
}
traffic_ready(){
    local code
    code=$(curl -sS -o /dev/null --max-time 12 -w '%{http_code}' https://www.youtube.com/generate_204 2>/dev/null) || return 1
    [ "$code" = 204 ]
}
marker(){
    local name value; name=$1; value=$2
    printf '%s\n' "$value" >"$txn/$name.$$"
    mv -f "$txn/$name.$$" "$txn/$name"; sync
}
phase(){ marker activation "$1"; }
revoke(){ rm -f "$txn/restore-verified" "$txn/activation"; sync; }
no_private(){
    ! pidof xvcore uhttpd mdns-repeater >/dev/null 2>&1 &&
    ! pgrep -f '[v]less-node-curator (daemon|health-daemon|tv-daemon|run-once|run-all|force-run)' >/dev/null 2>&1 &&
    ! pgrep -f '[p]asswall2/(subscribe[.]lua|rule_update[.]lua|app[.]sh)' >/dev/null 2>&1
}
quiescent(){
    ! "$self/startup-gate" passwall2 && no_private || return 1
    local changes p
    changes=$(uci changes) && [ -z "$changes" ] || return 1
    for p in /tmp/.uci/* /tmp/run/rpcd/uci-*/*; do [ ! -e "$p" ] || [ ! -s "$p" ] || return 1; done
    # A new Curator tx may have been interrupted after the restore started.
    # After all new writers stop, the sealed before state is authoritative.
    [ "$(cat "$txn/status" 2>/dev/null || :)" = restoring ] || [ ! -e /etc/vless-node-curator/tx-pending ]
}
stop_private(){
    revoke
    for svc in vless-node-curator mdns-repeater uhttpd passwall2_server passwall2; do
        bounded 30 "/etc/init.d/$svc" disable || return 1
    done
    if no_private; then return 0; fi
    for svc in vless-node-curator mdns-repeater uhttpd passwall2_server passwall2; do
        bounded 60 "/etc/init.d/$svc" stop || return 1
    done
    wait_for 10 no_private
}
network_apply(){
    bounded 30 fw4 check || return 1
    bounded 30 /etc/init.d/network reload || return 1
    bounded 30 wifi reload || return 1
    wait_for 30 network_ready || return 1
    bounded 30 fw4 check && bounded 30 /etc/init.d/firewall reload &&
    bounded 30 /etc/init.d/dnsmasq restart && bounded 30 /etc/init.d/odhcpd restart &&
    bounded 30 /etc/init.d/system reload && bounded 30 /etc/init.d/rpcd restart &&
    bounded 30 /etc/init.d/dropbear restart
}
enable_start(){
    bounded 30 "/etc/init.d/$1" enable && bounded 120 "/etc/init.d/$1" start
}
case "$1" in
quiescent) quiescent || fail "external writer or private service active";;
revoke) revoke;;
stop) stop_private || fail "private service stop";;
start-new)
    [ "$(cat "$txn/step")" = services-intent ] || fail "restore data not verified"
    # Same exact policy used in image and staging. Check before any network or service activation.
    sh "$self/lan-ipv4-only" --verify >/dev/null 2>&1 && ipv4_policy || fail "IPv4-only policy"
    bounded 30 fw4 check || fail "firewall validation"
    phase network
    marker restore-verified "$(cat "$txn/service-baseline") $(cat /proc/sys/kernel/random/boot_id)"
    network_apply || fail "network/firewall/DNS readiness"
    phase passwall
    enable_start passwall2 || fail "PassWall start"
    wait_for 20 passwall_ready || fail "PassWall topology"
    # Stock boot_func creates this after successful restart. Explicit restore start
    # must restore the same hotplug readiness contract without boot subscription refresh.
    mkdir -p /var/lock; : >/var/lock/passwall2_ready.lock
    phase management
    if [ "$(uci -q get passwall2_server.@global[0].enable || echo 0)" = 1 ]; then
        enable_start passwall2_server || fail "PassWall server start"
    fi
    enable_start uhttpd || fail "HTTPS start"
    if ! wait_for 5 https_ready; then
        bounded 30 /etc/init.d/uhttpd restart && wait_for 5 https_ready || fail "HTTPS readiness"
    fi
    enable_start mdns-repeater && wait_for 15 mdns_ready || fail "mDNS membership"
    phase all
    enable_start vless-node-curator && wait_for 10 curator_ready || fail "Curator readiness";;
verify-new)
    resource && network_ready && ipv4_policy && passwall_ready && dns_ready &&
      https_ready && mdns_ready && curator_ready && traffic_ready &&
      pidof dropbear >/dev/null || fail "functional verification";;
start-old)
    # On a cold boot, normal base init services have not started yet.
    revoke
    if [ "${R09_BOOT_RECOVERY:-0}" != 1 ]; then
        bounded 30 fw4 check && bounded 30 /etc/init.d/network reload &&
        bounded 30 wifi reload && bounded 30 /etc/init.d/firewall reload &&
        bounded 30 /etc/init.d/dnsmasq restart && bounded 30 /etc/init.d/odhcpd restart &&
        bounded 30 /etc/init.d/system reload && bounded 30 /etc/init.d/rpcd restart &&
        bounded 30 /etc/init.d/dropbear restart || fail "baseline network restore"
    fi;;
verify-old)
    ! "$self/startup-gate" passwall2 && no_private || fail "private gate not closed"
    if [ "${R09_BOOT_RECOVERY:-0}" != 1 ]; then pidof dropbear >/dev/null || fail "baseline SSH"; fi;;
*) exit 64;;
esac
