#!/bin/sh
# Arm only after a verified local restore.sh exists; no services modified by this runner itself.
set -eu
umask 077
dir="${1:-}"
timeout="${2:-}"
case "$dir" in /tmp/xvcore-migration-*) ;; *) exit 64;; esac
case "${dir#/tmp/xvcore-migration-}" in ''|*[!A-Za-z0-9]*) exit 64;; esac
case "$timeout" in ''|*[!0-9]*) exit 64;; esac
[ "$timeout" -ge 1 ] && [ "$timeout" -le 1800 ] || exit 64
[ -d "$dir" ] && [ ! -L "$dir" ] && [ -f "$dir/restore.sh" ] && [ ! -L "$dir/restore.sh" ] && [ ! -e "$dir/accepted" ] && [ ! -e "$dir/status" ] || exit 65
exec 9>"$dir/watchdog.lock"
flock -n 9 || exit 75
printf '%s\n' "$$" >"$dir/watchdog.pid"
printf '%s\n' armed >"$dir/status"
trap '' HUP
n=0
while [ "$n" -lt "$timeout" ]; do
 if [ -f "$dir/accepted" ]; then printf '%s\n' accepted >"$dir/status";exit 0;fi
 sleep 1
 n=$((n+1))
done
if [ -f "$dir/accepted" ]; then printf '%s\n' accepted >"$dir/status";exit 0;fi
printf '%s\n' restoring >"$dir/status"
if /bin/sh "$dir/restore.sh" 9>&-; then
 printf '%s\n' restored >"$dir/status"
else
 printf '%s\n' restore_failed >"$dir/status";exit 1
fi
