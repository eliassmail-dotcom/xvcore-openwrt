#!/bin/sh
# R09 startup admission. Normal boot uses a durable accepted receipt.
# Unaccepted transaction permits are current-boot and phase bound.
set -eu
LC_ALL=C; export LC_ALL
base=/etc/xvcore-r09/restore
if [ "$#" = 3 ] && [ "$1" = --fixture ]; then
    case "$2" in /tmp/xvcore-r09-gate-fixture-*) base=$2;; *) exit 64;; esac
    shift 2
fi
[ "$#" = 1 ] || exit 64
svc=$1
case "$svc" in passwall2|passwall2_server|uhttpd|mdns-repeater|vless-node-curator) ;; *) exit 64;; esac
private_dir(){ [ -d "$1" ] && [ ! -L "$1" ] && [ "$(ls -ldn "$1" | awk '{print $1 ":" $3 ":" $4}')" = drwx------:0:0 ]; }
private_file(){ [ -f "$1" ] && [ ! -L "$1" ] && [ "$(ls -ldn "$1" | awk '{print $1 ":" $2 ":" $3 ":" $4}')" = '-rw-------:1:0:0' ]; }
valid_record(){ awk 'NR==1 && NF==3 && $1=="R09-RESTORE-1" && length($2)==36 && $2~/^[0-9a-f-]+$/ && length($3)==64 && $3~/^[0-9a-f]+$/{ok=1} END{exit !(NR==1&&ok)}' "$1"; }
private_dir "$base" || exit 1
[ "$base" != /etc/xvcore-r09/restore ] || private_dir /etc/xvcore-r09 || exit 1
txn="$base/txn"
if [ ! -e "$txn" ] && [ ! -L "$txn" ]; then
    private_file "$base/receipt" && valid_record "$base/receipt"
    exit $?
fi
private_dir "$txn" && private_file "$txn/status" && private_file "$txn/service-baseline" && valid_record "$txn/service-baseline" || exit 1
case "$(cat "$txn/status")" in
accepted)
    private_file "$base/receipt" && cmp -s "$base/receipt" "$txn/service-baseline";;
writing|ready)
    private_file "$txn/restore-verified" && private_file "$txn/activation" || exit 1
    [ "$(cat "$txn/restore-verified")" = "$(cat "$txn/service-baseline") $(cat /proc/sys/kernel/random/boot_id)" ] || exit 1
    phase=$(cat "$txn/activation")
    case "$phase:$svc" in
      passwall:passwall2|management:passwall2|management:passwall2_server|management:uhttpd|management:mdns-repeater|all:*) exit 0;;
      *) exit 1;;
    esac;;
*) exit 1;;
esac
