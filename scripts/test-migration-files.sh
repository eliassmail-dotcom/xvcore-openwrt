#!/bin/sh
# Portable fixture: run as root on OpenWrt; never touches real /etc or services.
set -eu
umask 077
base=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
engine="$base/migration-files.sh"; watchdog="$base/migration-watchdog.sh"
for required in \
  "F etc/config/passwall2" \
  "F etc/config/xvcore" \
  "F etc/config/mdns_repeater" \
  "F etc/config/uhttpd" \
  "F etc/config/vless-node-curator" \
  "F etc/uhttpd.crt" \
  "F etc/uhttpd.key" \
  "S etc/config/firewall"; do
  grep -Fxq "$required" "$base/migration-plan.example" || {
    echo "migration-plan.example missing: $required" >&2; exit 1;
  }
done
if grep -Fxq "S etc/config/vless-node-curator" "$base/migration-plan.example"; then
  echo "Curator private UCI must be F replacement, not S snapshot" >&2; exit 1
fi
if grep -Eq '^[FR] usr/' "$base/migration-plan.example"; then
  echo "R08 package-owned binaries must not be copied from the old firmware" >&2; exit 1
fi
grep -Fxq "R etc/vless-node-curator" "$base/migration-plan.example" || {
  echo "Curator persistent state must be restored as a replacement tree" >&2; exit 1;
}
if grep -Eq '^[FSTR] tmp/' "$base/migration-plan.example"; then
  echo "volatile /tmp state must be regenerated, not migrated" >&2; exit 1
fi
[ -f "$engine" ] && [ -f "$watchdog" ] && [ "$(id -u)" = 0 ] || exit 1
root=""; dir=""; wp=""
cleanup(){
  if [ -n "$wp" ]; then kill "$wp" 2>/dev/null || :; wait "$wp" 2>/dev/null || :; fi
  [ -z "$root" ] || rm -rf "$root"
  [ -z "$dir" ] || rm -rf "$dir"
}
trap cleanup EXIT
for scenario in restore apply-fail corrupt unlisted drift symlink hardlink package-path volatile-path timeout payload-changed payload-missing payload-manifest partial-payload plan-changed driver-changed snapshot-changed engine-changed; do
  id="fixture$$$(echo "$scenario" | tr -d "-")"
  root="/tmp/xvcore-fixture-$id"; dir="/tmp/xvcore-migration-$id"
  [ ! -e "$root" ] && [ ! -e "$dir" ] || exit 1
  mkdir -m 700 "$root" "$dir"
  mkdir -p "$root/etc/config" "$root/etc/vless-node-curator" "$root/usr/lib/lua/luci/passwall2" "$root/tmp/.uci"
  printf image-package >"$root/usr/lib/lua/luci/passwall2/xvcore.lua"
  printf volatile-runtime >"$root/tmp/.uci/passwall2"
  printf old >"$root/etc/config/passwall2"; chmod 640 "$root/etc/config/passwall2"; chown 123:456 "$root/etc/config/passwall2"
  printf old-xvcore >"$root/etc/config/xvcore"
  printf old-mdns >"$root/etc/config/mdns_repeater"
  printf old-uhttpd >"$root/etc/config/uhttpd"
  printf old-curator-config >"$root/etc/config/vless-node-curator"
  printf old-cert >"$root/etc/uhttpd.crt"
  printf old-key >"$root/etc/uhttpd.key"
  printf old-firewall >"$root/etc/config/firewall"
  printf old-state >"$root/etc/vless-node-curator/state.tsv"; chmod 600 "$root/etc/vless-node-curator/state.tsv"
  printf untouched >"$root/outside"
  cat >"$dir/plan" <<EOF
