local m=dofile("passwall2/static-rules/static_rules.lua")
local cases={
 {"192.0.2.0/24\n2001:db8::/32",false},
 {"domain:youtube.com\nfull:example.org",false},
 {"# geoip:cn\n192.0.2.2",false},
 {"geoip:private",true},
 {"geosite:youtube",true},
 {"192.0.2.1 geoip:cn",true},
 {"rule-set:local:/tmp/x.srs",true},
 {"rs:remote:https://example.org/a.srs",true},
 {"ext:geoip.dat:cn",true},
 {{"192.0.2.1"," GEOIP:RU"},true},
}
for _,x in ipairs(cases) do assert(m.has_reference(x[1])==x[2]) end
assert(#m.check({{[".type"]="shunt_rules",ip_list="192.0.2.0/24",domain_list="domain:example.org"},{protocol="_shunt",enable_geoview_ip="1"}},"192.0.2.1")==0)
assert(#m.check({{[".type"]="shunt_rules",source="geoip:private"}},"")==1)
assert(#m.check({{[".type"]="global"}},"geoip:cn")==1)
assert(m.check({},"")[1]=="UNREADABLE_INPUT")
print("14 static rules tests passed")
