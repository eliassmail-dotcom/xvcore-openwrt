#!/bin/bash
# Host-only build of the exact native libuci/libubox versions pinned in 25.12.6.
set -euo pipefail
umask 077
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
stage="/tmp/xvcore-r09-stage-native$$"
trap 'rm -rf "$work" "$stage"' EXIT
prefix="$work/install"
git init -q "$work/ubox"; git -C "$work/ubox" fetch -q --depth=1 https://github.com/openwrt/libubox.git 7dd127841e82eb1cfb61185da37dde7b9bd9ba6d
git -C "$work/ubox" checkout -q --detach FETCH_HEAD
test "$(git -C "$work/ubox" rev-parse HEAD)" = 7dd127841e82eb1cfb61185da37dde7b9bd9ba6d
cmake -S "$work/ubox" -B "$work/ubox-build" -DCMAKE_INSTALL_PREFIX="$prefix" -DBUILD_LUA=OFF -DBUILD_EXAMPLES=OFF >/dev/null
cmake --build "$work/ubox-build" -j2 >/dev/null
cmake --install "$work/ubox-build" >/dev/null
git init -q "$work/uci"; git -C "$work/uci" fetch -q --depth=1 https://github.com/openwrt/uci.git 66127cd76c5d0bd46d5a90302cc6110f53a4e2f8
git -C "$work/uci" checkout -q --detach FETCH_HEAD
test "$(git -C "$work/uci" rev-parse HEAD)" = 66127cd76c5d0bd46d5a90302cc6110f53a4e2f8
cmake -S "$work/uci" -B "$work/uci-build" -DCMAKE_PREFIX_PATH="$prefix" -DCMAKE_INSTALL_PREFIX="$prefix" -DCMAKE_INSTALL_LIBDIR=lib -DLUAPATH="$prefix/lib/lua/5.1" -DBUILD_LUA=ON -DBUILD_STATIC=OFF >/dev/null
cmake --build "$work/uci-build" -j2 >/dev/null
cmake --install "$work/uci-build" >/dev/null
export PATH="$prefix/bin:$PATH" LD_LIBRARY_PATH="$prefix/lib" LUA_CPATH="$prefix/lib/lua/5.1/?.so;;"
mkdir -p "$stage/etc/config" "$stage/delta" "$stage/source" "$stage/source-delta"
cat >"$stage/etc/config/firewall" <<'EOF'
config defaults
 option input 'REJECT'
config zone
 option name 'lan'
 list network 'lan'
config zone
 option name 'wan'
 list network 'wan'
 list network 'wan6'
 option masq '1'
config forwarding
 option src 'lan'
 option dest 'wan'
config rule
 option name 'Allow-DHCP-Renew'
 option src 'wan'
 option proto 'udp'
 option dest_port '68'
 option target 'ACCEPT'
EOF
cp "$stage/etc/config/firewall" "$stage/source/firewall"
srcuci(){ uci -c "$stage/source" -C "$stage/source" -t "$stage/source-delta" "$@"; }
dstuci(){ uci -c "$stage/etc/config" -C "$stage/etc/config" -t "$stage/delta" "$@"; }
srcuci add_list 'firewall.@zone[1].network=wwan'
srcuci add_list 'firewall.@zone[1].masq_dest=!192.168.0.0/24'
srcuci commit firewall
grep -Eq "^[[:space:]]*list[[:space:]]+network[[:space:]]+'wwan'" "$stage/source/firewall"
cat >>"$stage/source/firewall" <<'EOF'
config forwarding
 option src 'lan'
 option dest 'wan'
config rule
 option name 'Allow-mDNS-from-Router1'
 option src 'wan'
 option src_ip '192.168.0.0/24'
 option proto 'udp'
 option dest_port '5353'
 option target 'ACCEPT'
 option family 'ipv4'
config rule
 option name 'Allow-Router1-to-Router2-LAN'
 option src 'wan'
 option src_ip '192.168.0.0/24'
 option dest 'lan'
 option dest_ip '192.168.1.0/24'
 option proto 'all'
 option target 'ACCEPT'
config rule
 option name 'Allow-Router1-to-OpenWrt-Admin'
 option src 'wan'
 option src_ip '192.168.0.0/24'
 option proto 'tcp'
 option dest_port '22 80 443'
 option target 'ACCEPT'
config rule
 option name 'Allow-Router1-to-OpenWrt-Ping'
 option src 'wan'
 option src_ip '192.168.0.0/24'
 option proto 'icmp'
 option target 'ACCEPT'
config include 'passwall2'
 option path '/tmp/ignored'
EOF
merge(){ lua5.1 "$repo/firmware/r09/firewall-stage.lua" "$stage" "$repo/firmware/r09/firewall-policy.lua"; }
merge
test "$(dstuci get 'firewall.@zone[1].network')" = 'wan wan6 wwan'
test "$(dstuci get 'firewall.@zone[1].masq_dest')" = '!192.168.0.0/24'
test "$(dstuci show firewall | grep -c '=forwarding$')" = 1
test "$(dstuci show firewall | grep -c '=rule$')" = 5
! dstuci get firewall.passwall2 >/dev/null 2>&1
cp "$stage/etc/config/firewall" "$work/merged"
merge
cmp -s "$work/merged" "$stage/etc/config/firewall"
srcuci set 'firewall.@rule[3].src_ip=0.0.0.0/0'
srcuci commit firewall
if merge; then exit 1; fi
cmp -s "$work/merged" "$stage/etc/config/firewall"
cat >"$stage/etc/config/dhcp" <<'EOF'
config dhcp 'lan'
 option interface 'lan'
 option ra 'server'
 option dhcpv6 'server'
 option ra_slaac '1'
 list ra_flags 'managed-config'