F etc/config/passwall2
F etc/config/xvcore
F etc/config/mdns_repeater
F etc/config/uhttpd
F etc/config/vless-node-curator
F etc/uhttpd.crt
F etc/uhttpd.key
S etc/config/firewall
R etc/vless-node-curator
EOF
  mkdir -p "$dir/payload/etc/config" "$dir/payload/etc" "$dir/payload/etc/vless-node-curator"
  printf new >"$dir/payload/etc/config/passwall2"
  printf new-xvcore >"$dir/payload/etc/config/xvcore"
  printf new-mdns >"$dir/payload/etc/config/mdns_repeater"
  printf new-uhttpd >"$dir/payload/etc/config/uhttpd"
  printf new-curator-config >"$dir/payload/etc/config/vless-node-curator"
  printf new-cert >"$dir/payload/etc/uhttpd.crt"
  printf new-key >"$dir/payload/etc/uhttpd.key"
  printf new-state >"$dir/payload/etc/vless-node-curator/state.tsv"
  printf new-pool >"$dir/payload/etc/vless-node-curator/pool.tsv"
  printf "%s\n" "$scenario" >"$dir/service-baseline"
  cat >"$dir/services.sh" <<'EOF'
#!/bin/sh
set -eu
# Verify descriptors are closed at service driver entry.
for fd in 7 8 9; do [ ! -e "/proc/$$/fd/$fd" ] || exit 1; done
case "$1" in
quiescent|start-old|verify-old|verify-new) :;;
stop)
  if [ "$(cat "$3/service-baseline")" = partial-payload ]; then
    if [ ! -e "$3/first-stop" ]; then
      : >"$3/first-stop"; rm "$3/payload/etc/vless-node-curator/state.tsv"
    elif [ ! -e "$3/partial-observed" ]; then
      [ "$(cat "$2/etc/config/passwall2")" = new ] && [ -d "$2/etc/vless-node-curator" ] && [ ! -e "$2/etc/vless-node-curator/state.tsv" ] || exit 1
      : >"$3/partial-observed"
    fi
  fi;;
start-new)
  printf new-state >"$2/etc/vless-node-curator/state.tsv"
  printf added >"$2/etc/vless-node-curator/new.tsv"
  mkdir -p "$2/tmp/.uci"
  printf delta >"$2/tmp/.uci/passwall2"
  [ "$(cat "$3/service-baseline")" != apply-fail ];;
