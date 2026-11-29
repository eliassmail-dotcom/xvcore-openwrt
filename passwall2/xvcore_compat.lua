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
local bools={noGRPCHeader="no_grpc_header",xPaddingObfsMode="x_padding_obfs_mode"}
local xmux={maxConcurrency="max_concurrency",maxConnections="max_connections",cMaxReuseTimes="c_max_reuse_times",hMaxRequestTimes="h_max_request_times",hMaxReusableSecs="h_max_reusable_secs",hKeepAlivePeriod="h_keep_alive_period"}
for _,m in ipairs({strs,ranges,bools,xmux}) do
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
 if v==true or v=="true" then return true end
 if v==false or v=="false" then return false end
 fail("invalid XHTTP boolean")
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
      if type(y)~="number" or y%1~=0 then fail("invalid XHTTP keepalive") end
     else
      if type(y)=="table" and #y==2 then y=range(y[1]).."-"..range(y[2]) end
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
return M
