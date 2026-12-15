#!/bin/sh
set -eu
umask 077
base=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
state="$base/firmware/ota/state.sh"
dir="/tmp/xvcore-ota-state-fixture-$$"
[ "$(id -u)" = 0 ] && [ ! -e "$dir" ]
mkdir -m 700 "$dir"
trap 'rm -rf "$dir"' EXIT
h1=$(printf a | sha256sum | awk '{print $1}')
h2=$(printf b | sha256sum | awk '{print $1}')
h3=$(printf c | sha256sum | awk '{print $1}')
record(){ printf 'R09-OTA-STATE-1 %s %s\n' "$1" "$2" >"$dir/state"; }
run(){ sh "$state" --fixture "$dir" "$@"; }
reject(){ if run "$@"; then echo "unexpected acceptance: $*" >&2; exit 1; fi; }
reject 9 10 "$h1"
record 9 "$h1"
test "$(run 9 9 "$h1")" = unchanged
cp "$dir/state" "$dir/inspect-before"
test "$(sh "$state" --inspect --fixture "$dir" 9 10 "$h2")" = eligible
cmp -s "$dir/state" "$dir/inspect-before"
reject 9 9 "$h2"
reject 9 8 "$h1"
test "$(run 9 10 "$h2")" = advanced
test "$(run 9 10 "$h2")" = unchanged
reject 9 9 "$h1"
reject 11 12 "$h3"
cp "$dir/state" "$dir/stable"
# Concurrent access cannot overwrite state or block indefinitely.
(
  exec 8<>"$dir/lock"; flock -x 8; : >"$dir/locked"; sleep 3
) & lp=$!
n=0; while [ ! -e "$dir/locked" ]; do n=$((n+1)); [ "$n" -lt 10 ]; sleep 1; done
reject 9 11 "$h3"; cmp -s "$dir/state" "$dir/stable"
wait "$lp"
for phase in before-rename after-rename; do
    record 10 "$h2"
    rc=0
    OTA_FIXTURE_FAULT="$phase" run 9 11 "$h3" || rc=$?
    [ "$rc" = 137 ] || { echo "expected SIGKILL $phase got $rc" >&2; exit 1; }
    if [ "$phase" = before-rename ]; then cmp -s "$dir/state" "$dir/stable"
    else [ "$(cat "$dir/state")" = "R09-OTA-STATE-1 11 $h3" ]; reject 9 10 "$h2"; fi
    run 9 11 "$h3" >/dev/null
    [ "$(cat "$dir/state")" = "R09-OTA-STATE-1 11 $h3" ]
done
for bad in "R09-OTA-STATE-1 011 $h3" "R09-OTA-STATE-1 11  $h3" "bad"; do
    printf '%s\n' "$bad" >"$dir/state"; reject 9 12 "$h1"
done
record 11 "$h3"; printf '\n' >>"$dir/state"; reject 9 12 "$h1"
record 11 "$h3"; chmod 644 "$dir/state"; reject 9 12 "$h1"; chmod 600 "$dir/state"
mv "$dir/state" "$dir/linked"; ln -s "$dir/linked" "$dir/state"; reject 9 12 "$h1"; rm "$dir/state"
ln "$dir/linked" "$dir/state"; reject 9 12 "$h1"; rm "$dir/state" "$dir/linked"
reject 9 12 "$h1"
echo "P1.1 C durable state / rollback / concurrency / interruption PASS"
