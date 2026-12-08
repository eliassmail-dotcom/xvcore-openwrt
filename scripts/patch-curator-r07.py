#!/usr/bin/env python3
"""R07 offline worker patch. Never copy sanitized worker to production."""
import argparse, hashlib, pathlib, os, sys
sys.path.insert(0,str(pathlib.Path(__file__).resolve().parents[1]/"curator-r07"))
from tx_patch import patch_module, patch_cli
p=argparse.ArgumentParser()
p.add_argument("root",type=pathlib.Path)
p.add_argument("--fixture",action="store_true",help="only the pinned sanitized evidence fixture")
a=p.parse_args()
root=a.root.resolve()
if root==pathlib.Path("/") or not root.is_dir():
    raise SystemExit("refusing live root or invalid staging root")
def safe_path(name):
    path=root/name
    if not path.resolve().is_relative_to(root) or any(x.is_symlink() for x in [path,*path.parents] if x!=root and x.is_relative_to(root)):
        raise SystemExit("unsafe staging path: "+name)
    return path
def gitblob(data):
    return hashlib.sha1(("blob %d\0"%len(data)).encode()+data).hexdigest()
worker=safe_path("usr/libexec/vless-node-curator")
init=safe_path("etc/init.d/vless-node-curator")
txlib=safe_path("usr/lib/lua/vless_curator_tx.lua")
txcli=safe_path("usr/libexec/vless-node-curator-tx")
if gitblob(txlib.read_bytes())!="e4c71acd897c1c8354b2d51e12f08b4d16792141": raise SystemExit("unsupported original tx module")
if gitblob(txcli.read_bytes())!="815d17474f5dd81c8fc6d49ca2a7ad3ab7dd1b1c": raise SystemExit("unsupported original tx CLI")
raw=worker.read_bytes()
if a.fixture:
    if gitblob(raw)!="520178509cb9f26ed57e86e4e50874f895214ba6": raise SystemExit("unsupported fixture")
else:
    if hashlib.sha256(raw).hexdigest()!="f28657c2cdff5b5eed0cb515549be588396fd96d66dc5b63689a8af2df2d4660": raise SystemExit("unsupported live worker; reconcile exact source")
if gitblob(init.read_bytes())!="1a572563d86c451d99a1112f4f38c8f220888d4a": raise SystemExit("unsupported init script")
s=raw.decode()
def once(old,new):
    global s
    if s.count(old)!=1: raise SystemExit("R07 context mismatch: "+old[:100])
    s=s.replace(old,new,1)
def block(start,end,new):
    global s
    x=s.index(start);y=s.index(end,x)
    s=s[:x]+new+"\n"+s[y:]
once("SLEEP_PID=''\n\n# ash defers traps", "SLEEP_PID=''\n. /usr/libexec/vless-node-curator-r07-guard || exit 1\n\n# ash defers traps")
once("  if [ \"${TX_ACTIVE:-0}\" = 1 ] && [ -f \"$TX_PENDING\" ]; then TX_ACTIVE=0; restore_pool || log \"interrupted transaction rollback failed\"; fi",
     "  if [ \"${TX_ACTIVE:-0}\" = 1 ] && [ -f \"$TX_PENDING\" ]; then TX_ACTIVE=0; log 'R07 interrupted transaction retained; separate recovery required'; fi")
