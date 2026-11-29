-- xv. Core transport adapter. No subscription, routing or pool ownership.
local M = {}
local compat = require "luci.passwall2.xvcore_compat"
local function present(v) return v ~= nil and v ~= "" end
local function require_type(v, t, msg)
  if type(v) ~= t then error("xvcore: " .. msg, 0) end
  return v
end
local function range(v)
  if v == nil then return nil end
  if type(v) == "number" or type(v) == "string" then
    local s=tostring(v);local a,b=s:match("^(%d+)%-(%d+)$");if not a then a=s:match("^(%d+)$");b=a end
    if a and #a<=5 and #b<=5 and tonumber(a)<=tonumber(b) then return s end
  end
  error("xvcore: invalid FinalMask range", 0)
end
local function ranges(v)
  if v == nil then return nil end
  require_type(v, "table", "invalid FinalMask ranges")
  local a = {}
  if #v<1 or #v>256 then error("xvcore: invalid FinalMask list length",0) end
  for k in pairs(v) do if type(k)~="number" or k<1 or k>#v or k%1~=0 then error("xvcore: invalid FinalMask list",0) end end
  for i,x in ipairs(v) do a[i] = range(x) end
  return a
end
local function masklist(v,allowed,max)
  if v==nil then return {} end
  require_type(v,"table","invalid FinalMask list")
  if #v>max then error("xvcore: excessive FinalMask count",0) end
  local seen={}
  for k in pairs(v) do if type(k)~="number" or k<1 or k>#v or k%1~=0 then error("xvcore: invalid FinalMask list",0) end end
  for _,m in ipairs(v) do
    if type(m)~="table" or not allowed[m.type] or seen[m.type] or type(m.settings)~="table" then error("xvcore: unsupported or duplicate FinalMask",0) end
    for k in pairs(m) do if k~="type" and k~="settings" then error("xvcore: unknown FinalMask entry field",0) end end
    seen[m.type]=true
  end
  return v
end
local function quicparams(q)
  if q==nil then return nil end
  require_type(q,"table","invalid QUIC params")
  local strings={congestion=true,bbrProfile=true,brutalUp=true}
  local booleans={brutalDisableLossCompensation=true,disablePathMTUDiscovery=true,disableChromeParrot=true,disableGSO=true,disableStatelessReset=true}
  local nums={initStreamReceiveWindow=true,maxStreamReceiveWindow=true,initConnectionReceiveWindow=true,maxConnectionReceiveWindow=true,maxIdleTimeout=true,keepAlivePeriod=true,maxIncomingStreams=true}
  for k,v in pairs(q) do
    if strings[k] then require_type(v,"string","invalid QUIC string")
    elseif booleans[k] then require_type(v,"boolean","invalid QUIC boolean")
    elseif nums[k] then if type(v)~="number" or v<0 or v%1~=0 then error("xvcore: invalid QUIC integer",0) end
    else error("xvcore: unsupported QUIC field",0) end
  end
  if q.congestion and not ({[""]=true,reno=true,bbr=true,["force-brutal"]=true})[q.congestion] then error("xvcore: unsupported QUIC congestion",0) end
  return next(q) and q or nil
end
local hybridfp={chrome=true,chrome_psk=true,chrome_psk_shuffle=true,chrome_padding_psk_shuffle=true,chrome_pq=true,chrome_pq_psk=true,firefox=true,safari=true,random=true,randomized=true}
local function select_hybrid(o,s)
  local t=o.tls
  if s.key_share=="selective" and o.type=="vless" and not o.transport and not o.detour and t and t.enabled and t.reality and t.reality.enabled and t.utls and t.utls.enabled and hybridfp[(t.utls.fingerprint or ""):lower()] and t.reality.key_share~="classical" then t.reality.key_share="hybrid" end
end
function M.settings(api)
  local u = require("luci.model.uci").cursor()
  local s = u:get_all("xvcore", "transport") or {}
  if api.get_app_path("sing-box") ~= "/usr/bin/xvcore" or s.enabled ~= "1" then return nil end
  return s
