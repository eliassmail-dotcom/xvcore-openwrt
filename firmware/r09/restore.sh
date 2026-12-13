#!/bin/sh
# R09 restore controller: one offline-approved local transaction, no sysupgrade.
set -eu
umask 077
LC_ALL=C; export LC_ALL
self=/usr/libexec/xvcore-r09
base=/etc/xvcore-r09/restore
txn="$base/txn"
fail(){ echo "r09 restore: $1" >&2; exit 1; }
[ "$(id -u)" = 0 ] || fail "root required"
private_dir(){ [ -d "$1" ] && [ ! -L "$1" ] && [ "$(ls -ldn "$1" | awk '{print $1 ":" $3 ":" $4}')" = drwx------:0:0 ]; }
ensure_dir(){ if [ ! -e "$1" ] && [ ! -L "$1" ]; then mkdir -m 700 "$1"; fi; private_dir "$1" || fail "unsafe directory"; }
status(){ cat "$txn/status" 2>/dev/null || :; }
receipt(){
    [ "$(status)" = accepted ] || fail "transaction not accepted"
    sh "$txn/engine.sh" verify-accepted "$txn" / >/dev/null || fail "accepted transaction seal"
    [ -f "$txn/service-baseline" ] && [ -f "$txn/restore-verified" ] || fail "acceptance evidence missing"
    [ "$(cat "$txn/restore-verified")" = "$(cat "$txn/service-baseline") $(cat "$txn/boot-id")" ] || fail "acceptance evidence mismatch"
    cp "$txn/service-baseline" "$base/receipt.new"
    chmod 600 "$base/receipt.new"; mv -f "$base/receipt.new" "$base/receipt"; sync
    "$self/startup-gate" passwall2 || fail "accepted receipt not valid"
}
cleanup_accepted(){
    [ "$(status)" = accepted ] && [ -f "$base/receipt" ] && cmp -s "$base/receipt" "$txn/service-baseline" || fail "cleanup gate"
    # Keep only numeric peak accounting and the accepted receipt, never private backups.
    [ ! -f "$txn/budget" ] || cp "$txn/budget" "$base/last-budget"
    [ ! -f "$txn/metrics" ] || cp "$txn/metrics" "$base/last-metrics"
    [ ! -e "$base/cleanup-accepted" ] && [ ! -L "$base/cleanup-accepted" ] || fail "cleanup collision"
    mv "$txn" "$base/cleanup-accepted"; sync
    rm -rf "$base/cleanup-accepted"; sync
}
case "${1:-}" in
launch)
    [ "$#" = 3 ] || fail "usage: restore launch STAGED_ROOT TRUSTED_STAGE_SHA256"
    stage=$2; digest=$3
    sh "$self/validate-payload" "$stage" "$digest"
    case "$stage" in /tmp/xvcore-r09-stage-*) ;; *) fail "not a derived staging root";; esac
    board=$(ubus call system board 2>/dev/null) || fail "board identity unavailable"
    [ "$(printf '%s' "$board" | jsonfilter -e '@.board_name')" = xiaomi,mi-router-ax3000t ] && [ "$(printf '%s' "$board" | jsonfilter -e '@.release.version')" = 25.12.6 ] || fail "incompatible target board/release"
    ensure_dir /etc/xvcore-r09; ensure_dir "$base"
    [ ! -L "$base/launch.lock" ] || fail "unsafe lock"
    exec 6>"$base/launch.lock"; flock -n 6 || fail "restore already running"
    [ ! -e "$base/receipt" ] && [ ! -L "$base/receipt" ] && [ ! -e "$txn" ] && [ ! -L "$txn" ] || fail "existing restore state"
    # Secure SSH bootstrap must already carry both host keys and authorized_keys.
    for p in authorized_keys dropbear_ed25519_host_key dropbear_rsa_host_key; do
        cmp -s "/etc/dropbear/$p" "$stage/etc/dropbear/$p" || fail "SSH bootstrap mismatch"
    done
    paths=$(sh "$self/validate-payload" --list)
    data=$(du -sk "$stage" | awk '{print $1}')
    before=0
    for p in $paths; do
        if [ -f "/$p" ]; then n=$(wc -c <"/$p"); before=$((before+((n+4095)/4096)*4+4)); fi
    done
    if [ -d /etc/vless-node-curator ]; then n=$(du -sk /etc/vless-node-curator | awk '{print $1}'); before=$((before+n)); fi
    # Include persistent payload, before, temporary destination, journal/slack,
    # and rollback copies. Enforce an additional 10 MiB free overlay reserve.
    required=$((3*data+2*before+2048))
    free=$(df -k /overlay | awk 'END {print $4}')
    mem=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)
    [ "${free:-0}" -ge "$((10240+required))" ] && [ "${mem:-0}" -ge "$((51200+1024))" ] || fail "aggregate resource preflight"
    mkdir -m 700 "$txn" "$txn/payload"
    for p in etc etc/config etc/dropbear etc/vless-node-curator; do mkdir -m 700 "$txn/payload/$p"; done
    for p in $paths; do
        cp "$stage/$p" "$txn/payload/$p"; chmod 600 "$txn/payload/$p"
        (cd "$txn/payload" && sha256sum "$p") >>"$txn/copied.manifest"
    done
    cmp -s "$stage/SHA256SUMS" "$txn/copied.manifest" || fail "staging changed"
    sh "$self/validate-payload" "$stage" "$digest" >/dev/null
    printf 'staged_kib=%s\nbefore_kib=%s\nestimated_peak_kib=%s\ninitial_free_kib=%s\n' "$data" "$before" "$required" "$free" >"$txn/budget"
    cp "$self/migration-files" "$txn/engine.sh"; cp "$self/services" "$txn/services.sh"
    id=$(cat /proc/sys/kernel/random/uuid)
    printf 'R09-RESTORE-1 %s %s\n' "$id" "$digest" >"$txn/service-baseline"
    printf 'schema=1\nsource_contract=R08\ntarget=R09\nboard=xiaomi,mi-router-ax3000t\nrelease=25.12.6\nprofile=stock\nstaged_sha256=%s\n' "$digest" >"$txn/contract"
    sh "$txn/engine.sh" --r09-plan >"$txn/plan"
    for op in apply restore; do printf '#!/bin/sh\nexec /bin/sh "%s/engine.sh" %s "%s" /\n' "$txn" "$op" "$txn" >"$txn/$op.sh"; done
    sh "$txn/engine.sh" prepare "$txn" /
    sh "$txn/engine.sh" verify "$txn" /
    sync
    nohup "$self/restore" worker </dev/null >"$txn/worker.log" 2>&1 6>&- &
    echo "R09 transaction launched";;
