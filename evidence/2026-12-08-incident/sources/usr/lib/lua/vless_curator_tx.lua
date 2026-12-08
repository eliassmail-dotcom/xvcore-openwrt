-- Durable, compare-before-write transaction journal. Caller must hold the Curator flock.
local nixio = require "nixio"
local fs = require "nixio.fs"
local json = require "luci.jsonc"
local M = {}
local function parent(p) return assert(p:match("^(.*)/[^/]+$")) end
local function quote(s) return "'" .. s:gsub("'", "'\\''") .. "'" end
local function hash(path)
  local f = assert(io.popen("sha256sum " .. quote(path) .. " 2>/dev/null", "r"))
  local s = f:read("*a"); f:close()
  local h = s:match("^([0-9a-f]+)")
  assert(h and #h == 64, "cannot hash configuration")
  return h
end
local function syncdir(path)
  local f = assert(nixio.open(path, "r"), "cannot open parent directory")
  local ok = f:sync(false); f:close()
  assert(ok, "cannot sync parent directory")
end
local function writefile(path, data, durable)
  local f = assert(nixio.open(path, "w", "600"), "cannot open temporary file")
  local ok, err = pcall(function()
    local offset=0
    while offset<#data do
      local n=assert(f:write(data, offset), "write failed")
      assert(n>0, "short write"); offset=offset+n
    end
    if durable then assert(f:sync(false), "cannot sync file") end
  end)
  f:close()
  if not ok then fs.unlink(path); error(err) end
end
local function atomic(path, data)
  local tmp = path .. ".curator-tx.tmp." .. nixio.getpid()
  writefile(tmp, data, true)
  assert(fs.rename(tmp, path), "atomic rename failed")
  syncdir(parent(path))
end
function M.new(config, marker, pending)
  local obj = {config=config, marker=marker, pending=pending or function() return false end}
  local function load()
    local raw = fs.readfile(marker)
    assert(raw, "no pending transaction")
    local r = json.parse(raw)
    assert(type(r)=="table" and r.version==1 and type(r.before)=="string" and type(r.after)=="string"
      and type(r.before_hash)=="string" and #r.before_hash==64 and type(r.after_hash)=="string" and #r.after_hash==64,
      "invalid transaction journal")
    local tmp=marker..".verify."..nixio.getpid()
    local ok, err=pcall(function()
      writefile(tmp,r.before,false); assert(hash(tmp)==r.before_hash,"corrupted before snapshot")
      writefile(tmp,r.after,false); assert(hash(tmp)==r.after_hash,"corrupted after snapshot")
    end)
    fs.unlink(tmp); assert(ok,err)
    return r
  end
  local function clean_pending() assert(not obj.pending(), "external uncommitted UCI changes; recovery deferred") end
  function obj:prepare(before, after)
    assert(not fs.access(marker), "unfinished transaction already exists")
    clean_pending()
    local r = {version=1, created=os.time(), before=assert(fs.readfile(before)), after=assert(fs.readfile(after)), before_hash=hash(before), after_hash=hash(after)}
    assert(hash(config)==r.before_hash, "configuration changed before prepare")
    atomic(marker, assert(json.stringify(r)))
  end
  function obj:apply()
    local r=load(); clean_pending()
    assert(hash(config)==r.before_hash, "configuration changed before apply")
    atomic(config, r.after)
    assert(hash(config)==r.after_hash, "applied configuration hash mismatch")
  end
  function obj:recover()
    -- Validation alone does not commit a transaction. A crash before durable
    -- clear("committed") can restore the previous pool even if the new one was
    -- already healthy; the next normal cycle may select that new pool again.
    local r=load(); clean_pending()
    local current=hash(config)
    assert(current==r.before_hash or current==r.after_hash, "external configuration change; refusing overwrite")
    if current==r.after_hash and current~=r.before_hash then atomic(config, r.before) end
    assert(hash(config)==r.before_hash, "restored configuration hash mismatch")
    -- Keep the marker until the caller has restarted PassWall successfully.
  end
  function obj:clear(outcome)
    local r=load(); clean_pending()
    assert(outcome=="committed" or outcome=="rolled-back", "invalid outcome")
    local expected=outcome=="committed" and r.after_hash or r.before_hash
    assert(hash(config)==expected, "configuration changed before completion")
    assert(fs.unlink(marker), "cannot remove journal")
    syncdir(parent(marker))
  end
  return obj
end
M.atomic = atomic
function M.cleanup(config, marker)
  for _,path in ipairs({config,marker}) do
    local directory=parent(path)
    local basename=assert(path:match("([^/]+)$"))
    local prefixes={basename..".curator-tx.tmp."}
    if path==marker then prefixes[#prefixes+1]=basename..".verify." end
    local removed=false
    for name in fs.dir(directory) do
      for _,prefix in ipairs(prefixes) do
        if name:sub(1,#prefix)==prefix and name:sub(#prefix+1):match("^%d+$") then
          assert(fs.unlink(directory.."/"..name),"cannot remove interrupted temporary file")
          removed=true
        end
      end
    end
    if removed then syncdir(directory) end
  end
end
return M
