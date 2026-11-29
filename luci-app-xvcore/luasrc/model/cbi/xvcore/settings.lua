local m=Map("xvcore",translate("xv. Core"),translate("Shared transport settings for PassWall 2 and VLESS Node Curator. Save first; apply using PassWall after checking the generated configuration."))
local s=m:section(NamedSection,"transport","transport",translate("Transport"))
s.addremove=false
local function flag(name,title,default)
 local o=s:option(Flag,name,translate(title));o.rmempty=false;o.default=default;return o
end
flag("enabled","Enable xv. Core adapter","0")
flag("ip_race","IP Race","1")
flag("finalmask","Apply subscription FinalMask Extended","1")
flag("record_fragment","TLS record fragmentation","0")
flag("passive_guard","Passive Guard (URLTest groups only)","0")
local o=s:option(ListValue,"sniff_guard",translate("Sniff Guard"))
o:value("off","Off");o:value("record_fragment","TLS record fragment");o:value("fragment","TLS fragment");o:value("delay","Delay");o.default="off";o.rmempty=false
local k=s:option(ListValue,"key_share",translate("REALITY key share"))
k:value("auto","Fingerprint default");k:value("selective","Hybrid Check (compatible direct REALITY)");k:value("hybrid","Hybrid ML-KEM");k:value("classical","Classical");k.default="auto";k.rmempty=false
local t=s:option(Value,"connect_timeout",translate("Connect timeout (Go duration, e.g. 6s)"))
t.rmempty=true
function t.validate(self,value)
 if not value or value=="" then return value end
 if value:match("^%d+s$") and tonumber(value:match("^%d+"))>=1 and tonumber(value:match("^%d+"))<=60 then return value end
 return nil,translate("Enter 1s to 60s")
end
return m
