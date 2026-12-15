#!/bin/sh
# Internal fixed-origin bounded HTTPS GET. Caller owns private tmp job.
set -eu
umask 077
LC_ALL=C; export LC_ALL
PATH=/usr/sbin:/usr/bin:/sbin:/bin; export PATH
code=/rom/usr/libexec/xvcore-ota
origin_file=/rom/usr/share/xvcore/firmware-origin
ca=/rom/etc/ssl/certs/ca-certificates.crt
fail(){ echo "OTA download rejected" >&2; exit 1; }
[ "$#" = 3 ] && [ "$(id -u)" = 0 ] || exit 64
key=$1; limit=$2; dest=$3
[ -f "$origin_file" ] && [ ! -L "$origin_file" ] && [ "$(wc -c <"$origin_file")" -le 128 ] && [ "$(wc -l <"$origin_file")" = 1 ] || fail
origin=$(cat "$origin_file")
[ "$(wc -c <"$origin_file")" -eq "$(printf '%s\n' "$origin" | wc -c)" ] || fail
case "$origin$key" in *[!A-Za-z0-9:/._-]*) fail;; esac
printf '%s\n' "$origin" | grep -Eq '^https://storage\.yandexcloud\.net/xvcore-firmware-production-[a-z0-9]([a-z0-9-]{0,30}[a-z0-9])?$' || fail
prefix=firmware/openwrt/ax3000t/stock/
if [ "$key" != "${prefix}latest.json" ]; then
 printf '%s\n' "$key" | grep -Eq '^firmware/openwrt/ax3000t/stock/releases/R[0-9]{2,6}-[1-9][0-9]{0,9}-[0-9a-f]{64}/sysupgrade\.bin$' || fail
fi
case "$limit" in ''|0*|*[!0-9]*) fail;; esac
[ "${#limit}" -le 8 ] && [ "$limit" -le 33554432 ] || fail
[ "$key" != "${prefix}latest.json" ] || [ "$limit" = 8192 ] || fail
[ -f "$ca" ] && [ -s "$ca" ] && [ ! -L "$ca" ] || fail
[ ! -e "$dest" ] && [ ! -L "$dest" ] || fail
sh "$code/resource" "$limit" || fail
parent=${dest%/*}
[ "$parent" != "$dest" ] && [ -d "$parent" ] && [ ! -L "$parent" ] && [ "$(ls -ldn "$parent" | awk '{print $1 ":" $3 ":" $4}')" = drwx------:0:0 ] || fail
work=$(mktemp -d "$parent/fetch.XXXXXX")
pid=
success=0
cleanup(){
 if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || :; wait "$pid" 2>/dev/null || :; fi
 rm -rf "$work"
 [ "$success" = 1 ] || rm -f "$dest"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
mkfifo "$work/body"
# Disable curlrc, proxies, redirects, alternate protocols and environment CA.
# The separate bounded sink enforces the limit even for chunked responses.
(
 unset CURL_CA_BUNDLE SSL_CERT_FILE SSL_CERT_DIR SSLKEYLOGFILE
 exec curl --disable --silent --fail --proto '=https' --proto-redir '=https' \
  --noproxy '*' --max-redirs 0 --tlsv1.2 --cacert "$ca" --connect-timeout 10 \
  --max-time 180 --max-filesize "$limit" --write-out '%{stderr}%{http_code}' \
  "$origin/$key"
) >"$work/body" 2>"$work/status" &
pid=$!
lua "$code/stream.lua" "$dest" "$limit" <"$work/body" || fail
rc=0; wait "$pid" || rc=$?; pid=
[ "$rc" = 0 ] && [ "$(cat "$work/status")" = 200 ] || fail
sh "$code/resource" 0 || fail
success=1