end
function M.outbound(o, node, s, decode)
  if not s or not node or not o or o.type ~= "vless" or node.type ~= "sing-box" then return o end
  if node.transport == "xhttp" then o.transport = compat.xhttp(node, decode) end
  if present(s.connect_timeout) then o.connect_timeout = s.connect_timeout end
  if present(node.encryption) and node.encryption ~= "none" then o.encryption = node.encryption end
  local tls = o.tls
  if tls and tls.reality and tls.reality.enabled then
    if node.xvcore_key_share == "hybrid" or node.xvcore_key_share == "classical" then tls.reality.key_share=node.xvcore_key_share end
    if s.key_share == "hybrid" or s.key_share == "classical" then tls.reality.key_share = s.key_share end
    if present(node.reality_mldsa65Verify) then error("xvcore: REALITY ML-DSA verification is unsupported by pinned core", 0) end
  end
  if tls and s.record_fragment == "1" then tls.record_fragment = true end
  if s.finalmask ~= "0" and present(node.finalmask) then
    local ok, fm = pcall(decode, node.finalmask)
    if not ok or type(fm) ~= "table" then error("xvcore: invalid FinalMask", 0) end
    for k in pairs(fm) do
      if k ~= "tcp" and k ~= "udp" and k ~= "quicParams" then error("xvcore: unknown FinalMask section", 0) end
    end
    local masks=masklist(fm.tcp,{fragment=true,["header-custom"]=true,sudoku=true,xmc=true},4)
    local udp=masklist(fm.udp,{salamander=true,["header-custom"]=true,noise=true,sudoku=true,["mkcp-legacy"]=true,xdns=true,xicmp=true,realm=true,udphop=true},3)
    local quic=quicparams(fm.quicParams)
    if #udp>0 or quic then
      if #masks>0 or not o.transport or o.transport.type~="xhttp" or not tls or not tls.enabled or (tls.reality and tls.reality.enabled) or type(tls.alpn)~="table" or #tls.alpn~=1 or tls.alpn[1]~="h3" then
        error("xvcore: UDP/QUIC FinalMask requires XHTTP H3 without REALITY or TCP masks",0)
      end
      if #udp>1 then
        for _,m in ipairs(udp) do if ({sudoku=true,["mkcp-legacy"]=true,xdns=true,xicmp=true,realm=true,udphop=true})[m.type] or m.type=="header-custom" and m.settings.mode=="standalone" then error("xvcore: unsupported UDP mask composition",0) end end
      end
      if #udp>0 then o.transport.finalmask_udp=udp end
      if quic then o.transport.quic_params=quic end
    end
    if #masks > 0 then
      if tls and tls.enabled then
        -- ClientHello shaping lives in the shared TLS dialer, not the raw VLESS TCP wrapper.
        -- XHTTP H1/H2 and gRPC use it; QUIC cannot carry TLS records.
        if o.transport then
          local kind=o.transport.type
          if kind~="xhttp" and kind~="grpc" then error("xvcore: TLS FinalMask with this transport is not validated",0) end
          if type(tls.alpn)=="table" then
            for _,v in ipairs(tls.alpn) do if v=="h3" then error("xvcore: TCP TLS FinalMask cannot be used over HTTP/3",0) end end
          end
        end
        local mask = masks[1]
        if #masks ~= 1 or mask.type ~= "fragment" or type(mask.settings) ~= "table" or mask.settings.packets ~= "tlshello" then
          error("xvcore: unsupported TCP FinalMask with TLS/REALITY", 0)
        end
        local f = mask.settings
        for k in pairs(f) do
          if not ({packets=true,length=true,lengths=true,delay=true,delays=true,maxSplit=true,max_split=true})[k] then
            error("xvcore: unknown TLS FinalMask field", 0)
          end
        end
        if f.maxSplit ~= nil and f.max_split ~= nil then error("xvcore: duplicate maxSplit", 0) end
        if not f.length and not f.lengths then error("xvcore: TLS FinalMask missing length",0) end
        tls.finalmask_fragment = {packets="tlshello", length=range(f.length), lengths=ranges(f.lengths),
          delay=range(f.delay), delays=ranges(f.delays), max_split=range(f.maxSplit or f.max_split)}
        -- Avoid combining independent fragmentation policies on the same handshake.
        tls.record_fragment = nil
      else
        if o.transport or present(o.flow) then error("xvcore: raw TCP FinalMask requires plain VLESS", 0) end
        o.finalmask_tcp = masks -- Core validates ordered types and all settings.
      end
    end
  end
  return o
end
-- Used for candidate admission and import; actual generated JSON still needs
-- the core's check before use.
function M.validate(node,s,decode)
  if not s then return false end
  local t=compat.check(node,decode)
  local tls=node.tls=="1" and {enabled=true,reality=node.reality=="1" and {enabled=true} or nil,utls=node.utls=="1" and {enabled=true,fingerprint=node.fingerprint or "chrome"} or nil} or nil
  if tls and present(node.alpn) and node.alpn~="default" then tls.alpn={};for a in node.alpn:gmatch("[^,]+") do tls.alpn[#tls.alpn+1]=a end end
  local transport=t or ((node.transport and node.transport~="tcp") and {type=node.transport} or nil)
  M.outbound({type="vless",tls=tls,transport=transport,flow=node.flow},node,s,decode)
  return true
end
function M.config(c,s,groups)
  if not s then return c end
  if s.sniff_guard and s.sniff_guard ~= "off" then
    c.lx = c.lx or {}
    c.lx.sniff_guard = {nodes={outbound_type={"vless"},sni_mismatch=true},override=false,tls={method=s.sniff_guard}}
  end
  -- Resolve IP Race only after PassWall has assigned its final detours.
  -- Flatten only the stock mark-only direct carrier; never a genuine chain.
  do
    local direct, count = nil, 0
    for _,o in ipairs(c.outbounds or {}) do
      if o.tag == "direct" then direct=o; count=count+1 end
    end
    local plain = count==1 and direct.type=="direct" and direct.routing_mark==255
    if plain then
      for k in pairs(direct) do
        if k~="type" and k~="tag" and k~="routing_mark" then plain=false end
      end
    end
    for _,o in ipairs(c.outbounds or {}) do
      if o.type=="vless" then
        local masked=o.finalmask_tcp or (o.tls and o.tls.finalmask_fragment) or (o.transport and (o.transport.finalmask_udp or o.transport.quic_params))
        local flatten=s.ip_race=="1" or masked or s.key_share=="selective"
        if flatten and o.detour=="direct" and plain and not o.bind_interface and (o.routing_mark==nil or o.routing_mark==255) then
          o.detour=nil
          o.routing_mark=255
          if s.ip_race=="1" then o.tcp_concurrent=true end
        elseif s.ip_race=="1" and o.detour==nil and o.routing_mark==255 then
          o.tcp_concurrent=true
        elseif s.ip_race=="1" then
          -- The core rejects tcp_concurrent for all real detours.
          o.tcp_concurrent=nil
        end
        if masked and o.detour then error("xvcore: FinalMask over real detour unsupported",0) end
        select_hybrid(o,s)
      end
    end
  end
  if groups and s.passive_guard == "1" then
    for _,o in ipairs(c.outbounds or {}) do
      if o.type == "urltest" and o.mode ~= "round_robin" then o.passive_guard = true end
    end
  end
  return c
end
return M
