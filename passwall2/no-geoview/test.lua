local g=dofile("passwall2/no-geoview/check.lua")
local function check(flag,ip,domain,direct,assigned)
 return table.concat(g.check({
  {[".type"]="nodes",[".name"]="shunt",protocol="_shunt",enable_geoview_ip=flag,rule=assigned or "_direct"},
  {[".type"]="shunt_rules",[".name"]="rule",ip_list=ip,domain_list=domain}
 },direct or "")," ")
end
assert(check("0","192.0.2.0/24","domain:example.org")=="")
assert(check("1","192.0.2.0/24","domain:example.org"):find("SHUNT_PRELOAD_ENABLED"))
assert(check("0","geoip:cn","",""):find("MAPPED_SHUNT_GEO_REFERENCE"))
assert(check("0","","geosite:youtube",""):find("MAPPED_SHUNT_GEO_REFERENCE"))
assert(check("0","","","geoip:cn"):find("DIRECT_IP_GEO_REFERENCE"))
assert(check("0","","","# geoip:cn")=="")
assert(check("0","geoip:cn","","","_close")=="")
assert(g.check({}, "")[1]=="UNREADABLE_INPUT")
assert(g.check({{[".type"]="global"}},nil)[1]=="UNREADABLE_INPUT")
print("9 no-geoview preflight tests passed")
