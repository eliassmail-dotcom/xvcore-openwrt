-- R05 full rotation: fresh seed only; do not mutate UCI or speed history here.
local M={}

-- Native libuci cursor adapter. Keep subscription reads/writes on the private
-- staging cursor; api.lua's closures otherwise continue using its live cursor.
function M.bind_uci(api,cursor,package)
 local function get(section,option)
  if not section then return cursor:get_all(package) end
  if option then return cursor:get(package,section,option) or nil end
  return cursor:get_all(package,section)
 end
 local function del(section,option)
  if option then return cursor:delete(package,section,option) end
  return cursor:delete(package,section)
 end
 local function set(section,option,value)
  if type(value)=="number" then value=tostring(value) end
  if value==nil then return del(section,option) end
  if type(value)=="string" then
   if value=="" then return del(section,option) end
   return cursor:set(package,section,option,value)
  end
  if type(value)=="table" then
   local count=#value
   if count==0 then return del(section,option) end
   local list={}
   for i=1,count do
    local item=value[i]
    if type(item)=="number" then item=tostring(item) end
    assert(type(item)=="string","unsupported native UCI list item")
    list[i]=item
   end
   for k in pairs(value) do
    assert(type(k)=="number" and k%1==0 and k>=1 and k<=count,
      "native UCI list must be a dense array")
   end
   -- Native libuci Lua: set(package, section, option, table) writes a list.
   return cursor:set(package,section,option,list)
  end
  error("unsupported native UCI value for "..tostring(option),0)
 end
 local function foreach(section_type,callback)
  return cursor:foreach(package,section_type,callback)
 end
 local function save()
  return cursor:commit(package)
 end
 api.uci=cursor
 api.uci_get_c=get
 api.uci_set_c=set
 api.uci_del_c=del
 api.uci_foreach_c=foreach
 api.uci_save_c=function() return save() end
 return get,set,del,foreach,save
end

-- Create node sections using only native libuci methods.
-- add() supplies a collision-free cfg* section name; set() stores scalar or list.
function M.add_node_section(cursor,package,values,id)
 assert(type(id)=="string" and id:match("^[%w_]+$"),"invalid named UCI section ID")
 assert(type(cursor.get_all)=="function" and type(cursor.set)=="function",
  "native UCI get_all/set methods unavailable")
 assert(not cursor:get_all(package,id),"native UCI section ID collision")
 -- Native libuci set(package, section_name, section_type) creates a NAMED section.
 -- Do not use add(): anonymous cfg* IDs are re-hashed when the package is reloaded.
 assert(cursor:set(package,id,"nodes"),"native UCI named section creation failed")
 for option,value in pairs(values) do
  assert(type(option)=="string" and option~="","invalid UCI option name")
  if type(value)=="number" then value=tostring(value) end
  if type(value)=="string" then
   if value~="" then
    assert(cursor:set(package,id,option,value),"native UCI scalar set failed: "..option)
   end
  elseif type(value)=="table" then
   local count=#value
   if count>0 then
    local list={}
    for i=1,count do
     local item=value[i]
     if type(item)=="number" then item=tostring(item) end
     assert(type(item)=="string","invalid native UCI list item: "..option)
     list[i]=item
    end
    for k in pairs(value) do
     assert(type(k)=="number" and k%1==0 and k>=1 and k<=count,
      "native UCI list must be a dense array: "..option)
    end
    -- Four-argument native set stores a list; three-argument set above creates the section.
    assert(cursor:set(package,id,option,list),"native UCI list set failed: "..option)
   end
  else
   error("unsupported native UCI node value: "..option,0)
  end
 end
 return id
end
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