config dhcp 'wan'
 option interface 'wan'
 option ignore '1'
EOF
cat >"$stage/etc/config/network" <<'EOF'
config globals 'globals'
 option ula_prefix 'fd00::/48'
 option dhcp_default_duid 'auto'
config interface 'lan'
 option proto 'static'
 option ipaddr '192.168.1.1'
 option ip6assign '60'
config interface 'wan6'
 option proto 'dhcpv6'
 option ip6assign '56'
EOF
if sh "$repo/firmware/r09/lan-ipv4-only.sh" --verify-files "$stage/etc/config"; then exit 1; fi
sh "$repo/firmware/r09/lan-ipv4-only.sh" --staging "$stage/etc/config" "$stage/delta"
# Only actual files, not a cursor with staged deltas.
rm -rf "$stage/delta"; mkdir "$stage/delta"
sh "$repo/firmware/r09/lan-ipv4-only.sh" --verify-files "$stage/etc/config"
grep -Eq "^[[:space:]]*option[[:space:]]+ra[[:space:]]+'disabled'" "$stage/etc/config/dhcp"
grep -Eq "^[[:space:]]*option[[:space:]]+dhcpv6[[:space:]]+'disabled'" "$stage/etc/config/dhcp"
! grep -Eq '^[[:space:]]*(option|list)[[:space:]]+(ra_slaac|ra_flags)[[:space:]]' "$stage/etc/config/dhcp"
! grep -Eq '^[[:space:]]*(option|list)[[:space:]]+ula_prefix[[:space:]]' "$stage/etc/config/network"
test "$(dstuci get network.wan6.ip6assign)" = 56
test "$(dstuci get network.lan.ipaddr)" = 192.168.1.1
test "$(dstuci get network.globals.dhcp_default_duid)" = auto
! dstuci -q get network.globals.ula_prefix >/dev/null
! dstuci -q get network.lan.ip6assign >/dev/null
test "$(dstuci get dhcp.lan.ra)" = disabled
test "$(dstuci get dhcp.lan.dhcpv6)" = disabled
! dstuci -q get dhcp.lan.ra_flags >/dev/null
! dstuci -q get dhcp.lan.ra_slaac >/dev/null
cp "$stage/etc/config/dhcp" "$work/dhcp"
cp "$stage/etc/config/network" "$work/network"
sh "$repo/firmware/r09/lan-ipv4-only.sh" --staging "$stage/etc/config" "$stage/delta"
cmp -s "$work/dhcp" "$stage/etc/config/dhcp"
cmp -s "$work/network" "$stage/etc/config/network"
# Interrupt the actual pinned libuci commit immediately before and after rename.
cat >"$work/commit-fault.c" <<'EOF'
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdlib.h>
#include <string.h>
#include <signal.h>
#include <unistd.h>
int rename(const char *old, const char *new) {
    int (*real_rename)(const char*, const char*) = dlsym(RTLD_NEXT, "rename");
    const char *target = getenv("R09_FAULT_DEST"), *mode = getenv("R09_FAULT_MODE");
    if (target && mode && strcmp(target,new)==0) {
        if (strcmp(mode,"before")==0) kill(getpid(), SIGKILL);
        int rc=real_rename(old,new);
        if (rc==0 && strcmp(mode,"after")==0) kill(getpid(), SIGKILL);
        return rc;
    }
    return real_rename(old,new);
}
EOF
cc -shared -fPIC "$work/commit-fault.c" -ldl -o "$work/commit-fault.so"
for package in dhcp network; do
    cp "$stage/etc/config/$package" "$work/stable-$package"
    for phase in before after; do
        fault="$work/$package-$phase"
        mkdir -p "$fault/config" "$fault/delta"
        cp "$work/stable-$package" "$fault/config/$package"
        if [ "$package" = dhcp ]; then key=dhcp.lan.ra; val=server
        else key=network.lan.ip6assign; val=60; fi
        uci -c "$fault/config" -C "$fault/config" -t "$fault/delta" set "$key=$val"
        set +e
        R09_FAULT_DEST="$fault/config/$package" R09_FAULT_MODE="$phase" LD_PRELOAD="$work/commit-fault.so" \
          uci -c "$fault/config" -C "$fault/config" -t "$fault/delta" commit "$package"
        rc=$?
        set -e
        if [ "$rc" != 137 ]; then echo "expected SIGKILL for $package/$phase, got rc=$rc" >&2; exit 1; fi
        cmp -s "$work/stable-$package" "$stage/etc/config/$package"
        test ! -f "$fault/SHA256SUMS"
        rm -rf "$fault/delta"; mkdir "$fault/delta"
        if [ "$phase" = before ]; then cmp -s "$work/stable-$package" "$fault/config/$package"
        else
            test "$(uci -c "$fault/config" -C "$fault/config" -t "$fault/delta" get "$key")" = "$val"
            ! cmp -s "$work/stable-$package" "$fault/config/$package"
        fi
        echo "R09 real UCI commit fault PASS: $package/$phase"
    done
done
echo "R09 pinned native UCI staging/merge/interrupted commit PASS"
