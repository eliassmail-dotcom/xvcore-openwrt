#!/usr/bin/env python3
"""Apply after R0.2 on offline copies, not the live router."""
import argparse,pathlib
p=argparse.ArgumentParser()
p.add_argument("root",type=pathlib.Path)
p.add_argument("--upstream",action="store_true")
a=p.parse_args()
root=a.root.resolve()
if root==pathlib.Path("/"): raise SystemExit("Refusing live root")
base=root/"luci-app-passwall2" if a.upstream else root
lua=base/("luasrc" if a.upstream else "usr/lib/lua/luci")
sub=base/("root/usr/share/passwall2/subscribe.lua" if a.upstream else "usr/share/passwall2/subscribe.lua")
changes={}
def once(s,old,new):
 if s.count(old)!=1: raise SystemExit("Context mismatch: "+old[:100])
 return s.replace(old,new,1)
def edit(path,fn): changes[path]=fn(path.read_text())
def subscribe(s):
 s=once(s,'local DEFAULT_ALLOWINSECURE = true','''local DEFAULT_ALLOWINSECURE = true
local xv = require "luci.passwall2.xvcore"
local compat = require "luci.passwall2.xvcore_compat"
local xvsettings = xv.settings(api)
local managed_pool = uci:get("vless-node-curator", "main", "pool_section") or "youtube_leastload"
local function xvdecode(v) return require("luci.jsonc").parse(api.base64Decode(v)) end''')
 start=s.index('\telseif szType == "vless" then')
 end=s.index("\telseif szType == 'hysteria' then",start)
 v=s[start:end]
 v=once(v,'if ({ xhttp=true, kcp=true, mkcp=true })[params.type] and result.type ~= "Xray" and has_xray then','''if xvsettings and result.type == "sing-box" and params.type == "splithttp" then params.type = "xhttp" end
			if ({ xhttp=true, kcp=true, mkcp=true })[params.type] and result.type ~= "Xray" and has_xray and not xvsettings then''')
 v=once(v,'if result.type == "sing-box" and (result.transport == "mkcp" or result.transport == "xhttp") then','if result.type == "sing-box" and (result.transport == "mkcp" or (result.transport == "xhttp" and not xvsettings)) then')
 # Insert after the final transport rejection, before leaving this VLESS branch.
 tail='\t\t\t\treturn nil\n\t\t\tend\n\t\tend\n'
 if not v.endswith(tail): raise SystemExit("VLESS tail mismatch")
 v=v[:-len(tail)]+'''				return nil
			end
			if result.type == "sing-box" and xvsettings then
				local ok = pcall(compat.check, result, xvdecode)
				if not ok then
					log(2, "xvcore: skipped incompatible VLESS transport or settings")
					return nil
				end
			end
		end
'''
 s=s[:start]+v+s[end:]
 start=s.index("elseif node.protocol and node.protocol == '_urltest' then")
 end=s.index("\n\t\telse\n\t\t\t-- Preproxy Node",start)
 v=s[start:end]
 v=once(v,'remarks = flag,\n\t\t\t\tcurrentNodes = currentNodes,','remarks = flag,\n\t\t\t\txvcore_managed = xvsettings and node_id == managed_pool and node.type == "sing-box",\n\t\t\t\tcurrentNodes = currentNodes,')
 v=once(v,'uci_set(node_id, "urltest_node", newNodes or {})','''uci_set(node_id, "urltest_node", newNodes or {})
						if o.xvcore_managed then
							if newNodes and #newNodes > 0 then uci_set(node_id, "fallback_node", newNodes[1])
							else uci_del(node_id, "fallback_node") end
						end''')
 s=s[:start]+v+s[end:]
 s=once(s,'local function select_node(nodes, config, parentConfig)\n','''local function select_node(nodes, config, parentConfig)
	if parentConfig and parentConfig.xvcore_managed then
		parentConfig.usedNodes = parentConfig.usedNodes or {}
		local id = compat.match(config.currentNode, nodes, parentConfig.usedNodes)
		if id then
			parentConfig.usedNodes[id] = true
			config.set(parentConfig, id)
		end
		return
	end
''')
 s=once(s,'\t\t\t\tconfig.set(config)\n\t\t\t\tif not config.newNodes','''				if config.xvcore_managed and (not config.newNodes or #config.newNodes == 0) then
					uci:revert(c_config)
					error("xvcore: subscription refresh would empty managed URLTest pool; old configuration retained", 0)
				end
				config.set(config)
				if not config.newNodes''')
 return s
def policy(s):
 s=once(s,'function M.candidates(uci, scope)','''function M.backend_ok(uci, n)
 if not n then return false end
 local pool=uci:get("vless-node-curator", "main", "pool_section") or "youtube_leastload"
 local proto=uci:get("passwall2",pool,"protocol")
 local backend=uci:get("passwall2",pool,"type")
 if proto=="_balancing" and (backend=="Xray" or backend=="xray") then
  return n.type=="Xray" or n.type=="xray"
 end
 if proto~="_urltest" or backend~="sing-box" or n.type~="sing-box" then return false end
 local ok,result=pcall(function()
  local api=require "luci.passwall2.api"
  local xv=require "luci.passwall2.xvcore"
  local compat=require "luci.passwall2.xvcore_compat"
  local settings=xv.settings(api)
  if not settings then return false end
  local function decode(v) return require("luci.jsonc").parse(api.base64Decode(v)) end
  local t=compat.check(n,decode)
  local tls=n.tls=="1" and {enabled=true,reality=n.reality=="1" and {enabled=true} or nil} or nil
  local transport=t or ((n.transport and n.transport~="tcp") and {type=n.transport} or nil)
  xv.outbound({type="vless",tls=tls,transport=transport,flow=n.flow},n,settings,decode)
  return true
 end)
 return ok and result==true
end
function M.candidates(uci, scope)''')
 return once(s,'if s.protocol == "vless" and s.group == group and not M.excluded(s.remarks, excludes)','if s.protocol == "vless" and s.group == group and M.backend_ok(uci, s) and not M.excluded(s.remarks, excludes)')
def cli(s):
 return once(s,'os.exit(node and node.protocol == "vless" and node.group == group','os.exit(node and node.protocol == "vless" and node.group == group and policy.backend_ok(uci, node)')
def controller(s):
 s=once(s,'excluded=is_technical(remark), status="never"','excluded=is_technical(remark) or not policy.backend_ok(uci,s), status="never"')
 s=once(s,'node.group == group and not is_technical(node.remarks)','node.group == group and policy.backend_ok(uci,node) and not is_technical(node.remarks)')
 return s
edit(sub,subscribe)
if not a.upstream:
 edit(root/"usr/lib/lua/vless_curator_policy.lua",policy)
 edit(root/"usr/libexec/vless-node-curator-policy",cli)
 edit(lua/"controller/vless_node_curator.lua",controller)
helper=pathlib.Path(__file__).resolve().parents[1]/"passwall2/xvcore_compat.lua"
changes[lua/"passwall2/xvcore_compat.lua"]=helper.read_text()
for path,s in changes.items(): path.write_text(s)
print("R0.3 compatibility changes staged")
