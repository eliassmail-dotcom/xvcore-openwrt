-- Shared preflight/UI checks, no writes or network.
local M={}
function M.has_reference(v)
  if type(v)=="table" then
    for _,x in pairs(v) do if M.has_reference(x) then return true end end
    return false
  end
  if type(v)~="string" then return false end
  for line in v:gmatch("[^\r\n]+") do
    if not line:match("^%s*#") then
      -- Deliberately conservative: any reference token in a rule is blocked.
      for word in line:lower():gmatch("[^%s,;]+") do
        if word:match("^geoip:") or word:match("^geosite:") or word:match("^ext:") or
           word:match("^rule%-set:") or word:match("^rs:") then return true end
      end
    end
  end
  return false
end
function M.check(sections,direct)
  local issues={}
  if type(sections)~="table" or #sections==0 or type(direct)~="string" then return {"UNREADABLE_INPUT"} end
  for _,s in ipairs(sections) do
    for _,field in ipairs({"ip_list","domain_list","source","direct_ip","direct_list","proxy_list","block_list"}) do
      if M.has_reference(s[field]) then issues[#issues+1]="RULE_REFERENCE:"..field end
    end
  end
  if M.has_reference(direct) then issues[#issues+1]="DIRECT_IP_REFERENCE" end
  table.sort(issues)
  return issues
end
return M
