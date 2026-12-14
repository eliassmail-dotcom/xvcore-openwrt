#!/bin/sh
# R09 persistent-protocol fixture: simulate process/power interruption; never touch /etc.
set -eu
umask 077
base=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
engine="$base/scripts/migration-files.sh"; watchdog="$base/scripts/migration-watchdog.sh"
validator="$base/firmware/r09/validate-payload.sh"
[ "$(id -u)" = 0 ]
root=""; dir=""; wp=""
cleanup(){
  if [ -n "$wp" ]; then kill "$wp" 2>/dev/null || :; wait "$wp" 2>/dev/null || :; fi
  [ -z "$root" ] || rm -rf "$root"
  [ -z "$dir" ] || rm -rf "$dir"
  root=""; dir=""; wp=""
}
trap cleanup EXIT
for scenario in normal accepted reboot partial extra missing plan ota-plan ota-extra; do
  root="/tmp/xvcore-fixture-r09$$$scenario"
  dir="/tmp/xvcore-migration-r09$$$scenario"
  [ ! -e "$root" ] && [ ! -e "$dir" ]
  mkdir -m 700 "$root" "$dir"
  for p in "$root" "$dir/payload"; do mkdir -p "$p/etc/config" "$p/etc/dropbear" "$p/etc/vless-node-curator"; done
  mkdir -m 700 "$root/etc/xvcore-ota"
  printf 'R09-OTA-STATE-1 9 %064d\n' 0 >"$root/etc/xvcore-ota/state"
  cp "$root/etc/xvcore-ota/state" "$dir/ota-sentinel"
  paths=$(sh "$validator" --list)
  for p in $paths; do printf old >"$root/$p"; printf new >"$dir/payload/$p"; done
  sh "$engine" --r09-plan >"$dir/plan"
  test "$(wc -l <"$dir/plan")" -eq 23
  cp "$engine" "$dir/engine.sh"
  printf fixture >"$dir/service-baseline"
  printf fixture >"$dir/contract"
  cat >"$dir/services.sh" <<'EOF'
#!/bin/sh
set -eu
case "$1" in quiescent|revoke|stop|start-old|verify-old|start-new|verify-new) :;; *) exit 1;; esac
EOF
  for op in apply restore; do printf '#!/bin/sh\nexec /bin/sh "%s" %s "%s" "%s"\n' "$dir/engine.sh" "$op" "$dir" "$root" >"$dir/$op.sh"; done
  case "$scenario" in
    extra) : >"$dir/payload/etc/vless-node-curator/tx-pending";;
    missing) rm "$dir/payload/etc/dropbear/dropbear_rsa_host_key";;
    plan) printf 'F etc/config/xray\n' >>"$dir/plan";;
    ota-plan) printf 'F etc/xvcore-ota/state\n' >>"$dir/plan";;
    ota-extra) mkdir "$dir/payload/etc/xvcore-ota"; printf overwrite >"$dir/payload/etc/xvcore-ota/state";;
  esac
  case "$scenario" in
    extra|missing|plan|ota-plan|ota-extra)
      if sh "$dir/engine.sh" prepare "$dir" "$root"; then exit 1; fi;;
    *)
      sh "$dir/engine.sh" prepare "$dir" "$root"
      sh "$dir/engine.sh" verify "$dir" "$root"
      sh "$watchdog" arm "$dir" 120 & wp=$!
      n=0; while [ ! -f "$dir/status" ]; do n=$((n+1)); [ "$n" -le 10 ]; sleep 1; done
      if [ "$scenario" = partial ]; then
        kill "$wp"; wait "$wp" || :; wp=""
        printf writing >"$dir/status"
        : >"$dir/mutation-started"
        printf interrupted >"$root/etc/config/network"
        printf partial >"$root/etc/config/wireless.xvcore-txn"
        printf oldboot >"$dir/boot-id"
        sh "$watchdog" recover "$dir"
      else
        sh "$watchdog" write "$dir"
        [ "$(cat "$root/etc/config/network")" = new ]
        case "$scenario" in
          accepted)
            sh "$watchdog" accept "$dir"; wait "$wp"; wp=""
            sh "$watchdog" recover "$dir";;
          reboot)
            kill "$wp"; wait "$wp" || :; wp=""
            printf oldboot >"$dir/boot-id"
            sh "$watchdog" recover "$dir";;
          normal)
            sh "$watchdog" rollback "$dir"; wait "$wp"; wp="";;
        esac
      fi
      expected=old; status=restored
      if [ "$scenario" = accepted ]; then expected=new; status=accepted; fi
      [ "$(cat "$dir/status")" = "$status" ]
      for p in $paths; do [ "$(cat "$root/$p")" = "$expected" ]; done
      [ ! -e "$root/etc/config/wireless.xvcore-txn" ]
      sh "$watchdog" recover "$dir"
      ;;
  esac
  cmp -s "$root/etc/xvcore-ota/state" "$dir/ota-sentinel"
  cleanup
  echo "R09 migration profile PASS: $scenario (OTA state unchanged)"
done
