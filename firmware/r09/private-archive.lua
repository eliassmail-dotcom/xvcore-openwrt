-- R09 private archive v1: exact ordered names, bounded binary lengths, no tar extraction.
-- The shell wrapper supplies the trusted policy list and a newly created private root.
local mode, root, list = arg[1], arg[2], arg[3]
local MAX = 8 * 1024 * 1024
local function require_ok(ok) if not ok then error("invalid private archive", 0) end end
local function run()
  require_ok(mode == "pack" or mode == "unpack")
  local names = {}
  local policy = assert(io.open(list, "rb"))
  for p in policy:lines() do
    require_ok(p:match("^etc/[a-zA-Z0-9_./-]+$") and not p:find("..",1,true))
    names[#names+1] = p
  end
  policy:close()
  require_ok(#names == 30)
  local function line(f, max)
    local s = {}
    for i=1,max+1 do
      local c = f:read(1)
      require_ok(c ~= nil)
      if c == "\n" then return table.concat(s) end
      require_ok(i<=max and c:byte() >= 32 and c:byte() <= 126)
      s[#s+1]=c
    end
    error("invalid private archive",0)
  end
  local function hash_ok(h)
    return h and #h == 64 and h:match("^[0-9a-f]+$")
  end
  local function transfer(src, dst, size)
    while size > 0 do
      local n = math.min(size, 32768)
      local bytes = src:read(n)
      require_ok(bytes and #bytes == n)
      require_ok(dst:write(bytes))
      size = size - n
    end
  end
  local total = 0
  if mode == "pack" then
    local manifest = assert(io.open(root.."/SHA256SUMS","rb"))
    local records = {}
    for _,p in ipairs(names) do
      local hash, name = line(manifest,256):match("^([0-9a-f]+)  (.+)$")
      require_ok(hash_ok(hash) and name == p)
      local file = assert(io.open(root.."/"..p,"rb"))
      local size = assert(file:seek("end"))
      file:close()
      total=total+size
      require_ok(total<=MAX)
      records[#records+1]={p=p,hash=hash,size=size}
    end
    require_ok(manifest:read(1)==nil)
    manifest:close()
    require_ok(io.stdout:write("R09-PRIVATE-1\n"))
    for _,r in ipairs(records) do
      require_ok(io.stdout:write(r.p," ",tostring(r.size)," ",r.hash,"\n"))
      local file = assert(io.open(root.."/"..r.p,"rb"))
      transfer(file,io.stdout,r.size)
      require_ok(file:read(1)==nil)
      file:close()
      require_ok(io.stdout:write("\n"))
    end
    require_ok(io.stdout:write("END\n"))
    require_ok(io.stdout:flush())
  else
    require_ok(line(io.stdin,32)=="R09-PRIVATE-1")
    local manifest = assert(io.open(root.."/SHA256SUMS","wb"))
    for _,p in ipairs(names) do
      local name, len, hash = line(io.stdin,256):match("^([^ ]+) ([0-9]+) ([0-9a-f]+)$")
      require_ok(name == p and len and #len <= 7 and hash_ok(hash))
      local size=tonumber(len)
      require_ok(size and tostring(size)==len)
      total=total+size
      require_ok(total<=MAX)
      local file=assert(io.open(root.."/"..p,"wb"))
      transfer(io.stdin,file,size)
      require_ok(file:close())
      require_ok(io.stdin:read(1)=="\n")
      require_ok(manifest:write(hash,"  ",p,"\n"))
    end
    require_ok(line(io.stdin,8)=="END" and io.stdin:read(1)==nil)
    require_ok(manifest:close())
  end
end
-- Do not emit file content, supplied path names or underlying I/O errors.
local ok = pcall(run)
if not ok then io.stderr:write("R09 private archive rejected\n"); os.exit(1) end
