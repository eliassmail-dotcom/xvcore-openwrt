#!/usr/bin/env python3
"""Actual patched subscription update_node and main tail; new seed callback mocked."""
import pathlib,subprocess,tempfile,sys
src=pathlib.Path(sys.argv[1]).read_text()
assert 'rotation.bind_uci(api,uci,c_config)' in src
assert 'rotation.add_node_section(uci,c_config,values)' in src
logic=src[src.index("local function select_node(nodes, config, parentConfig)"):src.index("local function parse_link(")]
tail=src[src.index('if arg[1] == "start" then',src.index("local execute = function()")):]
fixture=r'''
local scenario=arg[2]
local compat=dofile("passwall2/xvcore_compat.lua")
local i18n={translate=function(s)return s end,translatef=function(s,...)return string.format(s,...)end}
local function log(_,x) print("LOG "..tostring(x)) end
local function flush_log_buffer() end
local c_config="passwall2"
local function clone(x) if type(x)~="table" then return x end;local v={};for k,y in pairs(x)do v[k]=clone(y)end;return v end
local old={[".name"]="old",[".type"]="nodes",type="sing-box",protocol="vless",group="test",remarks="alias",address="example.org",tls_serverName="old.example.org",port="443",uuid="11111111-1111-4111-8111-111111111111",transport="tcp",add_mode="2"}
local committed={old=old,pool={[".name"]="pool",[".type"]="nodes",type="sing-box",protocol="_urltest",urltest_node={"old"}}}
local staged=clone(committed)
local uci={}
function uci:revert(pkg) assert(pkg==c_config);staged=clone(committed);print("REVERT") end
function uci:set(pkg,id,key,value)
 assert(pkg==c_config and type(id)=="string" and type(key)=="string")
 if value==nil then
  assert(key=="nodes" and not staged[id])
  staged[id]={[".name"]=id,[".type"]=key};return true
 end
 assert(staged[id]);staged[id][key]=clone(value);return true
end
function uci:get(pkg,id,key) assert(pkg==c_config);return staged[id] and (key and staged[id][key] or staged[id]) end
function uci:get_all(pkg,id) assert(pkg==c_config);return id and staged[id] or staged end
function uci:delete(pkg,id,key) assert(pkg==c_config);if key then staged[id][key]=nil else staged[id]=nil end;return true end
function uci:foreach(pkg,t,fn) assert(pkg==c_config);for _,v in pairs(staged)do if v[".type"]==t then fn(clone(v)) end end;return true end
function uci:commit(pkg) assert(pkg==c_config);committed=clone(staged);print("COMMIT");return true end
assert(uci.section==nil and uci.add==nil and uci.set_list==nil)
local function uci_foreach(t,fn) return uci:foreach(c_config,t,fn) end
local function uci_get(id,k) return uci:get(c_config,id,k) end
local function uci_del(id,k) return uci:delete(c_config,id,k) end
local function uci_set(id,k,v) return uci:set(c_config,id,k,v) end
local function uci_save() return uci:commit(c_config) end
local api={gen_random_char=function() return fresh_id end}
local update_lock={close=function() print("CLOSE") end}
local luci={sys={call=function() print("RESTART");return 0 end}}
local restart_required=false
local new=clone(old);new[".name"]=nil;new[".type"]=nil
if scenario~="exact" then new.tls_serverName="new.example.org" end
local nodeResult={{remark="test",list={new},sub_cfg={}}}
local CONFIG={{xvcore_managed=true,currentNodes={{currentNode=old,log=false,set=function(o,id)table.insert(o.newNodes,id)end}},newNodes={},set=function(o)uci_set("pool","urltest_node",o.newNodes);uci_set("pool","fallback_node",o.newNodes[1])end}}
local rotation_dir="/tmp/xvcore-refresh.FIXTURE"
assert(uci.section==nil and uci.set_list==nil)
local managed_group="test"
local xvsettings={}
local xvdecode=function()end
local subscribe_info={}
local rotation_impl=dofile("passwall2/xvcore_rotation.lua")
package.preload["luci.passwall2.xvcore_rotation"]=function()
 local module={add_node_section=rotation_impl.add_node_section,bind_uci=rotation_impl.bind_uci}
 module.seed=function(_,_,nodes,group,_,_,dir)
   print("SEED group="..tostring(group).." dir="..tostring(dir).." old="..tostring(staged.old).." fresh="..tostring(staged[fresh_id]).." committed_old="..tostring(committed.old).." pool="..tostring(committed.pool.urltest_node[1]))
   assert(group=="test" and dir==rotation_dir)
   assert(committed.old and not committed[fresh_id] and committed.pool.urltest_node[1]=="old","live configuration changed before probe")
   assert(not staged.old and staged[fresh_id] and staged[fresh_id].tls_serverName=="new.example.org")
   print("PROBE")
   if scenario=="qualified" or scenario=="available" then return fresh_id end
   if scenario=="diagnostic" then error("probe failed") end
 end
 return module
end
local real_exit=os.exit
os.exit=function(code)
 assert(code==1 and committed.old and not committed[fresh_id] and staged.old and not staged[fresh_id] and committed.pool.urltest_node[1]=="old")
 print("OLD_CONFIG_PRESERVED");real_exit(code)
end
'''
execute=r'''
local execute=function()
 local changed=update_node(0)
 if changed then uci_save();restart_required=true end
 assert(committed.pool.urltest_node[1]==fresh_id and committed.pool.fallback_node==fresh_id and committed[fresh_id] and not committed.old)
end
'''
with tempfile.TemporaryDirectory() as tmp:
    f=pathlib.Path(tmp)/"fixture.lua";f.write_text(fixture+logic+execute+tail)
    for mode in ("exact","qualified","available","zero","diagnostic"):
        r=subprocess.run(["lua5.1",str(f),"start",mode],text=True,capture_output=True)
        if mode in ("exact","qualified","available"):
            assert r.returncode==0 and "COMMIT" in r.stdout and "RESTART" in r.stdout and "Subscription complete" in r.stdout,(mode,r.stdout,r.stderr)
            assert ("PROBE" in r.stdout)==(mode!="exact")
        else:
            assert r.returncode==1 and "OLD_CONFIG_PRESERVED" in r.stdout and "COMMIT" not in r.stdout and "RESTART" not in r.stdout,(mode,r.stdout,r.stderr)
print("5 actual rotation update_node control-flow cases passed")
