#!/usr/bin/env python3
"""Exercise the actual upstream batch generators with mocked read-only listings."""
import os,pathlib,subprocess,sys,tempfile
root=pathlib.Path(sys.argv[1])/"luci-app-passwall2/root/usr/share/passwall2"
def function(file, name):
    s=(root/file).read_text()
    start=s.index(name+"() {")
    end=s.index("\n}",start)+2
    return s[start:end]
def run(code,env=None):
    return subprocess.check_output(["busybox","sh","-eu","-c",code],text=True,env=env).splitlines()
nft=function("nftables.sh","delete_nftables_batch")
setup="""NFTABLE_NAME='inet fw4'
NFTSET_LOCAL=psw2_local; NFTSET_WAN=psw2_wan; NFTSET_DIRECT=psw2_direct; NFTSET_VPS=psw2_vps
NFTSET_LOCAL6=psw2_local6; NFTSET_WAN6=psw2_wan6; NFTSET_DIRECT6=psw2_direct6; NFTSET_VPS6=psw2_vps6
nft() {
  if [ "$1" = "-f" ]; then cat; return; fi
  cat <<'EOF'
table inet fw4 {
 chain mangle_prerouting { # handle 1
  ip daddr 192.0.2.1 jump PSW2_RULE # handle 11
  jump tailscale # handle 12
  meta mark set 1 comment "PSW2_SOCKET" # handle 13
 }
 chain PSW2_RULE { # handle 20
  jump PSW2_OUTPUT # handle 21
 }
 chain PSW2_OUTPUT { # handle 22
 }
 chain tailscale { # handle 30
 }
 set psw2_local { # handle 40
 }
 set psw2_persist { # handle 41
 }
 set ts_allow { # handle 42
 }
}
EOF
}
"""
for flush in (0,1):
    out=run(setup+"\n"+nft+f"\ndelete_nftables_batch {flush}")
    expected=["delete rule inet fw4 mangle_prerouting handle 11","delete rule inet fw4 mangle_prerouting handle 13",
              "flush chain inet fw4 PSW2_RULE","flush chain inet fw4 PSW2_OUTPUT",
              "delete chain inet fw4 PSW2_RULE","delete chain inet fw4 PSW2_OUTPUT",
              "delete set inet fw4 psw2_local"]
    if flush: expected.append("delete set inet fw4 psw2_persist")
    assert out==expected,(out,expected)
ipt=function("iptables.sh","delete_iptables_batch")
with tempfile.TemporaryDirectory() as d:
    bindir=pathlib.Path(d)
    save=bindir/"ipt-save"
    save.write_text("""#!/bin/sh
cat <<'EOF'
*nat
:PREROUTING ACCEPT [0:0]
:OUTPUT ACCEPT [0:0]
:PSW2 - [0:0]
:PSW2_DNS - [0:0]
:ts-output - [0:0]
-A PREROUTING -j PSW2
-A OUTPUT -j ts-output
-A PSW2 -j PSW2_DNS
COMMIT
*filter
:INPUT ACCEPT [0:0]
:ts-input - [0:0]
-A INPUT -j ts-input
COMMIT
EOF
""")
    save.chmod(0o755)
    restore=bindir/"ipt-restore"
    restore.write_text("#!/bin/sh\ncat\n")
    restore.chmod(0o755)
    env={**os.environ,"PATH":str(bindir)+":/usr/bin:/bin"}
    out=run(ipt+"\ndelete_iptables_batch ipt",env)
assert out==["*nat","-D PREROUTING -j PSW2","-F PSW2","-F PSW2_DNS","-X PSW2","-X PSW2_DNS","COMMIT"],out
print("R06 batch cleanup preserves unrelated chains/sets; ordered flush/delete; opt-in persistent set deletion PASS")
