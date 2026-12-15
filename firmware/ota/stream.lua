-- Bounded streaming sink. No whole-image buffer or second tmpfs copy.
local function need(ok) if not ok then error("stream rejected",0) end end
local function memory()
 local f=assert(io.open("/proc/meminfo","r"))
 local mem
 for line in f:lines() do
  mem=line:match("^MemAvailable:%s+(%d+)%s+kB")
  if mem then break end
 end
 f:close()
 return tonumber(mem)
end
local function main()
 local limit=tonumber(arg[2]);need(limit and limit>=1 and limit<=33554432 and limit==math.floor(limit))
 local f=assert(io.open(arg[1],"wb"))
 local total=0
 while true do
  local s=io.stdin:read(32768)
  if not s then break end
  total=total+#s
  need(total<=limit)
  local mem=memory()
  need(mem and mem>=53248)
  assert(f:write(s))
 end
 need(total>0)
 assert(f:close())
end
if not pcall(main) then io.stderr:write("OTA stream rejected\n");os.exit(1) end
