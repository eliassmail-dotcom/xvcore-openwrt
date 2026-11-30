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
local managed_group = uci:get("vless-node-curator", "main", "node_group") or "GruVPN"
local function managed_active() return xvsettings and uci:get(c_config,managed_pool,"type")=="sing-box" and uci:get(c_config,managed_pool,"protocol")=="_urltest" end
local function xvdecode(v) return require("luci.jsonc").parse(api.base64Decode(v)) end''')
 start=s.index('\telseif szType == "vless" then')
 end=s.index("\telseif szType == 'hysteria' then",start)
 v=s[start:end]
 v=once(v,'if ({ xhttp=true, kcp=true, mkcp=true })[params.type] and result.type ~= "Xray" and has_xray then','''if xvsettings and result.type == "sing-box" and params.type == "splithttp" then params.type = "xhttp" end
			if ({ xhttp=true, kcp=true, mkcp=true })[params.type] and result.type ~= "Xray" and has_xray and not xvsettings then''')
 v=once(v,'if result.type == "sing-box" and (result.transport == "mkcp" or result.transport == "xhttp") then','if result.type == "sing-box" and (result.transport == "mkcp" or (result.transport == "xhttp" and not xvsettings)) then')
 # Preserve outer URI extras as well as params.extra, and do not rewrite
 # Xray/stock subscription paths when the xv adapter is disabled.
 v=once(v,'result.xhttp_extra = (params.extra and params.extra ~= "") and api.base64Encode(params.extra) or nil','''result.xhttp_extra = (params.extra and params.extra ~= "") and api.base64Encode(params.extra) or nil
				if xvsettings and result.type=="sing-box" then
					local extra=compat.uri_extra(params,jsonParse)
					result.xhttp_extra=extra and api.base64Encode(jsonStringify(extra)) or nil
					result.use_xhttp_extra=extra and "1" or nil
				end''')
 # Insert after the final transport rejection, before leaving this VLESS branch.
 tail='\t\t\t\treturn nil\n\t\t\tend\n\t\tend\n'
 if not v.endswith(tail): raise SystemExit("VLESS tail mismatch")
 v=once(v,'result.xhttp_mode = params.mode or "auto"','result.xhttp_mode = (xvsettings and result.type=="sing-box") and (params.mode or "") or (params.mode or "auto")')
 v=once(v,'result.encryption = params.encryption or "none"','result.encryption = params.encryption or "none"\n\t\t\tif xvsettings and result.type=="sing-box" then result.xvcore_key_share=params.key_share or params.keyShare end')
 v=v[:-len(tail)]+'''				return nil
			end
			if result.type == "sing-box" and xvsettings then
				local ok, accepted = pcall(xv.validate, result, xvsettings, xvdecode)
				if not ok or accepted~=true then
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
 s=once(s,'\t\tfor _, config in pairs(CONFIG) do\n\t\t\tif config.currentNodes and #config.currentNodes > 0 then','''		for _, config in pairs(CONFIG) do
			if config.xvcore_managed and (not config.currentNodes or #config.currentNodes==0) then
				uci:revert(c_config)
				error("xvcore: managed URLTest pool has no original members; old configuration retained",0)
			end
			if config.currentNodes and #config.currentNodes > 0 then''')
 s=once(s,'\t\t\t\tconfig.set(config)\n\t\t\t\tif not config.newNodes','''				if config.xvcore_managed and (not config.newNodes or #config.newNodes == 0) then
					uci:revert(c_config)
					error("xvcore: subscription refresh would empty managed URLTest pool; old configuration retained", 0)
				end
				config.set(config)
				if not config.newNodes''')
 s=once(s,'local parsed_nodes = parse_link(raw_data, "2", remark, value)','''local parsed_nodes = parse_link(raw_data, "2", remark, value)
					if managed_active() and remark==managed_group and #parsed_nodes==0 then
						uci:revert(c_config)
						error("xvcore: managed subscription returned no compatible nodes; old configuration retained",0)
					end''')
 # A start request is one batch: no nodes, account metadata, or MD5 changes
 # are committed until EVERY requested source has been successfully read.
 start=s.index("local execute = function()")
 end=s.index('if arg[1] == "start" then',start)
 v=s[start:end]
 v=once(v,'\t\tlocal manual_sub = arg[3] == "manual"','''		if #subscribe_list == 0 then error("xvcore: no subscription sources requested",0) end
		local manual_sub = arg[3] == "manual"''')
 v=once(v,'local cfgid = value[".name"]\n\t\t\tlocal remark','''local cfgid = value[".name"]
			if not cfgid or value[".type"]~="subscribe_list" then error("xvcore: invalid subscription source",0) end
			local remark''')
 v=once(v,'\t\t\tlocal url_is_local\n','\t\t\tlocal url_is_local, tmp_file, fetch_failed\n')
 v=once(v,'\t\t\t\tif return_code ~= 0 then\n','\t\t\t\tif return_code ~= 0 then\n\t\t\t\t\tfetch_failed = true\n')
 v=once(v,'\t\t\tif fs.access(tmp_file) then\n','\t\t\tif not fetch_failed and fs.access(tmp_file) then\n')
 v=once(v,'local f = io.open(tmp_file, "r")\n\t\t\t\t\tlocal stdout = f:read("*all")\n\t\t\t\t\tf:close()','''local f = assert(io.open(tmp_file, "r"),"xvcore: cannot open subscription data")
					local stdout = f:read("*all")
					f:close()
					if stdout==nil then error("xvcore: cannot read subscription data",0) end''')
 v=once(v,'local old_md5 = value.md5 or ""','''if #parsed_nodes==0 then
						error("xvcore: subscription returned no compatible nodes; old configuration retained",0)
					end
					local old_md5 = value.md5 or ""''')
 v=once(v,'\t\t\t\telse\n\t\t\t\t\tluci.sys.call("rm -f " .. tmp_file)\n\t\t\t\tend\n\t\t\tend\n\t\tend','''				else
					luci.sys.call("rm -f " .. tmp_file)
				end
			elseif not fetch_failed then
				fail_list[#fail_list + 1] = value
			end
		end''')
 v=once(v,'\t\tend\n\t\tlocal nodes_changed = update_node(0)','''			error("xvcore: subscription batch failed; old configuration retained",0)
		end
		local nodes_changed = update_node(0)''')
 s=s[:start]+v+s[end:]
 s=once(s,'\txpcall(execute, function(e)','\tlocal completed = xpcall(execute, function(e)')
 s=once(s,'\tlog(0, i18n.translate("Subscription complete...") .. "\\n")','''	if not completed then
		uci:revert(c_config)
		update_lock:close()
		os.exit(1)
	end
	log(0, i18n.translate("Subscription complete...") .. "\\n")''')
 return s
