-- Read-only, conservative preflight. No config values, addresses, or secrets printed.
-- Run with the ORIGINAL package/geoview still installed. A pass is necessary,
-- not sufficient: actual generated routes, opkg simulation and rollback required.
local M={}
local function geo(v)
 if type(v)=="table" then for _,x in pairs(v) do if geo(x) then return true end end;return false end
 if type(v)~="string" then return false end
 for line in v:gmatch("[^\r\n]+") do
  line=line:gsub("#.*","")
  if line:lower():find("geoip:",1,true) or line:lower():find("geosite:",1,true) then return true end
 end
 return false
end
function M.check(sections,direct)
 local issues={}
 local function issue(code) issues[code]=true end
 if type(sections)~="table" or #sections==0 or type(direct)~="string" then
  return {"UNREADABLE_INPUT"}
 end
 if geo(direct) then issue("DIRECT_IP_GEO_REFERENCE") end
 local rules={}
 for _,s in ipairs(sections) do
  if s[".type"]=="shunt_rules" then rules[#rules+1]=s end
 end
 for _,s in ipairs(sections) do
  if s.protocol=="_shunt" then
   -- Stock firewall disables *all* preloading when geoview disappears,
   -- including static IPs. Block even dormant shunts conservatively.
   if tostring(s.enable_geoview_ip or "0")=="1" then issue("SHUNT_PRELOAD_ENABLED") end
   for _,r in ipairs(rules) do
    local assigned=s[r[".name"] or ""]
    if (s.shunt_group or ""):lower()==(r.group or ""):lower() and
        assigned~=nil and assigned~="" and assigned~="_close" then
     -- A future switch to xv. Core still needs conversion of GeoIP/GeoSite
     -- to SRS. No assumption that unused SRS cache survives reboot.
     if geo(r.ip_list) or geo(r.domain_list) then issue("MAPPED_SHUNT_GEO_REFERENCE") end
    end
   end
  end
 end
 local out={}
 for k in pairs(issues) do out[#out+1]=k end
 table.sort(out)
 return out
end
return M
