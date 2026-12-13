#!/bin/sh
# Exact same engine for / and synthetic root. Invoked by migration-watchdog, never by ad-hoc file copies.
set -eu
umask 077
LC_ALL=C; export LC_ALL
r09_plan(){ cat <<'EOF'
F etc/config/network
F etc/config/wireless
F etc/config/firewall
F etc/config/dhcp
F etc/config/system
F etc/config/dropbear
F etc/config/uhttpd
F etc/config/luci
F etc/config/rpcd
F etc/config/ubootenv
F etc/config/ubihealthd
F etc/config/mdns_repeater
F etc/config/xvcore
F etc/config/passwall2
F etc/config/passwall2_server
F etc/config/vless-node-curator
F etc/dropbear/authorized_keys
F etc/dropbear/dropbear_ed25519_host_key
F etc/dropbear/dropbear_rsa_host_key
F etc/shadow
F etc/uhttpd.crt
F etc/uhttpd.key
R etc/vless-node-curator
EOF
}
if [ "$#" = 1 ] && [ "$1" = --r09-plan ]; then r09_plan; exit 0; fi
op="${1:-}"; dir="${2:-}"; root="${3:-}"
profile=r08
case "$dir" in
  /etc/xvcore-r09/restore/txn)
    profile=r09; [ "$root" = / ] || exit 64;;
  /tmp/xvcore-migration-r09*)
    profile=r09; case "$root" in /tmp/xvcore-fixture-*) ;; *) exit 64;; esac;;
  /tmp/xvcore-migration-*) ;;
  *) exit 64;;
esac
if [ "$dir" != /etc/xvcore-r09/restore/txn ]; then
  case "${dir#/tmp/xvcore-migration-}" in ""|*[!A-Za-z0-9]*) exit 64;; esac
fi
case "$root" in /) prefix="";; /tmp/xvcore-fixture-*) prefix="$root"; case "${root#/tmp/xvcore-fixture-}" in ""|*[!A-Za-z0-9]*) exit 64;; esac;; *) exit 64;; esac
fail(){ echo "migration-files: $*" >&2; exit 1; }
[ -d "$dir" ] && [ ! -L "$dir" ] && [ -d "$root" ] && [ ! -L "$root" ] || fail "bad root or transaction dir"
[ "$(ls -ldn "$dir" | awk '{print $1 ":" $3}')" = "drwx------:0" ] || fail "transaction dir must be root-owned 0700"
[ "$(id -u)" = 0 ] || fail "root required"
if [ "$dir" = /etc/xvcore-r09/restore/txn ]; then
  for p in /etc/xvcore-r09 /etc/xvcore-r09/restore; do
    [ -d "$p" ] && [ ! -L "$p" ] && [ "$(ls -ldn "$p" | awk '{print $1 ":" $3 ":" $4}')" = drwx------:0:0 ] || fail "unsafe persistent parent"
  done
