-- Host adapter for real transaction module; actual file operations.
-- Only nixio/nixio.fs ABI is emulated. No transaction decisions here.
local M={}
local function q(s) return "'"..s:gsub("'","'\\''").."'" end
function M.getpid()
 local f=assert(io.open("/proc/self/stat","r")); local p=f:read("*n");f:close();return p
end
function M.open(path,mode,perm)
 local f
 if mode=="w" then
  f=io.open(path,"wb")
  if not f then return nil end
  assert(os.execute("chmod 600 "..q(path))==0)
 end
 if mode=="r" and not f then
  -- Directory fsync below opens the directory in the host adapter.
  if os.execute("test -e "..q(path))~=0 then return nil end
 end
 local obj={}
 function obj:write(data,offset)
  local chunk=data:sub(offset+1)
  if not f:write(chunk) then return nil end
  return #chunk
 end
 function obj:sync()
  if f then assert(f:flush()) end
  return os.execute("python3 -c "..q("import os,sys; f=os.open(sys.argv[1],os.O_RDONLY); os.fsync(f); os.close(f)").." "..q(path))==0
 end
 function obj:close() if f then return f:close() end return true end
 return obj
end
return M