once("  local node=$1 port flag i ok n\n", "  local node=$1 port flag i ok n\n  r07_same || return 2\n")
once("  local node=$1 port flag i probe flows min_bytes timeout start end p n cpids result base file\n", "  local node=$1 port flag i probe flows min_bytes timeout start end p n cpids result base file\n  if [ -z \"${ROTATION_CFG:-}\" ]; then r07_same || { MEASURE_RESULT='error|0|0'; return 75; }; fi\n")
once("  selected=$(wc -l <\"$chosen\")\n  [ \"$selected\" -gt 0 ] || return 1", "  r07_same || return 75\n  selected=$(wc -l <\"$chosen\")\n  [ \"$selected\" -gt 0 ] || return 1")
once("  acquire_lock || { log 'emergency scan deferred: worker still active'; return 75; }\n", "  acquire_lock || return 75\n  r07_begin EMERGENCY || { release_lock; return 75; }\n")
once("  [ $((now-fail)) -ge \"$(getcfg emergency_retry_cooldown 120)\" ] || { log 'emergency scan deferred: recent failed recovery'; release_lock; return 75; }", "  [ $((now-fail)) -ge 1800 ] || { release_lock; return 75; }")
once("  log 'emergency availability fallback: speed qualification is not guaranteed'", "  r07_same || { release_lock; return 75; }\n  log 'emergency availability fallback: speed qualification is not guaranteed'")
once("  log 'primary emergency pool unavailable or failed route validation; trying allowed fallback nodes'", "  r07_same || { release_lock; return 75; }\n  log 'primary emergency pool unavailable or failed route validation; trying allowed fallback nodes'")
# Stop scanning on a context drift or exhausted budget; preserve old candidate logic.
once("    elapsed=$(( $(monotonic_now) - start ))", "    r07_same || return 2\n    elapsed=$(( $(monotonic_now) - start ))")
once("      single=\"$RUN_DIR/emergency-speed-single\";", "      r07_same || return 2\n      single=\"$RUN_DIR/emergency-speed-single\";")
# Other expensive probes also gate inside probe_node_youtube. The scan stops
# before moving to another candidate after topology changes.
for ending in ['done <"$primary"\n  head', 'done <"$RUN_DIR/fallback-ordered"\n  cp']:
    end=s.index(ending);start=s.rindex('    probe_node_youtube "$id"; probe_rc=$?',0,end)
    s=s[:start]+'    r07_same || { release_lock; return 75; }\n'+s[start:]