fi
durable(){ if [ "$dir" = /etc/xvcore-r09/restore/txn ]; then sync; fi; }
metrics(){
  [ "$profile" = r09 ] || return 0
  local used free mem old_peak old_free old_mem fs
  fs="$dir"; [ "$root" != / ] || fs=/overlay
  used=$(du -sk "$dir" | awk '{print $1}')
  free=$(df -k "$fs" | awk 'END {print $4}')
  mem=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)
  old_peak=0; old_free=$free; old_mem=$mem
  if [ -f "$dir/metrics" ]; then
    old_peak=$(awk -F= '$1=="peak_txn_kib"{print $2}' "$dir/metrics")
    old_free=$(awk -F= '$1=="min_free_kib"{print $2}' "$dir/metrics")
    old_mem=$(awk -F= '$1=="min_mem_kib"{print $2}' "$dir/metrics")
  fi
  [ "$used" -ge "$old_peak" ] || used=$old_peak
  [ "$free" -le "$old_free" ] || free=$old_free
  [ "$mem" -le "$old_mem" ] || mem=$old_mem
  printf 'peak_txn_kib=%s\nmin_free_kib=%s\nmin_mem_kib=%s\n' "$used" "$free" "$mem" >"$dir/metrics.$$"
  mv -f "$dir/metrics.$$" "$dir/metrics"
}
step(){
  [ "$profile" = r09 ] || return 0
  printf "%s\n" "$1" >"$dir/step.$$"; mv -f "$dir/step.$$" "$dir/step"; metrics; durable
  # Only synthetic roots can inject process death. Never enabled on /.
  if [ "$root" != / ] && [ "$op" = apply ] && [ -f "$dir/fault-at" ] && [ "$(cat "$dir/fault-at")" = "$1" ]; then kill -KILL "$$"; fi
}
[ -f "$dir/plan" ] && [ ! -L "$dir/plan" ] || fail "missing plan"
# Plan: F <path> = replace with staged file; S <path> = snapshot only regular file;
# T <path> = snapshot-only tree; R <path> = replace dedicated tree from staged payload.
# All paths are canonical relative to root.
# Whitespace, links, special files, hard-linked regular files, overlapping entries rejected.
validpath(){ case "$1" in /*|""|*[!A-Za-z0-9_./-]*|*//*|*/|.|..|./*|../*|*/./*|*/../*|*/.|*/..) return 1;; esac; }
checkpath(){
  local rel base p rest; rel="$1"; base="$2"; validpath "$rel" || fail "invalid path"
  p="$base"; rest="$rel"
  while [ "${rest#*/}" != "$rest" ]; do
    p="$p/${rest%%/*}"; rest="${rest#*/}"
    [ -d "$p" ] && [ ! -L "$p" ] || fail "missing or symlink ancestor: $rel"
  done
  [ ! -L "$p/$rest" ] || fail "symlink leaf: $rel"
}
metadata(){ ls -ldn "$1" | awk '{print $1, $2, $3, $4}'; }
filemeta(){
  [ -f "$1" ] && [ ! -L "$1" ] || fail "not regular file"
  local m; m=$(metadata "$1"); set -- $m; [ "$#" = 4 ] && [ "$2" = 1 ] || fail "hardlinked/invalid regular file"
  printf "%s %s %s" "$1" "$3" "$4"
}
entry(){
  local x m h; x="$1"; if [ -L "$x" ]; then fail "symlink in snapshot";
  elif [ -d "$x" ]; then metadata "$x" | awk '{print $1, $3, $4}';
  elif [ -f "$x" ]; then m=$(filemeta "$x"); h=$(sha256sum "$x"); printf "%s %s\n" "$m" "${h%% *}";
  elif [ -e "$x" ]; then fail "unsupported file type"; else printf "absent\n"; fi
}
tree_manifest(){
  local base out item rel data; base="$1"; out="$2"; [ -d "$base" ] && [ ! -L "$base" ] || fail "state tree not directory"
  # No shell globbing or untrusted path parsing; reject names outside narrow charset.
  find "$base" -print >"$dir/find.$$" || fail "find failed"
  sort "$dir/find.$$" >"$dir/sort.$$"; rm -f "$dir/find.$$"
  : >"$out"
  while IFS= read -r item; do
    if [ "$item" = "$base" ]; then rel=.; else rel="${item#"$base"/}"; validpath "$rel" || fail "invalid state entry"; fi
    [ -e "$item" ] || fail "disappeared state entry"
    data=$(entry "$item") || fail "invalid state entry"; printf "%s %s\n" "$rel" "$data" >>"$out"
  done <"$dir/sort.$$"
  rm -f "$dir/sort.$$"
}
manifest(){
  local base out mode path extra x data; base="$1"; out="$2"; : >"$out"
  while read -r mode path extra || [ -n "${mode:-}${path:-}${extra:-}" ]; do
    checkpath "$path" "$base"
    x="$base/$path"
    if { [ "$mode" = T ] || [ "$mode" = R ]; } && [ -d "$x" ]; then
      tree_manifest "$x" "$dir/tree.$$"; sed "s|^|$path/|" "$dir/tree.$$" >>"$out"; rm -f "$dir/tree.$$"
    else
      [ ! -d "$x" ] || fail "unexpected directory: $path"
      if { [ "$mode" = T ] || [ "$mode" = R ]; } && [ -e "$x" ]; then fail "state tree must be directory"; fi
      data=$(entry "$x") || fail "bad entry: $path"; printf "%s %s\n" "$path" "$data" >>"$out"
    fi
  done <"$dir/plan"
}
validate_plan(){
  local mode path extra old; [ -s "$dir/plan" ] || fail "empty plan"; : >"$dir/paths.$$"
  if [ "$profile" = r09 ]; then
    r09_plan >"$dir/r09-plan.$$"; cmp -s "$dir/r09-plan.$$" "$dir/plan" || fail "R09 plan mismatch"; rm -f "$dir/r09-plan.$$"
  fi
  while read -r mode path extra || [ -n "${mode:-}${path:-}${extra:-}" ]; do
    [ -z "${extra:-}" ] || fail "extra plan field"
    case "$mode" in F|S|T|R) ;; *) fail "unknown plan mode";; esac
    validpath "$path" || fail "invalid plan path"
    # Scope only dedicated application files and state; never broad system dirs.
    if [ "$profile" = r08 ]; then
      case "$path" in
        etc/config/passwall2|etc/config/vless-node-curator|etc/config/xvcore|etc/config/mdns_repeater|etc/config/uhttpd|etc/config/firewall|etc/uhttpd.crt|etc/uhttpd.key|etc/vless-node-curator|etc/vless-node-curator/*) ;;
        *) fail "path outside supported scope: $path";; esac
    fi
    case "$mode:$path" in T:etc/vless-node-curator|R:etc/vless-node-curator) ;; T:*) fail "tree outside dedicated state directories";; R:*) fail "replace tree outside persistent Curator state";; esac
    # Explicitly refuse root of state directory as file and protect lock/PID files.
    case "$mode:$path" in F:etc/vless-node-curator|S:etc/vless-node-curator|*:tmp/*lock*|*:tmp/*pid*) fail "invalid tree or runtime lock/PID path";; esac
    while IFS= read -r old; do case "$path/" in "$old/"*) fail "overlap";; esac; case "$old/" in "$path/"*) fail "overlap";; esac; done <"$dir/paths.$$"
    printf "%s\n" "$path" >>"$dir/paths.$$"
    checkpath "$path" "$prefix"
    if [ "$op" != restore ] || [ ! -e "$dir/mutation-started" ]; then
      [ ! -e "$prefix/$path.xvcore-txn" ] && [ ! -L "$prefix/$path.xvcore-txn" ] || fail "reserved temporary path already exists"
    fi
  done <"$dir/plan"
  rm -f "$dir/paths.$$"
}
copy_snapshot(){
  local mode path extra src dst; mkdir -m 700 "$dir/before"
  while read -r mode path extra || [ -n "${mode:-}${path:-}${extra:-}" ]; do
    src="$prefix/$path"; dst="$dir/before/$path"; mkdir -p "${dst%/*}"
    if [ -e "$src" ]; then cp -a "$src" "$dst" || fail "snapshot copy failed"; fi
  done <"$dir/plan"
}
r09_private_file(){
  [ "$(filemeta "$1")" = '-rw------- 0 0' ] || fail "R09 payload permissions"
}
r09_state_tree(){
  local path; path="$1"
  cat >"$dir/state-expected.$$" <<'EOF'
fallback-last
last_run
last_scope
ookla-servers-fallback
pool-status.tsv
r07-breaker
r07-tx-stage
state.tsv
EOF
  (cd "$path" && find . -mindepth 1 -print) >"$dir/state-actual-raw.$$"
  sed 's|^./||' "$dir/state-actual-raw.$$" | sort >"$dir/state-actual.$$"
  cmp -s "$dir/state-expected.$$" "$dir/state-actual.$$" || fail "R09 Curator state allowlist mismatch"
  while IFS= read -r name; do r09_private_file "$path/$name"; done <"$dir/state-expected.$$"
  rm -f "$dir/state-expected.$$" "$dir/state-actual.$$" "$dir/state-actual-raw.$$"
}
check_payload(){
  local mode path extra
  [ -d "$dir/payload" ] && [ ! -L "$dir/payload" ] || fail "missing payload"
  : >"$dir/expected.$$"
  while read -r mode path extra || [ -n "${mode:-}${path:-}${extra:-}" ]; do
    case "$mode" in
      F)
        checkpath "$path" "$dir/payload"
        filemeta "$dir/payload/$path" >/dev/null
        if [ "$profile" = r09 ]; then r09_private_file "$dir/payload/$path"; fi
        printf "%s\n" "$dir/payload/$path" >>"$dir/expected.$$"
        ;;
      R)
        checkpath "$path" "$dir/payload"
        [ -d "$dir/payload/$path" ] && [ ! -L "$dir/payload/$path" ] || fail "missing replacement tree: $path"
        tree_manifest "$dir/payload/$path" "$dir/tree.$$"
        if [ "$profile" = r09 ]; then r09_state_tree "$dir/payload/$path"; fi
        find "$dir/payload/$path" ! -type d -print >>"$dir/expected.$$"
        rm -f "$dir/tree.$$"
        ;;
    esac
  done <"$dir/plan"
  find "$dir/payload" ! -type d -print >"$dir/actual.$$"
  sort "$dir/expected.$$" >"$dir/e.$$"; sort "$dir/actual.$$" >"$dir/a.$$"
  cmp -s "$dir/e.$$" "$dir/a.$$" || fail "payload contains unlisted or missing files"
  rm -f "$dir/expected.$$" "$dir/actual.$$" "$dir/e.$$" "$dir/a.$$"
}
payload_manifest(){
  local out mode path extra data; out="$1"; : >"$out"
  while read -r mode path extra || [ -n "${mode:-}${path:-}${extra:-}" ]; do
    case "$mode" in
      F)
        data=$(entry "$dir/payload/$path") || fail "bad payload"
        printf "%s %s\n" "$path" "$data" >>"$out"
        ;;
      R)
        tree_manifest "$dir/payload/$path" "$dir/tree.$$"
        sed "s|^|$path/|" "$dir/tree.$$" >>"$out"
        rm -f "$dir/tree.$$"
        ;;
    esac
  done <"$dir/plan"
}
# Independent restore and install seals. The restore path must never read payload.
# Fixed filenames, no sha256sum -c on a potentially changed path list.
restore_seal(){
  (cd "$dir" && if [ "$profile" = r09 ]; then sha256sum plan before.manifest services.sh service-baseline apply.sh restore.sh engine.sha256 contract; else sha256sum plan before.manifest services.sh service-baseline apply.sh restore.sh engine.sha256; fi)
}
engine_digest(){ sha256sum "$0" | awk '{print $1}'; }
verify_restore(){
  local name
  for name in SEALED plan before.manifest services.sh service-baseline apply.sh restore.sh engine.sha256; do
    [ -f "$dir/$name" ] && [ ! -L "$dir/$name" ] || fail "missing or symlink restore input: $name"
  done
  if [ "$profile" = r09 ]; then filemeta "$dir/contract" >/dev/null; fi
  restore_seal >"$dir/check-seal.$$" || fail "cannot calculate restore seal"
  cmp -s "$dir/check-seal.$$" "$dir/SEALED" || fail "restore seal corrupted"
  rm -f "$dir/check-seal.$$"
  [ "$(engine_digest)" = "$(cat "$dir/engine.sha256")" ] || fail "engine changed"
  [ -d "$dir/before" ] && [ ! -L "$dir/before" ] || fail "missing or symlink snapshot"
  manifest "$dir/before" "$dir/check.$$"; cmp -s "$dir/check.$$" "$dir/before.manifest" || fail "snapshot contents/metadata mismatch"; rm -f "$dir/check.$$"
}
verify_payload(){
  [ -f "$dir/PAYLOAD-SEALED" ] && [ ! -L "$dir/PAYLOAD-SEALED" ] && [ -f "$dir/payload.manifest" ] && [ ! -L "$dir/payload.manifest" ] || fail "missing payload seal"
  (cd "$dir" && sha256sum payload.manifest) >"$dir/check-seal.$$" || fail "cannot calculate payload seal"
  cmp -s "$dir/check-seal.$$" "$dir/PAYLOAD-SEALED" || fail "payload seal corrupted"
  rm -f "$dir/check-seal.$$"
  check_payload
  payload_manifest "$dir/check.$$"; cmp -s "$dir/check.$$" "$dir/payload.manifest" || fail "payload mismatch"; rm -f "$dir/check.$$"
}
verify_seal(){ verify_restore; verify_payload; }
# Service driver is supplied from actual device inventory. It runs synchronously,
# must check health/actual processes not just init.d status. Never receives lock fds.
driver(){
  local limit; limit=60
  [ "$profile" != r09 ] || limit=300
  timeout -k 5 "$limit" /bin/sh "$dir/services.sh" "$1" "$root" "$dir" 7>&- 8>&- 9>&- || fail "service driver $1 failed"
}
check_budget(){
  [ "$root" = / ] || return 0
  local floor; floor=40960
  [ "$profile" != r09 ] || floor=51200
  mem=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo); [ "${mem:-0}" -ge "$floor" ] || fail "RAM below migration threshold"
  disk=$(df -k /overlay | awk 'END {print $4}'); [ "${disk:-0}" -ge 10240 ] || fail "overlay below 10 MiB"
}
r09_space(){
  [ "$profile" = r09 ] && [ "$root" = / ] || return 0
  local stage total mode path extra blocks available
  stage="$1"; total=1024
  if [ "$stage" = snapshot ]; then
    while read -r mode path extra; do
      if [ -e "$prefix/$path" ]; then
        blocks=$(du -sk "$prefix/$path" | awk '{print $1}')
        total=$((total+blocks))
      fi
    done <"$dir/plan"
  else
    blocks=$(du -sk "$dir/payload" | awk '{print $1}')
    total=$((total+2*blocks))
  fi
  available=$(df -k /overlay | awk 'END {print $4}')
  [ "${available:-0}" -ge "$((10240+total))" ] || fail "insufficient overlay reserve for transaction"
}
install_one(){
  local src dst kind tmp; src="$1"; dst="$2"; kind="$3"; tmp="$dst.xvcore-txn"
  [ ! -e "$tmp" ] && [ ! -L "$tmp" ] || fail "unexpected temporary path: $tmp"
  if [ ! -e "$src" ]; then
    if [ "$kind" = T ] || [ "$kind" = R ]; then rm -rf "$dst"; else [ ! -d "$dst" ] || fail "unexpected directory"; rm -f "$dst"; fi
    return
  fi
  cp -a "$src" "$tmp" || fail "copy failed"
  if [ "$op" = apply ] && [ "$profile" = r09 ]; then step "install-temp-ready:${dst#"$prefix"/}"; fi
  if [ "$kind" = T ] || [ "$kind" = R ]; then
    rm -rf "$dst"
    if [ "$op" = apply ] && [ "$profile" = r09 ]; then step "install-tree-removed:${dst#"$prefix"/}"; fi
  else [ ! -d "$dst" ] || fail "unexpected directory"; fi
  mv -f "$tmp" "$dst" || fail "rename failed"
}
assert_driver(){ [ -f "$dir/services.sh" ] && [ ! -L "$dir/services.sh" ] && [ -f "$dir/service-baseline" ] && [ ! -L "$dir/service-baseline" ] || fail "missing actual service driver/baseline"; }
validate_plan; assert_driver
if [ "$root" = / ] && [ "$profile" = r08 ]; then
  # Require only private config/certificate payloads; package-owned code comes from the R08 image.
  for path in etc/config/passwall2 etc/config/xvcore etc/config/mdns_repeater etc/config/vless-node-curator etc/config/uhttpd etc/uhttpd.crt etc/uhttpd.key; do
    grep -Fxq "F $path" "$dir/plan" || fail "required replacement absent: $path"
  done
  grep -Fxq "S etc/config/firewall" "$dir/plan" || fail "firewall snapshot absent"
  grep -Fxq "R etc/vless-node-curator" "$dir/plan" || fail "Curator persistent state replacement absent"
fi
case "$op" in
prepare)
  [ ! -e "$dir/before" ] && [ ! -e "$dir/SEALED" ] || fail "already prepared"
  driver quiescent; check_budget; check_payload; r09_space snapshot
  manifest "$prefix" "$dir/before.manifest"; copy_snapshot
  manifest "$dir/before" "$dir/check.$$"; cmp -s "$dir/check.$$" "$dir/before.manifest" || fail "snapshot differs"; rm -f "$dir/check.$$"
  payload_manifest "$dir/payload.manifest"
  engine_digest >"$dir/engine.sha256"
  restore_seal >"$dir/SEALED"
  (cd "$dir" && sha256sum payload.manifest > PAYLOAD-SEALED)
  verify_seal; check_budget; metrics; durable; echo "SNAPSHOT VERIFIED";;
verify) verify_seal; driver quiescent; manifest "$prefix" "$dir/check.$$"; cmp -s "$dir/check.$$" "$dir/before.manifest" || fail "live baseline changed"; rm -f "$dir/check.$$";;
apply)
  [ "$(cat "$dir/status")" = writing ] || fail "apply only via watchdog write"
  verify_seal; driver quiescent; check_budget; r09_space apply
  manifest "$prefix" "$dir/check.$$"; cmp -s "$dir/check.$$" "$dir/before.manifest" || fail "live baseline changed"; rm -f "$dir/check.$$"
  # Mark before first mutation; rollback with no marker never overwrites unrelated edits.
  : >"$dir/mutation-started"; durable
  step stop-intent; driver stop; step stop-complete
  while read -r mode path extra || [ -n "${mode:-}${path:-}${extra:-}" ]; do
    case "$mode" in F|R) ;; *) continue;; esac
    checkpath "$path" "$dir/payload"
    if [ "$mode" = F ]; then filemeta "$dir/payload/$path" >/dev/null; fi
    step "install-intent:$path"
    install_one "$dir/payload/$path" "$prefix/$path" "$mode"
    step "install-complete:$path"
    if [ "$profile" = r09 ]; then check_budget; fi
  done <"$dir/plan"
  verify_payload
  while read -r mode path extra || [ -n "${mode:-}${path:-}${extra:-}" ]; do
    case "$mode" in
      F)
        [ "$(entry "$prefix/$path")" = "$(entry "$dir/payload/$path")" ] || fail "installed file differs: $path"
        ;;
      R)
        tree_manifest "$prefix/$path" "$dir/live-tree.$$"
        tree_manifest "$dir/payload/$path" "$dir/payload-tree.$$"
        cmp -s "$dir/live-tree.$$" "$dir/payload-tree.$$" || fail "installed tree differs: $path"
        rm -f "$dir/live-tree.$$" "$dir/payload-tree.$$"
        ;;
    esac
  done <"$dir/plan"
  step payload-verified; durable; step services-intent; driver start-new; step services-started; driver verify-new; check_budget; step health-verified; durable;;
restore)
  [ "$(cat "$dir/status")" = restoring ] || fail "restore only via watchdog rollback"
  verify_restore
  if [ "$profile" = r09 ] && [ -e "$dir/mutation-started" ]; then driver revoke; driver stop; fi
  driver quiescent
  if [ -e "$dir/mutation-started" ]; then
    if [ "$profile" = r08 ]; then driver stop; fi
    while read -r mode path extra || [ -n "${mode:-}${path:-}${extra:-}" ]; do
      # A previous interrupted copy may leave only this reserved transaction temp.
      tmp="$prefix/$path.xvcore-txn"; [ ! -L "$tmp" ] || fail "unexpected temp symlink"; rm -rf "$tmp"
      step "rollback-intent:$path"
      install_one "$dir/before/$path" "$prefix/$path" "$mode"
      step "rollback-complete:$path"
    done <"$dir/plan"
  fi
  manifest "$prefix" "$dir/check.$$"; cmp -s "$dir/check.$$" "$dir/before.manifest" || fail "restored files differ"; rm -f "$dir/check.$$"
  step rollback-files-verified; durable
  if [ "$profile" = r08 ] || [ -e "$dir/mutation-started" ]; then driver start-old; fi
  driver verify-old; step rollback-health-verified; durable;;
verify-accepted)
  [ "$profile" = r09 ] && [ "$(cat "$dir/status")" = accepted ] || fail "not accepted"
  verify_restore;;
*) exit 64;;
esac
