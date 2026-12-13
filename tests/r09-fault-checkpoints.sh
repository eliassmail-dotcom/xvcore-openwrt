#!/bin/sh
# Kill the actual migration engine at each fixture-only durable checkpoint.
set -eu
umask 077
base=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
engine="$base/scripts/migration-files.sh"; watchdog="$base/scripts/migration-watchdog.sh"
validator="$base/firmware/r09/validate-payload.sh"
[ "$(id -u)" = 0 ]
work=$(mktemp -d)
root=""; dir=""
cleanup(){ [ -z "$root" ] || rm -rf "$root"; [ -z "$dir" ] || rm -rf "$dir"; rm -rf "$work"; }
trap cleanup EXIT
sh "$engine" --r09-plan >"$work/plan"
{
    printf '%s\n' stop-intent stop-complete
    while read -r mode path; do
        printf '%s\n' "install-intent:$path" "install-temp-ready:$path" "install-complete:$path"
        [ "$mode" != R ] || printf '%s\n' "install-tree-removed:$path"
    done <"$work/plan"
    printf '%s\n' payload-verified services-intent services-started health-verified
} >"$work/checkpoints"
paths=$(sh "$validator" --list)
n=0; peak=0
while IFS= read -r fault; do
    n=$((n+1))
    root="/tmp/xvcore-fixture-r09fault$$$n"; dir="/tmp/xvcore-migration-r09fault$$$n"
    [ ! -e "$root" ] && [ ! -e "$dir" ]
    mkdir -m 700 "$root" "$dir"
    for p in "$root" "$dir/payload"; do mkdir -p "$p/etc/config" "$p/etc/dropbear" "$p/etc/vless-node-curator"; done
    for p in $paths; do printf original >"$root/$p"; printf restored >"$dir/payload/$p"; done
    cp "$work/plan" "$dir/plan"; cp "$engine" "$dir/engine.sh"
    printf fixture >"$dir/service-baseline"
  printf fixture >"$dir/contract"
    cat >"$dir/services.sh" <<'EOF'
#!/bin/sh
set -eu
case "$1" in quiescent|revoke|stop|start-old|verify-old|start-new|verify-new) :;; *) exit 1;; esac
EOF
    for op in apply restore; do printf '#!/bin/sh\nexec /bin/sh "%s" %s "%s" "%s"\n' "$dir/engine.sh" "$op" "$dir" "$root" >"$dir/$op.sh"; done
    sh "$dir/engine.sh" prepare "$dir" "$root" >/dev/null
    printf writing >"$dir/status"; printf oldboot >"$dir/boot-id"; printf '%s\n' "$fault" >"$dir/fault-at"
    if sh "$dir/engine.sh" apply "$dir" "$root" >/dev/null 2>&1; then echo "fault did not fire" >&2; exit 1; fi
    [ "$(cat "$dir/step")" = "$fault" ]
    rm "$dir/fault-at"
    sh "$watchdog" recover "$dir"
    sh "$watchdog" recover "$dir"
    [ "$(cat "$dir/status")" = restored ]
    for p in $paths; do [ "$(cat "$root/$p")" = original ]; done
    [ -z "$(find "$root" -name '*.xvcore-txn' -print)" ]
    p=$(awk -F= '$1=="peak_txn_kib"{print $2}' "$dir/metrics")
    [ "$p" -gt 0 ]; [ "$p" -le "$peak" ] || peak=$p
    rm -rf "$root" "$dir"; root=""; dir=""
done <"$work/checkpoints"
printf 'R09 fault checkpoints PASS: %s; synthetic transaction peak KiB: %s\n' "$n" "$peak"
