-- R05 full rotation: fresh seed only; do not mutate UCI or speed history here.
local M={}
local function die() error("xvcore: staged rotation probe failed; old configuration retained",0) end
local function read(path)
 local f=assert(io.open(path,"r"));local x=f:read("*a");f:close();return x
end
local function write(path,s)
 local f=assert(io.open(path,"w"));assert(f:write(s));assert(f:close())
end
local function uptime()
 local x=tonumber(read("/proc/uptime"):match("^%S+"));assert(x);return x
end
-- Current transparent core's direct DNS is the effective PassWall direct resolver.
-- Probe uses the same generator as Curator run_socks, with NO_RUN to avoid cache side effects.
local function config(api,id)
 local active=api.jsonc.parse(read("/tmp/etc/passwall2/acl/acl_default.json"))
 local args={node=id,flag="xvcore_rotation",local_socks_address="127.0.0.1",local_socks_port="49300",no_run="1"}
 for _,dns in ipairs((active.dns or {}).servers or {}) do
  if dns.tag=="direct" and (dns.type=="udp" or dns.type=="tcp") and type(dns.server)=="string" then
   args["direct_dns_"..dns.type.."_server"]=dns.server
   args["direct_dns_"..dns.type.."_port"]=tostring(dns.server_port or 53)
  end
 end
 -- Reinitialize generator per candidate: its module contains mutable DNS/route tables.
 local previous=_G.arg;_G.arg={}
 local ok,err=pcall(function() assert(loadfile("/usr/lib/lua/luci/passwall2/util_sing-box.lua"))() end)
 _G.arg=previous;if not ok then die() end
 local json=_G.gen_config(args)
 assert(type(json)=="string" and #json>0)
 return json
end
function M.choose(primary,fallback,measure,threshold,strategy)
 local available
 for _,list in ipairs({primary,fallback}) do
  for _,id in ipairs(list) do
   local status,speed,yt=measure(id)
   if not status then return nil,"diagnostic" end
   if yt==1 then
    if not available then available=id end
    if strategy=="youtube_any" or (status=="ok" and speed>=threshold) then return id,"verified" end
   end
  end
 end
 if available then return available,"availability" end
 return nil,"unavailable"
end
function M.seed(api,uci,nodes,group,settings,decode,dir)
 local policy=require("vless_curator_policy")
 local xv=require("luci.passwall2.xvcore")
 local function get(k,default) return uci:get("vless-node-curator","main",k) or default end
 local primary,fallback={},{}
 local excludes=policy.exclusions(uci)
 for _,n in ipairs(nodes) do
  local id=n[".name"]
  if type(id)=="string" and id:match("^%w+$") and n.group==group and n.type=="sing-box" and n.protocol=="vless"
     and not policy.excluded(n.remarks,excludes) then
   local ok,result=pcall(xv.validate,n,settings,decode)
   if ok and result==true then
    local l=policy.primary(n.remarks,get("name_match","YouTube")) and primary or fallback
    l[#l+1]=id
   end
  end
 end
 table.sort(primary);table.sort(fallback)
 local threshold=tonumber(get("threshold_mbps","30"));assert(threshold and threshold>0)
 local start=uptime()
 local function measure(id)
  if uptime()-start>1800 then return nil end
  if api.sys.call("/usr/libexec/vless-node-curator rotation-context >/dev/null 2>&1")~=0 then return nil end
  local ok,json=pcall(config,api,id)
  if not ok then return nil end
  write(dir.."/candidate.json",json)
  local command="/usr/libexec/vless-node-curator rotation-measure "..dir.." 49300 >"..dir.."/result 2>/dev/null"
  local rc=api.sys.call(command)
  os.remove(dir.."/candidate.json")
  if rc~=0 then return nil end
  local result=read(dir.."/result")
  local status,speed,yt=result:match("^([%a_]+)|(%d+%.?%d*)|([01])%s*$")
  if not ({ok=true,partial=true,speed_unknown=true,unavailable=true,error=true})[status] then return nil end
  return status,tonumber(speed),tonumber(yt)
 end
 local id,kind=M.choose(primary,fallback,measure,threshold,get("selection_strategy","youtube_fast_else_all_fast"))
 if not id then api.log(0,"xvcore: rotation seed not found ("..kind..")");return nil end
 api.log(0,"xvcore: staged rotation seed verified ("..kind.."); speed history not transferred")
 return id
end
return M
