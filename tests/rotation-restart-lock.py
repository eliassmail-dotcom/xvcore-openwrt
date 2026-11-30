#!/usr/bin/env python3
"""Exercise the patched real PassWall init.d restart lock protocol with POSIX locks."""
import os,pathlib,subprocess,sys,tempfile,time,fcntl

source=pathlib.Path(sys.argv[1]).read_text()
assert 'skip_subscription_lock=1' in source
assert 'if [ "$skip_subscription_lock" -ne 1 ]; then' in source
assert 'for i in $(seq 1 300)' in source
assert 'if [ "$action" = "xvcore-refresh" ]' in source

with tempfile.TemporaryDirectory() as d:
    root=pathlib.Path(d)
    ipkg=root/"ipkg"; utils=ipkg/"usr/share/passwall2"; utils.mkdir(parents=True)
    lockdir=root/"locks"; lockdir.mkdir()
    appdir=root/"app"; appdir.mkdir()
    bindir=root/"bin"; bindir.mkdir()
    sublock=lockdir/"passwall2_sub_rule.lock"
    events=root/"events"
    (utils/"utils.sh").write_text(
        'LOCK_PATH="$TEST_LOCK_PATH"\nCONFIG=passwall2\nAPP_PATH="$TEST_APP_PATH"\n'
        'log_i18n() { :; }\n'
    )
    app=appdir/"app.sh"
    app.write_text('#!/bin/sh\nprintf "%s|%s\\n" "$1" "$2" >>"$APP_EVENTS"\n')
    app.chmod(0o755)
    lua=bindir/"lua"
    lua.write_text("""#!/usr/bin/env python3
import fcntl,os,sys
p=os.environ["PASSWALL2_UPDATE_LOCK"]
fd=os.open(p,os.O_CREAT|os.O_RDWR,0o600)
try:
 fcntl.lockf(fd,fcntl.LOCK_EX|fcntl.LOCK_NB)
except BlockingIOError:
 sys.exit(1)
fcntl.lockf(fd,fcntl.LOCK_UN)
sys.exit(0)
""")
    lua.chmod(0o755)
    seq=bindir/"seq"
    seq.write_text('#!/bin/sh\ni="$1"\nwhile [ "$i" -le "$2" ]; do echo "$i"; i=$((i+1)); done\n')
    seq.chmod(0o755)
    sleep=bindir/"sleep"
    sleep.write_text('#!/bin/sh\n/bin/sleep 0.05\n')
    sleep.chmod(0o755)

    # rc.common normally dispatches the named function. Append the same dispatch
    # to a test copy so the actual patched restart() body executes unchanged.
    wrapper=root/"initd-test"
    wrapper.write_text(source+"""
case "$1" in
 restart) shift; restart restart "$@" ;;
 *) exit 64 ;;
esac
""")
    env={**os.environ,"IPKG_INSTROOT":str(ipkg),"TEST_LOCK_PATH":str(lockdir),
         "TEST_APP_PATH":str(appdir),"APP_EVENTS":str(events),
         "PATH":str(bindir)+":/usr/bin:/bin"}

    holder_code=r'''
import fcntl,os,sys,time,pathlib
fd=os.open(sys.argv[1],os.O_CREAT|os.O_RDWR,0o600)
fcntl.lockf(fd,fcntl.LOCK_EX)
pathlib.Path(sys.argv[2]).touch()
while not pathlib.Path(sys.argv[3]).exists(): time.sleep(.01)
fcntl.lockf(fd,fcntl.LOCK_UN)
'''
    service_holder_code=r'''
import fcntl,os,sys,time,pathlib
fd=os.open(sys.argv[1],os.O_CREAT|os.O_RDWR,0o600)
fcntl.flock(fd,fcntl.LOCK_EX)
pathlib.Path(sys.argv[2]).touch()
while not pathlib.Path(sys.argv[3]).exists(): time.sleep(.01)
fcntl.flock(fd,fcntl.LOCK_UN)
'''
    def start_holder(tag,lock_path,code=holder_code):
        ready=root/(tag+".ready"); release=root/(tag+".release")
        p=subprocess.Popen([sys.executable,"-c",code,str(lock_path),str(ready),str(release)])
        deadline=time.monotonic()+3
        while not ready.exists() and time.monotonic()<deadline: time.sleep(.01)
        assert ready.exists(),"lock holder did not start"
        return p,release

    # Ordinary restart must continue waiting while subscribe.lua owns _sub_rule.lock.
    holder,release=start_holder("normal",sublock)
    normal=subprocess.Popen(["/bin/sh",str(wrapper),"restart"],env=env,
                             stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True)
    time.sleep(.25)
    assert normal.poll() is None,"ordinary restart ignored the subscription lock"
    assert not events.exists(),"ordinary restart started app while subscription lock was held"
    release.touch()
    out,err=normal.communicate(timeout=4)
    assert normal.returncode==0,(normal.returncode,out,err)
    holder.wait(timeout=2)
    assert events.read_text().splitlines()==["stop|","start|"]

    # Refresh restart must finish while the same lock remains held by its caller.
    events.unlink()
    holder,release=start_holder("refresh",sublock)
    refresh=subprocess.run(["/bin/sh",str(wrapper),"restart","xvcore-refresh"],env=env,
                           capture_output=True,text=True,timeout=2)
    assert refresh.returncode==0,(refresh.returncode,refresh.stdout,refresh.stderr)
    assert holder.poll() is None,"refresh test lost its lock holder prematurely"
    assert events.read_text().splitlines()==["stop|","start|"]
    release.touch();holder.wait(timeout=2)

    # The bypass must still honor PassWall's independent service set_lock.
    events.unlink()
    service_lock=lockdir/"passwall2.lock"
    holder,release=start_holder("service",service_lock,service_holder_code)
    protected=subprocess.run(["/bin/sh",str(wrapper),"restart","xvcore-refresh"],env=env,
                             capture_output=True,text=True,timeout=2)
    assert protected.returncode==0,(protected.returncode,protected.stdout,protected.stderr)
    assert holder.poll() is None,"service lock holder exited unexpectedly"
    assert not events.exists(),"refresh bypass also bypassed the PassWall service set_lock"
    release.touch();holder.wait(timeout=2)
print("patched init.d: normal restart waits; refresh bypasses only _sub_rule.lock and retains service set_lock")
