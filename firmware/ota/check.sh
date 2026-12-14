#!/bin/sh
# Immutable OTA check: authenticated compatible metadata + anti-rollback.
# No networking, download, sysupgrade or publication.
set -eu
umask 077
LC_ALL=C; export LC_ALL
PATH=/usr/sbin:/usr/bin:/sbin:/bin; export PATH
code=/rom/usr/libexec/xvcore-ota
fail(){ echo "R09 OTA check: $1" >&2; exit 1; }
[ "$#" = 1 ] || [ "$#" = 2 ] || exit 64
[ "$(id -u)" = 0 ] || exit 64
work=$(mktemp -d /tmp/xvcore-ota-check.XXXXXX)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
sh "$code/verify" "$1" >"$work/result" || fail "manifest verification"
[ "$(wc -l <"$work/result")" = 7 ] || fail "verifier output"
seq=$(sed -n '2p' "$work/result")
bytes=$(sed -n '3p' "$work/result")
hash=$(sed -n '4p' "$work/result")
digest=$(sed -n '7p' "$work/result")
read -r build floor channel extra </rom/usr/share/xvcore/firmware-identity
[ "$channel" = production ] && [ -z "$extra" ] || fail "immutable identity"
if [ "$#" = 2 ]; then
    [ -f "$2" ] && [ ! -L "$2" ] || fail "invalid image file"
    [ "$(wc -c <"$2")" = "$bytes" ] || fail "image size"
    actual=$(sha256sum "$2"); [ "${actual%% *}" = "$hash" ] || fail "image digest"
fi
# Only authentic compatible manifests can advance the seen high-water.
# If an image was supplied, its integrity must pass before any state mutation.
sh "$code/state" "$floor" "$seq" "$digest" >/dev/null || fail "anti-rollback"
cat "$work/result"
