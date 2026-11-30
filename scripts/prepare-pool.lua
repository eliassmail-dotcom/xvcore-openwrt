-- Read/modify ONLY an offline UCI copy at /tmp/xvcore-stage-<id>.
-- Usage: lua prepare-pool.lua plan|stage STAGE [verified-member-ID ...]
-- The initial URLTest uses converted stable IDs, never guessed cross-backend IDs.
local mode,root=arg[1],arg[2]
assert(mode=="plan" or mode=="stage","expected plan or stage")
assert(type(root)=="string" and root:match("^/tmp/xvcore%-stage%-%w+$"),"require dedicated /tmp/xvcore-stage-ID")
local fs=require "nixio.fs"
assert(fs.lstat(root) and fs.lstat(root).type=="dir","staging root missing or symlink")
for _,p in ipairs({"etc","etc/config","uci-delta"}) do
 local x=fs.lstat(root.."/"..p); assert(x and x.type=="dir","staging directory missing or symlink")
end
for _,name in ipairs({"passwall2","vless-node-curator","xvcore"}) do
 local x=fs.lstat(root.."/etc/config/"..name);assert(x and x.type=="reg","missing offline config")
end
local u=require("uci").cursor(root.."/etc/config",root.."/uci-delta")
local api=require "luci.passwall2.api"
local compat=require "luci.passwall2.xvcore_compat"
local xv=require "luci.passwall2.xvcore"
local policy=require "vless_curator_policy"
local function decode(v) return require("luci.jsonc").parse(api.base64Decode(v)) end
local pool=u:get("vless-node-curator","main","pool_section") or "youtube_leastload"
local group=u:get("vless-node-curator","main","node_group") or "GruVPN"
local poolnode=assert(u:get_all("passwall2",pool),"pool not found")
assert(poolnode.protocol=="_balancing" and (poolnode.type=="Xray" or poolnode.type=="xray"),"expected original Xray pool")
local sub={}
u:foreach("passwall2","subscribe_list",function(s) if s.remark==group then sub[#sub+1]=s[".name"] end end)
assert(#sub==1,"subscription group must have exactly one owner")
local app={}
u:foreach("passwall2","global_app",function(n) app[#app+1]=n[".name"] end)
assert(#app==1,"expected one global_app section")
local settings=assert(u:get_all("xvcore","transport"),"missing xvcore settings")
settings.enabled="1"
local converted,eligible={},{}
local exclusions=policy.exclusions(u)
u:foreach("passwall2","nodes",function(n)
 if n.protocol=="vless" and n.group==group and not policy.excluded(n.remarks,exclusions) then
  local id=n[".name"]
  local ok,value=pcall(function()
   local c=compat.convert(n,decode)
   assert(xv.validate(c,settings,decode),"transport rejected")
   return c
  end)
  if ok then
   converted[id]=value; eligible[#eligible+1]=id
   print("ELIGIBLE "..id.." "..(value.transport or "tcp"))
  else print("SKIP "..id.." "..(tostring(value):match("xvcore: [%w /%-]+") or "incompatible settings")) end
 end
end)
assert(#eligible>0,"no eligible nodes")
-- Refuse modifying a node referenced by another route, profile or ACL.
-- Exact UCI value/list match only; the managed pool is deliberately preserved.
u:foreach("passwall2",nil,function(s)
 if s[".name"]~=pool then
  for k,v in pairs(s) do
   if k:sub(1,1)~="." then
    if type(v)=="string" then assert(not converted[v],"other section references a converted node")
    elseif type(v)=="table" then for _,x in ipairs(v) do assert(not converted[x],"other section references a converted node") end end
   end
  end
 end
end)
local members,seen={},{}
local function add(id)
 if converted[id] and not seen[id] then members[#members+1]=id;seen[id]=true end
end
if arg[3] then
 for i=3,#arg do assert(converted[arg[i]],"requested node not eligible");add(arg[i]) end
else
 local old=poolnode.balancing_node or {}
 if type(old)=="string" then old={old} end
 for _,id in ipairs(old) do add(id) end
end
if #members==0 and mode=="plan" then print("INITIAL none; provide verified seed IDs to stage");return end
assert(#members>0,"no eligible old members; specify independently checked new member IDs")
print("INITIAL "..table.concat(members," "))
if mode=="plan" then return end
-- Apply only to offline copy; retain original pool section ID and all routes.
for id,n in pairs(converted) do
 local old=assert(u:get_all("passwall2",id))
 for k,v in pairs(n) do if k:sub(1,1)~="." and old[k]~=v then assert(u:set("passwall2",id,k,v)) end end
 if old.domain_strategy and not n.domain_strategy then assert(u:delete("passwall2",id,"domain_strategy")) end
end
assert(u:set("passwall2",pool,"type","sing-box"))
assert(u:set("passwall2",pool,"protocol","_urltest"))
assert(u:set("passwall2",pool,"node_add_mode","manual"))
assert(u:set("passwall2",pool,"urltest_node",members))
assert(u:set("passwall2",pool,"fallback_node",members[1]))
assert(u:set("passwall2",pool,"urltest_tolerance","200"))
assert(u:set("passwall2",pool,"urltest_interrupt_exist_connections","1"))
assert(u:set("passwall2",pool,"urltest_url",poolnode.urltest_url or (poolnode.useCustomProbeUrl=="1" and poolnode.probeUrl) or "https://www.youtube.com/generate_204"))
if poolnode.probeInterval and poolnode.probeInterval~="" then assert(u:set("passwall2",pool,"urltest_interval",poolnode.probeInterval)) end
u:delete("passwall2",pool,"balancing_node")
assert(u:set("passwall2",sub[1],"vless_type","sing-box"))
u:delete("passwall2",sub[1],"md5")
assert(u:set("passwall2",app[1],"sing_box_file","/usr/bin/xvcore"))
assert(u:set("xvcore","transport","enabled","1"))
assert(u:commit("passwall2"));assert(u:commit("xvcore"))
print("STAGED ONLY: verify UCI diff, generated JSON and rollback before live apply")
