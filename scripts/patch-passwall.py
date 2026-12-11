#!/usr/bin/env python3
"""Apply only the xvcore hooks to a clean, pinned PassWall2 tree."""
import argparse, pathlib, subprocess
p=argparse.ArgumentParser()
p.add_argument("upstream", type=pathlib.Path)
a=p.parse_args()
root=a.upstream
pin="73964c0cc6e7adddfa96a728515c5a7eb936dd0c"
if subprocess.check_output(["git","-C",str(root),"rev-parse","HEAD"],text=True).strip()!=pin:
    raise SystemExit("Unexpected upstream commit")
path=root/"luci-app-passwall2/luasrc/passwall2/util_sing-box.lua"
s=path.read_text()
def once(old,new):
    global s
    if s.count(old)!=1: raise SystemExit("Patch context mismatch: "+old[:80])
    s=s.replace(old,new,1)
once('local api = require "luci.passwall2.api"', '''local api = require "luci.passwall2.api"
local xv = require "luci.passwall2.xvcore"
local xvsettings = xv.settings(api)''')
once('\treturn result\nend\n\nfunction gen_config_server', '''\tif result and node then
\t\txv.outbound(result, node, xvsettings, function(v) return jsonc.parse(api.base64Decode(v)) end)
\tend
\treturn result
end

function gen_config_server''')
once('\t\treturn jsonc.stringify(config, 1)\n\tend\nend\n\nfunction gen_proto_config', '''\t\txv.config(config, xvsettings, true)
\t\treturn jsonc.stringify(config, 1)
\tend
end

function gen_proto_config''')
once('\treturn jsonc.stringify(config, 1)\nend\n\n_G.gen_config', '''\txv.config(config, xvsettings, false)
\treturn jsonc.stringify(config, 1)
end

_G.gen_config''')
path.write_text(s)
module=pathlib.Path(__file__).resolve().parents[1]/"passwall2/xvcore.lua"
path.with_name("xvcore.lua").write_bytes(module.read_bytes())
