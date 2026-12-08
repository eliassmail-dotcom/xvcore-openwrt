#!/usr/bin/env python3
"""Exercise the actual patched, sanitized worker; exercise the real transaction module through host OS adapters."""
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
run("luac5.1","-p",root/"usr/lib/lua/vless_curator_tx.lua")
run("luac5.1","-p",root/"usr/libexec/vless-node-curator-tx")

# Execute the real freshness function with an AX3000T-like restricted PATH.
# No host stat/getconf, no mocked freshness function. Use the actual BusyBox
# date applet and /proc/stat boot time, with an arm64 uname fixture.
with tempfile.TemporaryDirectory(prefix="r07-applet-") as td:
    t=P(td)
    bin=t/"bin";bin.mkdir()
    busybox=shutil.which("busybox")
    assert busybox
    for cmd in ("awk","date"):
        (bin/cmd).symlink_to(busybox)
    uname=bin/"uname";uname.write_text("#!/bin/sh\nprintf '%s\\n' aarch64\n");uname.chmod(0o755)
    btime=int(next(l.split()[1] for l in P("/proc/stat").read_text().splitlines() if l.startswith("btime ")))
    cfg=t/"acl_default.json";cfg.write_text("{}\n")
    shell=r'''
. "$1"
R07_JSON="$2"
! command -v stat >/dev/null 2>&1 || exit 90
! command -v getconf >/dev/null 2>&1 || exit 91
r07_core_identity() { printf '%s\n' '123:1000'; }
r07_no_deltas() { return 0; }
r07_digest() { printf '%064d\n' 1; }
getcfg() { printf '%s\n' youtube_leastload; }
lua() { printf '%s\n' 'ACTIVE|no'; }
r07_snapshot
'''
    env=dict(os.environ,PATH=str(bin))
    def snapshot(rc):
        return run(busybox,"ash","-c",shell,"test",guard,cfg,expected=rc,env=env)
    for offset in (0,10,11):
        os.utime(cfg,(btime+offset,btime+offset))
        assert snapshot(0).startswith("ACTIVE|no|123:1000|")
    os.utime(cfg,(btime+12,btime+12))
    snapshot(1)
    cfg.unlink()
    snapshot(1)
    cfg.write_text("{}\n")
    os.utime(cfg,(btime+10,btime+10))
    (bin/"date").unlink()
    snapshot(1)
    # A broken/unexpected timestamp must not bypass freshness.
    for value in ("not-a-time","0","-1"):
        date=bin/"date";date.write_text("#!/bin/sh\nprintf '%s\\n' '"+value+"'\n");date.chmod(0o755)
        snapshot(1)
print("PASS: real freshness/snapshot without stat/getconf, BusyBox date, stale/missing/invalid file fail closed")

# Reproduce Windows checkout CRLF on patch kit assets, but preserve exact
# original source pins. Every generated runtime file must match LF output.
with tempfile.TemporaryDirectory(prefix="r07-crlf-") as td:
    t=P(td)
    repo=P(__file__).resolve().parents[1]
    kit=t/"kit";(kit/"scripts").mkdir(parents=True)
    shutil.copyfile(repo/"scripts/patch-curator-r07.py",kit/"scripts/patch-curator-r07.py")
    shutil.copytree(repo/"curator-r07",kit/"curator-r07")
    for name in ("guard.sh","topology.lua","tx_patch.py"):
        f=kit/"curator-r07"/name
        f.write_bytes(f.read_bytes().replace(b"\r\n",b"\n").replace(b"\n",b"\r\n"))
    original=t/"original";shutil.copytree(evidence/"sources",original)
    run(sys.executable,kit/"scripts/patch-curator-r07.py","--fixture",original)
    for rel in ("usr/libexec/vless-node-curator","etc/init.d/vless-node-curator",
                "usr/libexec/vless-node-curator-tx","usr/lib/lua/vless_curator_tx.lua",
                "usr/libexec/vless-node-curator-r07-guard","usr/libexec/vless-node-curator-r07-topology"):
        data=(original/rel).read_bytes()
        assert b"\r" not in data and data==(root/rel).read_bytes(),rel
    run("busybox","ash","-n",original/"usr/libexec/vless-node-curator-r07-guard")
    run("luac5.1","-p",original/"usr/libexec/vless-node-curator-r07-topology")
