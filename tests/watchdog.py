#!/usr/bin/env python3
import tempfile, pathlib, subprocess, time
script=pathlib.Path("scripts/migration-watchdog.sh").resolve()
for mode in ("accept","restore","failure"):
    # watchdog deliberately restricts the directory suffix to alphanumerics
    import uuid
    root=pathlib.Path("/tmp/xvcore-migration-"+uuid.uuid4().hex)
    root.mkdir(mode=0o700)
    try:
        (root/"restore.sh").write_text('#!/bin/sh\nprintf called > "'+str(root)+'/restored"\nexit '+("1" if mode=="failure" else "0")+"\n")
        proc=subprocess.Popen(["sh",str(script),str(root),"2"])
        if mode=="accept":
            for _ in range(50):
                if (root/"status").exists():break
                time.sleep(.02)
            (root/"accepted").touch()
        rc=proc.wait(timeout=8)
        status=(root/"status").read_text().strip()
        assert (status,rc)=={"accept":("accepted",0),"restore":("restored",0),"failure":("restore_failed",1)}[mode]
        assert (root/"restored").exists()==(mode!="accept")
    finally:
        import shutil
        shutil.rmtree(root)
print("3 watchdog scenarios passed")
