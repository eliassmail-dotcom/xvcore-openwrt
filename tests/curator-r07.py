#!/usr/bin/env python3
"""Exercise the actual patched, sanitized worker; mock only OS/tx-library boundaries."""
import json, os, pathlib, shutil, subprocess, sys, tempfile, hashlib
P=pathlib.Path
root=P(sys.argv[1]).resolve()
evidence=P(sys.argv[2]).resolve()
worker=root/"usr/libexec/vless-node-curator"
guard=root/"usr/libexec/vless-node-curator-r07-guard"
topology=root/"usr/libexec/vless-node-curator-r07-topology"
live=evidence/"live-json"
def run(*args, expected=0, **kw):
    p=subprocess.run([str(x) for x in args],capture_output=True,text=True,timeout=60,**kw)
    assert p.returncode==expected,(p.args,p.returncode,p.stdout[-1200:],p.stderr[-1200:])
    return p.stdout
for path in (worker,guard,root/"etc/init.d/vless-node-curator"):
    run("busybox","ash","-n",path)
run("luac5.1","-p",topology)
pool="youtube_leastload"
shunt=live/"shunt-acl-default.json"
direct=live/"direct-acl-default.json"
def classify(path,expected):
    return run("lua5.1",topology,path,pool,"fixture",expected).strip()
assert classify(shunt,"managed")=="ACTIVE|no"
assert classify(direct,"bypass")=="STANDBY|no"
assert classify(shunt,"bypass")=="WAIT_READY|no"
assert classify(direct,"managed")=="WAIT_READY|no"
with tempfile.TemporaryDirectory() as td:
    path=P(td)/"json"
    c=json.loads(shunt.read_text())
    c["route"]["rules"]=[]
    c["route"]["final"]="direct"
    path.write_text(json.dumps(c))
    assert classify(path,"bypass")=="STANDBY|no"  # dangling group, not routed
    assert classify(path,"managed")=="WAIT_READY|no"
    c["route"]["final"]="urltest-"+pool
    path.write_text(json.dumps(c))
    assert classify(path,"managed")=="ACTIVE|yes"
    path.write_text("{bad")
    run("lua5.1",topology,path,pool,"fixture","managed",expected=1)
print("PASS: actual A/B live JSON fixtures, dangling group, mismatched and malformed topology")

