#!/bin/sh
# Local private archive transport; does not restore live files.
set -eu
umask 077
LC_ALL=C; export LC_ALL
fail(){ echo "r09 private archive: $1" >&2; exit 1; }
[ "$#" -eq 3 ] || fail "usage: private-archive pack|unpack ROOT TRUSTED_MANIFEST_SHA256"
[ "$(id -u)" = 0 ] || fail "root required"
mode=$1; root=$2; digest=$3
self=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
validator="$self/validate-payload"
[ -f "$validator" ] || validator="$self/validate-payload.sh"
[ -f "$validator" ] && [ -f "$self/private-archive.lua" ] || fail "missing image code"
case "$digest" in ''|*[!0-9a-f]*) fail "invalid manifest digest";; esac
[ "${#digest}" -eq 64 ] || fail "invalid manifest digest"
case "$root" in /tmp/xvcore-r09-payload-*) ;; *) fail "unexpected staging root";; esac
case "${root#/tmp/xvcore-r09-payload-}" in ''|*[!A-Za-z0-9]*) fail "invalid staging root";; esac
work=$(mktemp -d /tmp/xvcore-r09-archive.XXXXXX)
created=0
cleanup(){ rm -rf "$work"; [ "$created" = 0 ] || rm -rf "$root"; }
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
sh "$validator" --list >"$work/paths"
case "$mode" in
pack)
    sh "$validator" "$root" "$digest" >/dev/null
    lua "$self/private-archive.lua" pack "$root" "$work/paths"
    ;;
unpack)
    # 8 MiB total archive payload cap, with a conservative 1 MiB staging
    # allowance above the 50 MiB RAM early-stop floor.
    mem=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)
    disk=$(df -k /tmp | awk 'END {print $4}')
    [ "${mem:-0}" -ge 60416 ] && [ "${disk:-0}" -ge 9216 ] || fail "staging resource preflight"
    [ ! -e "$root" ] && [ ! -L "$root" ] || fail "staging root exists"
    mkdir -m 700 "$root"
    created=1
    mkdir -m 700 "$root/etc" "$root/etc/config" "$root/etc/dropbear" "$root/etc/vless-node-curator"
    lua "$self/private-archive.lua" unpack "$root" "$work/paths"
    sh "$validator" "$root" "$digest"
    created=0
    ;;
*) fail "invalid archive mode";;
esac
