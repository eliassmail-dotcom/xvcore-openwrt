#!/usr/bin/env python3
"""Run the actual patched execute and main-tail; fake filesystem/curl/UCI only."""
import pathlib, subprocess, tempfile, sys
src=pathlib.Path(sys.argv[1]).read_text()
logic=src[src.index("local execute = function()"):]
fixture=r'''
local scenario=arg[3]
local i18n={translate=function(s)return s end,translatef=function(s,...)return string.format(s,...)end}
local function log(_,x) print("LOG "..tostring(x)) end
local function flush_log_buffer() end
local c_config="passwall2"
local nodeResult,subscribe_info,subscribe_info_from_headers={},{},{}
local committed={nodes="old",md5="old",account="old"}
local staged={nodes="old",md5="old",account="old"}
local uci={revert=function(_,pkg) assert(pkg==c_config);staged={nodes=committed.nodes,md5=committed.md5,account=committed.account};print("REVERT") end}
local function source(id,url) return {[".name"]=id,[".type"]="subscribe_list",remark=id,url=url} end
local sources={source("a","https://example.org/a")}
if scenario=="mixed" or scenario=="mixed-reversed" then
 sources[2]=source("b","https://example.org/b")
end
if scenario=="mixed-reversed" then sources[1],sources[2]=sources[2],sources[1] end
if scenario=="local" or scenario=="unreadable" then sources[1].url="/local" end
if scenario=="no-source" then sources={} end
local function uci_foreach(t,fn) assert(t=="subscribe_list");for _,v in ipairs(sources) do fn(v) end end
local function uci_get(id) for _,v in ipairs(sources) do if v[".name"]==id then return v end end end
local function uci_set(id,k,v) assert(k=="md5");staged.md5=v end
local function uci_save() committed={nodes=staged.nodes,md5=staged.md5,account=staged.account};print("COMMIT") end
local files={}
if scenario=="local" or scenario=="unreadable" then files["/local"]="data" end
local fs={access=function(p)return files[p]~=nil end}
local function curl(url,file)
 if scenario=="curl" or scenario=="stale" or (scenario=="mixed" or scenario=="mixed-reversed") and url:sub(-1)=="b" then
  if scenario=="stale" then files[file]="stale" end
  return 7,0,""
 end
 if scenario~="missing" then files[file]="data" end
 return 0,200,""
end
local luci={sys={call=function(cmd)
 if cmd:match("^rm %-f ") then
  if scenario~="stale" then files[cmd:sub(7)]=nil end
  return 0
 elseif cmd:match("^%[ %-f ") then return scenario=="not-file" and 1 or 0
 elseif cmd:match("restart") then print("RESTART");return 0
 end
 error("unexpected command")
end}}
local io={open=function(p)
 assert(files[p])
 if scenario=="unreadable" then return nil end
 return {read=function()return files[p]end,close=function()end}
end}
local api={trim=function(x)return x end,md5_string=function()return "new"end}
local function parseClashNode(s)return s end
local function parse_link(s,mode,remark)
 assert(s=="data" and mode=="2")
 print("PARSED "..remark)
 if scenario=="empty" then return {} end
 return {{type="sing-box",address="example.org"}}
end
local function jsonStringify()return "json" end
local function update_node() print("UPDATE");staged.nodes="new";return true end
local function update_subscribe_info() staged.account="new";return {} end
local function managed_active()return true end
local managed_group="a"
local restart_required=false
local update_lock={close=function()print("CLOSE")end}
local real_exit=os.exit
os.exit=function(code)
 assert(code==1 and committed.nodes=="old" and committed.md5=="old" and committed.account=="old" and staged.nodes=="old")
 print("OLD_CONFIG_PRESERVED");real_exit(code)
end
'''
with tempfile.TemporaryDirectory() as tmp:
    f=pathlib.Path(tmp)/"fixture.lua"
    f.write_text(fixture+logic)
    for mode in ("ok","local","curl","missing","stale","not-file","unreadable","mixed","mixed-reversed","empty","no-source","invalid-source"):
        p=subprocess.run(["lua5.1",str(f),"start","absent" if mode=="invalid-source" else "all",mode],text=True,capture_output=True)
        if mode in ("ok","local"):
            assert p.returncode==0 and "COMMIT" in p.stdout and "RESTART" in p.stdout and "Subscription complete" in p.stdout,(mode,p.stdout,p.stderr)
        else:
            assert p.returncode==1 and "OLD_CONFIG_PRESERVED" in p.stdout and "CLOSE" in p.stdout and not any(x in p.stdout for x in ("Subscription complete","COMMIT","RESTART","UPDATE")),(mode,p.stdout,p.stderr)
            if mode in ("curl","missing","stale","not-file","mixed","mixed-reversed"):
                assert "Subscription failed" in p.stdout,(mode,p.stdout,p.stderr)
            if mode in ("mixed","mixed-reversed"):assert "PARSED a" in p.stdout
            if mode=="stale":assert "PARSED" not in p.stdout
print("12 full subscription batch control-flow scenarios passed")
