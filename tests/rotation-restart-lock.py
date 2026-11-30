#!/usr/bin/env python3
"""Exercise the pinned PassWall init.d restart lock protocol with POSIX locks."""
import os,pathlib,subprocess,sys,tempfile,time,fcntl

source=pathlib.Path(sys.argv[1]).read_text()
assert 'refresh_mode=1' in source
assert '[ "$refresh_mode" -eq 1 ] && return 75' in source
assert 'for i in $(seq 1 300)' in source
assert 'skip_subscription_lock' not in source

with tempfile.TemporaryDirectory() as d:
    root=pathlib.Path(d)
    ipkg=root/"ipkg"; utils=ipkg/"usr/share/passwall2"; utils.mkdir(parents=True)
    lockdir=root/"locks"; lockdir.mkdir()
    appdir=root/"app"; appdir.mkdir()
    bindir=root/"bin"; bindir.mkdir()
    sublock=lockdir/"passwall2_sub_rule.lock"
    service_lock=lockdir/"passwall2.lock"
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

    # Match rc.common: it consumes script path + action, then invokes action "$@".
    wrapper=root/"initd-test"
    wrapper.write_text(source+"""
case "$1" in
 restart) shift; restart "$@" ;;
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

    # Ordinary restart must wait for a subscription holding _sub_rule.lock.
    holder,release=start_holder("normal-sub",sublock)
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

    # Managed restart also waits: it is now invoked only after subscribe.lua closes this lock.
    events.unlink()
    holder,release=start_holder("managed-sub",sublock)
    managed=subprocess.Popen(["/bin/sh",str(wrapper),"restart","xvcore-refresh"],env=env,
                             stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True)
    time.sleep(.25)
    assert managed.poll() is None,"managed restart bypassed the subscription lock"
    assert not events.exists(),"managed restart started app while subscription lock was held"
    release.touch()
    out,err=managed.communicate(timeout=4)
    assert managed.returncode==0,(managed.returncode,out,err)
    holder.wait(timeout=2)
    assert events.read_text().splitlines()==["stop|","start|"]

    # A busy service lock is a hard, explicit refusal for managed restart (75).
    events.unlink()
    holder,release=start_holder("managed-service",service_lock,service_holder_code)
    protected=subprocess.run(["/bin/sh",str(wrapper),"restart","xvcore-refresh"],env=env,
                             capture_output=True,text=True,timeout=2)
    assert protected.returncode==75,(protected.returncode,protected.stdout,protected.stderr)
    assert holder.poll() is None,"service lock holder exited unexpectedly"
    assert not events.exists(),"managed restart ran while service set_lock was held"
    release.touch();holder.wait(timeout=2)

    # Preserve stock behavior for ordinary restart when service set_lock is busy.
    events.unlink(missing_ok=True)
    holder,release=start_holder("normal-service",service_lock,service_holder_code)
    ordinary_busy=subprocess.run(["/bin/sh",str(wrapper),"restart"],env=env,
                                 capture_output=True,text=True,timeout=2)
    assert ordinary_busy.returncode==0,(ordinary_busy.returncode,ordinary_busy.stdout,ordinary_busy.stderr)
    assert holder.poll() is None,"service lock holder exited unexpectedly"
    assert not events.exists(),"ordinary restart ran while service set_lock was held"
    release.touch();holder.wait(timeout=2)
print("patched init.d: ordinary and managed restarts wait for _sub_rule.lock; managed mode reports service-lock busy as 75")