*) exit 1;;
esac
EOF
  cp "$engine" "$dir/engine.sh"
  for op in apply restore; do printf '#!/bin/sh\nexec /bin/sh "%s" %s "%s" "%s"\n' "$dir/engine.sh" "$op" "$dir" "$root" >"$dir/$op.sh"; done
  case "$scenario" in
    package-path)
      # Fully populate both roots so rejection can only come from validate_plan scope.
      mkdir -p "$dir/payload/usr/lib/lua/luci/passwall2"
      printf payload-package >"$dir/payload/usr/lib/lua/luci/passwall2/xvcore.lua"
      printf 'F usr/lib/lua/luci/passwall2/xvcore.lua\n' >>"$dir/plan";;
    volatile-path)
      # Use F: T is independently forbidden outside the Curator state tree.
      mkdir -p "$dir/payload/tmp/.uci"
      printf payload-volatile >"$dir/payload/tmp/.uci/passwall2"
      printf 'F tmp/.uci/passwall2\n' >>"$dir/plan";;
    unlisted) printf bad >"$dir/payload/extra";;
    symlink) rm "$root/etc/vless-node-curator/state.tsv"; ln -s "$root/outside" "$root/etc/vless-node-curator/state.tsv";;
    hardlink) ln "$root/etc/config/passwall2" "$root/hardlink";;
  esac
  case "$scenario" in
    unlisted|symlink|hardlink|package-path|volatile-path) if sh "$dir/engine.sh" prepare "$dir" "$root"; then exit 1; fi;;
    *)
      sh "$dir/engine.sh" prepare "$dir" "$root"
      case "$scenario" in
        corrupt) printf bad >"$dir/before/etc/config/passwall2"; if sh "$dir/engine.sh" verify "$dir" "$root"; then exit 1; fi;;
        drift) printf drift >"$root/etc/config/passwall2"; if sh "$dir/engine.sh" verify "$dir" "$root"; then exit 1; fi;;
        *)
          sh "$dir/engine.sh" verify "$dir" "$root"
          seconds=20; [ "$scenario" != timeout ] || seconds=3
          sh "$watchdog" arm "$dir" "$seconds" & wp=$!
          n=0; while [ ! -f "$dir/status" ]; do n=$((n+1)); [ "$n" -le 10 ] || exit 1; sleep 1; done
          if [ "$scenario" = timeout ]; then wait "$wp"; wp="";
          elif [ "$scenario" = apply-fail ] || [ "$scenario" = partial-payload ]; then
            if sh "$watchdog" write "$dir"; then exit 1; fi
            if [ "$scenario" = partial-payload ]; then [ -f "$dir/partial-observed" ]; fi
          else
            sh "$watchdog" write "$dir"; [ "$(cat "$root/etc/config/passwall2")" = new ]
            [ "$(cat "$root/etc/config/xvcore")" = new-xvcore ]
            [ "$(cat "$root/etc/config/mdns_repeater")" = new-mdns ]
            [ "$(cat "$root/etc/config/uhttpd")" = new-uhttpd ]
            [ "$(cat "$root/etc/config/vless-node-curator")" = new-curator-config ]
            [ "$(cat "$root/etc/uhttpd.crt")" = new-cert ]
            [ "$(cat "$root/etc/uhttpd.key")" = new-key ]
            [ "$(cat "$root/etc/vless-node-curator/state.tsv")" = new-state ]
            [ "$(cat "$root/usr/lib/lua/luci/passwall2/xvcore.lua")" = image-package ]
            [ "$(cat "$root/etc/config/firewall")" = old-firewall ]
            case "$scenario" in
              payload-changed) printf damaged >"$dir/payload/etc/config/passwall2";;
              payload-missing) rm -rf "$dir/payload";;
              payload-manifest) rm "$dir/payload.manifest" "$dir/PAYLOAD-SEALED";;
              plan-changed) printf 'S tmp/vless-node-curator.log\n' >>"$dir/plan";;
              driver-changed) printf '\n# changed\n' >>"$dir/services.sh";;
              snapshot-changed) printf damaged >"$dir/before/etc/config/passwall2";;
              engine-changed) printf '\n# changed\n' >>"$dir/engine.sh";;
            esac
            case "$scenario" in
              plan-changed|driver-changed|snapshot-changed|engine-changed)
                if sh "$watchdog" rollback "$dir"; then exit 1; fi
                [ "$(cat "$dir/status")" = restore_failed ]
                [ "$(cat "$root/etc/config/passwall2")" = new ]
                if wait "$wp"; then exit 1; fi; wp=""
                [ "$(cat "$root/outside")" = untouched ]
                cleanup; root=""; dir=""; wp=""
                printf "PASS %s\n" "$scenario"; continue;;
              *) sh "$watchdog" rollback "$dir";;
            esac
          fi
          sh "$watchdog" rollback "$dir"
          if [ -n "$wp" ]; then wait "$wp"; wp=""; fi
          [ "$(cat "$dir/status")" = restored ]
          [ "$(cat "$root/etc/config/passwall2")" = old ]
          [ "$(cat "$root/etc/config/xvcore")" = old-xvcore ]
          [ "$(cat "$root/etc/config/mdns_repeater")" = old-mdns ]
          [ "$(cat "$root/etc/config/uhttpd")" = old-uhttpd ]
          [ "$(cat "$root/etc/config/vless-node-curator")" = old-curator-config ]
          [ "$(cat "$root/etc/uhttpd.crt")" = old-cert ]
          [ "$(cat "$root/etc/uhttpd.key")" = old-key ]
          [ "$(cat "$root/etc/config/firewall")" = old-firewall ]
          [ "$(ls -ldn "$root/etc/config/passwall2" | awk '{print $1 ":" $3 ":" $4}')" = "-rw-r-----:123:456" ]
          [ "$(cat "$root/usr/lib/lua/luci/passwall2/xvcore.lua")" = image-package ]
          [ "$(cat "$root/etc/vless-node-curator/state.tsv")" = old-state ] && [ ! -e "$root/etc/vless-node-curator/new.tsv" ];;
      esac;;
  esac
  case "$scenario" in
    package-path) [ "$(cat "$root/usr/lib/lua/luci/passwall2/xvcore.lua")" = image-package ];;
    volatile-path) [ "$(cat "$root/tmp/.uci/passwall2")" = volatile-runtime ];;
  esac
  [ "$(cat "$root/outside")" = untouched ]
  cleanup; root=""; dir=""; wp=""
  printf "PASS %s\n" "$scenario"
done
echo "18 portable callback fixture cases passed"
