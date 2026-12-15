#!/bin/sh
# P1.3 A local preparation only. Never executes sysupgrade, backup or restore.
set -eu
umask 077
LC_ALL=C; export LC_ALL
PATH=/usr/sbin:/usr/bin:/sbin:/bin; export PATH
code=/rom/usr/libexec/xvcore-ota
root=/tmp/xvcore-ota-job
latest=firmware/openwrt/ax3000t/stock/latest.json
fail(){ echo "BLOCKED: $1" >&2; exit 1; }
[ "$#" = 1 ] && [ "$(id -u)" = 0 ] || exit 64
case "$1" in discover|download|discard) ;; *) exit 64;; esac
private_dir(){ [ -d "$1" ] && [ ! -L "$1" ] && [ "$(ls -ldn "$1" | awk '{print $1 ":" $3 ":" $4}')" = drwx------:0:0 ]; }
private_file(){ [ -f "$1" ] && [ ! -L "$1" ] && [ "$(ls -ldn "$1" | awk '{print $1 ":" $2 ":" $3 ":" $4}')" = '-rw-------:1:0:0' ]; }
if [ ! -e "$root" ] && [ ! -L "$root" ]; then mkdir -m700 "$root" 2>/dev/null || :; fi
private_dir "$root" || fail "unsafe workspace"
if [ ! -e "$root/lock" ] && [ ! -L "$root/lock" ]; then (set -C; : >"$root/lock") 2>/dev/null || :; fi
private_file "$root/lock" || fail "unsafe lock"
exec 8<>"$root/lock"; flock -n 8 || fail "another operation active"
clear(){ rm -f "$root/latest" "$root/image" "$root/result" "$root/phase"; }
# Only this lock holder may remove interrupted private work directories.
for stale in "$root"/work.*; do
 [ -e "$stale" ] || [ -L "$stale" ] || continue
 private_dir "$stale" || fail "unsafe stale workspace"
 rm -rf "$stale"
done
if [ "$1" = discard ]; then clear; echo DISCARDED; exit 0; fi
# Candidate image and missing immutable enrollment must stop before network.
trust=/rom/usr/share/xvcore/firmware-keys/release.pub
identity=/rom/usr/share/xvcore/firmware-identity
[ -f "$trust" ] && [ ! -L "$trust" ] && [ -f /rom/usr/share/xvcore/firmware-origin ] || { clear; echo NOT_ENROLLED; exit 1; }
read -r build floor channel extra <"$identity"
[ "$channel" = production ] && [ -z "$extra" ] || { clear; echo NOT_ENROLLED; exit 1; }
[ -f /etc/xvcore-ota/state ] && [ -f /etc/xvcore-ota/lock ] || { clear; fail "state enrollment"; }
work=$(mktemp -d "$root/work.XXXXXX")
ok=0
cleanup(){ rm -rf "$work"; [ "$ok" = 1 ] || clear; }
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
verify(){
 sh "$code/verify" "$1" >"$work/result" || fail "manifest"
 [ "$(wc -l <"$work/result")" = 7 ] || fail "verifier output"
 seq=$(sed -n '2p' "$work/result")
 bytes=$(sed -n '3p' "$work/result")
 key=$(sed -n '5p' "$work/result")
 digest=$(sed -n '7p' "$work/result")
 sh "$code/state" --inspect "$floor" "$seq" "$digest" >/dev/null || fail "anti-rollback"
}
fetch(){ timeout -k 5 190 sh "$code/fetch" "$@"; }
phase(){ printf '%s\n' "$1" >"$work/phase"; mv -f "$work/phase" "$root/phase"; }
if [ "$1" = discover ]; then
 clear
 fetch "$latest" 8192 "$work/latest" || fail "latest download"
 verify "$work/latest"
 if [ "$(sed -n '1p' "$work/result")" = installed ]; then
  phase UP_TO_DATE; ok=1; echo UP_TO_DATE; exit 0
 fi
 mv "$work/latest" "$root/latest"; mv "$work/result" "$root/result"
 phase AVAILABLE; ok=1; echo AVAILABLE; cat "$root/result"; exit 0
fi
private_file "$root/latest" && private_file "$root/result" && private_file "$root/phase" || fail "discover first"
[ "$(cat "$root/phase")" = AVAILABLE ] || fail "discover first"
rm -f "$root/image"
verify "$root/latest"
[ "$(sed -n '1p' "$work/result")" = update ] && cmp -s "$root/result" "$work/result" || fail "candidate drift"
fetch "$latest" 8192 "$work/fresh" || fail "latest recheck"
cmp -s "$root/latest" "$work/fresh" || fail "latest changed"
phase DOWNLOADING
fetch "$key" "$bytes" "$work/image" || fail "image download"
rm -f "$work/fresh"
fetch "$latest" 8192 "$work/fresh" || fail "latest recheck"
cmp -s "$root/latest" "$work/fresh" || fail "latest changed"
sh "$code/resource" 0 || fail "resources"
# Exactly one mutating high-water call, with the complete image.
sh "$code/check" "$root/latest" "$work/image" >"$work/checked" || fail "image or state"
cmp -s "$root/result" "$work/checked" || fail "verification drift"
mv "$work/image" "$root/image"
phase IMAGE_VERIFIED; ok=1
echo IMAGE_VERIFIED; cat "$root/result"
