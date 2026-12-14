#!/bin/sh
# Read-only manifest verification. Installed in SquashFS; no flash/download/state write.
set -eu
umask 077
LC_ALL=C; export LC_ALL
PATH=/usr/sbin:/usr/bin:/sbin:/bin; export PATH
code=/rom/usr/libexec/xvcore-ota
trust=/rom/usr/share/xvcore/firmware-keys/release.pub
identity=/rom/usr/share/xvcore/firmware-identity
fail(){ echo "R09 OTA verification: $1" >&2; exit 1; }
[ "$#" = 1 ] && [ "$(id -u)" = 0 ] || exit 64
[ -f "$trust" ] && [ ! -L "$trust" ] || fail "production trust not enrolled"
[ -f "$identity" ] && [ ! -L "$identity" ] || fail "immutable identity unavailable"
# Exactly one line: build sequence channel. Candidate identities never authorize OTA.
[ "$(wc -c <"$identity")" -le 128 ] && [ "$(wc -l <"$identity")" = 1 ] || fail "immutable identity grammar"
read -r build floor channel extra <"$identity"
[ "$channel" = production ] && [ -z "$extra" ] || fail "not a production bootstrap"
case "$floor" in ''|*[!0-9]*|0*) fail "invalid installed release floor";; esac
[ "${#floor}" -le 10 ] && [ "$floor" -le 2147483647 ] || fail "invalid floor"
work=$(mktemp -d /tmp/xvcore-ota-verify.XXXXXX)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
sh "$code/verify-envelope" "$code" "$1" "$trust" "$work" || fail "signature or envelope"
board=$(ubus call system board) || fail "board"
name=$(printf '%s' "$board" | jsonfilter -e '@.board_name')
target=$(printf '%s' "$board" | jsonfilter -e '@.release.target')
release=$(printf '%s' "$board" | jsonfilter -e '@.release.version')
lua "$code/manifest-cli.lua" "$code/manifest.lua" compatible "$work/manifest" "$name" xiaomi_mi-router-ax3000t "$target" stock /proc/mtd 1 "$release" "$build" >"$work/result" || fail "schema or compatibility"
seq=$(sed -n '2p' "$work/result")
[ "$seq" -ge "$floor" ] || fail "below installed floor"
if [ "$(sed -n '1p' "$work/result")" = installed ]; then
    [ "$seq" = "$floor" ] || fail "installed release identity conflict"
else
    [ "$seq" -gt "$floor" ] || fail "target must advance installed floor"
fi
cat "$work/result"
sha256sum "$work/manifest" | awk '{print $1}'