print("PASS: Windows CRLF assets yield byte-identical LF runtime outputs")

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
    (t/"lua/nixio").mkdir()
    (t/"bin").mkdir()
    adapters=P(__file__).resolve().parent/"r07-host"
    shutil.copyfile(adapters/"nixio.lua",t/"lua/nixio.lua")
    shutil.copyfile(adapters/"fs.lua",t/"lua/nixio/fs.lua")
    shutil.copyfile(root/"usr/lib/lua/vless_curator_tx.lua",t/"lua/vless_curator_tx.lua")
    (t/"lua/luci/jsonc.lua").write_text('return {parse=require("cjson").decode,stringify=require("cjson").encode}\n')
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
    exe("verify",r'''#!/bin/sh
case "$(cat "$T/verify-mode")" in
 fail-new) ! grep -q staged "$T/config";;
 timeout-new) if grep -q staged "$T/config"; then exit 124; fi;;
 *) exit 0;;
esac
''')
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
    exe("bin/uci",r'''#!/bin/sh
[ "$*" = "-q changes passwall2" ] || exit 1
[ ! -e "$T/uci-error" ] || exit 1
[ ! -e "$T/deltas" ] || echo pending
exit 0
''')
    exe("tx",r'''#!/bin/sh
printf '%s\n' "$1" >>"$T/transactions"
PATH="$T/bin:$PATH" exec lua5.1 "$T/tx-real.lua" "$@"
''')
    # Preserve real control flow, replacing target file paths with isolated test paths.
    # Hardware/network/service process identity and native UCI are mocked; real tx code uses host file adapters.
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
    (t/"tx-real.lua").write_text(rewrite((root/"usr/libexec/vless-node-curator-tx").read_text()))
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
lua() { command lua5.1 "$@"; }
# Keep real timeout for service commands; the verifier uses a fixture executable.
timeout() {
  if [ "$4" = lua ] && [ "$5" = "$T/verify" ]; then
    [ "$1 $2 $3" = "-k 2 15" ] || return 9
    command timeout "$1" "$2" "$3" "$T/verify" "$6" "$7"
  else
    command timeout "$@"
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
            if path.name in ("guard","vless-node-curator","policy","speed-policy","verify","restart","tx","tx-real.lua","lua","bin","shunt","direct","state","run"): continue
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
        assert lines("transactions")==["prepare","phase","apply","phase"]
        assert json.loads(get("state/tx-pending"))["r07"]["phase"]=="restart"
    print("PASS: busy, false-success, nonzero service exit and timeout status preserve journal; no second restart in same boot")
    def pending():
        before="original\n";after="staged\n"
        h=lambda x:hashlib.sha256(x.encode()).hexdigest()
        put("state/tx-pending",json.dumps(dict(before=before,after=after,before_hash=h(before),after_hash=h(after),version=1,created=1700000000)))
        put("config",after)
    reset("bypass");pending();call("boot-recover",rc=75);no_mutation()
    reset();pending();put("config","external change\n")
    call("boot-recover",rc=75);no_mutation()
    reset();pending();call("boot-recover")
    assert len(lines("restarts"))==1 and get("config")=="original\n"
    assert not (t/"state/tx-pending").exists()
    print("PASS: legacy boot recovery with real tx library; bypass/external change refuses mutation")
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

    # Real CLI and real original library with the R07 phase extension.
    def tx(*args,rc=0,extra=None):
        return run(t/"tx",*args,expected=rc,env=dict(env,**(extra or {})))
    boot=P("/proc/sys/kernel/random/boot_id").read_text().strip()
    prior="00000000-0000-0000-0000-000000000001"
    def prepare_tx(b=boot):
        put("before","original\n");put("after","staged\n")
        tx("prepare",t/"before",t/"after",b,"100:100")
    def phase(name,b=boot,identity="100:100",rc=0):
        tx("phase",name,b,identity,rc=rc)
    def journal(): return json.loads(get("state/tx-pending"))
    reset();prepare_tx()
    tx("apply",rc=1);assert get("config")=="original\n"
    phase("restart",rc=1);phase("apply");tx("apply")
    assert journal()["r07"]["phase"]=="applied"
    tx("clear","committed",rc=1);phase("restart")
    phase("validate",rc=1)
    phase("validate",identity="101:101")
    tx("clear","committed",rc=1)
    phase("validated",identity="101:101")
    tx("clear","committed")
    assert get("config")=="staged\n" and not (t/"state/tx-pending").exists()
    print("PASS: real journal phase sequence and unchanged-PID / early-clear rejection")
    reset()
    call("test-apply")
    assert len(lines("restarts"))==1 and not (t/"state/tx-pending").exists()
    assert get("state/r07-breaker")=="v1 0 0 0\n"
    print("PASS: real worker successful commit with verified phases")
    for condition in ("uci-error","deltas","rpcd","external","corrupt"):
        reset();prepare_tx();phase("apply")
        if condition=="rpcd":
            (t/"run/rpcd/uci-session").mkdir(parents=True)
            put("run/rpcd/uci-session/passwall2","pending\n")
        elif condition=="external": put("config","external\n")
        elif condition=="corrupt":
            j=journal();j["after"]="corrupt\n";put("state/tx-pending",json.dumps(j))
        else: put(condition,"1")
        old=get("config")
        tx("apply",rc=1)
        assert get("config")==old and (t/"state/tx-pending").exists()
    print("PASS: real tx refuses UCI errors, CLI/rpcd deltas, external drift and corrupt snapshot")
    # Simulate interruption after actual config rename and before journal phase advance.
    reset();prepare_tx(prior);phase("apply",prior)
    tx("apply",rc=97,extra={"R07_CRASH_AFTER_CONFIG_RENAME":"1"})
    assert get("config")=="staged\n" and journal()["r07"]["phase"]=="apply"
    call("boot-recover")
    assert get("config")=="original\n" and len(lines("restarts"))==1
    assert not (t/"state/tx-pending").exists()
    print("PASS: process interruption after config rename with real journal, recovery next boot")
    # Prepared-only transaction, applied transaction and validated-but-not-cleared
    # all use the same conservative recovery rule after a new boot.
    for stop in ("prepared","applied","restart","validate","validated","restored","rollback-restart","rollback-verified"):
        reset();prepare_tx(prior)
        if stop!="prepared":
            phase("apply",prior);tx("apply")
        if stop in ("restart","validate","validated"):
            phase("restart",prior)
            if stop in ("validate","validated"): phase("validate",prior,"101:101")
            if stop=="validated": phase("validated",prior,"101:101")
        if stop in ("restored","rollback-restart","rollback-verified"):
            phase("rollback-start",prior);tx("recover")
            if stop!="restored": phase("rollback-restart",prior)
            if stop=="rollback-verified": phase("rollback-verified",prior,"101:101")
        call("boot-recover")
        assert get("config")=="original\n" and len(lines("restarts"))==1
        assert not (t/"state/tx-pending").exists()
    print("PASS: recovery from eight persisted phases, real Lua implementation")
    reset();prepare_tx(prior);phase("apply",prior);tx("apply")
    put("restart-mode","busy\n")
    call("boot-recover",rc=1)
    assert len(lines("restarts"))==1 and journal()["r07"]["phase"]=="rollback-restart"
    call("boot-recover",rc=75)
    assert len(lines("restarts"))==1
    print("PASS: interrupted rollback does not repeat restart in the same boot")

    reset();put("verify-mode","timeout-new\n")
    call("test-apply",rc=1)
    assert len(lines("restarts"))==2 and get("config")=="original\n"
    assert not (t/"state/tx-pending").exists()
    assert not lines("probes")  # no expensive end-to-end check after verifier failed
    print("PASS: bounded pool verification failure rolls back; no unrelated health check after failure")
