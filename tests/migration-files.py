#!/usr/bin/env python3
import pathlib, subprocess, tempfile, uuid, shutil, os, hashlib
# Actual BusyBox ash and applets where available. Synthetic root only.
base=pathlib.Path.cwd()
engine=base/"scripts/migration-files.sh"
watchdog=base/"scripts/migration-watchdog.sh"
assert os.getuid()==0
def run(*a,ok=True):
    p=subprocess.run([str(x) for x in a],capture_output=True,text=True,timeout=30)
    assert (p.returncode==0)==ok,(a,p.returncode,p.stdout,p.stderr)
    return p
for case in ("restore","apply-fail","corrupt","unlisted","drift","symlink","hardlink"):
    ident=uuid.uuid4().hex
    root=pathlib.Path("/tmp/xvcore-fixture-"+ident); d=pathlib.Path("/tmp/xvcore-migration-"+ident)
    root.mkdir(mode=0o700);d.mkdir(mode=0o700)
    try:
        for p in ("etc/config","etc/vless-node-curator","usr/lib/lua/luci/passwall2","tmp/.uci"):
            (root/p).mkdir(parents=True)
        old=root/"etc/config/passwall2";old.write_text("old");old.chmod(0o640);os.chown(old,123,456)
        state=root/"etc/vless-node-curator/state.tsv";state.write_text("old-state");state.chmod(0o600)
        absent=root/"usr/lib/lua/luci/passwall2/xvcore.lua"
        (root/"outside").write_text("keep")
        (d/"plan").write_text("F etc/config/passwall2\nF usr/lib/lua/luci/passwall2/xvcore.lua\nS tmp/.uci/passwall2\nT etc/vless-node-curator\n")
        for p,s in (("etc/config/passwall2","new"),("usr/lib/lua/luci/passwall2/xvcore.lua","new-module")):
            f=d/"payload"/p;f.parent.mkdir(parents=True,exist_ok=True);f.write_text(s)
        (d/"service-baseline").write_text("synthetic\n")
        (d/"services.sh").write_text('''#!/bin/sh
set -eu
case "$1" in
quiescent|stop|start-old|verify-old|verify-new) :;;
start-new) printf new-state > "$2/etc/vless-node-curator/state.tsv"; printf added > "$2/etc/vless-node-curator/new.tsv"; printf delta > "$2/tmp/.uci/passwall2"; '''+("exit 1" if case=="apply-fail" else ":")+''';;
*) exit 1;;
esac
''')
        for op in ("apply","restore"):
            (d/(op+".sh")).write_text(f'#!/bin/sh\nexec busybox sh "{engine}" {op} "{d}" "{root}"\n')
        if case=="unlisted":(d/"payload/extra").write_text("unlisted")
        if case=="symlink":state.unlink();state.symlink_to(root/"outside")
        if case=="hardlink":os.link(old,root/"hardlink")
        bad=case in ("unlisted","symlink","hardlink")
        run("busybox","sh",engine,"prepare",d,root,ok=not bad)
        if bad:assert old.read_text()=="old";continue
        if case=="corrupt":
            (d/"before/etc/config/passwall2").write_text("bad")
            run("busybox","sh",engine,"verify",d,root,ok=False);continue
        if case=="drift":
            old.write_text("external")
            run("busybox","sh",engine,"verify",d,root,ok=False);continue
        run("busybox","sh",engine,"verify",d,root)
        w=subprocess.Popen(["busybox","sh",str(watchdog),"arm",str(d),"20"])
        import time
        for _ in range(100):
            if (d/"status").exists():break
            time.sleep(.05)
        run("busybox","sh",watchdog,"write",d,ok=case!="apply-fail")
        if case=="restore":
            assert old.read_text()=="new" and absent.exists()
            run("busybox","sh",watchdog,"rollback",d)
        run("busybox","sh",watchdog,"rollback",d)
        assert w.wait(timeout=25)==0
        assert old.read_text()=="old" and old.stat().st_mode&0o777==0o640 and old.stat().st_uid==123 and old.stat().st_gid==456
        assert not absent.exists() and state.read_text()=="old-state" and not (state.parent/"new.tsv").exists() and not (root/"tmp/.uci/passwall2").exists() and (root/"outside").read_text()=="keep"
    finally:
        shutil.rmtree(d);shutil.rmtree(root)
print("7 BusyBox synthetic callback cases passed")
