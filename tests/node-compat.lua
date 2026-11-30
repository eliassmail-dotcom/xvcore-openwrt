local c=dofile("passwall2/xvcore_compat.lua")
local function node()
 return {type="sing-box",protocol="vless",address="example.org",port="443",uuid="11111111-1111-4111-8111-111111111111",transport="xhttp",xhttp_path="/foo",xhttp_mode="stream-one",xhttp_extra="opaque"}
end
local n=node()
local t=c.check(n,function() return {xPaddingBytes="100-200",noGRPCHeader=true,sessionIDPlacement="header",xmux={maxConnections="2-3"}} end)
assert(t.type=="xhttp" and t.path=="/foo" and t.x_padding_bytes=="100-200" and t.no_grpc_header and t.session_placement=="header" and t.xmux.max_connections=="2-3")
assert(not pcall(c.check,n,function() return {downloadSettings={address="example.net"}} end))
assert(not pcall(c.check,n,function() return {unknownOption=true} end))
assert(not pcall(c.check,n,function() return {xPaddingBytes="900-100"} end))
assert(not pcall(c.check,n,function() return {mode="packet-up"} end))
n.type="Xray";assert(not pcall(c.check,n,function() return {} end))
n=node();local a=node();a[".name"]="one";local b=node();b[".name"]="two";b.uuid="another"
assert(c.match(n,{a,b})=="one")
b.uuid=n.uuid;assert(c.match(n,{a,b})==nil)
assert(c.match(n,{a,b},{one=true})=="two")
b.type="Xray";assert(c.match(n,{b})==nil)
print("XHTTP compatibility and exact identity tests passed")

local r=node();r.type="Xray";r.transport="raw";r.xhttp_extra=nil;r.xhttp_path=nil;r.xhttp_mode=nil;r.domain_strategy="UseIPv4";r[".name"]="stable"
local converted=c.convert(r,function() return {} end)
assert(converted[".name"]=="stable" and converted.type=="sing-box" and converted.transport=="tcp" and converted.domain_strategy=="ipv4_only" and r.type=="Xray")
r.unmappedOption="1";assert(not pcall(c.convert,r,function() return {} end))
r.unmappedOption=nil;r.transport="mkcp";assert(not pcall(c.convert,r,function() return {} end))
print("Stable-ID migration tests passed")

local x=c.check(node(),function()return {scMaxConcurrentPosts=2,serverMaxHeaderBytes=8192,noSSEHeader=true,scMaxBufferedPosts=4,scStreamUpServerSecs="5-10",xmux={maxConnections={2},hKeepAlivePeriod="0"}} end)
assert(x.sc_max_concurrent_posts==2 and x.server_max_header_bytes==8192 and x.no_sse_header and x.sc_max_buffered_posts==4 and x.sc_stream_up_server_secs=="5-10" and x.xmux.max_connections=="2-2" and x.xmux.h_keep_alive_period==0)
print("Additional XHTTP schema fields passed")

local n=node()
local merged=c.uri_extra({extra="json",xPaddingBytes="100-200",noGRPCHeader="1"},function(v)assert(v=="json");return {xmux={maxConnections=2}} end)
local u=c.check(n,function()return merged end)
assert(u.x_padding_bytes=="100-200" and u.no_grpc_header and u.xmux.max_connections=="2")
local conflicting=c.uri_extra({extra="json",xPaddingBytes="100-200"},function()return {xPaddingBytes="300-400"}end)
assert(not pcall(c.check,n,function()return conflicting end))
print("XHTTP URI query and extra merge tests passed")
