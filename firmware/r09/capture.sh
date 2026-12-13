#!/bin/sh
# Local read-only capture, exact policy, no live configuration writes.
set -eu
umask 077
LC_ALL=C; export LC_ALL
self=/usr/libexec/xvcore-r09
fail(){ echo "r09 capture: $1" >&2; exit 1; }
[ "$#" = 1 ] && [ "$(id -u)" = 0 ] || fail "usage: capture NEW_PAYLOAD_ROOT"
root=$1
case "$root" in /tmp/xvcore-r09-payload-*) ;; *) fail "invalid payload root";; esac
case "${root#/tmp/xvcore-r09-payload-}" in ''|*[!A-Za-z0-9]*) fail "invalid payload root";; esac
[ ! -e "$root" ] && [ ! -L "$root" ] || fail "destination exists"
# Nonblocking locks, never wait on or invert the subscription/restart ordering.
for p in /var/run/vless-node-curator.flock /var/lock/passwall2.lock /var/lock/passwall2_sub_rule.lock; do
    [ ! -L "$p" ] && { [ ! -e "$p" ] || [ -f "$p" ]; } || fail "unsafe writer lock"
done
exec 7>/var/run/vless-node-curator.flock; flock -n 7 || fail "Curator busy"
exec 8>/var/lock/passwall2.lock; flock -n 8 || fail "PassWall busy"
exec 9>/var/lock/passwall2_sub_rule.lock; flock -n 9 || fail "subscription busy"
quiescent(){
    [ ! -e /etc/vless-node-curator/tx-pending ] && [ ! -L /etc/vless-node-curator/tx-pending ] || return 1
    local changes p
    changes=$(uci changes) && [ -z "$changes" ] || return 1
    for p in /tmp/.uci/* /tmp/run/rpcd/uci-*/*; do [ ! -e "$p" ] || [ ! -s "$p" ] || return 1; done
}
quiescent || fail "pending transaction or UCI delta"
paths=$(sh "$self/validate-payload" --list)
total=0
for p in $paths; do
    [ -f "/$p" ] && [ ! -L "/$p" ] || fail "missing or linked source file"
    [ "$(ls -ldn "/$p" | awk '{print $2 ":" $3 ":" $4}')" = 1:0:0 ] || fail "unsafe source file metadata"
    n=$(du -sk "/$p" | awk '{print $1}'); total=$((total+n))
done
[ "$total" -le 8192 ] || fail "backup resource cap"
mem=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo); free=$(df -k /tmp | awk 'END {print $4}')
[ "${mem:-0}" -ge "$((51200+total+1024))" ] && [ "${free:-0}" -ge "$((total+1024))" ] || fail "backup resource preflight"
mkdir -m 700 "$root"
created=1
cleanup(){ [ "$created" = 0 ] || rm -rf "$root"; }
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
mkdir -m 700 "$root/etc" "$root/etc/config" "$root/etc/dropbear" "$root/etc/vless-node-curator"
for p in $paths; do
    (cd / && sha256sum "$p") >>"$root/SHA256SUMS"
    cp "/$p" "$root/$p"; chmod 600 "$root/$p"
done
quiescent || fail "source changed during capture"
# Rehash the source under the same cooperative writer locks, including state.
for p in $paths; do (cd / && sha256sum "$p"); done >"$root/check"
cmp -s "$root/SHA256SUMS" "$root/check" || fail "source drift"
rm -f "$root/check"
digest=$(sha256sum "$root/SHA256SUMS"); digest=${digest%% *}
sh "$self/validate-payload" "$root" "$digest" >/dev/null
created=0
printf '%s\n' "$digest"
