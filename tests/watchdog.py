#!/usr/bin/env python3
import pathlib, subprocess, time, uuid, shutil
script=pathlib.Path("scripts/migration-watchdog.sh").resolve()
def run(root,cmd,*args):
    return subprocess.run(["sh",str(script),cmd,str(root),*map(str,args)],timeout=12).returncode
def start(root,cmd,*args):
    return subprocess.Popen(["sh",str(script),cmd,str(root),*map(str,args)])
def wait(root,*states):
    end=time.monotonic()+10
    while time.monotonic()<end:
        f=root/"status"
        if f.exists() and f.read_text().strip() in states: return f.read_text().strip()
        time.sleep(.02)
    raise AssertionError("state not reached: "+str(states))
def write(root,name,body):
    (root/name).write_text("#!/bin/sh\nset -eu\ncd '"+str(root)+"'\n"+body+"\n")
for case in ("accept","timeout","callback-failure","accept-during-restore","writer-timeout","manual-auto","writer-failure","marker-ignored"):
    root=pathlib.Path("/tmp/xvcore-migration-"+uuid.uuid4().hex)
    root.mkdir(mode=0o700)
    try:
        write(root,"apply.sh",'printf migrated > live')
        write(root,"restore.sh",'printf x >> calls\nprintf restored > live')
        if case=="callback-failure":write(root,"restore.sh",'printf x >> calls\nexit 1')
        if case=="accept-during-restore":write(root,"restore.sh",'printf x >> calls\nsleep 2\nprintf restored > live')
        if case=="writer-timeout":write(root,"apply.sh",'printf started > live\nsleep 3\nprintf migrated > live')
        if case=="writer-failure":write(root,"apply.sh",'printf partial > live\nexit 1')
        w=start(root,"arm",2 if case in ("timeout","callback-failure","writer-timeout","marker-ignored") else 8)
        wait(root,"armed")
        if case=="accept":
            assert run(root,"write")==0 and run(root,"accept")==0
            assert w.wait(timeout=12)==0 and wait(root,"accepted")=="accepted"
            assert run(root,"rollback")!=0 and not (root/"calls").exists()
        elif case=="callback-failure":
            assert w.wait(timeout=12)!=0 and wait(root,"restore_failed")=="restore_failed"
            write(root,"restore.sh",'printf x >> calls\nprintf restored > live')
            assert run(root,"rollback")==0 and run(root,"rollback")==0 and (root/"calls").read_text()=="xx"
        elif case=="accept-during-restore":
            assert run(root,"write")==0
            rb=start(root,"rollback");wait(root,"restoring")
            (root/"accepted").touch() # old protocol's marker has no power
            assert run(root,"accept")!=0
            assert rb.wait(timeout=12)==0 and w.wait(timeout=12)==0
            assert wait(root,"restored")=="restored" and (root/"calls").read_text()=="x"
        elif case=="writer-timeout":
            wr=start(root,"write");wait(root,"writing");wait(root,"rollback_pending")
            assert run(root,"accept")!=0 and run(root,"write")!=0
            assert wr.wait(timeout=12)!=0 and w.wait(timeout=12)==0
            assert (root/"live").read_text()=="restored" and (root/"calls").read_text()=="x"
        elif case=="manual-auto":
            assert run(root,"write")==0
            a=start(root,"rollback");b=start(root,"rollback")
            assert a.wait(timeout=12)==b.wait(timeout=12)==w.wait(timeout=12)==0
            assert (root/"calls").read_text()=="x"
        elif case=="writer-failure":
            assert run(root,"write")!=0 and w.wait(timeout=12)==0
            assert (root/"live").read_text()=="restored" and (root/"calls").read_text()=="x"
        else:
            if case=="marker-ignored":(root/"accepted").touch()
            assert w.wait(timeout=12)==0 and wait(root,"restored")=="restored"
            assert (root/"calls").read_text()=="x" and run(root,"accept")!=0
    finally:
        shutil.rmtree(root)
print("8 watchdog scenarios passed, including acceptance/restore race and writer serialization")
