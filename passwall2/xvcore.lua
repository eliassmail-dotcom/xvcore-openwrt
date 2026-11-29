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
  if type(v) == "number" or type(v) == "string" then return tostring(v) end
  error("xvcore: invalid FinalMask range", 0)
end
local function ranges(v)
  if v == nil then return nil end
  require_type(v, "table", "invalid FinalMask ranges")
  local a = {}
  for i,x in ipairs(v) do a[i] = range(x) end
  return a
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
    if fm.udp and next(fm.udp) or fm.quicParams and next(fm.quicParams) then
      error("xvcore: VLESS UDP/QUIC FinalMask mapping not supported by this adapter", 0)
    end
    local masks = fm.tcp or {}
    require_type(masks, "table", "invalid FinalMask tcp")
    if #masks > 0 then
      if tls and tls.enabled then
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
  local tls=node.tls=="1" and {enabled=true,reality=node.reality=="1" and {enabled=true} or nil} or nil
  local transport=t or ((node.transport and node.transport~="tcp") and {type=node.transport} or nil)
  M.outbound({type="vless",tls=tls,transport=transport,flow=node.flow},node,s,decode)
  return true
end
function M.config(c,s,groups)
  if not s then return c end
  if s.sniff_guard and s.sniff_guard ~= "off" then
    c.lx = c.lx or {}
    c.lx.sniff_guard = {tls={method=s.sniff_guard}}
  end
  -- Resolve IP Race only after PassWall has assigned its final detours.
  -- Flatten only the stock mark-only direct carrier; never a genuine chain.
  if s.ip_race == "1" then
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
        if o.detour=="direct" and plain and not o.bind_interface and (o.routing_mark==nil or o.routing_mark==255) then
          o.detour=nil
          o.routing_mark=255
          o.tcp_concurrent=true
        elseif o.detour==nil and o.routing_mark==255 then
          o.tcp_concurrent=true
        else
          -- The core rejects tcp_concurrent for all real detours.
          o.tcp_concurrent=nil
        end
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
