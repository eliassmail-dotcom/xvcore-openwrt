local rotation=dofile("passwall2/xvcore_rotation.lua")
local function clone(x)
 if type(x)~="table" then return x end
 local y={};for k,v in pairs(x) do y[k]=clone(v) end;return y
end
-- Deliberately expose only native libuci methods. No :section(), :add() or :set_list().
local cursor={data={global={[".name"]="global",[".type"]="global",flag="old"}},commits=0}
function cursor:set(package,section,option,value)
 assert(package=="passwall2" and type(section)=="string" and type(option)=="string")
 if value==nil then
  -- Native three-argument set(package, section_name, section_type).
  assert(option=="nodes" and not self.data[section])
  self.data[section]={[".name"]=section,[".type"]=option}
 else
  assert(self.data[section],"section must exist before option set")
  if type(value)=="table" then
   assert(#value>0,"native set does not accept an empty list")
   local list={}
   for i,v in ipairs(value) do assert(type(v)=="string");list[i]=v end
   self.data[section][option]=list
  else
   assert(type(value)=="string","native set scalar must be string")
   self.data[section][option]=value
  end
 end
 return true
end
function cursor:get(package,section,option)
 assert(package=="passwall2")
 local s=self.data[section];return s and (option and s[option] or s)
end
function cursor:get_all(package,section)
 assert(package=="passwall2")
 if section then return self.data[section] end
 return self.data
end
function cursor:delete(package,section,option)
 assert(package=="passwall2")
 if option then self.data[section][option]=nil else self.data[section]=nil end
 return true
end
function cursor:foreach(package,section_type,fn)
 assert(package=="passwall2")
 for _,s in pairs(self.data) do if s[".type"]==section_type then fn(clone(s)) end end
 return true
end
function cursor:commit(package)
 assert(package=="passwall2");self.commits=self.commits+1;self.saved=clone(self.data);return true
end
function cursor:revert(package) assert(package=="passwall2");if self.saved then self.data=clone(self.saved) end;return true end
assert(cursor.section==nil and cursor.set_list==nil and cursor.add==nil)
local api={uci={sentinel="live"}}
local get,set,del,foreach,save=rotation.bind_uci(api,cursor,"passwall2")
assert(api.uci==cursor)
local id="RotateNode01"
local values={
 type="sing-box",protocol="vless",remarks="rotated endpoint",
 address="sw-c.example.net",port=443,uuid="11111111-1111-4111-8111-111111111111",
 tls_alpn={"h2","http/1.1"},headers={"Host: sw-c.example.net","X-Test: value"},
 empty="",empty_list={}
}
assert(rotation.add_node_section(cursor,"passwall2",values,id)==id)
assert(cursor.section==nil and cursor.add==nil)
local n=get(id)
assert(n and n.type=="sing-box" and n.protocol=="vless" and n.port=="443")
assert(n.tls_alpn[1]=="h2" and n.tls_alpn[2]=="http/1.1")
assert(n.headers[1]=="Host: sw-c.example.net" and n.headers[2]=="X-Test: value")
assert(n.empty==nil and n.empty_list==nil)
local seen=0
foreach("nodes",function(row) if row[".name"]==id then seen=seen+1 end end)
assert(seen==1)
assert(api.uci_get_c(id,"address")=="sw-c.example.net")
local api_seen=0
api.uci_foreach_c("nodes",function(row) if row[".name"]==id then api_seen=api_seen+1 end end)
assert(api_seen==1)
assert(set(id,"new_list",{"a","b"}))
assert(api.uci_get_c(id,"new_list")[2]=="b")
assert(del(id,"empty")==true)
assert(save()==true and cursor.commits==1)
local reloaded={data=clone(cursor.saved)}
assert(reloaded.data[id] and reloaded.data[id].address=="sw-c.example.net",
 "named section ID must remain stable after reload")
print("native UCI named-section adapter and scalar/list creation passed (no section/add/set_list methods)")
