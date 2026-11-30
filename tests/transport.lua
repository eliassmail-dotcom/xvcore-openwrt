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

local h={type="sing-box",protocol="vless",address="example.org",port="443",uuid=node.uuid,transport="xhttp",tls="1",alpn="h3",finalmask="encoded"}
local function mask() return {udp={{type="salamander",settings={password="test-password"}}},quicParams={congestion="bbr",maxIdleTimeout=30}} end
assert(xv.validate(h,{finalmask="1"},mask))
local z=vless({enabled=true,alpn={"h3"}})
xv.outbound(z,h,{finalmask="1"},mask)
assert(z.transport.finalmask_udp[1].type=="salamander" and z.transport.quic_params.congestion=="bbr")
h.alpn="h2";assert(not pcall(xv.validate,h,{finalmask="1"},mask))
h.alpn="h3";h.reality="1";assert(not pcall(xv.validate,h,{finalmask="1"},mask))
local function hy(fp,detour,transport,share)
 return {type="vless",detour=detour,transport=transport,tls={enabled=true,utls={enabled=true,fingerprint=fp},reality={enabled=true,key_share=share}}}
end
local good=hy("chrome","direct");local edge=hy("edge");local chain=hy("chrome","proxy");local xh=hy("chrome",nil,{type="xhttp"});local classical=hy("chrome",nil,nil,"classical")
local conf2={outbounds={good,edge,chain,xh,classical,marked}}
xv.config(conf2,{key_share="selective",ip_race="1",sniff_guard="record_fragment"},true)
assert(good.tls.reality.key_share=="hybrid" and good.routing_mark==255 and not good.detour)
assert(not edge.tls.reality.key_share and not chain.tls.reality.key_share and not xh.tls.reality.key_share and classical.tls.reality.key_share=="classical")
assert(conf2.lx.sniff_guard.nodes.outbound_type[1]=="vless" and conf2.lx.sniff_guard.nodes.sni_mismatch and conf2.lx.sniff_guard.override==false)
print("FinalMask H3, selective hybrid and scoped Sniff Guard tests passed")

-- TLS ClientHello mask for XHTTP packet-up and gRPC, never raw TCP or QUIC.
local function frag() return {tcp={{type="fragment",settings={packets="tlshello",length="20-40",delay="0",maxSplit="3"}}}} end
local function testnode(kind,tls,alpn)
 return {type="sing-box",protocol="vless",address="example.org",port="443",uuid=node.uuid,transport=kind,tls=tls,alpn=alpn,xhttp_mode="packet-up",finalmask="encoded"}
end
for _,kind in ipairs({"xhttp","grpc"}) do
 local n=testnode(kind,"1","h2")
 assert(xv.validate(n,{finalmask="1"},frag))
 local o=vless({enabled=true,alpn={"h2"}})
 o.transport={type=kind}
 xv.outbound(o,n,{finalmask="1",sniff_guard="record_fragment"},frag)
 assert(o.tls.finalmask_fragment.packets=="tlshello" and o.tls.finalmask_fragment.length=="20-40" and o.tls.finalmask_fragment.max_split=="3")
 assert(not o.finalmask_tcp and o.transport.type==kind)
 n.alpn="h3";assert(not pcall(xv.validate,n,{finalmask="1"},frag))
 n.alpn="h2";n.tls="0";assert(not pcall(xv.validate,n,{finalmask="1"},frag))
 n.tls="1";assert(not pcall(xv.validate,n,{finalmask="1"},function()return {tcp={{type="fragment",settings={packets="1-2",length="20"}}}}end))
end
print("TLS FinalMask over XHTTP packet-up and gRPC regression passed")
