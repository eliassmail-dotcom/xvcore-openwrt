#!/bin/sh
# Read-only conservative budget for incremental tmpfs allocation, in bytes.
set -eu
LC_ALL=C; export LC_ALL
[ "$#" = 1 ] || exit 64
case "$1" in ''|*[!0-9]*) exit 1;; esac
[ "${#1}" -le 8 ] && [ "$1" -le 33554432 ] || exit 1
awk '$2=="/tmp" && $3=="tmpfs" {n++} END {exit n!=1}' /proc/mounts
mem=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)
tmp=$(df -k /tmp | awk 'END {print $4}')
overlay=$(df -k /overlay | awk 'END {print $4}')
for n in "$mem" "$tmp" "$overlay"; do
    case "$n" in ''|*[!0-9]*) exit 1;; esac
    [ "${#n}" -le 9 ] || exit 1
done
# 2 MiB bounded working margin (TLS, hash/stream and metadata); preserve
# 50 MiB available RAM AFTER projected incremental tmpfs allocation.
extra=$((($1+1023)/1024+2048))
[ "$mem" -ge "$((51200+extra))" ] && [ "$tmp" -ge "$extra" ] && [ "$overlay" -ge 10240 ]