once("  local delay\n  route_youtube_ok", "  local delay health_context\n  r07_gate quiet || return 75\n  [ \"$R07_HEALTH\" = yes ] || return 75\n  health_context=$R07_NOW\n  route_youtube_ok")
once("  delay=$(getcfg health_recheck_delay 30); sleep \"$delay\"\n  if route_youtube_ok", "  delay=$(getcfg health_recheck_delay 30); sleep \"$delay\"\n  r07_gate quiet && [ \"$R07_NOW\" = \"$health_context\" ] || return 75\n  if route_youtube_ok")
once("  log 'YouTube route outage confirmed; starting emergency reachability scan'", "  r07_gate quiet && [ \"$R07_HEALTH\" = yes ] && [ \"$R07_NOW\" = \"$health_context\" ] || return 75\n  log 'YouTube route outage confirmed; starting emergency reachability scan'")
# Never interpret a plain successful service exit or a stale group file as proof.
block("restore_pool() {","apply_pool() {",'''restore_pool() {
  local before restored_context
  r07_restore_allowed || { log 'R07 recovery refused: topology or config changed'; return 1; }
  before=$(r07_journal_hash before_hash) || return 1
  r07_stage rollback-start && r07_restore_allowed || return 1
  txcmd recover || { log 'transaction recovery deferred; journal retained'; return 1; }
  [ -f "$TX_PENDING" ] && [ "$(r07_digest /etc/config/passwall2)" = "$before" ] ||
    { log 'R07 rollback result not proven; no restart'; return 1; }
  r07_stage rollback-restart || return 1
  r07_restart_verified "$before" && restored_context=$(r07_snapshot) &&
    r07_pool_verified && [ "$restored_context" = "$(r07_snapshot)" ] &&
    [ "$(r07_digest /etc/config/passwall2)" = "$before" ] &&
    r07_stage rollback-verified ||
    { log 'rollback restart or verification failed; journal retained'; return 1; }
  txcmd clear rolled-back || return 1
  r07_stage rolled-back || :
  log 'previous PassWall configuration restored'
}
recover_transaction() {
  local mode=$1 artifacts=0 orphan journal
  [ ! -f "$TX_PENDING" ] || artifacts=1
  for orphan in "$TX_PENDING".curator-tx.tmp.* "$TX_PENDING".verify.* /etc/config/passwall2.curator-tx.tmp.*; do
    [ ! -f "$orphan" ] || artifacts=1
  done
  [ "$artifacts" = 1 ] || return 0
  acquire_lock || return 75
  if [ -f "$TX_PENDING" ]; then
    # In-process failure is not boot recovery. Do not retry an ambiguous
    # restart or an interrupted apply until explicit review or a new boot.
    if [ "$mode" != manual ] && r07_same_boot_stage; then
      release_lock; return 75
    fi
    r07_restore_allowed || { release_lock; return 75; }
    journal=$(r07_journal_meta id) || { release_lock; return 1; }
    # Never blindly retry an ambiguous service action. The boot path is
    # distinct from worker/health measurement and is limited per journal.
    if [ "$mode" != manual ] && [ "$(cat "$R07_RECOVERY" 2>/dev/null)" = "$journal" ]; then
      release_lock; return 75
    fi
    printf '%s\\n' "$journal" >"$RUN_DIR/recovery-attempt"
    atomic_write "$RUN_DIR/recovery-attempt" "$R07_RECOVERY" && sync || { release_lock; return 1; }
  else
    case "$(r07_snapshot)" in ACTIVE\\|*) :;; *) release_lock; return 75;; esac
  fi
  if [ -f "$TX_PENDING" ]; then
    # Never run opaque cleanup over a live journal; recover must prove its result.
    :
  else
    txcmd cleanup || { release_lock; return 1; }
    release_lock; return 0
  fi
  if restore_pool; then
    log 'recovered unfinished transaction after restart'
    rm -f "$WORKER_PID" "$PHASE"
    release_lock; return 0
  fi
  release_lock; return 1
}
''')
once("  section=$(getcfg pool_section youtube_leastload)\n  [ ! -e \"$TX_PENDING\" ]", "  r07_same || return 75\n  section=$(getcfg pool_section youtube_leastload)\n  [ ! -e \"$TX_PENDING\" ]")
once("  txuci -q set \"passwall2.$section.node_add_mode=manual\"", "  r07_same || return 75\n  txuci -q set \"passwall2.$section.node_add_mode=manual\"")
# Replace exact tail of apply_pool, leaving the policy, fingerprint, staged UCI
# writes and config hash CAS intact.
block('  txcmd prepare "$RUN_DIR/tx-before" "$RUN_DIR/tx-config/passwall2" || return 1',"\n}\n\nrelease_lock()",'''  r07_same || return 75
  r07_reserve || { r07_transition COOLDOWN; return 75; }
  r07_stage prepare || return 1
  txcmd prepare "$RUN_DIR/tx-before" "$RUN_DIR/tx-config/passwall2" "$(cat /proc/sys/kernel/random/boot_id)" "$(r07_core_identity)" || return 1
  TX_ACTIVE=1; echo apply >"$PHASE"
  if ! r07_context_unchanged || ! r07_stage apply; then
    TX_ACTIVE=0; log 'R07 topology changed or evidence write failed before apply; journal retained'; return 75
  fi
  if ! txcmd apply; then
    TX_ACTIVE=0; log 'R07 apply not proven; journal retained'; return 1
  fi
  if [ "$(r07_digest /etc/config/passwall2)" != "$(r07_journal_hash after_hash)" ] ||
      ! r07_no_deltas || ! r07_stage restart ||
      ! r07_restart_verified "$(r07_journal_hash after_hash)"; then
    TX_ACTIVE=0; log 'R07 restart not proven; journal retained, no automatic retry'; return 1
  fi
  ok=1
  r07_stage validate || ok=0
  local validation_context
  validation_context=$(r07_snapshot) || ok=0
  case "$validation_context" in ACTIVE\\|*) :;; *) ok=0;; esac
  if [ "$ok" = 1 ]; then
    r07_pool_verified || { log 'validation: exact live pool verification failed'; ok=0; }
    if [ "$ok" = 1 ] && [ "$validation_context" = "$(r07_snapshot)" ]; then
      route_youtube_ok 3 2 15 || { log 'validation: end-to-end YouTube requests failed'; ok=0; }
    else
      ok=0
    fi
  fi
  if [ "$ok" = 1 ] && r07_no_deltas &&
      [ "$(r07_digest /etc/config/passwall2)" = "$(r07_journal_hash after_hash)" ] &&
      [ "$validation_context" = "$(r07_snapshot)" ] &&
      r07_stage validated && txcmd clear committed; then
    TX_ACTIVE=0; echo benchmark >"$PHASE"
    r07_stage committed || :
    r07_breaker_save 0 0 0 || log 'R07 breaker state retained; explicit review required'
    R07_CONTEXT=$(r07_snapshot) || R07_CONTEXT=''
    log 'YouTube pool updated successfully; durable transaction completed'; return 0
  fi
  log 'pool transaction failed; guarded restore of previous configuration'
  if restore_pool; then
    R07_CONTEXT=$(r07_snapshot) || R07_CONTEXT=''
  else
    R07_CONTEXT=''; log 'rollback deferred; persistent journal requires attention'
  fi
  TX_ACTIVE=0; echo benchmark >"$PHASE"
  return 1''')
