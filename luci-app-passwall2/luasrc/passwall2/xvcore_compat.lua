-- Shared VLESS eligibility and XHTTP translation. Unknown client fields fail closed.
local M={}
local function present(v) return v~=nil and v~="" end
local function fail(s) error("xvcore: "..s,0) end
local function put(t,k,v)
 if t[k]~=nil and t[k]~=v then fail("conflicting XHTTP fields") end
 t[k]=v
end
local strs={host="host",path="path",mode="mode",sessionIDPlacement="session_placement",sessionPlacement="session_placement",sessionIDKey="session_key",sessionKey="session_key",sessionIDTable="session_table",sessionTable="session_table",seqPlacement="seq_placement",seqKey="seq_key",uplinkDataPlacement="uplink_data_placement",uplinkDataKey="uplink_data_key",uplinkHTTPMethod="uplink_http_method",xPaddingPlacement="x_padding_placement",xPaddingKey="x_padding_key",xPaddingHeader="x_padding_header",xPaddingMethod="x_padding_method"}
local ranges={xPaddingBytes="x_padding_bytes",sessionIDLength="session_length",sessionLength="session_length",uplinkChunkSize="uplink_chunk_size",scMaxEachPostBytes="sc_max_each_post_bytes",scMinPostsIntervalMs="sc_min_posts_interval_ms"}
local bools={noGRPCHeader="no_grpc_header",xPaddingObfsMode="x_padding_obfs_mode",noSSEHeader="no_sse_header"}
-- Documented accepted-but-ignored server/legacy fields are not client requirements.
local ints={scMaxConcurrentPosts="sc_max_concurrent_posts",serverMaxHeaderBytes="server_max_header_bytes",scMaxBufferedPosts="sc_max_buffered_posts"}
ranges.scStreamUpServerSecs="sc_stream_up_server_secs"
local xmux={maxConcurrency="max_concurrency",maxConnections="max_connections",cMaxReuseTimes="c_max_reuse_times",hMaxRequestTimes="h_max_request_times",hMaxReusableSecs="h_max_reusable_secs",hKeepAlivePeriod="h_keep_alive_period"}
for _,m in ipairs({strs,ranges,bools,xmux,ints}) do
 local keys={}
 for _,v in pairs(m) do keys[v]=v end
 for k,v in pairs(keys) do m[k]=v end
end
local function range(v)
 if type(v)=="number" and v>=0 and v%1==0 then v=tostring(v) end
 if type(v)~="string" then fail("invalid XHTTP range") end
 local a,b=v:match("^(%d+)%-(%d+)$")
 if not a then a=v:match("^(%d+)$");b=a end
 if not a or #a>9 or #b>9 or tonumber(a)>tonumber(b) then fail("invalid XHTTP range") end
 return v
end
local function str(v)
 if type(v)~="string" or #v>1024 or v:find("[%z\r\n]") then fail("invalid XHTTP string") end
 return v
end
local function bool(v)
 if v==true or v=="true" or v=="1" then return true end
 if v==false or v=="false" or v=="0" then return false end
 fail("invalid XHTTP boolean")
end
-- Carry supported URI query fields as well as extra JSON. Keep unknown extra
-- keys verbatim for validation; never discard server-dependent settings.
function M.uri_extra(params,parse)
 local extra={}
 if present(params.extra) then
  extra=parse(params.extra)
  if type(extra)~="table" then fail("invalid XHTTP extra JSON") end
 end
 local outer={}
 for key,value in pairs(params) do
  if key~="host" and key~="path" and key~="mode" and key~="extra" then
   if strs[key] or ranges[key] or bools[key] or ints[key] then outer[key]=value
   elseif key=="headers" or key=="xmux" or key=="downloadSettings" then
    outer[key]=parse(value);if type(outer[key])~="table" then fail("invalid XHTTP query JSON") end
   end
  end
 end
 -- Reuse xhttp translation's conflict checking on the combined object.
 if next(outer) then
  if next(extra) then
   -- extra may already have a nested "extra". Flatten exactly one level.
   if extra.extra then
    if type(extra.extra)~="table" or extra.extra.extra then fail("invalid nested XHTTP extra") end
    for k,v in pairs(extra.extra) do if extra[k]~=nil then fail("duplicate XHTTP extra") end;extra[k]=v end
    extra.extra=nil
   end
   outer.extra=extra
  end
  return outer
 end
 return next(extra) and extra or nil
