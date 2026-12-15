#!/usr/bin/env python3
"""Root-only host chroot fixture: exact production entry scripts, real usign.
Board, MTD geometry and free space are synthetic, not device acceptance.
No production keys or host /etc, /rom, /overlay access from the fixture.
"""
import hashlib
import importlib.util
import os
import pathlib
import re
import shutil
import stat
import subprocess
import tempfile
import ssl
import threading
import http.server
import time

repo=pathlib.Path(__file__).resolve().parents[1]
src=repo/"firmware/ota"
spec=importlib.util.spec_from_file_location("manifest",src/"manifest.py")
m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
assert os.geteuid()==0
os.umask(0o077)

with tempfile.TemporaryDirectory() as tmp:
    work=pathlib.Path(tmp)
    root=work/"root";root.mkdir()
    def put(path,data,mode=0o600):
        p=root/path.lstrip("/")
        p.parent.mkdir(parents=True,exist_ok=True)
        p.write_bytes(data if isinstance(data,bytes) else data.encode())
        p.chmod(mode);return p
    def binary(name,dest):
        source=pathlib.Path(shutil.which(name)).resolve()
        target=root/dest.lstrip("/")
        target.parent.mkdir(parents=True,exist_ok=True)
        shutil.copy2(source,target)
        deps=subprocess.check_output(["ldd",str(source)],text=True)
        assert "not found" not in deps
        for line in deps.splitlines():
            for lib in re.findall(r"(/[^\s]+)\s+\(",line):
                p=root/lib.lstrip("/")
                p.parent.mkdir(parents=True,exist_ok=True)
                shutil.copy2(lib,p)
    for name in ("sh","id","wc","mktemp","rm","sed","cat","sha256sum","awk","ls","flock","sync","mv","mkdir","grep","cmp","mkfifo","timeout"):
        binary(name,"/bin/"+name)
    binary("lua5.1","/usr/bin/lua")
    binary("usign","/rom/usr/bin/usign")
    for path in ("tmp","dev","proc","overlay","etc/xvcore-ota"):
        (root/path).mkdir(parents=True,exist_ok=True)
    (root/"tmp").chmod(0o1777)
    os.mknod(root/"dev/null",stat.S_IFCHR|0o666,os.makedev(1,3))
    # Stub only the actual hardware evidence boundary.
    put("/usr/bin/ubus","#!/bin/sh\nprintf '{}\\n'\n",0o755)
    put("/usr/bin/jsonfilter","#!/bin/sh\ncase \"$2\" in\n'@.board_name') cat /tmp/board;;\n'@.release.target') echo mediatek/filogic;;\n'@.release.version') echo 25.12.6;;\n*) exit 1;;\nesac\n",0o755)
    put("/usr/bin/df","#!/bin/sh\nprintf 'Filesystem 1K-blocks Used Available Use%% Mounted on\\nfixture 50000 1000 49000 2%% /overlay\\n'\n",0o755)
    put("/tmp/board","xiaomi,mi-router-ax3000t\n")
    geometry='dev:    size   erasesize  name\nmtd8: 02200000 00020000 "ubi_kernel"\nmtd9: 04e00000 00020000 "ubi"\n'
    put("/proc/mtd",geometry)
    for name in ("verify","verify-envelope","check","state","prepare","fetch","resource"):
        put("/rom/usr/libexec/xvcore-ota/"+name,(src/(name+".sh")).read_bytes(),0o755)
    for name in ("manifest.lua","manifest-cli.lua","stream.lua"):
        put("/rom/usr/libexec/xvcore-ota/"+name,(src/name).read_bytes(),0o644)
    for name in ("release","wrong"):
        subprocess.run(["usign","-G","-p",str(work/(name+".pub")),"-s",str(work/(name+".sec"))],check=True)
    def signed(n,old,tag,key="release"):
        rel="R"+str(n).zfill(2);commit=tag*40;data=("synthetic image "+rel).encode()
        digest=hashlib.sha256(data).hexdigest()
        fields=dict(m.FIXED,channel="production",status="approved",release_id=rel,release_seq=str(n),
                    source_builds=old,target_build=rel+"-"+commit,openwrt_release="25.12.6",
                    core_sha256="c"*64,image_bytes=str(len(data)),image_sha256=digest,source_commit=commit,
                    ci_run_id="123",artifact_id="456",evidence_sha256="d"*64,
                    image_key=m.PREFIX+rel+"-"+str(n)+"-"+digest+"/sysupgrade.bin")
        raw=m.encode(fields)
        (work/"manifest").write_bytes(raw)
        subprocess.run(["usign","-S","-s",str(work/(key+".sec")),"-m",str(work/"manifest"),"-x",str(work/"sig")],check=True)
        return fields,m.envelope(raw,(work/"sig").read_bytes()),data,hashlib.sha256(raw).hexdigest()
    a,env_a,img_a,sha_a=signed(9,"R08-"+"f"*40,"a")
    b,env_b,img_b,sha_b=signed(10,a["target_build"],"b")
    c,env_c,img_c,sha_c=signed(11,a["target_build"],"e")
    state=root/"etc/xvcore-ota/state"
    def identity(channel,seq):
        put("/rom/usr/share/xvcore/firmware-identity",a["target_build"]+" "+str(seq)+" "+channel+"\n",0o644)
    def check(env,image=None,ok=True):
        put("/tmp/latest",env)
        args=["chroot",str(root),"/bin/sh","/rom/usr/libexec/xvcore-ota/check","/tmp/latest"]
        if image is not None:
            put("/tmp/image",image);args.append("/tmp/image")
        r=subprocess.run(args,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
        assert (r.returncode==0)==ok,(r.returncode,r.stdout,r.stderr)
        return r.stdout
    identity("candidate",0)
    check(env_b,img_b,False)
    put("/rom/usr/share/xvcore/firmware-keys/release.pub",(work/"release.pub").read_bytes(),0o644)
    check(env_b,img_b,False)
    identity("production",9)
    check(env_b,img_b,False)  # missing enrollment state
    # Offline state is created only from a verified production envelope and image.
    (work/"boot-envelope").write_bytes(env_a);(work/"boot-image").write_bytes(img_a)
    boot=["python3",str(src/"manifest.py"),"bootstrap-state",str(work/"boot-envelope"),
          str(work/"release.pub"),str(work/"boot-image"),str(state)]
    subprocess.run(boot,check=True)
    assert state.read_text()=="R09-OTA-STATE-1 9 "+sha_a+"\n"
    assert stat.S_IMODE(state.stat().st_mode)==0o600
    assert subprocess.run(boot,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL).returncode!=0
    assert check(env_a,img_a).splitlines()[0]==b"installed"
    check(env_b,None,False)
    assert state.read_text()=="R09-OTA-STATE-1 9 "+sha_a+"\n"
    assert check(env_b,img_b).splitlines()[0]==b"update"
    assert state.read_text()=="R09-OTA-STATE-1 10 "+sha_b+"\n"
    check(env_b,img_b)
    check(env_a,img_a,False)
    _,equiv,eqimg,_=signed(10,a["target_build"],"c")
    check(equiv,eqimg,False)
    check(env_c,b"wrong image",False)
    check(env_c,b"x"*len(img_c),False)
    assert state.read_text()=="R09-OTA-STATE-1 10 "+sha_b+"\n"
    _,bad,bi,_=signed(11,a["target_build"],"e","wrong")
    check(bad,bi,False)
    put("/tmp/board","wrong-board\n");check(env_c,img_c,False)
    put("/tmp/board","xiaomi,mi-router-ax3000t\n")
    put("/proc/mtd",geometry.replace("04e00000","03000000"));check(env_c,img_c,False)
    put("/proc/mtd",geometry)
    assert check(env_c,img_c).splitlines()[0]==b"update"
    assert state.read_text()=="R09-OTA-STATE-1 11 "+sha_c+"\n"
    # Preparation: synthetic device resources and HTTP transport boundary.
    # Real TLS rejection is exercised separately, not claimed by this stub.
    put("/proc/mounts","tmpfs /tmp tmpfs rw 0 0\n")
    put("/proc/meminfo","MemAvailable: 100000 kB\n")
    put("/rom/etc/ssl/certs/ca-certificates.crt","fixture CA\n",0o644)
    put("/rom/usr/share/xvcore/firmware-origin","https://storage.yandexcloud.net/xvcore-firmware-production-fixture\n",0o644)
    put("/usr/bin/curl",'''#!/bin/sh
for last do :; done
case "$last" in
*/latest.json) cat /tmp/http-latest;;
*/sysupgrade.bin) cat /tmp/http-image;;
*) exit 7;;
esac
cat /tmp/http-status >&2
''',0o755)
    state.write_text("R09-OTA-STATE-1 9 "+sha_a+"\n")
    put("/tmp/http-latest",env_b);put("/tmp/http-image",img_b);put("/tmp/http-status","200")
    def prepare(op,ok=True):
        r=subprocess.run(["chroot",str(root),"/bin/sh","/rom/usr/libexec/xvcore-ota/prepare",op],
                         stdout=subprocess.PIPE,stderr=subprocess.PIPE,timeout=20)
        assert (r.returncode==0)==ok,(r.stdout,r.stderr)
        return r.stdout
    assert prepare("discover").startswith(b"AVAILABLE")
    assert state.read_text()=="R09-OTA-STATE-1 9 "+sha_a+"\n"
    assert prepare("download").startswith(b"IMAGE_VERIFIED")
    assert state.read_text()=="R09-OTA-STATE-1 10 "+sha_b+"\n"
    assert (root/"tmp/xvcore-ota-job/image").read_bytes()==img_b
    prepare("discard")
    abandoned=root/"tmp/xvcore-ota-job/work.Abandoned";abandoned.mkdir(mode=0o700)
    (abandoned/"image").write_bytes(b"partial fixture")
    prepare("discard");assert not abandoned.exists()
    put("/tmp/http-latest",env_c);put("/tmp/http-image",img_c+b"x")
    prepare("discover");prepare("download",False)
    assert state.read_text()=="R09-OTA-STATE-1 10 "+sha_b+"\n"
    assert not (root/"tmp/xvcore-ota-job/image").exists()
    put("/tmp/http-image",img_c);put("/tmp/http-status","302");prepare("discover",False)
    put("/tmp/http-status","200");put("/proc/meminfo","MemAvailable: 50000 kB\n");prepare("discover",False)
    put("/proc/meminfo","MemAvailable: 100000 kB\n")
    prepare("discover");put("/tmp/http-latest",env_b);prepare("download",False)
    put("/tmp/http-latest",env_c);prepare("discover");prepare("download")
    assert state.read_text()=="R09-OTA-STATE-1 11 "+sha_c+"\n"
    # Actual curl/TLS and exact production fetch/stream code. Only test
    # adapter routing is changed: connect fixed HTTPS host to loopback.
    binary("curl","/usr/bin/curl-real")
    tlsdir=root/"tmp/tls-fixture";tlsdir.mkdir(mode=0o700)
    certs=work/"certs";certs.mkdir()
    def sslcmd(*args):
        subprocess.run(["openssl",*args],cwd=certs,check=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    for ca in ("trusted","foreign"):
        sslcmd("req","-x509","-newkey","rsa:2048","-nodes","-subj","/CN="+ca,
               "-days","2","-keyout",ca+".key","-out",ca+".crt")
    for name,host,ca,days in (("valid","storage.yandexcloud.net","trusted","1"),
                             ("foreign","storage.yandexcloud.net","foreign","1"),
                             ("wrong","wrong.invalid","trusted","1"),
                             ("expired","storage.yandexcloud.net","trusted","0")):
        sslcmd("req","-new","-newkey","rsa:2048","-nodes","-subj","/CN="+host,
               "-keyout",name+".leaf.key","-out",name+".csr")
        (certs/"ext").write_text("subjectAltName=DNS:"+host+"\n")
        sslcmd("x509","-req","-in",name+".csr","-CA",ca+".crt","-CAkey",ca+".key",
               "-CAcreateserial","-days",days,"-extfile","ext","-out",name+".leaf.crt")
    time.sleep(2)  # days=0 certificate is expired, not merely untrusted.
    put("/rom/etc/ssl/certs/ca-certificates.crt",(certs/"trusted.crt").read_bytes(),0o644)
    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            self.send_response(self.server.code)
            if self.server.code==302: self.send_header("Location","https://wrong.invalid/")
            self.send_header("Content-Length",str(len(self.server.payload)));self.end_headers()
            try: self.wfile.write(self.server.payload)
            except OSError: pass
        def log_message(self,*a): pass
    def tls_test(cert,ok,code=200,payload=env_c):
        with http.server.HTTPServer(("127.0.0.1",0),Handler) as server:
            server.code=code;server.payload=payload
            context=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            context.load_cert_chain(certs/(cert+".leaf.crt"),certs/(cert+".leaf.key"))
            server.socket=context.wrap_socket(server.socket,server_side=True)
            th=threading.Thread(target=server.serve_forever,daemon=True);th.start()
            port=server.server_port
            put("/usr/bin/curl","#!/bin/sh\n[ \"$1\" = --disable ] || exit 99\nshift\nexec /usr/bin/curl-real --disable --connect-to storage.yandexcloud.net:443:127.0.0.1:"+str(port)+" \"$@\"\n",0o755)
            dest=tlsdir/"result"
            try:
                r=subprocess.run(["chroot",str(root),"/bin/sh","/rom/usr/libexec/xvcore-ota/fetch",
                                  "firmware/openwrt/ax3000t/stock/latest.json","8192","/tmp/tls-fixture/result"],
                                 stdout=subprocess.PIPE,stderr=subprocess.PIPE,timeout=20)
                assert (r.returncode==0)==ok,(cert,code,r.stdout,r.stderr)
                if ok:
                    assert dest.read_bytes()==payload;dest.unlink()
                else: assert not dest.exists()
            finally: server.shutdown();th.join()
    tls_test("valid",True)
    tls_test("foreign",False)
    tls_test("wrong",False)
    tls_test("expired",False)
    tls_test("valid",False,302)
    tls_test("valid",False,200,b"x"*8193)
    print("P1.3 A real local TLS chain / hostname / expiry / redirect / bound PASS")
    state.unlink();check(env_c,img_c,False)
    print("P1.3 A preparation / resource / high-water isolation PASS")
print("P1.1 D exact production entry / isolated chroot / bootstrap-state PASS")