once("  acquire_lock || { log 'another run is active'; return 75; }\n", "  acquire_lock || return 75\n  r07_begin ACTIVE || { release_lock; return 75; }\n")
once("    resource_ok || { log 'benchmark aborted: resource guard'; return 75; }", "    r07_same || return 75\n    resource_ok || { log 'benchmark aborted: resource guard'; return 75; }")
once("    measure_node \"$id\"; answer=$MEASURE_RESULT;", "    measure_node \"$id\" || { [ \"$?\" != 75 ] || return 75; }; answer=$MEASURE_RESULT;")
# Do not publish completed measurements from a superseded topology.
for line in ('    publish_state "$newstate" "$state_target" || { release_lock; return 1; }',
             '    publish_state "$combined" "$state_target" || { release_lock; return 1; }',
             '  publish_state "$combined" "$state_target" || { release_lock; return 1; }'):
    # Match the entire line, not a suffix with less indentation.
    once("\n"+line+"\n", "\n"+line[:len(line)-len(line.lstrip())]+"r07_same || { release_lock; return 75; }\n"+line+"\n")
# Only the explicit boot path or a deliberate recover confirm may touch a journal.
once("    recover_transaction || { daemon_sleep 30; continue; }\n    now=", "    r07_gate quiet || { daemon_sleep 60; continue; }\n    now=")
once("    recover_transaction || { daemon_sleep 30; continue; }\n    if ! pool_policy_ok;", "    if [ -e \"$TX_PENDING\" ]; then recover_transaction boot || :; fi\n    if ! r07_gate ACTIVE; then\n      [ \"$(cat \"$R07_STATUS\" 2>/dev/null)\" != COOLDOWN ] || r07_cooldown_check\n      daemon_sleep 60; continue\n    fi\n    if ! pool_policy_ok;")
once("  worker) recover_transaction && run_once \"${2:-0}\" \"${3:-0}\" ;;", "  worker) run_once \"${2:-0}\" \"${3:-0}\" ;;")
once("  daemon) recover_transaction && daemon_loop ;;", "  daemon) daemon_loop ;;")
once("  health-daemon) recover_transaction && health_daemon ;;", "  health-daemon) health_daemon ;;")
once("  recover) recover_transaction ;;", "  boot-recover) recover_transaction boot ;;\n  recover) [ \"$2\" = confirm ] && recover_transaction manual ;;\n  rearm) r07_rearm \"$2\" ;;")
# Existing reset gate is not bypassed by new manual entry points.
once("  run-once|force-run|run-all|worker)", "  run-once|force-run|run-all|worker|rearm|recover)")
ini=init.read_text().replace("/usr/libexec/vless-node-curator recover || return 1","/usr/libexec/vless-node-curator boot-recover || :")
assert ini!=init.read_text()
assets=pathlib.Path(__file__).resolve().parents[1]/"curator-r07"
def asset_lf(name):
    # Windows core.autocrlf may transform checkout assets. Do not normalize
    # pinned original router files before verification.
    return (assets/name).read_bytes().replace(b"\r\n",b"\n")
changes={
    worker:(s.encode(),0o755),
    init:(ini.encode(),0o755),
    txlib:(patch_module(txlib.read_text()).encode(),0o644),
    txcli:(patch_cli(txcli.read_text()).encode(),0o755),
    safe_path("usr/libexec/vless-node-curator-r07-guard"):(asset_lf("guard.sh"),0o644),
    safe_path("usr/libexec/vless-node-curator-r07-topology"):(asset_lf("topology.lua"),0o644),
}
for dest,(data,mode) in changes.items():
    if b"\r" in data: raise SystemExit("unexpected CR in generated runtime file: "+str(dest))
    if dest not in (worker,init,txlib,txcli) and dest.exists(): raise SystemExit("unexpected existing file: "+str(dest))
for dest,(data,mode) in changes.items():
    tmp=dest.with_name(dest.name+".r07-tmp")
    with tmp.open("xb") as f: f.write(data)
    os.chmod(tmp,mode)
    os.replace(tmp,dest)
print("R07 offline patch complete; review every diff. No breaker state initialized.")
