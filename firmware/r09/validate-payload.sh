#!/bin/sh
# R09 private restore input validator. Read-only; no archive extraction or service changes.
# Caller must supply the SHA-256 of SHA256SUMS from the trusted local backup.
set -eu
umask 077
LC_ALL=C; export LC_ALL
fail(){ echo "r09 private payload: $1" >&2; exit 1; }
list(){
cat <<'EOF'
etc/config/dhcp
etc/config/dropbear
etc/config/firewall
etc/config/luci
etc/config/mdns_repeater
etc/config/network
etc/config/passwall2
etc/config/passwall2_server
etc/config/rpcd
etc/config/system
etc/config/ubihealthd
etc/config/ubootenv
etc/config/uhttpd
etc/config/vless-node-curator
etc/config/wireless
etc/config/xvcore
etc/dropbear/authorized_keys
etc/dropbear/dropbear_ed25519_host_key
etc/dropbear/dropbear_rsa_host_key
etc/shadow
etc/uhttpd.crt
etc/uhttpd.key
etc/vless-node-curator/fallback-last
etc/vless-node-curator/last_run
etc/vless-node-curator/last_scope
etc/vless-node-curator/ookla-servers-fallback
etc/vless-node-curator/pool-status.tsv
etc/vless-node-curator/r07-breaker
etc/vless-node-curator/r07-tx-stage
etc/vless-node-curator/state.tsv
EOF
}
[ "$#" -eq 1 ] && [ "$1" = --list ] && { list; exit 0; }
[ "$#" -eq 2 ] || fail "usage: validate-payload ROOT TRUSTED_MANIFEST_SHA256"
root=$1
digest=$2
case "$root" in
/tmp/xvcore-r09-payload-*) suffix="${root#/tmp/xvcore-r09-payload-}";;
/tmp/xvcore-r09-stage-*) suffix="${root#/tmp/xvcore-r09-stage-}";;
/etc/xvcore-r09/restore/payload) suffix=persistent;;
*) fail "unexpected staging root";;
esac
case "$suffix" in ''|*[!A-Za-z0-9]*) fail "invalid staging root";; esac
case "$digest" in ''|*[!0-9a-f]*) fail "invalid manifest digest";; esac
[ "${#digest}" -eq 64 ] || fail "invalid manifest digest"
[ "$(id -u)" = 0 ] || fail "root required"
private_dir(){
    [ -d "$1" ] && [ ! -L "$1" ] || fail "missing or linked directory"
    [ "$(ls -ldn "$1" | awk '{print $1 ":" $3 ":" $4}')" = drwx------:0:0 ] || fail "directory must be root:root 0700"
}
private_file(){
    [ -f "$1" ] && [ ! -L "$1" ] || fail "missing or linked file"
    [ "$(ls -ldn "$1" | awk '{print $1 ":" $2 ":" $3 ":" $4}')" = '-rw-------:1:0:0' ] || fail "file must be single-link root:root 0600"
}
if [ "$root" = /etc/xvcore-r09/restore/payload ]; then
    private_dir /etc/xvcore-r09
    private_dir /etc/xvcore-r09/restore
fi
for d in "$root" "$root/etc" "$root/etc/config" "$root/etc/dropbear" "$root/etc/vless-node-curator"; do private_dir "$d"; done
private_file "$root/SHA256SUMS"
actual=$(sha256sum "$root/SHA256SUMS"); [ "${actual%% *}" = "$digest" ] || fail "manifest digest mismatch"
work=$(mktemp -d /tmp/xvcore-r09-validate.XXXXXX) || fail "cannot allocate validation workspace"
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
list >"$work/paths"
{
    printf '%s\n' SHA256SUMS etc etc/config etc/dropbear etc/vless-node-curator
    cat "$work/paths"
} | sort >"$work/expected"
(cd "$root" && find . -mindepth 1 -print) >"$work/actual-raw"
sed 's|^./||' "$work/actual-raw" | sort >"$work/actual"
cmp -s "$work/expected" "$work/actual" || fail "unexpected or missing payload entry"
# Do not pass an untrusted manifest into sha256sum -c. Generate canonical
# manifest from the exact policy paths, never follow a manifest-provided path.
while IFS= read -r p; do
    private_file "$root/$p"
    (cd "$root" && sha256sum "$p") >>"$work/rebuilt"
done <"$work/paths"
cmp -s "$root/SHA256SUMS" "$work/rebuilt" || fail "payload digest or manifest format mismatch"
# tx-pending is excluded by the exact tree gate; the production backup
# must also check that no live Curator transaction was active when captured.
echo "R09 private payload validation PASS"
