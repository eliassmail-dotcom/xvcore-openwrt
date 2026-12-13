#!/bin/sh
# Root-only isolated fixture, never touches live /etc.
set -eu
umask 077
base=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
validator="$base/firmware/r09/validate-payload.sh"
[ "$(id -u)" = 0 ]
root="/tmp/xvcore-r09-payload-test$$"
[ ! -e "$root" ]
trap 'rm -rf "$root"' EXIT
mkdir -m 700 "$root" "$root/etc" "$root/etc/config" "$root/etc/dropbear" "$root/etc/vless-node-curator"
paths=$(sh "$validator" --list)
[ "$(printf '%s\n' "$paths" | wc -l)" -eq 30 ]
for p in $paths; do printf 'synthetic fixture\n' >"$root/$p"; done
make_manifest(){
    : >"$root/SHA256SUMS"
    for p in $paths; do (cd "$root" && sha256sum "$p") >>"$root/SHA256SUMS"; done
    digest=$(sha256sum "$root/SHA256SUMS"); digest=${digest%% *}
}
reject(){ if sh "$validator" "$root" "$digest"; then echo "unexpected acceptance: $1" >&2; exit 1; fi; }
make_manifest
sh "$validator" "$root" "$digest"
for p in etc/config/xray etc/vless-node-curator/tx-pending etc/vless-node-curator/unknown; do
    : >"$root/$p"; reject "$p"; rm "$root/$p"
done
p=etc/dropbear/dropbear_rsa_host_key
mv "$root/$p" "$root/extra"; reject missing; mv "$root/extra" "$root/$p"
rm "$root/$p"; ln -s "$root/etc/dropbear/dropbear_ed25519_host_key" "$root/$p"; reject symlink; rm "$root/$p"
ln "$root/etc/dropbear/dropbear_ed25519_host_key" "$root/$p"; reject hardlink; rm "$root/$p"
mkfifo -m 600 "$root/$p"; reject fifo; rm "$root/$p"
printf 'synthetic fixture\n' >"$root/$p"
chmod 644 "$root/$p"; reject permissions; chmod 600 "$root/$p"
chmod 755 "$root/etc/dropbear"; reject directory-permissions; chmod 700 "$root/etc/dropbear"
printf 'changed\n' >"$root/$p"; reject modified-payload; make_manifest
printf 'invalid\n' >>"$root/SHA256SUMS"; reject manifest-tamper
digest=$(sha256sum "$root/SHA256SUMS"); digest=${digest%% *}; reject manifest-format
make_manifest
sh "$validator" "$root" "$digest"
echo 'R09 private payload fixtures PASS'