worker)
    private_dir "$base" && private_dir "$txn" || fail "missing transaction"
    exec 6>"$base/launch.lock"; flock -x 6
    [ -z "$(status)" ] || fail "transaction already started"
    sh "$self/migration-watchdog" arm "$txn" 1200 6>&- & wp=$!
    n=0; while [ "$(status)" != armed ]; do n=$((n+1)); [ "$n" -le 15 ] || fail "watchdog arm timeout"; sleep 1; done
    if ! sh "$self/migration-watchdog" write "$txn" 6>&-; then wait "$wp" || :; fail "restore failed"; fi
    sh "$self/migration-watchdog" accept "$txn" 6>&-
    wait "$wp"
    receipt
    cleanup_accepted
    echo "R09 restore accepted";;
boot)
    if [ ! -e "$txn" ] && [ ! -L "$txn" ]; then
        if "$self/startup-gate" passwall2 && private_dir "$base/cleanup-accepted"; then rm -rf "$base/cleanup-accepted"; sync; fi
        if [ ! -e "$base/receipt" ] && private_dir "$base/cleanup-restored"; then rm -rf "$base/cleanup-restored"; sync; fi
        exit 0
    fi
    private_dir /etc/xvcore-r09 && private_dir "$base" && private_dir "$txn" || fail "unsafe recovery state"
    case "$(status)" in
      accepted) receipt; cleanup_accepted;;
      restored) :;;
      "") [ ! -e "$txn/mutation-started" ] || fail "ambiguous journal";;
      *)
        export R09_BOOT_RECOVERY=1
        sh "$self/migration-watchdog" recover "$txn" || fail "boot recovery failed";;
    esac;;
status)
    if [ -f "$base/receipt" ] && [ ! -e "$txn" ]; then echo accepted
    elif [ -d "$txn" ]; then printf 'status=%s\n' "$(status)"; [ ! -f "$txn/step" ] || cat "$txn/step"
    else echo not-restored; fi;;
cleanup-restored)
    [ "$#" = 1 ] && private_dir "$base" && private_dir "$txn" || fail "missing transaction"
    exec 6>"$base/launch.lock"; flock -n 6 || fail "restore busy"
    case "$(status)" in restored) :;; "") [ ! -e "$txn/mutation-started" ] || fail "ambiguous transaction";; *) fail "not safe to clean";; esac
    [ ! -e "$base/receipt" ] || fail "unexpected receipt"
    [ ! -e "$base/cleanup-restored" ] && [ ! -L "$base/cleanup-restored" ] || fail "cleanup collision"
    mv "$txn" "$base/cleanup-restored"; sync
    rm -rf "$base/cleanup-restored"; sync;;
*) fail "usage: restore launch|status|cleanup-restored|boot";;
esac
