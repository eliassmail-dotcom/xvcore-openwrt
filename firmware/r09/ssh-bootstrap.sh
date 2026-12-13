#!/bin/sh
# Output ONLY the secure SSH bootstrap tar stream; no full /etc backup.
# Use with protected local redirection. Does not flash the router.
set -eu
umask 077
[ "$#" = 2 ] && [ "$(id -u)" = 0 ] || exit 64
self=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
validator="$self/validate-payload"
[ -f "$validator" ] || validator="$self/validate-payload.sh"
sh "$validator" "$1" "$2" >/dev/null
tar -C "$1" -czf - etc/dropbear/authorized_keys etc/dropbear/dropbear_ed25519_host_key etc/dropbear/dropbear_rsa_host_key
