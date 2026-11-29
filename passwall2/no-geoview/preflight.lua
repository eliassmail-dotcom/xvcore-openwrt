-- Run: lua preflight.lua [offline-config-directory] [direct_ip-file]
-- Default live mode is strictly read-only. Exit 2 on a blocker.
local base=arg[0]:match("^(.*)/") or "."
local ok,issues=pcall(function()
 local check=dofile(base.."/check.lua")
 local uci=require("luci.model.uci").cursor(arg[1] or "/etc/config")
 local sections={}
 local success=uci:foreach("passwall2",nil,function(s) sections[#sections+1]=s end)
 if success==false then error("uci") end
 local f=assert(io.open(arg[2] or "/usr/share/passwall2/direct_ip","r"))
 local direct=f:read("*a");f:close()
 return check.check(sections,direct)
end)
if not ok then print("BLOCK: UNREADABLE_INPUT");os.exit(2) end
for _,code in ipairs(issues) do print("BLOCK: "..code) end
if #issues>0 then os.exit(2) end
print("PASS: static preflight only; rule comparison and package dry-run still required")
