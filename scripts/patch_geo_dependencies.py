#!/usr/bin/env python3
"""Source equivalent of the minimal no-geodata IPK; pinned upstream only."""
import pathlib,subprocess,sys
sys.path.insert(0,str(pathlib.Path(__file__).resolve().parent))
from repack_geo_ipk import DISABLED
root=pathlib.Path(sys.argv[1]).resolve()
assert subprocess.check_output(["git","-C",str(root),"rev-parse","HEAD"],text=True).strip()=="8900ebcb1daeffce1aabe069b6b5af96901e5ffc"
p=root/"luci-app-passwall2/Makefile"; s=p.read_text()
assert s.count("+geoview +v2ray-geoip +v2ray-geosite")==1 and s.count("PKG_RELEASE:=1\n")==1
p.write_text(s.replace("+geoview +v2ray-geoip +v2ray-geosite","+geoview").replace("PKG_RELEASE:=1\n","PKG_RELEASE:=2\n"))
p=root/"luci-app-passwall2/root/usr/share/passwall2/rule_update.lua"
assert "geoip" in p.read_text().lower() and "geosite" in p.read_text().lower()
p.write_bytes(DISABLED)
