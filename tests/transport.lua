local xv = dofile("passwall2/xvcore.lua")
local function vless(tls) return {type="vless",tls=tls} end
local node = {type="sing-box",encryption="none",finalmask="fake"}
local settings = {ip_race="1",key_share="hybrid",finalmask="1",record_fragment="1"}
local o=vless({enabled=true,reality={enabled=true}})
xv.outbound(o,node,settings,function() return {tcp={{type="fragment",settings={packets="tlshello",length=40,delay="0",maxSplit=3}}}} end)
assert(o.tcp_concurrent and o.tls.reality.key_share=="hybrid")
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

local leaf={type="vless",tag="leaf",detour="direct",tcp_concurrent=true}
local direct={type="direct",tag="direct",routing_mark=255}
local config={outbounds={leaf,direct}}
xv.config(config,settings,true)
assert(leaf.detour==nil and leaf.routing_mark==255 and leaf.tcp_concurrent)
assert(direct.routing_mark==255)
local chain={outbounds={{type="vless",detour="other",tcp_concurrent=true},direct}}
assert(not pcall(xv.config,chain,settings,true))
local custom={outbounds={{type="vless",detour="direct",tcp_concurrent=true},{type="direct",tag="direct",routing_mark=255,bind_interface="eth0"}}}
assert(not pcall(xv.config,custom,settings,true))
print("IP Race final-config mark preservation passed")
