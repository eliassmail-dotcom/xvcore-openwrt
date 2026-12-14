#!/bin/sh
# Non-mutating target applet semantics check. Run only on an authorized AX3000T.
set -eu
umask 077
LC_ALL=C; export LC_ALL
fail(){ echo "R09 target applets FAIL: $1" >&2; exit 1; }
[ "$(id -u)" = 0 ] || fail "root required"
board=$(ubus call system board) || fail "board"
[ "$(printf '%s' "$board" | jsonfilter -e '@.board_name')" = xiaomi,mi-router-ax3000t ] || fail "wrong board"
[ "$(printf '%s' "$board" | jsonfilter -e '@.release.version')" = 25.12.6 ] || fail "wrong release"
for cmd in timeout pidof flock sha256sum awk jsonfilter; do command -v "$cmd" >/dev/null || fail "missing $cmd"; done
# Actual PATH resolution (coreutils-timeout is also part of the image).
timeout -k 5 2 sh -c 'exit 0' || fail "timeout -k success semantics"
rc=0
timeout -k 5 1 sh -c 'exec sleep 10' || rc=$?
case "$rc" in 124|143|137) ;; *) fail "unexpected timeout exit";; esac
# Test multi-name OR behavior against this shell's known process, not live service names.
name=$(cat /proc/$$/comm)
[ -n "$name" ] || fail "process name"
found=$(pidof "$name" xvcr9absentzz) || fail "pidof first present"
case " $found " in *" $$ "*) ;; *) fail "pidof first PID";; esac
found=$(pidof xvcr9absentzz "$name") || fail "pidof last present"
case " $found " in *" $$ "*) ;; *) fail "pidof last PID";; esac
if pidof xvcr9absentzz xvcr9missingzz >/dev/null 2>&1; then fail "pidof false positive"; fi
# Separate busybox implementation if installed applet is available.
if busybox --list | grep -qx timeout; then
    busybox timeout -k 5 2 sh -c 'exit 0' || fail "BusyBox timeout -k"
fi
echo "R09 target applet semantics PASS"
