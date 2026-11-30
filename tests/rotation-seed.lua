local m=dofile("passwall2/xvcore_rotation.lua")
local function run(p,f,values,threshold,strategy,expected,kind,count)
 local calls={}
 local got,why=m.choose(p,f,function(id)
  calls[#calls+1]=id
  local v=values[id]
  if v then return unpack(v) end
 end,threshold,strategy)
 assert(got==expected and why==kind and #calls==count,tostring(got).."/"..tostring(why))
end
run({"a","b"},{"c"},{a={"ok",10,1},b={"ok",45,1}},30,"youtube_fast_else_all_fast","b","verified",2)
run({"a"},{"b"},{a={"unavailable",0,0},b={"ok",45,1}},30,"youtube_fast_else_all_fast","b","verified",2)
run({"a"},{"b"},{a={"partial",50,1},b={"ok",20,1}},30,"youtube_fast_else_all_fast","a","availability",2)
run({"a"},{"b"},{a={"speed_unknown",0,1}},30,"youtube_any","a","verified",1)
run({"a"},{"b"},{a={"unavailable",0,0},b={"unavailable",0,0}},30,"youtube_fast_else_all_fast",nil,"unavailable",2)
run({"a"},{"b"},{a={"partial",20,1}},30,"youtube_fast_else_all_fast",nil,"diagnostic",2)
run({}, {},{},30,"youtube_fast_else_all_fast",nil,"unavailable",0)
print("7 seed policy cases passed")
