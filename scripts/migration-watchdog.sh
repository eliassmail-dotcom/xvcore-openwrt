#!/bin/sh
# R0.4 state protocol. No marker-based acceptance. All callbacks are synchronous.
set -eu
umask 077
cmd="${1:-}"; dir="${2:-}"
case "$dir" in /tmp/xvcore-migration-*) ;; *) exit 64;; esac
case "${dir#/tmp/xvcore-migration-}" in ''|*[!A-Za-z0-9]*) exit 64;; esac
[ -d "$dir" ] && [ ! -L "$dir" ] && [ -f "$dir/restore.sh" ] && [ ! -L "$dir/restore.sh" ] || exit 65
# Installer must use private root-owned dir; no other writers or background mutation.
exec 9>"$dir/state.lock"
exec 8>"$dir/writer.lock"
state() { cat "$dir/status" 2>/dev/null || :; }
setstate() { printf "%s\n" "$1" >"$dir/status.$$"; mv -f "$dir/status.$$" "$dir/status"; }
now() { read -r u rest </proc/uptime; printf "%s\n" "${u%%.*}"; }
expired() { [ "$(now)" -ge "$(cat "$dir/deadline")" ]; }
rollback() {
  flock -x 9
  case "$(state)" in
    restored) flock -u 9; return 0;;
    accepted|"") flock -u 9; return 66;;
    armed|writing|ready|rollback_pending|restoring|restore_failed) setstate rollback_pending;;
    *) flock -u 9; return 65;;
  esac
  flock -u 9
  # No restore until the sole migration writer (including synchronous children) releases fd 8.
  # New write/accept requests cannot pass rollback_pending.
  flock -x 8
  flock -x 9
  if [ "$(state)" = restored ]; then flock -u 9; flock -u 8; return 0; fi
  setstate restoring; flock -u 9
  if /bin/sh "$dir/restore.sh"; then result=restored; rc=0; else result=restore_failed; rc=1; fi
  flock -x 9; setstate "$result"; flock -u 9; flock -u 8; return "$rc"
}
case "$cmd" in
arm)
  timeout="${3:-}"; case "$timeout" in ''|*[!0-9]*) exit 64;; esac
  [ "$timeout" -ge 1 ] && [ "$timeout" -le 1800 ] || exit 64
  exec 7>"$dir/watchdog.lock"; flock -n 7 || exit 75
  trap '' HUP
  flock -x 9; [ -z "$(state)" ] || exit 65
  printf "%s\n" "$(( $(now) + timeout ))" >"$dir/deadline"
  printf "%s\n" "$$" >"$dir/watchdog.pid"; setstate armed; flock -u 9
  while :; do
    case "$(state)" in accepted|restored) exit 0;; restore_failed) exit 1;; rollback_pending|restoring) rollback; exit $?;; esac
    if expired; then rollback || { rc=$?; [ "$rc" = 66 ] && [ "$(state)" = accepted ] && exit 0; exit "$rc"; }; exit 0; fi
    sleep 1
  done;;
write)
  [ -f "$dir/apply.sh" ] && [ ! -L "$dir/apply.sh" ] || exit 65
  flock -n 8 || exit 75; flock -x 9
  [ "$(state)" = armed ] && ! expired || exit 66
  setstate writing; flock -u 9
  if /bin/sh "$dir/apply.sh"; then rc=0; else rc=$?; fi
  flock -x 9
  if [ "$(state)" = writing ]; then
    if [ "$rc" = 0 ] && ! expired; then setstate ready; else setstate rollback_pending; rc=1; fi
  else rc=1; fi
  flock -u 9; flock -u 8
  if [ "$rc" != 0 ]; then rollback || :; exit 1; fi;;
accept)
  # Never wait for a writer or callback. Acceptance must be an atomic terminal transition.
  flock -n 8 || exit 75; flock -x 9
  [ "$(state)" = ready ] && ! expired || exit 66
  setstate accepted; flock -u 9; flock -u 8;;
rollback) rollback;;
status) state;;
*) exit 64;;
esac
