# R07 runtime safety gates. Sourced only by the patched worker.
R07_JSON=/tmp/etc/passwall2/acl/acl_default.json
R07_BREAKER=/etc/vless-node-curator/r07-breaker
R07_STAGE=/etc/vless-node-curator/r07-tx-stage
R07_RECOVERY=/etc/vless-node-curator/r07-recovery-attempt
R07_STATUS=/tmp/vless-node-curator-r07-status
R07_STATUS_LOCK=/var/run/vless-node-curator-r07-status.flock
R07_CONTEXT=''
R07_MODE=ACTIVE
r07_core_identity() {
  local p found='' start
  for p in $(pidof xvcore 2>/dev/null); do
    [ "$(readlink "/proc/$p/exe" 2>/dev/null)" = /usr/bin/xvcore ] || continue
    (tr '\000' '\n' <"/proc/$p/cmdline") 2>/dev/null | grep -qxF "$R07_JSON" || continue
    start=$(sed 's/^.*) //' "/proc/$p/stat" 2>/dev/null | awk '{print $20}')
    case "$start" in ''|*[!0-9]*) return 1;; esac
    [ -z "$found" ] || return 1
    found="$p:$start"
  done
  [ -n "$found" ] || return 1
  printf '%s\n' "$found"
}
r07_no_deltas() {
  local changes f
  changes=$(uci -q changes passwall2) || return 1
  [ -z "$changes" ] || return 1
  for f in /tmp/run/rpcd/uci-*/passwall2; do [ ! -s "$f" ] || return 1; done
}
r07_digest() {
  local value
  value=$(sha256sum "$1" 2>/dev/null) || return 1
  printf '%s\n' "$value" | awk 'length($1)==64 && $1~/^[0-9a-f]+$/{print $1;ok=1} END{exit !ok}'
}
r07_runtime_fresh() {
  # Compare file mtime with process start ticks (not procfs inode mtime).
  # Linux arm64 exports starttime in USER_HZ=100. Other targets require
  # getconf CLK_TCK. A matching timestamp is only a sanity check, not proof
  # that the process loaded identical bytes; fail closed on invalid clocks.
  local ticks hz boot cfgmtime
  ticks=${1#*:}
  hz=$(getconf CLK_TCK 2>/dev/null) || {
    [ "$(uname -m)" = aarch64 ] || return 1
    hz=100
  }
  boot=$(awk '/^btime / {print $2;exit}' /proc/stat)
  # Target AX3000T BusyBox has date -r but no stat applet.
  # Preserve the same epoch-seconds comparison and fail closed on errors.
  cfgmtime=$(date -r "$R07_JSON" +%s 2>/dev/null) || return 1
  awk -v t="$ticks" -v h="$hz" -v b="$boot" -v m="$cfgmtime" '
    BEGIN{exit !(t~/^[0-9]+$/ && h~/^[1-9][0-9]*$/ && b~/^[1-9][0-9]*$/ &&
      m~/^[1-9][0-9]*$/ && m<=b+int(t/h)+1)}'
}
r07_snapshot() {
  local id a b result pool
  r07_no_deltas || return 1
  id=$(r07_core_identity) || return 1
  a=$(r07_digest /etc/config/passwall2) || return 1
  r07_runtime_fresh "$id" || return 1
  b=$(r07_digest "$R07_JSON") || return 1
  pool=$(getcfg pool_section youtube_leastload)
  result=$(lua /usr/libexec/vless-node-curator-r07-topology "$R07_JSON" "$pool" live 2>/dev/null) || return 1
  case "$result" in ACTIVE\|yes|ACTIVE\|no|STANDBY\|no|WAIT_READY\|no) :;; *) return 1;; esac
  [ "$id" = "$(r07_core_identity)" ] && [ "$a" = "$(r07_digest /etc/config/passwall2)" ] &&
    [ "$b" = "$(r07_digest "$R07_JSON")" ] && r07_no_deltas || return 1
  printf '%s|%s|%s|%s\n' "$result" "$id" "$a" "$b"
}
r07_transition() (
  local old
  flock -x 7 || exit 1
  old=$(cat "$R07_STATUS" 2>/dev/null)
  [ "$old" != "$1" ] || exit 0
  printf '%s\n' "$1" >"$R07_STATUS.tmp.$$" && mv -f "$R07_STATUS.tmp.$$" "$R07_STATUS" || exit 1
  log "R07 state: $1"
) 7>"$R07_STATUS_LOCK"
r07_breaker_load() {
  # Missing/corrupt state never means a new budget. Provision once at install.
  local value
  value=$(cat "$R07_BREAKER" 2>/dev/null) || return 1
  printf '%s\n' "$value" | awk 'NR==1 && NF==4 && $1=="v1" && $2~/^[012]$/ && $3~/^[0-9]+$/ && $3<=9999999999 && $4~/^[01]$/ && (($2<2 && $3==0 && $4==0)||($2==2 && $3>0)){ok=1} END{exit !(NR==1&&ok)}' || return 1
  set -- $value
  R07_COUNT=$2; R07_UNTIL=$3; R07_BAD=$4
}
r07_breaker_save() {
  local tmp="$R07_BREAKER.tmp.$$"
  printf 'v1 %s %s %s\n' "$1" "$2" "$3" >"$tmp" &&
    chmod 600 "$tmp" && mv -f "$tmp" "$R07_BREAKER" || { rm -f "$tmp"; return 1; }
  # Budget must reach stable storage before any transaction can mutate UCI.
  sync
}
r07_reserve() {
  local count until=0
  r07_breaker_load && [ "$R07_COUNT" -lt 2 ] || return 1
  count=$((R07_COUNT+1))
  [ "$count" -lt 2 ] || until=$(( $(date +%s)+1800 ))
  r07_breaker_save "$count" "$until" 0
}
r07_gate() {
  local state
  R07_NOW=$(r07_snapshot) || R07_NOW='WAIT_READY|no'
  state=${R07_NOW%%|*}
  R07_HEALTH=${R07_NOW#*|}; R07_HEALTH=${R07_HEALTH%%|*}
  case "$state" in
    STANDBY|WAIT_READY) r07_transition "$state"; return 75;;
    ACTIVE) :;;
    *) r07_transition WAIT_READY; return 75;;
  esac
  if [ -e "$TX_PENDING" ]; then r07_transition WAIT_READY; return 75; fi
  if ! r07_breaker_load || [ "$R07_COUNT" -ge 2 ]; then r07_transition COOLDOWN; return 75; fi
  [ "$1" = quiet ] || r07_transition "${1:-ACTIVE}" || return 75
  return 0
}
r07_begin() {
  R07_MODE=$1
  r07_gate "$R07_MODE" || return 75
  R07_CONTEXT=$R07_NOW
}
r07_same() {
  r07_gate quiet && [ -n "$R07_CONTEXT" ] && [ "$R07_CONTEXT" = "$R07_NOW" ]
}
r07_context_unchanged() {
  # Used after reserving the budget/creating our own journal.
  local now
  now=$(r07_snapshot) && [ "$now" = "$R07_CONTEXT" ]
}
r07_pool_verified() {
  command -v timeout >/dev/null 2>&1 || return 1
  timeout -k 2 15 lua /usr/libexec/xvcore-verify-rotation-pool "$R07_JSON" "$(getcfg pool_section youtube_leastload)" >/dev/null 2>&1
}
r07_restart_verified() {
  local expected=$1 old new n=0 snapshot
  old=$(r07_core_identity) || return 1
  [ -n "$expected" ] && r07_no_deltas &&
    [ "$expected" = "$(r07_digest /etc/config/passwall2)" ] || return 1
  command -v timeout >/dev/null 2>&1 || return 1
  # The R05 managed action returns 75 if the service lock is busy, unlike stock.
  # A nonzero/timeout/unchanged process is ambiguous: leave journal, do not
  # launch another restart or rollback while a service child may be running.
  [ "$old" = "$(r07_core_identity)" ] || return 1
  timeout -k 5 120 /etc/init.d/passwall2 restart xvcore-refresh 9>&- >/dev/null 2>&1 || return 1
  while [ "$n" -lt 20 ]; do
    if new=$(r07_core_identity) && [ "$new" != "$old" ] &&
        snapshot=$(r07_snapshot); then
      case "$snapshot" in
        ACTIVE\|yes\|"$new"\|"$expected"\|*|ACTIVE\|no\|"$new"\|"$expected"\|*) return 0;;
        STANDBY\|*) return 1;;
      esac
    fi
    sleep 1; n=$((n+1))
  done
  return 1
}
r07_stage() {
  local tmp="$R07_STAGE.tmp.$" journal boot identity
  boot=$(cat /proc/sys/kernel/random/boot_id) || return 1
  identity=$(r07_core_identity) || return 1
  if [ -f "$TX_PENDING" ]; then
    txcmd phase "$1" "$boot" "$identity" || return 1
    journal=$(r07_journal_meta id) || return 1
    R07_LAST_ID=$journal
  else
    journal=${R07_LAST_ID:-none}
  fi
  printf '%s %s %s %s %s\n' "$(date +%s)" "$1" "$journal" "$identity" "$boot" >"$tmp" &&
    chmod 600 "$tmp" && mv -f "$tmp" "$R07_STAGE" && sync
}
r07_same_boot_stage() {
  local boot
  boot=$(cat /proc/sys/kernel/random/boot_id) || return 0
  local saved
  saved=$(r07_journal_meta boot) || return 0
  [ "$saved" != legacy ] || return 1
  [ "$boot" = "$saved" ]
}
r07_journal_meta() {
  lua /usr/libexec/vless-node-curator-r07-topology "$TX_PENDING" "$1" journal-meta 2>/dev/null
}
r07_journal_hash() {
  # Read only hash metadata, never print the snapshots. The tx library still
  # owns byte/hash validation, atomic commit and recovery.
  lua /usr/libexec/vless-node-curator-r07-topology "$TX_PENDING" "$1" journal 2>/dev/null
}
r07_restore_allowed() {
  local before after actual snapshot
  snapshot=$(r07_snapshot) || return 1
  case "$snapshot" in ACTIVE\|*) :;; *) return 1;; esac
  before=$(r07_journal_hash before_hash) && after=$(r07_journal_hash after_hash) || return 1
  actual=$(r07_digest /etc/config/passwall2) || return 1
  [ "$actual" = "$before" ] || [ "$actual" = "$after" ]
}
r07_cooldown_check() {
  # Only an observed outage followed by a verified recovery on the actual
  # managed YouTube route can rearm automatically. Never use an unrelated 204.
  local snap
  acquire_lock || return 75
  snap=$(r07_snapshot) || { release_lock; return 75; }
  case "$snap" in ACTIVE\|yes\|*) :;; *) release_lock; return 75;; esac
  [ ! -e "$TX_PENDING" ] && r07_breaker_load && [ "$R07_COUNT" = 2 ] ||
    { release_lock; return 75; }
  if ! route_youtube_ok 1 1 8; then
    [ "$R07_BAD" = 1 ] || r07_breaker_save 2 "$R07_UNTIL" 1
  elif [ "$R07_BAD" = 1 ] && [ "$(date +%s)" -ge "$R07_UNTIL" ] &&
      pool_policy_ok && r07_pool_verified && route_youtube_ok 3 2 8 &&
      [ "$snap" = "$(r07_snapshot)" ]; then
    r07_breaker_save 0 0 0 && r07_transition ACTIVE
  fi
  release_lock
}
r07_rearm() {
  local snap
  [ "$1" = confirm ] || return 2
  acquire_lock || return 75
  snap=$(r07_snapshot) || { release_lock; return 75; }
  case "$snap" in ACTIVE\|*) :;; *) release_lock; return 75;; esac
  [ ! -e "$TX_PENDING" ] || { release_lock; return 75; }
  if r07_breaker_load && [ "$R07_COUNT" = 2 ] && [ "$(date +%s)" -lt "$R07_UNTIL" ]; then release_lock; return 75; fi
  r07_breaker_save 0 0 0 || { release_lock; return 1; }
  log 'R07 breaker explicitly rearmed by operator'
  r07_transition ACTIVE
  release_lock
}
