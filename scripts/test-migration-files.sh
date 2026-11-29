#!/bin/sh
# Portable fixture: run as root on OpenWrt; never touches real /etc or services.
set -eu
umask 077
base=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
engine="$base/migration-files.sh"; watchdog="$base/migration-watchdog.sh"
[ -f "$engine" ] && [ -f "$watchdog" ] && [ "$(id -u)" = 0 ] || exit 1
root=""; dir=""; wp=""
cleanup(){
  if [ -n "$wp" ]; then kill "$wp" 2>/dev/null || :; wait "$wp" 2>/dev/null || :; fi
  [ -z "$root" ] || rm -rf "$root"
  [ -z "$dir" ] || rm -rf "$dir"
}
trap cleanup EXIT
for scenario in restore apply-fail corrupt unlisted drift symlink hardlink timeout; do
  id="fixture$$$(echo "$scenario" | tr -d "-")"
  root="/tmp/xvcore-fixture-$id"; dir="/tmp/xvcore-migration-$id"
  [ ! -e "$root" ] && [ ! -e "$dir" ] || exit 1
  mkdir -m 700 "$root" "$dir"
  mkdir -p "$root/etc/config" "$root/etc/vless-node-curator" "$root/usr/lib/lua/luci/passwall2" "$root/tmp/.uci"
  printf old >"$root/etc/config/passwall2"; chmod 640 "$root/etc/config/passwall2"; chown 123:456 "$root/etc/config/passwall2"
  printf old-state >"$root/etc/vless-node-curator/state.tsv"; chmod 600 "$root/etc/vless-node-curator/state.tsv"
  printf untouched >"$root/outside"
  cat >"$dir/plan" <<EOF
F etc/config/passwall2
F usr/lib/lua/luci/passwall2/xvcore.lua
S tmp/.uci/passwall2
T etc/vless-node-curator
EOF
  mkdir -p "$dir/payload/etc/config" "$dir/payload/usr/lib/lua/luci/passwall2"
  printf new >"$dir/payload/etc/config/passwall2"
  printf module >"$dir/payload/usr/lib/lua/luci/passwall2/xvcore.lua"
  printf "%s\n" "$scenario" >"$dir/service-baseline"
  cat >"$dir/services.sh" <<'EOF'
#!/bin/sh
set -eu
# Verify descriptors are closed at service driver entry.
for fd in 7 8 9; do [ ! -e "/proc/$$/fd/$fd" ] || exit 1; done
case "$1" in
quiescent|stop|start-old|verify-old|verify-new) :;;
start-new)
  printf new-state >"$2/etc/vless-node-curator/state.tsv"
  printf added >"$2/etc/vless-node-curator/new.tsv"
  printf delta >"$2/tmp/.uci/passwall2"
  [ "$(cat "$3/service-baseline")" != apply-fail ];;
*) exit 1;;
esac
EOF
  for op in apply restore; do printf '#!/bin/sh\nexec /bin/sh "%s" %s "%s" "%s"\n' "$engine" "$op" "$dir" "$root" >"$dir/$op.sh"; done
  case "$scenario" in
    unlisted) printf bad >"$dir/payload/extra";;
    symlink) rm "$root/etc/vless-node-curator/state.tsv"; ln -s "$root/outside" "$root/etc/vless-node-curator/state.tsv";;
    hardlink) ln "$root/etc/config/passwall2" "$root/hardlink";;
  esac
  case "$scenario" in
    unlisted|symlink|hardlink) if sh "$engine" prepare "$dir" "$root"; then exit 1; fi;;
    *)
      sh "$engine" prepare "$dir" "$root"
      case "$scenario" in
        corrupt) printf bad >"$dir/before/etc/config/passwall2"; if sh "$engine" verify "$dir" "$root"; then exit 1; fi;;
        drift) printf drift >"$root/etc/config/passwall2"; if sh "$engine" verify "$dir" "$root"; then exit 1; fi;;
        *)
          sh "$engine" verify "$dir" "$root"
          seconds=20; [ "$scenario" != timeout ] || seconds=3
          sh "$watchdog" arm "$dir" "$seconds" & wp=$!
          n=0; while [ ! -f "$dir/status" ]; do n=$((n+1)); [ "$n" -le 10 ] || exit 1; sleep 1; done
          if [ "$scenario" = timeout ]; then wait "$wp"; wp="";
          elif [ "$scenario" = apply-fail ]; then if sh "$watchdog" write "$dir"; then exit 1; fi;
          else sh "$watchdog" write "$dir"; [ "$(cat "$root/etc/config/passwall2")" = new ]; sh "$watchdog" rollback "$dir"; fi
          sh "$watchdog" rollback "$dir"
          if [ -n "$wp" ]; then wait "$wp"; wp=""; fi
          [ "$(cat "$dir/status")" = restored ]
          [ "$(cat "$root/etc/config/passwall2")" = old ]
          [ "$(ls -ldn "$root/etc/config/passwall2" | awk '{print $1 ":" $3 ":" $4}')" = "-rw-r-----:123:456" ]
          [ ! -e "$root/usr/lib/lua/luci/passwall2/xvcore.lua" ] && [ ! -e "$root/tmp/.uci/passwall2" ]
          [ "$(cat "$root/etc/vless-node-curator/state.tsv")" = old-state ] && [ ! -e "$root/etc/vless-node-curator/new.tsv" ];;
      esac;;
  esac
  [ "$(cat "$root/outside")" = untouched ]
  cleanup; root=""; dir=""; wp=""
  printf "PASS %s\n" "$scenario"
done
echo "8 portable callback fixture cases passed"
