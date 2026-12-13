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
srcuci(){ uci -c "$stage/source" -C "$stage/source" -P "$stage/source-delta" "$@"; }
dstuci(){ uci -c "$stage/etc/config" -C "$stage/etc/config" -P "$stage/delta" "$@"; }
srcuci add_list 'firewall.@zone[1].network=wwan'
srcuci add_list 'firewall.@zone[1].masq_dest=!192.168.0.0/24'
srcuci commit firewall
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
sh "$repo/firmware/r09/lan-ipv4-only.sh" --staging "$stage/etc/config" "$stage/delta"
test "$(dstuci get dhcp.lan.ra)" = disabled
test "$(dstuci get dhcp.lan.dhcpv6)" = disabled
! dstuci -q get dhcp.lan.ra_flags >/dev/null
! dstuci -q get dhcp.lan.ra_slaac >/dev/null
cp "$stage/etc/config/dhcp" "$work/dhcp"
sh "$repo/firmware/r09/lan-ipv4-only.sh" --staging "$stage/etc/config" "$stage/delta"
cmp -s "$work/dhcp" "$stage/etc/config/dhcp"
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
cp "$stage/etc/config/dhcp" "$work/stable-dhcp"
for phase in before after; do
    mkdir -p "$work/$phase/config" "$work/$phase/delta"
    cp "$work/stable-dhcp" "$work/$phase/config/dhcp"
    uci -c "$work/$phase/config" -C "$work/$phase/config" -P "$work/$phase/delta" set dhcp.lan.ra=server
    set +e
    R09_FAULT_DEST="$work/$phase/config/dhcp" R09_FAULT_MODE="$phase" LD_PRELOAD="$work/commit-fault.so" \
      uci -c "$work/$phase/config" -C "$work/$phase/config" -P "$work/$phase/delta" commit dhcp
    rc=$?
    set -e
    test "$rc" = 137
    cmp -s "$work/stable-dhcp" "$stage/etc/config/dhcp"
    test ! -f "$work/$phase/SHA256SUMS"
    if [ "$phase" = before ]; then cmp -s "$work/stable-dhcp" "$work/$phase/config/dhcp"
    else grep -q "option ra 'server'" "$work/$phase/config/dhcp"; fi
done
echo "R09 pinned native UCI staging/merge/interrupted commit PASS"
