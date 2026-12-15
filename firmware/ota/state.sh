#!/bin/sh
# Internal monotonic state primitive. Only immutable check invokes production
# mode after authenticating the manifest. No authorization to flash.
set -eu
umask 077
LC_ALL=C; export LC_ALL
fail(){ echo "R09 OTA state rejected: $1" >&2; exit 1; }
fixture=0; fault=none; inspect=0
if [ "$#" -gt 0 ] && [ "$1" = --inspect ]; then inspect=1; shift; fi
if [ "$#" = 5 ] && [ "$1" = --fixture ]; then
    fixture=1; dir=$2; floor=$3; seq=$4; digest=$5
    case "$dir" in /tmp/xvcore-ota-state-fixture-*) ;; *) exit 64;; esac
    case "${dir#/tmp/xvcore-ota-state-fixture-}" in ''|*[!A-Za-z0-9]*) exit 64;; esac
    fault=${OTA_FIXTURE_FAULT:-none}
    case "$fault" in none|before-rename|after-rename) ;; *) exit 64;; esac
elif [ "$#" = 3 ]; then
    dir=/etc/xvcore-ota; floor=$1; seq=$2; digest=$3
else exit 64; fi
[ "$(id -u)" = 0 ] || fail "root required"
number(){
    case "$1" in ''|0*|*[!0-9]*) return 1;; esac
    [ "${#1}" -le 10 ] && [ "$1" -le 2147483647 ]
}
hash(){
    case "$1" in ''|*[!0-9a-f]*) return 1;; esac
    [ "${#1}" = 64 ]
}
number "$floor" && number "$seq" && hash "$digest" || fail "input grammar"
[ "$seq" -ge "$floor" ] || fail "below installed floor"
private_file(){ [ -f "$1" ] && [ ! -L "$1" ] && [ "$(ls -ldn "$1" | awk '{print $1 ":" $2 ":" $3 ":" $4}')" = '-rw-------:1:0:0' ]; }
[ -d "$dir" ] && [ ! -L "$dir" ] && [ "$(ls -ldn "$dir" | awk '{print $1 ":" $3 ":" $4}')" = drwx------:0:0 ] || fail "not enrolled or unsafe directory"
private_file "$dir/state" || fail "missing or unsafe state"
if [ ! -e "$dir/lock" ] && [ ! -L "$dir/lock" ]; then
    [ "$inspect" = 0 ] || fail "enrollment lock missing"
    # noclobber handles two contenders without truncation.
    (set -C; : >"$dir/lock") 2>/dev/null || :
fi
private_file "$dir/lock" || fail "unsafe lock"
if [ "$inspect" = 1 ]; then exec 9<"$dir/lock"; else exec 9<>"$dir/lock"; fi
flock -n 9 || fail "concurrent verification"
private_file "$dir/state" || fail "missing or unsafe state"
[ "$(wc -c <"$dir/state")" -le 128 ] && [ "$(wc -l <"$dir/state")" = 1 ] || fail "state size"
IFS=' ' read -r magic previous prior_hash extra <"$dir/state"
[ "$magic" = R09-OTA-STATE-1 ] && [ -z "$extra" ] && number "$previous" && hash "$prior_hash" || fail "corrupt state"
[ "$(cat "$dir/state")" = "R09-OTA-STATE-1 $previous $prior_hash" ] || fail "noncanonical state"
[ "$(wc -c <"$dir/state")" -eq "$(printf 'R09-OTA-STATE-1 %s %s\n' "$previous" "$prior_hash" | wc -c)" ] || fail "noncanonical state length"
[ "$previous" -ge "$floor" ] || fail "state below installed floor"
[ "$seq" -ge "$previous" ] || fail "rollback"
if [ "$seq" = "$previous" ]; then
    [ "$digest" = "$prior_hash" ] || fail "same sequence different manifest"
    echo unchanged
    exit 0
fi
if [ "$inspect" = 1 ]; then echo eligible; exit 0; fi
# Do not create persistent state if enrollment is missing. Reserve overlay.
if [ "$fixture" = 0 ]; then
    free=$(df -k /overlay | awk 'END {print $4}')
    [ "${free:-0}" -ge 10244 ] || fail "overlay reserve"
fi
tmp=$(mktemp "$dir/state.XXXXXX")
trap 'rm -f "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
printf 'R09-OTA-STATE-1 %s %s\n' "$seq" "$digest" >"$tmp"
private_file "$tmp" || fail "temporary state metadata"
sync
if [ "$fixture" = 1 ] && [ "$fault" = before-rename ]; then kill -KILL "$$"; fi
mv -f "$tmp" "$dir/state"
sync
if [ "$fixture" = 1 ] && [ "$fault" = after-rename ]; then kill -KILL "$$"; fi
echo advanced
