#!/bin/sh
# Render the pinned fw4 module using a private staging cursor, then nft -c.
# Never replace installed module or apply staged rules to the live firewall.
set -eu
umask 077
LC_ALL=C; export LC_ALL
[ "$#" = 2 ] || exit 64
config=$1; delta=$2
case "$config" in /tmp/xvcore-r09-stage-*/etc/config) ;; *) exit 64;; esac
base=${config%/etc/config}
[ "$delta" = "$base/delta" ] && [ -d "$config" ] && [ -d "$delta" ] || exit 64
case "${base#/tmp/xvcore-r09-stage-}" in ''|*[!A-Za-z0-9]*) exit 64;; esac
work=$(mktemp -d /tmp/xvcore-r09-fw4.XXXXXX)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
# Exact cursor anchor from pinned firewall4. Refuse upstream context changes.
awk '
index($0,"this.cursor = uci.cursor();") {
    n++
    print "\t\tthis.cursor = uci.cursor(getenv(\"R09_UCI_CONFIG_DIR\"), getenv(\"R09_UCI_SAVE_DIR\"), getenv(\"R09_UCI_CONFIG_DIR\"));"
    print "\t\twarn(\"R09-STAGED-UCI\\n\");"
    next
}
{print}
END {if(n!=1)exit 1}
' /usr/share/ucode/fw4.uc >"$work/fw4.uc"
# ACTION=print is fw4's read-only render path; no script includes are executed.
# Sentinel proves the staged module was selected, not the ordinary live cursor.
ACTION=print R09_UCI_CONFIG_DIR="$config" R09_UCI_SAVE_DIR="$delta" \
    timeout -k 2 30 utpl -S -L "$work/*.uc" /usr/share/firewall4/main.uc >"$work/rules.nft" 2>"$work/diagnostics"
grep -Fxq R09-STAGED-UCI "$work/diagnostics"
[ -s "$work/rules.nft" ]
timeout -k 2 30 nft -c -f "$work/rules.nft" >/dev/null 2>&1
echo "R09 staged firewall render/check PASS"
