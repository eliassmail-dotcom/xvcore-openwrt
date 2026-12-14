#!/bin/sh
# Library entry: validates exact signed bytes with caller's pinned public key.
# Only the immutable controller selects production trust. Never authorizes flash.
set -eu
umask 077
LC_ALL=C; export LC_ALL
[ "$#" = 4 ] || exit 64
code=$1; envelope=$2; public=$3; work=$4
[ -f "$public" ] && [ ! -L "$public" ] || exit 1
[ -d "$work" ] && [ ! -L "$work" ] || exit 1
if [ "$code" = /rom/usr/libexec/xvcore-ota ]; then signer=/rom/usr/bin/usign; else signer=usign; fi
lua "$code/manifest-cli.lua" "$code/manifest.lua" envelope "$envelope" "$work"
"$signer" -V -p "$public" -m "$work/manifest" -x "$work/signature" >/dev/null 2>&1
