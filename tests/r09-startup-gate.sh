#!/bin/sh
set -eu
umask 077
base=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
gate="$base/firmware/r09/startup-gate.sh"
root="/tmp/xvcore-r09-gate-fixture-$$"
[ ! -e "$root" ]; mkdir -m 700 "$root" "$root/txn"
trap 'rm -rf "$root"' EXIT
call(){ sh "$gate" --fixture "$root" "$1"; }
reject(){ if call "$1"; then exit 1; fi; }
for s in passwall2 passwall2_server uhttpd mdns-repeater vless-node-curator; do reject "$s"; done
printf 'R09-RESTORE-1 11111111-1111-1111-1111-111111111111 %064d\n' 0 >"$root/txn/service-baseline"
printf writing >"$root/txn/status"
printf '%s %s\n' "$(cat "$root/txn/service-baseline")" "$(cat /proc/sys/kernel/random/boot_id)" >"$root/txn/restore-verified"
printf network >"$root/txn/activation"
reject passwall2; reject uhttpd; reject vless-node-curator
printf passwall >"$root/txn/activation"
call passwall2; reject uhttpd; reject vless-node-curator
printf management >"$root/txn/activation"
call uhttpd; call mdns-repeater; reject vless-node-curator
printf all >"$root/txn/activation"
call vless-node-curator
printf '%s oldboot\n' "$(cat "$root/txn/service-baseline")" >"$root/txn/restore-verified"
reject passwall2
printf accepted >"$root/txn/status"; reject passwall2
cp "$root/txn/service-baseline" "$root/receipt"
call passwall2
printf restoring >"$root/txn/status"; reject passwall2
rm -rf "$root/txn"; call vless-node-curator
chmod 644 "$root/receipt"; reject uhttpd
echo "R09 startup gate fixtures PASS"
