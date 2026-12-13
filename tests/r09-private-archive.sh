#!/bin/sh
set -eu
umask 077
base=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
validator="$base/firmware/r09/validate-payload.sh"
archive="$base/firmware/r09/private-archive.sh"
[ "$(id -u)" = 0 ]
src="/tmp/xvcore-r09-payload-src$$"
dst="/tmp/xvcore-r09-payload-dst$$"
work=$(mktemp -d /tmp/xvcore-r09-archive-test.XXXXXX)
[ ! -e "$src" ] && [ ! -e "$dst" ]
trap 'rm -rf "$src" "$dst" "$work"' EXIT
mkdir -m 700 "$src" "$src/etc" "$src/etc/config" "$src/etc/dropbear" "$src/etc/vless-node-curator"
paths=$(sh "$validator" --list)
for p in $paths; do printf 'synthetic\000binary\nfixture\n' >"$src/$p"; done
: >"$src/etc/config/luci"
for p in $paths; do (cd "$src" && sha256sum "$p") >>"$src/SHA256SUMS"; done
digest=$(sha256sum "$src/SHA256SUMS"); digest=${digest%% *}
sh "$archive" pack "$src" "$digest" >"$work/ok"
sh "$base/firmware/r09/ssh-bootstrap.sh" "$src" "$digest" >"$work/bootstrap.tar.gz"
printf "%s\n" etc/dropbear/authorized_keys etc/dropbear/dropbear_ed25519_host_key etc/dropbear/dropbear_rsa_host_key >"$work/bootstrap.expected"
tar -tzf "$work/bootstrap.tar.gz" >"$work/bootstrap.actual"
cmp -s "$work/bootstrap.expected" "$work/bootstrap.actual"
sh "$archive" unpack "$dst" "$digest" <"$work/ok"
for p in $paths SHA256SUMS; do cmp -s "$src/$p" "$dst/$p"; done
# Existing staging root must not be overwritten.
if sh "$archive" unpack "$dst" "$digest" <"$work/ok"; then exit 1; fi
sh "$validator" "$dst" "$digest"
rm -rf "$dst"
python3 - "$work" <<'PY'
import pathlib,sys
d=pathlib.Path(sys.argv[1]); data=(d/'ok').read_bytes()
magic,header,body=data.split(b'\n',2)
p,n,h=header.split(b' ')
(d/'truncated').write_bytes(data[:-2])
(d/'trailing').write_bytes(data+b'extra')
(d/'traversal').write_bytes(magic+b'\n../../escape '+n+b' '+h+b'\n'+body)
(d/'oversize').write_bytes(magic+b'\n'+p+b' 9999999 '+h+b'\n'+body)
(d/'longheader').write_bytes(magic+b'\n'+b'a'*10000+b'\n')
(d/'wronghash').write_bytes(magic+b'\n'+p+b' '+n+b' '+b'0'*64+b'\n'+body)
(d/'wrongbody').write_bytes(magic+b'\n'+header+b'\n'+bytes([body[0]^1])+body[1:])
PY
for x in truncated trailing traversal oversize longheader wronghash wrongbody; do
    if sh "$archive" unpack "$dst" "$digest" <"$work/$x"; then echo "unexpected acceptance: $x" >&2; exit 1; fi
    [ ! -e "$dst" ]
done
echo 'R09 private archive fixtures PASS'
