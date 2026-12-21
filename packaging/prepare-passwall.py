#!/usr/bin/env python3
"""Build a source-level minimal PassWall candidate, never mutate live UCI."""
import pathlib, subprocess, sys
root=pathlib.Path(sys.argv[1]).resolve()
project=pathlib.Path(__file__).resolve().parents[1]
pin="73964c0cc6e7adddfa96a728515c5a7eb936dd0c"
actual=subprocess.check_output(["git","-C",str(root),"rev-parse","HEAD"],text=True).strip()
assert actual==pin, f"PassWall source pin mismatch: {actual}"
assert not subprocess.check_output(["git","-C",str(root),"status","--porcelain"],text=True).strip()
for name, args in [
    ("patch-passwall.py", []),
    ("patch-node-compat.py", ["--upstream"]),
    ("patch-subscription-rotation.py", ["--upstream"]),
]:
    subprocess.run([sys.executable,str(project/"scripts"/name),*args,str(root)],check=True)
pkg=root/"luci-app-passwall2"
def once(s,old,new):
    assert s.count(old)==1, "unexpected context: "+old[:100]
    return s.replace(old,new,1)
p=pkg/"Makefile"
s=p.read_text()
s=once(s,"PKG_RELEASE:=1\n","PKG_RELEASE:=4\n")
s=once(s,"+geoview +v2ray-geoip +v2ray-geosite", "+geoview +xvcore +chinadns-ng +dnsmasq-full +nftables +kmod-nft-socket +kmod-nft-tproxy +kmod-nft-nat")
# This package variant is intentionally nft-only; do not make Kconfig select
# unused stock cores or standalone Shadowsocks/HAProxy by default.
start=s.index("PKG_CONFIG_DEPENDS:=")
end=s.index("LUCI_TITLE:=",start)
s=s[:start]+s[end:]
start=s.index("define Package/$(PKG_NAME)/config\n")
end=s.index("endef\n",start)+len("endef\n")
s=s[:start]+s[end:]
p.write_text(s)
# Preserve the accepted R05 no-geodata behavior, not a bypass of dependencies.
sys.path.insert(0,str(project/"scripts"))
from repack_geo_ipk import DISABLED
updater=pkg/"root/usr/share/passwall2/rule_update.lua"
assert b"geoip" in updater.read_bytes() and b"geosite" in updater.read_bytes()
updater.write_bytes(DISABLED)
defaults=pkg/"root/usr/share/passwall2/0_default_config"
s=defaults.read_text()
s=once(s,"\toption node 'rulenode'\n","")
s=once(s,"option start_daemon '1'","option start_daemon '0'")
s=once(s,"option geoip_update '1'","option geoip_update '0'")
s=once(s,"option geosite_update '1'","option geosite_update '0'")
s=once(s,"option sing_box_file '/usr/bin/sing-box'","option sing_box_file '/usr/bin/xvcore'")
# R10.2: cap the Go heap of the sing-box core on the RAM-tight AX3000T
# target. app.sh exports GOMEMLIMIT before ln_run starts the core, so
# every restart path (boot, rotation, monitor) inherits the limit.
app=pkg/"root/usr/share/passwall2/app.sh"
app_s=app.read_text()
app_s=once(app_s,"SINGBOX_BIN=$(first_type $(config_n_get @global_app[0] sing_box_file) sing-box)\n","SINGBOX_BIN=$(first_type $(config_n_get @global_app[0] sing_box_file) sing-box)\n# xv R10.2: cap the sing-box Go heap on the RAM-tight target.\nexport GOMEMLIMIT=48MiB\n")
app.write_text(app_s)
# Example rules depend on absent geo databases and the old Xray sample node.
# Start disabled; only the private, separately validated UCI restore activates it.
assert s.count("config nodes 'examplenode'")==1
s=s[:s.index("config nodes 'examplenode'")]
assert "option enabled '0'" in s and "geoip:" not in s and "geosite:" not in s
defaults.write_text(s)
rotation=pkg/"luasrc/passwall2/xvcore_rotation.lua"
rotation.write_bytes((project/"passwall2/xvcore_rotation.lua").read_bytes())
for name in ("nftables.sh","iptables.sh"):
    s=(pkg/"root/usr/share/passwall2"/name).read_text()
    assert 'FWMARK="0x50005732"' in s
    assert "delete_"+name.removesuffix(".sh")+"_batch()" in s
print("Pinned PassWall three patchers, minimal dependency policy, safe defaults and R06 markers PASS")
