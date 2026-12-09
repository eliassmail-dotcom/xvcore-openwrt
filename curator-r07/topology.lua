-- R07: classify actual loaded default ACL topology, without exposing endpoints.
-- "fixture" is a read-only test interface; production uses the native UCI cursor.
local function classify(c,pool,expected)
 if type(c)~="table" or type(c.outbounds)~="table" or type(c.route)~="table" then return "WAIT_READY|no" end
 if expected~="managed" and expected~="bypass" then return "WAIT_READY|no" end
 local bytag={}
 for _,o in ipairs(c.outbounds) do
  if type(o.tag)~="string" or bytag[o.tag] then return "WAIT_READY|no" end
  bytag[o.tag]=o
 end
 local target="urltest-"..pool
 local function reaches(tag,seen)
  if tag==target then return bytag[tag] and bytag[tag].type=="urltest" or false end
  local o=bytag[tag]; if not o or seen[tag] then return false end
  seen[tag]=true
  if type(o.detour)=="string" and reaches(o.detour,seen) then return true end
  if type(o.outbounds)=="table" then
   for _,t in ipairs(o.outbounds) do if reaches(t,seen) then return true end end
  end
  return false
 end
 local rules=c.route.rules or {}
 if type(rules)~="table" or type(c.route.final)~="string" or not bytag[c.route.final] then return "WAIT_READY|no" end
 local used=reaches(c.route.final,{})
 for _,rule in ipairs(rules) do
  if type(rule)~="table" then return "WAIT_READY|no" end
  if rule.outbound and (not rule.action or rule.action=="route") then
   if not bytag[rule.outbound] then return "WAIT_READY|no" end
   used=used or reaches(rule.outbound,{})
  end
 end
 if not used then
  -- A dangling/unrouted group is not sufficient. UCI must agree with runtime.
  if expected=="bypass" then return "STANDBY|no" end
  return "WAIT_READY|no"
 end
 if expected~="managed" then return "WAIT_READY|no" end
 -- Only use YouTube as a group health signal when its route is provable.
 -- This is deliberately not a general sing-box rule evaluator. Any ambiguous
 -- forwarding rule, e.g. regex, IP matching, rule_set, invert, defers health.
 local host="www.youtube.com"
 local function match(list,predicate)
  if type(list)=="string" then list={list} end
  if type(list)~="table" then return false end
  for _,v in ipairs(list) do if type(v)=="string" and predicate(v) then return true end end
  return false
 end
 local health=nil
 for _,rule in ipairs(rules) do
  local action=rule.action or "route"
  if action=="sniff" or action=="hijack-dns" then
   -- Neither selects an outbound for the HTTP request.
  elseif action=="route" and rule.outbound then
   local supported=true
   for k in pairs(rule) do
    if k~="action" and k~="outbound" and k~="network" and k~="domain" and k~="domain_suffix" and k~="domain_keyword" then supported=false end
   end
   if not supported then health="no";break end
   local net=not rule.network or match(rule.network,function(v)return v=="tcp"end)
   local domain_fields=(rule.domain and 1 or 0)+(rule.domain_suffix and 1 or 0)+(rule.domain_keyword and 1 or 0)
   if domain_fields>1 then health="no";break end
   local matches=domain_fields==0 or match(rule.domain,function(v)return host==v end)
     or match(rule.domain_suffix,function(v)return host==v or host:sub(-#v-1)=="."..v end)
     or match(rule.domain_keyword,function(v)return host:find(v,1,true)~=nil end)
   if net and matches then
    -- Detours/selectors can select other paths; prove only direct group use.
    health=rule.outbound==target and "yes" or "no";break
   end
  else health="no";break end
 end
 if not health then health=c.route.final==target and "yes" or "no" end
 return "ACTIVE|"..health
end
local function main()
 local path,pool,mode=arg[1],arg[2],arg[3]
 if mode=="journal-meta" then
  local f=assert(io.open(path,"r"));local j=require("luci.jsonc").parse(f:read("*a"));f:close()
  assert(j.version==1 and type(j.created)=="number" and j.created>=0 and j.created%1==0)
  for _,k in ipairs({"before_hash","after_hash"}) do
   local h=j[k];assert(type(h)=="string" and #h==64 and h:match("^[0-9a-f]+$"))
  end
  if pool=="id" then print(string.format("%.0f",j.created)..":"..j.before_hash..":"..j.after_hash);return end
  assert(pool=="boot")
  if j.r07==nil then print("legacy");return end
  local b=j.r07.boot_id;assert(type(b)=="string" and #b==36 and b:match("^[0-9a-f%-]+$"));print(b);return
 end
 if mode=="journal" then
  local f=assert(io.open(path,"r"));local j=require("luci.jsonc").parse(f:read("*a"));f:close()
  local h=j[pool];assert(type(h)=="string" and #h==64 and h:match("^[0-9a-f]+$"));print(h);return
 end
 assert(type(pool)=="string" and pool:match("^[%w_%-]+$"))
 local expected,decode,local_proxy
 if mode=="fixture" then
  expected=arg[4];decode=require("cjson").decode
 elseif mode=="live" then
  local u=require("uci").cursor()
  local global
  u:foreach("passwall2","global",function(s) if global==nil then global=s end end)
  assert(global and global.enabled=="1" and type(global.node)=="string")
  local_proxy=global.localhost_proxy=="1"
  local node=assert(u:get_all("passwall2",global.node))
  local group=assert(u:get_all("passwall2",pool))
  assert(group.type=="sing-box" and group.protocol=="_urltest")
  if global.node==pool then expected="managed"
  elseif node.protocol=="_shunt" then
   expected="bypass"
   for _,v in pairs(node) do if v==pool then expected="managed" end end
  elseif node.type=="sing-box" and node.protocol=="vless" then expected="bypass"
  else expected="unknown" end
  decode=require("luci.jsonc").parse
 else error("invalid mode") end
 local f=assert(io.open(path,"r"));local c=decode(f:read("*a"));f:close()
 local result=classify(c,pool,expected)
 if mode=="live" and not local_proxy and result=="ACTIVE|yes" then result="ACTIVE|no" end
 print(result)
end
local ok=pcall(main)
if not ok then print("WAIT_READY|no");os.exit(1) end
