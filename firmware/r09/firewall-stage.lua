-- Only operates on isolated staging config directories supplied by stage-config.
local function main()
 local stage,mod=arg[1],arg[2]
 local uci=require("uci")
 local policy=dofile(mod)
 local function read(dir,delta)
  local c=uci.cursor(dir,delta)
  assert(c:set_conf2dir(dir))
  assert(c:load("firewall"))
  local rows={}
  assert(c:foreach("firewall",nil,function(s) rows[#rows+1]=s end))
  return c,rows
 end
 local dest,base=read(stage.."/etc/config",stage.."/delta")
 local _,source=read(stage.."/source",stage.."/source-delta")
 local p=policy.plan(base,source)
 assert(dest:set("firewall",p.zone,"network",p.network))
 assert(dest:set("firewall",p.zone,"masq_dest",p.masq_dest))
 for _,id in ipairs(p.delete) do assert(dest:delete("firewall",id)) end
 for _,s in ipairs(p.add) do
  local id=s.name:gsub("[^a-zA-Z0-9_]","_"):lower()
  assert(not dest:get("firewall",id))
  assert(dest:set("firewall",id,"rule"))
  for k,v in pairs(s) do if k:sub(1,1)~="." then assert(dest:set("firewall",id,k,v)) end end
 end
 assert(dest:commit("firewall"))
 local _,again=read(stage.."/etc/config",stage.."/delta")
 local check=policy.plan(again,source)
 assert(#check.add==0 and #check.delete==0)
end
if not pcall(main) then io.stderr:write("R09 firewall staging conflict\n");os.exit(1) end
print("R09 firewall staging PASS")
