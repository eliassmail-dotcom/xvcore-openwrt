-- Bounded command-line adapter. Never parses fields until caller verified signature.
local function read(path,max)
 local f=assert(io.open(path,"rb"));local s=f:read(max+1);f:close()
 assert(s and #s<=max);return s
end
local function write(path,s)
 local f=assert(io.open(path,"wb"));assert(f:write(s));assert(f:close())
end
local function main()
 local m=dofile(arg[1])
 if arg[2]=="envelope" then
  local a,b=m.envelope(read(arg[3],8192))
  write(arg[4].."/manifest",a);write(arg[4].."/signature",b)
 elseif arg[2]=="validate" then
  m.parse(read(arg[3],4096),arg[4]=="production")
 elseif arg[2]=="compatible" then
  local x=m.parse(read(arg[3],4096),true)
  local installed={board=arg[4],profile=arg[5],target=arg[6],bootloader=arg[7],layout_id=m.layout(read(arg[8],16384)),restore_schema=arg[9],openwrt_release=arg[10],build=arg[11]}
  local action=m.compat(x,installed)
  -- Fixed output grammar for shell, never source/eval.
  print(action)
  print(x.release_seq)
  print(x.image_bytes)
  print(x.image_sha256)
  print(x.image_key)
  print(x.target_build)
 else error("invalid operation",0) end
end
if not pcall(main) then io.stderr:write("R09 OTA metadata rejected\n");os.exit(1) end