def clash(s):
 # Keep stock converter; extend only VLESS serialization and known XHTTP
 # options. The active adapter rejects unsupported extras after conversion.
 s=once(s,'["sc-min-posts-interval-ms"] = "scMinPostsIntervalMs"','''["sc-min-posts-interval-ms"] = "scMinPostsIntervalMs",
		["sc-max-concurrent-posts"] = "scMaxConcurrentPosts",
		["server-max-header-bytes"] = "serverMaxHeaderBytes",
		["no-sse-header"] = "noSSEHeader",
		["sc-max-buffered-posts"] = "scMaxBufferedPosts",
		["sc-stream-up-server-secs"] = "scStreamUpServerSecs"''')
 start=s.index('local function encode_vless(node)')
 end=s.index('-- Trojan',start)
 v=s[start:end]
 v=once(v,'add_param(p, "encryption", node.encryption)','''add_param(p, "encryption", node.encryption)
	local fm=node.finalmask or node["final-mask"] or node.fm
	if fm then add_param(p, "fm", type(fm)=="table" and json.stringify(fm) or fm) end
	local ro=node["reality-opts"]
	if type(ro)=="table" then
		add_param(p,"key_share",ro["key-share"] or ro.key_share)
		add_param(p,"pqv",ro["mldsa65-verify"] or ro.mldsa65Verify)
		add_param(p,"spx",ro["spider-x"] or ro.spiderX)
	end''')
 return s[:start]+v+s[end:]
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
  return xv.validate(n,settings,decode)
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
edit(sub.with_name("clash_subconverter.lua"),clash)
if not a.upstream:
 edit(root/"usr/lib/lua/vless_curator_policy.lua",policy)
 edit(root/"usr/libexec/vless-node-curator-policy",cli)
 edit(lua/"controller/vless_node_curator.lua",controller)
helper=pathlib.Path(__file__).resolve().parents[1]/"passwall2/xvcore_compat.lua"
changes[lua/"passwall2/xvcore_compat.lua"]=helper.read_text()
for path,s in changes.items(): path.write_text(s)
print("R0.3 compatibility changes staged")
