#!/usr/bin/env bash
set -euo pipefail
root="${1:?PassWall2 source directory}"
base=8900ebcb1daeffce1aabe069b6b5af96901e5ffc
test "$(git -C "$root" rev-parse HEAD)" = "$base"
paths=(luci-app-passwall2/root/usr/share/passwall2/nftables.sh luci-app-passwall2/root/usr/share/passwall2/iptables.sh)
# Only these two upstream fixes, no upstream version bump or runtime changes
# to subscription, core, Curator, init scripts, configuration or package set.
for sha in 2d6c9a402f2b7bd34a2c976316390331a718c136 0573fd3000fb26b3debb82de1af427ea5bd91681; do
  git -C "$root" fetch --no-tags origin "$sha"
  test "$(git -C "$root" rev-parse FETCH_HEAD)" = "$sha"
  git -C "$root" show --format= --binary --full-index "$sha" -- "${paths[@]}" | git -C "$root" apply --3way --index
done
# No stale old marks: migration must stop the old implementation before
# replacement; do not silently delete any unrelated rules in the new code.
for p in "${paths[@]}"; do
  grep -q '^FWMARK="0x50005732"$' "$root/$p"
  busybox sh -n "$root/$p"
done
test "$(git -C "$root" diff --cached --name-only | sort)" = "$(printf '%s\n' "${paths[@]}" | sort)"
