-- R09 approved firewall structural delta. No arbitrary UCI rule restore.
local M={}
local upstream="192.168.0.0/24"
local downstream="192.168.1.0/24"
local approved={
 ["Allow-mDNS-from-Router1"]={proto="udp",dest_port="5353",family="ipv4"},
 ["Allow-Router1-to-Router2-LAN"]={proto="all",dest="lan",dest_ip=downstream},
 ["Allow-Router1-to-OpenWrt-Admin"]={proto="tcp",dest_port="22 80 443"},
 ["Allow-Router1-to-OpenWrt-Ping"]={proto="icmp"}
}
local order={"Allow-mDNS-from-Router1","Allow-Router1-to-Router2-LAN","Allow-Router1-to-OpenWrt-Admin","Allow-Router1-to-OpenWrt-Ping"}
local function bad() error("firewall structural conflict",0) end
local function copy(t)
 local c={}
 for k,v in pairs(t) do c[k]=type(v)=="table" and copy(v) or v end
 return c
end
local function words(v)
 local a={}
 if type(v)=="table" then for _,x in ipairs(v) do a[#a+1]=x end
 elseif type(v)=="string" then for x in v:gmatch("%S+") do a[#a+1]=x end
 elseif v~=nil then bad() end
 return a
end
local function samewords(a,b)
 a,b=words(a),words(b); table.sort(a);table.sort(b)
 return table.concat(a,"\0")==table.concat(b,"\0")
end
local function canonical(s)
 local parts={s[".type"]}
 local keys={}
 for k in pairs(s) do if k:sub(1,1)~="." then keys[#keys+1]=k end end
 table.sort(keys)
 for _,k in ipairs(keys) do
  local v=s[k]
  if k=="network" or k=="masq_dest" or k=="proto" or k=="src_ip" or k=="dest_ip" or k=="dest_port" or k=="icmp_type" then
   local a=words(v);table.sort(a);v=table.concat(a,"\0")
  elseif type(v)=="table" then v=table.concat(v,"\0") end
  parts[#parts+1]=string.format("%q=%q",k,v)
 end
 return table.concat(parts,"\1")
end
local function expect(s,k,w)
 if not samewords(s[k],w) then bad() end
end
local function rule(s)
 local spec=approved[s.name]
 if not spec then bad() end
 local allowed={name=true,src=true,src_ip=true,proto=true,target=true,family=true}
 for k in pairs(spec) do allowed[k]=true end
 if s.name=="Allow-Router1-to-OpenWrt-Ping" then allowed.icmp_type=true end
 for k in pairs(s) do if k:sub(1,1)~="." and not allowed[k] then bad() end end
 expect(s,"src","wan");expect(s,"src_ip",upstream);expect(s,"target","ACCEPT")
 for k,v in pairs(spec) do expect(s,k,v) end
 if s.family~=nil then expect(s,"family","ipv4") end
 if s.icmp_type~=nil then expect(s,"icmp_type","echo-request") end
end
local function strip(v,needle)
 local a,seen={},0
 for _,x in ipairs(words(v)) do
  if x==needle then seen=seen+1 else a[#a+1]=x end
 end
 if seen>1 then bad() end
 return #a>0 and a or nil,seen
end
local function classify(rows)
 local out={stock={},rules={},includes={},dups={}}
 local forward=nil
 for _,s in ipairs(rows) do
  local kind=s[".type"]
  if kind=="include" and (s[".name"]=="passwall2" or s[".name"]=="passwall2_server") then
   -- Managed by package, never restore its old include content.
   out.includes[#out.includes+1]=s
  elseif kind=="rule" and approved[s.name] then
   if out.rules[s.name] then bad() end
   rule(s);out.rules[s.name]=s
  elseif kind=="zone" and s.name=="wan" then
   if out.wan then bad() end
   out.wan=s
   local c=copy(s)
   c.network,out.wwan=strip(s.network,"wwan")
   c.masq_dest,out.masq=strip(s.masq_dest,"!"..upstream)
   out.stock[#out.stock+1]=canonical(c)
  elseif kind=="forwarding" and s.src=="lan" and s.dest=="wan" then
   local c=canonical(s)
   if forward then
    if forward~=c then bad() end
    out.dups[#out.dups+1]=s
   else forward=c;out.stock[#out.stock+1]=c end
  else out.stock[#out.stock+1]=canonical(s) end
 end
 if not out.wan or not forward then bad() end
 return out
end
function M.plan(base,source)
 local b,s=classify(base),classify(source)
 if #b.stock~=#s.stock then bad() end
 for i,v in ipairs(b.stock) do if v~=s.stock[i] then bad() end end
 if s.wwan~=1 or s.masq~=1 then bad() end
 local result={zone=b.wan[".name"],network=words(s.wan.network),masq_dest=words(s.wan.masq_dest),add={},delete={}}
 for _,name in ipairs(order) do
  local v=s.rules[name]
  if not v then bad() end
  if b.rules[name] then
   if canonical(b.rules[name])~=canonical(v) then bad() end
  else result.add[#result.add+1]=copy(v) end
 end
 for _,v in ipairs(b.dups) do result.delete[#result.delete+1]=v[".name"] end
 return result
end
return M
