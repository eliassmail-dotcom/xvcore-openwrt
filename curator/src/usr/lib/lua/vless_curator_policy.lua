-- Shared selection policy for the CLI worker and LuCI (Lua 5.1 / OpenWrt).
local M = {}
M.defaults = {"Россия", "выбор", "остал", "список", "списки", "трафик", "резерв"}
local upper = {"А","Б","В","Г","Д","Е","Ё","Ж","З","И","Й","К","Л","М","Н","О","П","Р","С","Т","У","Ф","Х","Ц","Ч","Ш","Щ","Ъ","Ы","Ь","Э","Ю","Я"}
local lower = {"а","б","в","г","д","е","ё","ж","з","и","й","к","л","м","н","о","п","р","с","т","у","ф","х","ц","ч","ш","щ","ъ","ы","ь","э","ю","я"}
function M.lower(s)
  s = tostring(s or ""):lower()
  for i, c in ipairs(upper) do s = s:gsub(c, lower[i]) end
  return s
end
function M.exclusions(uci)
  local list = uci:get("vless-node-curator", "main", "exclude_substrings")
  if type(list) == "string" then list = {list} end
  if type(list) == "table" then return list end
  -- Migration compatibility only. An explicitly configured empty list is allowed.
  if uci:get("vless-node-curator", "main", "policy_version") == "2" then return {} end
  return M.defaults
end
function M.excluded(remark, list)
  remark = M.lower(remark)
  for _, value in ipairs(list or M.defaults) do
    value = M.lower(value):match("^%s*(.-)%s*$")
    if value ~= "" and remark:find(value, 1, true) then return true end
  end
  return false
end
function M.primary(remark, match)
  return M.lower(remark):find(M.lower(match or "YouTube"), 1, true) ~= nil
end
function M.backend_ok(uci, n)
 if not n then return false end
 local pool=uci:get("vless-node-curator", "main", "pool_section") or "youtube_leastload"
 local proto=uci:get("passwall2",pool,"protocol")
 local backend=uci:get("passwall2",pool,"type")
 if proto=="_balancing" and (backend=="Xray" or backend=="xray") then
  return n.type=="Xray" or n.type=="xray"
 end
 if proto~="_urltest" or backend~="sing-box" or n.type~="sing-box" then return false end
 local ok,result=pcall(function()
  local api=require "luci.passwall2.api"
  local xv=require "luci.passwall2.xvcore"
  local compat=require "luci.passwall2.xvcore_compat"
  local settings=xv.settings(api)
  if not settings then return false end
  local function decode(v) return require("luci.jsonc").parse(api.base64Decode(v)) end
  return xv.validate(n,settings,decode)
 end)
 return ok and result==true
end
function M.candidates(uci, scope)
  local group = uci:get("vless-node-curator", "main", "node_group") or "Nodes"
  local match = uci:get("vless-node-curator", "main", "name_match") or "YouTube"
  local excludes, out = M.exclusions(uci), {}
  uci:foreach("passwall2", "nodes", function(s)
    local primary = M.primary(s.remarks, match)
    if s.protocol == "vless" and s.group == group and M.backend_ok(uci, s) and not M.excluded(s.remarks, excludes)
       and (scope == "all" or (scope == "primary" and primary) or (scope == "fallback" and not primary)) then
      out[#out + 1] = {id=s[".name"], remark=(s.remarks or "Без названия"):gsub("[|\r\n\t]", " ")}
    end
  end)
  table.sort(out, function(a,b) return a.id < b.id end)
  return out
end
return M
