#!/usr/bin/env python3
"""Execute patched PassWall functions + real main tail in Lua 5.1 with synthetic UCI.
No router credentials, no internet, no filesystem writes outside temporary dir.
"""
import pathlib, subprocess, tempfile, sys
src=pathlib.Path(sys.argv[1]).read_text()
a=src.index("local function select_node(nodes, config, parentConfig)")
b=src.index("local function parse_link(",a)
logic=src[a:b]
tail=src[src.index('if arg[1] == "start" then',src.index('local execute = function()')):]
start=src.index("if managed_active() and remark==managed_group and #parsed_nodes==0 then")
end=src.index("\n\t\t\t\t\tend",start)+len("\n\t\t\t\t\tend")
guard=src[start:end]
fixture=r'''
local scenario=arg[2]
local compat=dofile("passwall2/xvcore_compat.lua")
local i18n={translate=function(s)return s end,translatef=function(s,...)return string.format(s,...)end}
local function log(_,x) print("LOG "..tostring(x)) end
local function flush_log_buffer() end
local c_config="passwall2"
local function clone(x) if type(x)~="table" then return x end;local v={};for k,y in pairs(x)do v[k]=clone(y)end;return v end
local old={[".name"]="old",[".type"]="nodes",type="sing-box",protocol="vless",group="test",remarks="alias",address="example.org",port="443",uuid="11111111-1111-4111-8111-111111111111",transport="tcp",add_mode="2"}
local committed={old=old,pool={[".name"]="pool",[".type"]="nodes",type="sing-box",protocol="_urltest",urltest_node={"old"}}}
local staged=clone(committed)
local uci={}
function uci:revert(pkg) assert(pkg==c_config);staged=clone(committed);print("REVERT") end
function uci:section(pkg,t,id,values) assert(pkg==c_config);staged[id]=clone(values);staged[id][".name"]=id;staged[id][".type"]=t end
local function uci_foreach(t,fn) local list={};for _,v in pairs(staged)do if v[".type"]==t then list[#list+1]=clone(v) end end;for _,v in ipairs(list)do fn(v)end end
local function uci_get(id,k) return staged[id] and (k and staged[id][k] or staged[id]) end
local function uci_del(id,k) if k then staged[id][k]=nil else staged[id]=nil end end
local function uci_set(id,k,v) staged[id][k]=clone(v) end
local function uci_save() committed=clone(staged);print("COMMIT") end
local api={gen_random_char=function() return "new" end}
local update_lock={close=function() print("CLOSE") end}
local luci={sys={call=function() print("RESTART");return 0 end}}
local restart_required=false
local new=clone(old);new[".name"]=nil;new[".type"]=nil
if scenario=="mismatch" then new.uuid="22222222-2222-4222-8222-222222222222" end
local nodeResult={{remark="test",list={new},sub_cfg={}}}
local CONFIG={{xvcore_managed=true,currentNodes={{currentNode=old,log=false,set=function(o,id)table.insert(o.newNodes,id)end}},newNodes={},set=function(o)uci_set("pool","urltest_node",o.newNodes)end}}
if scenario=="no-original" then CONFIG[1].currentNodes={} end
local subscribe_info={}
local function managed_active() return true end
local managed_group="test"
-- Intercept exit only to assert persisted state, then invoke actual os.exit.
local real_exit=os.exit
os.exit=function(code)
 assert(code==1 and committed.old and not committed.new and staged.old and not staged.new and committed.pool.urltest_node[1]=="old")
 print("OLD_CONFIG_PRESERVED")
 real_exit(code)
end
'''
execute=r'''
local execute=function()
 local remark="test"
 local parsed_nodes=scenario=="empty" and {} or {new}
'''
with tempfile.TemporaryDirectory() as tmp:
    f=pathlib.Path(tmp)/"fixture.lua"
    f.write_text(fixture+logic+execute+guard+r'''
 local changed=update_node(0)
 if changed then uci_save();restart_required=true end
 assert(committed.pool.urltest_node[1]=="new" and committed.new and not committed.old)
end
'''+tail)
    for mode in ("match","mismatch","empty","no-original"):
        p=subprocess.run(["lua5.1",str(f),"start",mode],text=True,capture_output=True)
        if mode=="match":
            assert p.returncode==0 and "COMMIT" in p.stdout and "RESTART" in p.stdout and "Subscription complete" in p.stdout,(mode,p.stdout,p.stderr)
        else:
            assert p.returncode==1 and "OLD_CONFIG_PRESERVED" in p.stdout and "CLOSE" in p.stdout and "Subscription complete" not in p.stdout and "COMMIT" not in p.stdout and "RESTART" not in p.stdout,(mode,p.stdout,p.stderr)
print("4 actual subscription control-flow fixture cases passed (UCI mock, old config retained)")
