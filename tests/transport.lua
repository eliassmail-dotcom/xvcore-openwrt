package.preload["luci.passwall2.xvcore_compat"] = function() return dofile("passwall2/xvcore_compat.lua") end
local xv = dofile("passwall2/xvcore.lua")
local function vless(tls) return {type="vless",tls=tls} end
local node = {type="sing-box",protocol="vless",address="example.org",port="443",uuid="11111111-1111-4111-8111-111111111111",encryption="none",finalmask="fake"}
local settings = {ip_race="1",key_share="hybrid",finalmask="1",record_fragment="1"}
local o=vless({enabled=true,reality={enabled=true}})
xv.outbound(o,node,settings,function() return {tcp={{type="fragment",settings={packets="tlshello",length=40,delay="0",maxSplit=3}}}} end)
assert(not o.tcp_concurrent and o.tls.reality.key_share=="hybrid")
assert(o.tls.finalmask_fragment.length=="40" and o.tls.finalmask_fragment.max_split=="3")
assert(o.tls.record_fragment==nil)
local raw=vless(nil)
xv.outbound(raw,node,settings,function() return {tcp={{type="sudoku",settings={}}}} end)
assert(raw.finalmask_tcp[1].type=="sudoku")
local ok=pcall(xv.outbound,vless({enabled=true}),node,settings,function() return {tcp={{type="header-custom",settings={}}}} end)
assert(not ok)
local x=vless(nil); xv.outbound(x,node,nil,function() error("disabled") end); assert(not x.tcp_concurrent)
local c={outbounds={{type="urltest"},{type="urltest",mode="round_robin"}}}
xv.config(c,{sniff_guard="record_fragment",passive_guard="1"},true)
assert(c.lx.sniff_guard.tls.method=="record_fragment" and c.outbounds[1].passive_guard and not c.outbounds[2].passive_guard)
local d={outbounds={{type="urltest"}}};xv.config(d,{passive_guard="1"},false);assert(not d.outbounds[1].passive_guard)
print("transport adapter tests passed")

local marked={type="direct",tag="direct",routing_mark=255}
local leaf={type="vless",tag="leaf",detour="direct",domain_resolver={server="local"}}
local chain={type="vless",tag="chain",detour="leaf"}
local conf={outbounds={leaf,chain,marked},route={final="leaf"}}
xv.config(conf,{ip_race="1"},true)
assert(leaf.detour==nil and leaf.routing_mark==255 and leaf.tcp_concurrent==true)
assert(leaf.domain_resolver.server=="local" and conf.route.final=="leaf")
assert(chain.detour=="leaf" and not chain.tcp_concurrent)
assert(marked.routing_mark==255)
local modified={type="direct",tag="direct",routing_mark=255,bind_interface="wan"}
local v={type="vless",detour="direct"}
xv.config({outbounds={v,modified}},{ip_race="1"},true)
assert(v.detour=="direct" and not v.tcp_concurrent)
local conflict={type="vless",detour="direct",routing_mark=1}
xv.config({outbounds={conflict,marked}},{ip_race="1"},true)
assert(conflict.detour=="direct" and conflict.routing_mark==1 and not conflict.tcp_concurrent)
local disabled={type="vless",detour="direct"}
xv.config({outbounds={disabled,marked}},{ip_race="0"},true)
assert(disabled.detour=="direct" and not disabled.tcp_concurrent)
print("IP Race detour and mark regression tests passed")