end
function M.xhttp(n,decode)
 local t={type="xhttp"}
 if present(n.xhttp_host) then t.host=str(n.xhttp_host) end
 if present(n.xhttp_path) then t.path=str(n.xhttp_path) end
 if present(n.xhttp_mode) then t.mode=str(n.xhttp_mode) end
 local function extra(x,depth)
  if type(x)~="table" or depth>1 then fail("invalid XHTTP extra") end
  for k,v in pairs(x) do
   if k=="extra" then extra(v,depth+1)
   elseif strs[k] then put(t,strs[k],str(v))
   elseif ranges[k] then put(t,ranges[k],range(v))
   elseif bools[k] then put(t,bools[k],bool(v))
   elseif ints[k] then local x=tonumber(v);if not x or x%1~=0 or x<0 or x>2147483647 then fail("invalid XHTTP integer") end;put(t,ints[k],x)
   elseif k=="headers" then
    if t.headers or type(v)~="table" then fail("invalid XHTTP headers") end
    for name,val in pairs(v) do
     if type(name)~="string" or name=="" or name:find("[%s:%z]") then fail("invalid XHTTP header") end
     if type(val)=="table" then for i,y in pairs(val) do if type(i)~="number" or i<1 or i>#val or i%1~=0 then fail("invalid XHTTP header list") end;str(y) end
     else str(val) end
    end
    t.headers=v
   elseif k=="xmux" then
    if t.xmux or type(v)~="table" then fail("invalid XHTTP xmux") end
    t.xmux={}
    for key,y in pairs(v) do
     local mapped=xmux[key]
     if not mapped then fail("unsupported XHTTP xmux field") end
     if mapped=="h_keep_alive_period" then
      y=tonumber(y);if not y or y%1~=0 or math.abs(y)>2147483647 then fail("invalid XHTTP keepalive") end
     else
      if type(y)=="table" and (#y==1 or #y==2) then
        local a,b=y[1],y[#y];if type(a)~="number" or type(b)~="number" then fail("invalid XHTTP xmux array") end
        y=range(a).."-"..range(b)
      end
      y=range(y)
     end
     put(t.xmux,mapped,y)
    end
   else fail("unsupported XHTTP extra field") end
  end
 end
 if present(n.download_address) then fail("XHTTP downloadSettings unsupported") end
 if present(n.xhttp_extra) then extra(decode(n.xhttp_extra),0) end
 t.path=t.path or "/"; t.mode=t.mode or "auto"
 if not ({auto=true,["stream-one"]=true,["stream-up"]=true,["packet-up"]=true})[t.mode] then fail("unsupported XHTTP mode") end
 return t
end
function M.check(n,decode)
 if type(n)~="table" or n.type~="sing-box" or n.protocol~="vless" then fail("wrong backend or protocol") end
 if not present(n.address) or not present(n.uuid) or not tonumber(n.port) or tonumber(n.port)<1 or tonumber(n.port)>65535 then fail("incomplete endpoint") end
 local t=n.transport or "tcp"
 if not ({tcp=true,ws=true,http=true,grpc=true,httpupgrade=true,xhttp=true})[t] then fail("unsupported VLESS transport") end
 if present(n.chain_proxy) and n.chain_proxy~="0" or present(n.preproxy_node) or present(n.to_node) or present(n.outbound_iface) then fail("probe requires standalone leaf") end
 if present(n.reality_mldsa65Verify) or present(n.tls_pinSHA256) or present(n.tls_CertByName) then fail("unsupported verification field") end
 if t=="grpc" and n.grpc_mode=="multi" then fail("unsupported gRPC mode") end
 if t=="tcp" and present(n.tcp_guise) and n.tcp_guise~="none" then fail("unsupported TCP header") end
 if present(n.xvcore_key_share) and n.xvcore_key_share~="hybrid" and n.xvcore_key_share~="classical" then fail("unsupported key share") end
 if t=="xhttp" then return M.xhttp(n,decode) end
 return nil
end
local function equal(a,b)
 if type(a)~=type(b) then return false end
 if type(a)~="table" then return a==b end
 for k,v in pairs(a) do if not equal(v,b[k]) then return false end end
 for k in pairs(b) do if a[k]==nil then return false end end
 return true
end
function M.same(a,b)
 if not a or not b or a.type~="sing-box" or b.type~="sing-box" or a.protocol~="vless" or b.protocol~="vless" then return false end
 local function clean(n)
  local x={}
  for k,v in pairs(n) do if type(k)=="string" and k:sub(1,1)~="." then x[k]=v end end
  return x
 end
 return equal(clean(a),clean(b))
end
function M.match(old,nodes,used)
 local result
 for _,n in ipairs(nodes) do
  local id=n[".name"]
  if id and not (used or {})[id] and M.same(old,n) then
   if result then return nil end
   result=id
  end
 end
 return result
end
-- Initial conversion preserves the actual UCI section ID. Only known stock
-- subscription fields are accepted; unfamiliar Xray-only settings are refused.
function M.convert(n,decode)
 if n.type=="sing-box" then M.check(n,decode);return n end
 if n.type~="Xray" and n.type~="xray" or n.protocol~="vless" then fail("not an Xray VLESS leaf") end
 local allowed={}
 for k in ("type protocol group remarks address port uuid transport timeout add_mode encryption flow tls tls_serverName alpn utls fingerprint ech ech_config ech_query_server_name reality reality_publicKey reality_shortId reality_spiderX use_mldsa65Verify reality_mldsa65Verify tls_allowInsecure tls_pinSHA256 tls_CertByName tcp_fast_open tcp_guise tcp_guise_http_host tcp_guise_http_path ws_host ws_path http_host http_path grpc_serviceName grpc_mode httpupgrade_host httpupgrade_path xhttp_host xhttp_path xhttp_mode xhttp_extra use_xhttp_extra download_address use_finalmask finalmask xvcore_key_share domain_resolver domain_resolver_dns domain_resolver_dns_https domain_strategy chain_proxy preproxy_node to_node outbound_iface mux"):gmatch("%S+") do allowed[k]=true end
 local out={}
 for k,v in pairs(n) do
  if k:sub(1,1)~="." and not allowed[k] and present(v) then fail("unmapped Xray field") end
  out[k]=v
 end
 if present(out.reality_spiderX) and out.reality_spiderX~="/" then fail("unsupported REALITY spiderX") end
 if out.mux=="1" then fail("Xray multiplex policy requires explicit migration") end
 if out.use_mldsa65Verify=="1" then fail("unsupported ML-DSA verification") end
 if out.transport=="raw" then out.transport="tcp" end
 if out.transport=="splithttp" then out.transport="xhttp" end
 local ds=out.domain_strategy
 if ds=="UseIPv4" then out.domain_strategy="ipv4_only"
 elseif ds=="UseIPv6" then out.domain_strategy="ipv6_only"
 elseif ds=="AsIs" then out.domain_strategy=nil
 elseif present(ds) and ds~="ipv4_only" and ds~="ipv6_only" then fail("unmapped domain strategy") end
 out.type="sing-box"
 M.check(out,decode)
 return out
end
return M
