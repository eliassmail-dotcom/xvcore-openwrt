#!/bin/sh
# R09 offline preparation; never writes live /etc/config or starts services.
set -eu
umask 077
LC_ALL=C; export LC_ALL
fail(){ echo "r09 staging: $1" >&2; exit 1; }
[ "$#" -eq 3 ] && [ "$(id -u)" = 0 ] || fail "usage: stage-config PAYLOAD TRUSTED_SHA256 STAGE"
payload=$1; digest=$2; stage=$3
case "$stage" in /tmp/xvcore-r09-stage-*) ;; *) fail "invalid staging path";; esac
case "${stage#/tmp/xvcore-r09-stage-}" in ''|*[!A-Za-z0-9]*) fail "invalid staging path";; esac
self=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
[ ! -e "$stage" ] && [ ! -L "$stage" ] || fail "staging path exists"
[ -f /rom/etc/config/firewall ] && [ ! -L /rom/etc/config/firewall ] || fail "stock firewall missing"
board=$(ubus call system board 2>/dev/null) || fail "board identity unavailable"
[ "$(printf '%s' "$board" | jsonfilter -e '@.board_name')" = xiaomi,mi-router-ax3000t ] && [ "$(printf '%s' "$board" | jsonfilter -e '@.release.version')" = 25.12.6 ] || fail "incompatible target board/release"
changes=$(uci changes) || fail "cannot inspect live UCI deltas"
[ -z "$changes" ] || fail "live UCI deltas present"
# libuci's default delta path remains in its search list even with a separate savedir.
# Refuse staging if there are any nonempty live delta files.
if [ -d /tmp/.uci ]; then
    for p in /tmp/.uci/*; do [ ! -e "$p" ] || [ ! -s "$p" ] || fail "live UCI deltas present"; done
fi
for p in /tmp/run/rpcd/uci-*/*; do [ ! -e "$p" ] || [ ! -s "$p" ] || fail "RPCD UCI deltas present"; done
sh "$self/validate-payload" "$payload" "$digest"
mem=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)
bytes=$(du -sk "$payload" | awk '{print $1}')
free=$(df -k /tmp | awk 'END {print $4}')
[ "${mem:-0}" -ge "$((51200+bytes+1024))" ] && [ "${free:-0}" -ge "$((bytes+1024))" ] || fail "staging resource preflight"
mkdir -m 700 "$stage"
created=1
cleanup(){ [ "$created" = 0 ] || rm -rf "$stage"; }
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
mkdir -m 700 "$stage/etc" "$stage/etc/config" "$stage/etc/dropbear" "$stage/etc/vless-node-curator" "$stage/source" "$stage/source-delta" "$stage/delta"
paths=$(sh "$self/validate-payload" --list)
for p in $paths; do
    if [ "$p" = etc/config/firewall ]; then
        cp "$payload/$p" "$stage/source/firewall"
        cp /rom/etc/config/firewall "$stage/$p"
        chmod 600 "$stage/$p"
    else cp "$payload/$p" "$stage/$p"; fi
done
# Parse all system/app config files in the isolated cursor, not the live one.
UCI_CONFIG_DIR="$stage/etc/config"; UCI_SAVE_DIR="$stage/delta"
for p in "$UCI_CONFIG_DIR"/*; do
    uci -c "$UCI_CONFIG_DIR" -C "$UCI_CONFIG_DIR" -t "$UCI_SAVE_DIR" show "${p##*/}" >/dev/null 2>&1 || fail "invalid UCI configuration"
done
for name in ubootenv ubihealthd; do
    uci -c "$UCI_CONFIG_DIR" -C "$UCI_CONFIG_DIR" -t "$UCI_SAVE_DIR" export "$name" >"$stage/board-staged" 2>/dev/null || fail "invalid board config"
    uci export "$name" >"$stage/board-current" 2>/dev/null || fail "missing current board config"
    cmp -s "$stage/board-staged" "$stage/board-current" || fail "board-specific config conflict"
    rm -f "$stage/board-staged" "$stage/board-current"
done
sh "$self/lan-ipv4-only" --staging "$UCI_CONFIG_DIR" "$UCI_SAVE_DIR"
lua "$self/firewall-stage.lua" "$stage" "$self/firewall-policy.lua"
sh "$self/staged-fw4-check" "$UCI_CONFIG_DIR" "$UCI_SAVE_DIR" || fail "staged firewall check"
changes=$(uci changes) || fail "cannot inspect live UCI deltas"
[ -z "$changes" ] || fail "live UCI changed during staging"
for p in /tmp/.uci/* /tmp/run/rpcd/uci-*/*; do [ ! -e "$p" ] || [ ! -s "$p" ] || fail "live UCI changed during staging"; done
sh "$self/validate-payload" "$payload" "$digest" >/dev/null
# Result uses the exact same 30 paths, but transformed DHCP and firewall
# are sealed independently. Do not copy source/delta dirs into transaction.
rm -rf "$stage/source" "$stage/source-delta" "$stage/delta"
# Verify persisted file bytes after removing all staging deltas and before sealing.
sh "$self/lan-ipv4-only" --verify-files "$UCI_CONFIG_DIR" || fail "sealed IPv4-only policy"
for p in $paths; do
    chmod 600 "$stage/$p"
    (cd "$stage" && sha256sum "$p") >>"$stage/SHA256SUMS"
done
created=0
echo "R09 isolated staging PASS"
