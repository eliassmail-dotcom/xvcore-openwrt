local M={}
local function q(s) return "'"..s:gsub("'","'\\''").."'" end
function M.readfile(path)
 local f=io.open(path,"rb");if not f then return nil end
 local r=f:read("*a");f:close();return r
end
function M.access(path) return os.execute("test -e "..q(path))==0 end
function M.rename(a,b)
 local ok,err=os.rename(a,b)
 if ok and b==os.getenv("T").."/config" and os.getenv("R07_CRASH_AFTER_CONFIG_RENAME")=="1" then os.exit(97) end
 return ok,err
end
function M.unlink(p) return os.remove(p) end
function M.dir(p)
 local f=assert(io.popen("ls -1a "..q(p),"r"))
 local names={};for n in f:lines() do names[#names+1]=n end;f:close()
 local i=0;return function() i=i+1;return names[i] end
end
return M