with tempfile.TemporaryDirectory(prefix="r07-test-") as tmp:
    t=P(tmp)
    (t/"state").mkdir(); (t/"run").mkdir(); (t/"lua/luci").mkdir(parents=True)
    (t/"lua/luci/jsonc.lua").write_text('return {parse=require("cjson").decode}\n')
    (t/"lua/uci.lua").write_text(r'''
local M={}
function M.cursor()
 local f=assert(io.open(os.getenv("T").."/expected","r"));local expected=f:read("*l");f:close()
 return {
  foreach=function(_,pkg,kind,cb) cb({enabled="1",node="selected",localhost_proxy=os.getenv("LOCAL_PROXY") or "1"}) end,
  get_all=function(_,pkg,section)
   if section=="youtube_leastload" then return {type="sing-box",protocol="_urltest"} end
   if expected=="managed" then return {type="sing-box",protocol="_shunt",rule="youtube_leastload"} end
   return {type="sing-box",protocol="vless"}
  end
 }
end
return M
''')
    env=dict(os.environ,T=str(t),LUA_PATH=str(t)+"/lua/?.lua;;")
    # Local fixture copies only. Never transfer the sanitized worker or JSON as an artifact.
    shutil.copyfile(shunt,t/"shunt")
    shutil.copyfile(direct,t/"direct")
    def put(name,data): (t/name).write_text(data)
    def get(name): return (t/name).read_text() if (t/name).exists() else ""
    def lines(name): return get(name).splitlines()
    def exe(name,data):
        path=t/name;path.write_text(data);path.chmod(0o755)
    exe("policy",'#!/bin/sh\n[ "$1" != list ] || exit 0\nexit 0\n')
    exe("speed-policy",'#!/bin/sh\nexit 0\n')
    exe("restart",r'''#!/bin/sh
printf '%s\n' "$*" >>"$T/restarts"
[ "$*" = "restart xvcore-refresh" ] || exit 9
case "$(cat "$T/restart-mode")" in
 busy) exit 75;;
 false-success) exit 0;;
 timeout) exit 124;;
 fail) exit 1;;
esac
n=$(cut -d: -f1 "$T/identity"); n=$((n+1))
echo "$n:$n" >"$T/identity"
''')
    exe("tx",r'''#!/usr/bin/env python3
# The supplied CLI delegates to an omitted module. This is intentionally a mock.
import hashlib,json,os,pathlib,sys
t=pathlib.Path(os.environ["T"]); journal=t/"state/tx-pending"; live=t/"config"
def sha(s): return hashlib.sha256(s.encode()).hexdigest()
op=sys.argv[1]
with (t/"transactions").open("a") as f: f.write(op+"\n")
if op=="prepare":
 b=pathlib.Path(sys.argv[2]).read_text();a=pathlib.Path(sys.argv[3]).read_text()
 journal.write_text(json.dumps(dict(before=b,after=a,before_hash=sha(b),after_hash=sha(a),version=1)))
elif op in ("apply","recover"):
 j=json.loads(journal.read_text());cur=sha(live.read_text())
 assert cur in (j["before_hash"],j["after_hash"])
 live.write_text(j["after" if op=="apply" else "before"])
elif op=="clear":
 journal.unlink()
elif op!="cleanup":
 sys.exit(1)
''')
    # Preserve real control flow, replacing target file paths with isolated test paths.
    # Hardware/network/service process identity, native UCI and tx library are mocks.
    replace={
        "/usr/libexec/vless-node-curator-r07-guard":str(t/"guard"),
        "/usr/libexec/vless-node-curator-r07-topology":str(topology),
        "/usr/libexec/xvcore-verify-rotation-pool":str(t/"verify"),
        "/usr/libexec/vless-node-curator-speed-policy":str(t/"speed-policy"),
        "/usr/libexec/vless-node-curator-policy":str(t/"policy"),
        "/usr/libexec/vless-node-curator-tx":str(t/"tx"),
        "/etc/init.d/passwall2":str(t/"restart"),
        "/etc/config/passwall2":str(t/"config"),
        "/etc/vless-node-curator":str(t/"state"),
        "/tmp/etc/passwall2/acl/acl_default.json":str(t/"live.json"),
        "/tmp/run/rpcd/":str(t/"run")+"/rpcd/",
        "/var/run/":str(t/"run")+"/",
        "/tmp/vless-node-curator":str(t/"run")+"/vless-node-curator",
        "/tmp/vnc-run.":str(t/"run")+"/vnc-run.",
    }
    def rewrite(s):
        for a,b in replace.items(): s=s.replace(a,b)
        return s
    (t/"guard").write_text(rewrite(guard.read_text()))
    s=rewrite(worker.read_text())
    marker="# Manual CLI requests must respect a reset in progress as well as LuCI requests."
    assert s.count(marker)==1
    mocks=r'''
r07_core_identity() { cat "$T/identity"; }
r07_runtime_fresh() { [ ! -e "$T/stale" ]; }
resource_ok() { return 0; }
upstream_ok() { return 0; }
route_youtube_ok() {
  printf 'health\n' >>"$T/probes"
  [ ! -e "$T/health-fail" ]
}
node_fingerprint() { printf '%s\n' "$1"; }
log() { printf '%s\n' "$*" >>"$T/log"; }
prune_log() { :; }
sleep() { :; }
sync() { :; }
daemon_sleep() {
  printf '%s\n' "$1" >>"$T/sleeps"
  [ "$(wc -l <"$T/sleeps")" -lt 2 ] || exit 0
}
lua() {
  if [ "$1" = "$T/verify" ]; then
    [ "$(cat "$T/verify-mode")" != fail-new ] || ! grep -q staged "$T/config"
  else
    command lua5.1 "$@"
  fi
}
uci() {
  local staging=''
  if [ "$1" = -c ]; then staging=$2; shift 4; fi
  [ "$1" != -q ] || shift
  case "$1" in
    changes) [ ! -e "$T/deltas" ] || echo "pending"; return 0;;
    get)
      case "$2" in
        passwall2.youtube_leastload.protocol) echo _urltest;;
        passwall2.youtube_leastload.type) echo sing-box;;
        passwall2.youtube_leastload.urltest_node) echo previous;;
        passwall2.youtube_leastload.fallback_node) echo previous;;
        passwall2.youtube_leastload.node_add_mode) echo manual;;
        *) return 1;;
      esac;;
    set|delete|add_list|commit)
      printf '%s %s\n' "$staging" "$*" >>"$T/uci-writes"
      [ -n "$staging" ] || { echo live >>"$T/live-uci-writes"; return 1; }
      if [ "$1" = commit ]; then
        printf 'staged\n' >>"$staging/passwall2"
        if [ -e "$T/switch-before-prepare" ]; then
          cp "$T/direct" "$T/live.json"; echo bypass >"$T/expected"
          printf 'external\n' >>"$T/config"
        fi
      fi;;
    *) return 1;;
  esac
}
# Additional commands invoke the actual worker functions after acquiring its real flock.
case "$1" in
 test-apply|test-drift)
    acquire_lock || exit 75
    r07_begin ACTIVE || { release_lock; exit 75; }
    printf '80|candidate\n' >"$RUN_DIR/chosen"
    if [ "$1" = test-drift ]; then
      cp "$T/direct" "$T/live.json"; echo bypass >"$T/expected"
      echo external >>"$T/config"
    fi
    apply_pool "$RUN_DIR/chosen"; rc=$?; release_lock; exit "$rc";;
 test-scan) emergency_scan; exit $?;;
 test-health) health_monitor; exit $?;;
 test-gate) r07_gate ACTIVE; exit $?;;
 test-cooldown) r07_cooldown_check; exit $?;;
esac
'''
    script=t/"vless-node-curator";script.write_text(s.replace(marker,mocks+"\n"+marker));script.chmod(0o755)
    def call(*args,rc=0): return run("busybox","ash",script,*args,expected=rc,env=env)
    def reset(mode="managed"):
        for path in t.glob("*"):
            if path.name in ("guard","vless-node-curator","policy","speed-policy","restart","tx","lua","shunt","direct","state","run"): continue
            if path.is_file(): path.unlink()
        for sub in ("state","run"):
            for path in (t/sub).iterdir():
                if path.is_dir(): shutil.rmtree(path)
                else: path.unlink()
        put("expected",mode+"\n")
        shutil.copyfile(t/("shunt" if mode=="managed" else "direct"),t/"live.json")
        put("config","original\n");put("identity","100:100\n")
        put("state/r07-breaker","v1 0 0 0\n");put("restart-mode","normal\n");put("verify-mode","ok\n")
    def no_mutation():
        assert not lines("uci-writes") and not lines("transactions") and not lines("restarts")
    reset("bypass")
    for args in [("worker","0"),("worker","1"),("worker","0","1"),("run-once",),("force-run",),("run-all",),("test-scan",),("test-health",)]:
        call(*args,rc=75)
    call("health-daemon"); assert lines("sleeps")==["10","60"]
    put("sleeps","");call("daemon");assert lines("sleeps")==["60","60"]
    no_mutation();assert lines("log").count("R07 state: STANDBY")==1
    assert not lines("probes")
    shutil.copyfile(t/"shunt",t/"live.json");put("expected","managed\n")
    call("test-gate");assert lines("log")[-1]=="R07 state: ACTIVE"
    call("test-health",rc=75);assert not lines("probes")
    print("PASS: direct bypass worker/forced/all, both daemons, no UCI/tx/restarts, transition-only log, return to shunt, unrelated YouTube route")
    for condition in ("stale","deltas","no-core","mismatch","missing-json"):
        reset()
        if condition=="no-core": (t/"identity").unlink()
        elif condition=="mismatch": shutil.copyfile(t/"direct",t/"live.json")
        elif condition=="missing-json": (t/"live.json").unlink()
        else: put(condition,"1")
        call("worker","1",rc=75);no_mutation()
        assert lines("log")[-1]=="R07 state: WAIT_READY"
    print("PASS: startup, stale/missing runtime, pending external UCI and mismatched UCI/JSON")
    reset()
    call("test-drift",rc=75);no_mutation()
    reset();put("switch-before-prepare","1")
    call("test-apply",rc=1)
    assert not lines("transactions") and not lines("restarts") and not lines("live-uci-writes")
    print("PASS: change during scan and before journal/apply; private staged UCI never reaches live config")
    reset();put("verify-mode","fail-new\n")
    call("test-apply",rc=1);assert len(lines("restarts"))==2
    assert get("config")=="original\n" and not (t/"state/tx-pending").exists()
    assert get("state/r07-breaker")=="v1 1 0 0\n"
    call("test-apply",rc=1);assert len(lines("restarts"))==4
    assert get("state/r07-breaker").split()[1]=="2"
    call("test-apply",rc=75);call("worker","1",rc=75);call("test-scan",rc=75)
    assert len(lines("restarts"))==4 and not lines("live-uci-writes")
    put("state/r07-breaker","v1 2 1 0\n") # cooldown expired, no recovery evidence
    call("test-apply",rc=75);assert len(lines("restarts"))==4
    call("rearm","confirm");assert get("state/r07-breaker")=="v1 0 0 0\n"
    for value in ("", "broken\n"):
        reset()
        if value: put("state/r07-breaker",value)
        else: (t/"state/r07-breaker").unlink()
        call("worker","1",rc=75);no_mutation()
    print("PASS: actual worker apply/restore paths: two failed attempts, four service calls total, persistent budget, expiry and force cannot bypass, explicit rearm, missing/corrupt state fail closed")
    for mode in ("busy","false-success","fail","timeout"):
        reset();put("restart-mode",mode+"\n")
        call("test-apply",rc=1)
        assert len(lines("restarts"))==1
        assert (t/"state/tx-pending").exists()
        call("worker","1",rc=75);call("boot-recover",rc=75)
        assert len(lines("restarts"))==1
        assert lines("transactions")==["prepare","apply"]
    print("PASS: busy, false-success, nonzero service exit and timeout status preserve journal; no second restart in same boot")
    def pending():
        before="original\n";after="staged\n"
        h=lambda x:hashlib.sha256(x.encode()).hexdigest()
        put("state/tx-pending",json.dumps(dict(before=before,after=after,before_hash=h(before),after_hash=h(after),version=1)))
        put("config",after)
    reset("bypass");pending();call("boot-recover",rc=75);no_mutation()
    reset();pending();put("config","external change\n")
    call("boot-recover",rc=75);no_mutation()
    reset();pending();call("boot-recover")
    assert len(lines("restarts"))==1 and get("config")=="original\n"
    assert not (t/"state/tx-pending").exists()
    print("PASS: legacy boot recovery with mock tx library; bypass/external change refuses mutation")
    reset()
    call("test-scan",rc=1)
    no_mutation()
    assert get("run/vless-node-curator-emergency-fail").strip().isdigit()
    call("test-scan",rc=75);no_mutation()
    print("PASS: zero candidates, bounded no-candidate scan frequency")
    reset()
    c=json.loads(shunt.read_text());c["route"]["rules"]=[];c["route"]["final"]="urltest-"+pool
    put("live.json",json.dumps(c))
    put("state/r07-breaker","v1 2 1 0\n");put("health-fail","1")
    env["LOCAL_PROXY"]="0"
    call("test-cooldown",rc=75);assert not lines("probes")
    del env["LOCAL_PROXY"]
    call("test-cooldown");assert get("state/r07-breaker")=="v1 2 1 1\n"
    (t/"health-fail").unlink()
    call("test-cooldown");assert get("state/r07-breaker")=="v1 0 0 0\n"
    no_mutation()
    print("PASS: actual managed-route failure then verified recovery rearms; no writes to UCI or restarts")
