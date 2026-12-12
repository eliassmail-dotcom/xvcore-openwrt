#!/usr/bin/env python3
"""Exercise real shell apply/rollback control flow against an isolated synthetic root.
No root, no actual router data or network. Fake external resource/service/uci commands.
"""
import os,pathlib,subprocess,tempfile
src=pathlib.Path("luci-app-xvcore/root/usr/libexec/xvcore-refresh-rotation").read_text()
assert 'rotation_watch "$$"' in pathlib.Path("scripts/patch-subscription-rotation.py").read_text()
assert '/etc/init.d/passwall2 restart xvcore-refresh 8>&- 9>&-' in src
with tempfile.TemporaryDirectory() as d:
    root=pathlib.Path(d)
    for scenario in ("success","metadata","drift","pending","rpc-delta","resource","restart-fail","restore-fail","external-edit","restart-busy-once","restart-busy-timeout"):
        base=root/scenario;base.mkdir()
        live=base/"live";live.mkdir();stage=base/"xvcore-refresh.FIXTURE";stage.mkdir()
        config=stage/"config";config.mkdir();bin=base/"bin";bin.mkdir();rpc=base/"rpc";rpc.mkdir()
        for name,value in (("passwall2","old"),("xvcore","xv"),("vless-node-curator","curator")):
            (live/name).write_text(value)
            (config/name).write_text(value)
        (live/"passwall2").chmod(0o600)
        (stage/"before").write_text("old");(stage/"before").chmod(0o600)
        (config/"passwall2").write_text("new");(stage/"prepared").touch()
        (base/"mem").write_text("MemAvailable: 81920 kB\n")
        if scenario=="drift":(live/"passwall2").write_text("external")
        if scenario=="rpc-delta":
            (rpc/"uci-1").mkdir();(rpc/"uci-1"/"passwall2").write_text("delta")
        if scenario=="resource":(base/"mem").write_text("MemAvailable: 41000 kB\n")
        def command(name,content):
            f=bin/name;f.write_text("#!/bin/sh\n"+content+"\n");f.chmod(0o755)
        command("uci",'[ "$SCENARIO" != pending ] || echo delta\nexit 0')
        command("df","printf 'header\\na b c 25000 x\\n'")
        command("worker",'[ "$SCENARIO" != restore-fail ] && [ "$SCENARIO" != restart-fail -o "$(cat "$LIVEFILE")" = old ]')
        command("sleep",":")
        command("restart",'''[ "$1" = restart ] && [ "$2" = xvcore-refresh ] || exit 91
if [ "$SCENARIO" = restart-busy-once ]; then
 n=$(cat "$ATTEMPTS" 2>/dev/null || echo 0); n=$((n+1)); echo "$n" >"$ATTEMPTS"
 [ "$n" -eq 1 ] && exit 75
fi
if [ "$SCENARIO" = restart-busy-timeout ]; then
 n=$(cat "$ATTEMPTS" 2>/dev/null || echo 0); n=$((n+1)); echo "$n" >"$ATTEMPTS"
 exit 75
fi
echo restart >>"$EVENTS"
if [ "$SCENARIO" = external-edit ]; then echo external >"$LIVEFILE"; exit 1; fi
if [ "$SCENARIO" = restore-fail ]; then exit 1; fi
if [ "$SCENARIO" = restart-fail ] && [ "$(cat "$LIVEFILE")" = new ]; then
 printf 'MemAvailable: 41000 kB\\n' >"$MEMFILE"
 exit 1
fi
if [ "$(cat "$LIVEFILE")" = old ]; then printf 'MemAvailable: 81920 kB\\n' >"$MEMFILE"; fi
exit 0''')
        # Substitute paths in test copy only. Production is hardwired to live paths.
        script=src.replace("PATH=/usr/sbin:/usr/bin:/sbin:/bin",f"PATH={bin}:/usr/bin:/bin").replace("/usr/libexec/vless-node-curator",str(bin/"worker")).replace("/etc/config/",str(live)+"/").replace("/etc/vless-node-curator/tx-pending",str(base/"pending")).replace("/tmp/run/rpcd/",str(rpc)+"/").replace("/proc/meminfo",str(base/"mem")).replace("/etc/init.d/passwall2",str(bin/"restart")).replace("/tmp/xvcore-refresh.*",str(base)+"/xvcore-refresh.*")
        # These are control-flow tests, not backoff-duration tests: remove sleeps
        # from the isolated wrapper so the 60-attempt busy-lock case is deterministic.
        script=script.replace("sleep 1",":").replace("sleep 2",":")
        f=base/"wrapper";f.write_text(script)
        env={**os.environ,"XVCORE_REFRESH_DIR":str(stage),"SCENARIO":scenario,"LIVEFILE":str(live/"passwall2"),"EVENTS":str(base/"events"),"MEMFILE":str(base/"mem"),"ATTEMPTS":str(base/"attempts")}
        r=subprocess.run(["busybox","sh",str(f),"apply",str(stage),"metadata" if scenario=="metadata" else "restart"],env=env,capture_output=True,text=True,timeout=30)
        current=(live/"passwall2").read_text().strip()
        if scenario in ("success","metadata"):
            assert r.returncode==0 and current=="new" and (stage/"apply-complete").exists(),(scenario,r)
            assert (base/"events").exists()==(scenario=="success")
        elif scenario in ("drift","pending","rpc-delta","resource"):
            assert r.returncode!=0 and current==("external" if scenario=="drift" else "old") and not (base/"events").exists(),(scenario,r)
        elif scenario=="restart-fail":
            assert r.returncode==1 and current=="old" and (stage/"restored").exists(),(scenario,r)
        elif scenario=="restore-fail":
            assert r.returncode==2 and current=="old" and not (stage/"restored").exists() and (stage/"apply-started").exists(),(scenario,r)
        elif scenario=="restart-busy-once":
            assert r.returncode==0 and current=="new" and (stage/"apply-complete").exists(),(scenario,r)
            assert (base/"attempts").read_text().strip()=="2" and (base/"events").exists(),(scenario,r)
        elif scenario=="restart-busy-timeout":
            assert r.returncode==2 and current=="new" and (stage/"apply-started").exists(),(scenario,r)
            assert not (stage/"apply-complete").exists() and not (stage/"restored").exists(),(scenario,r)
            assert not (base/"events").exists(),(scenario,r)
            assert (base/"attempts").read_text().strip()=="60",(scenario,(base/"attempts").read_text(),r)
        else:
            assert r.returncode==2 and current=="external" and (stage/"apply-started").exists(),(scenario,r)
        assert (live/"passwall2").stat().st_mode&0o777==0o600
print("11 shell apply/rollback/low-memory/drift/service-lock cases passed")
