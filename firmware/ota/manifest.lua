-- Strict firmware manifest v1 parser for stock Lua 5.1. No network or execution.
local M={}
local fields={"schema","product","channel","status","release_id","release_seq","board","profile","target","bootloader","layout_id","source_builds","target_build","openwrt_release","restore_schema","core_sha256","image_key","image_bytes","image_sha256","source_commit","ci_run_id","artifact_id","evidence_sha256"}
local fixed={schema="1",product="xvcore-openwrt",board="xiaomi,mi-router-ax3000t",profile="xiaomi_mi-router-ax3000t",target="mediatek/filogic",bootloader="stock",layout_id="ax3000t-stock-nmbm-v1",restore_schema="1"}
local prefix="firmware/openwrt/ax3000t/stock/releases/"
local function need(ok) if not ok then error("invalid firmware metadata",0) end end
local function hex(s,n) return type(s)=="string" and #s==n and s:match("^[0-9a-f]+$")~=nil end
local function rel(s) return s and #s>=3 and #s<=7 and s:match("^R%d+$") end
local function build(s)
 local r,h=s:match("^(R%d+)%-([0-9a-f]+)$")
 return rel(r) and hex(h,40)
end
local function uint(s,limit)
 need(s and #s<=16 and s:match("^[1-9]%d*$"))
 local n=tonumber(s);need(n and n<=limit);return n
end
local function version(s)
 local a,b,c=s:match("^(%d+)%.(%d+)%.(%d+)$")
 return a and #a<=3 and #b<=3 and #c<=3
end
local alphabet="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local val={}
for i=1,#alphabet do val[alphabet:sub(i,i)]=i-1 end
local function unbase64(s)
 need(#s>0 and #s%4==0)
 local out={}
 for i=1,#s,4 do
  local a,b,c,d=s:sub(i,i),s:sub(i+1,i+1),s:sub(i+2,i+2),s:sub(i+3,i+3)
  a,b=val[a],val[b];need(a and b)
  local last=i+3==#s
  if c=="=" then
   need(last and d=="=" and b%16==0)
   out[#out+1]=string.char(a*4+math.floor(b/16))
  elseif d=="=" then
   c=val[c];need(last and c and c%4==0)
   out[#out+1]=string.char(a*4+math.floor(b/16),(b%16)*16+math.floor(c/4))
  else
   c,d=val[c],val[d];need(c and d)
   out[#out+1]=string.char(a*4+math.floor(b/16),(b%16)*16+math.floor(c/4),(c%4)*64+d)
  end
 end
 return table.concat(out)
end
function M.envelope(raw)
 need(#raw>0 and #raw<=8192)
 local m,s=raw:match('^{"manifest_b64":"([A-Za-z0-9+/=]+)","signature_b64":"([A-Za-z0-9+/=]+)"}\n$')
 need(m and s)
 m,s=unbase64(m),unbase64(s)
 need(#m>0 and #m<=4096 and #s>0 and #s<=512)
 return m,s
end
function M.parse(raw,production)
 need(#raw>0 and #raw<=4096 and raw:sub(-1)=="\n")
 local m,i={},0
 for line in raw:gmatch("([^\n]*)\n") do
  i=i+1
  local k,v=line:match("^([a-z0-9_]+)=(.+)$")
  need(k and k==fields[i] and #v<=1024 and not v:find("[^!-~]"))
  m[k]=v
 end
 need(i==#fields)
 for k,v in pairs(fixed) do need(m[k]==v) end
 need((m.channel=="test" and m.status=="candidate") or (m.channel=="production" and m.status=="approved"))
 if production then need(m.channel=="production" and m.status=="approved") end
 need(rel(m.release_id));uint(m.release_seq,2147483647)
 need(build(m.target_build) and m.target_build==m.release_id.."-"..m.source_commit)
 need(version(m.openwrt_release))
 for _,k in ipairs({"core_sha256","image_sha256","evidence_sha256"}) do need(hex(m[k],64)) end
 need(hex(m.source_commit,40))
 local list,seen={},{}
 for s in m.source_builds:gmatch("[^,]+") do
  need(build(s) and not seen[s] and s~=m.target_build)
  seen[s]=true;list[#list+1]=s
 end
 need(#list>=1 and #list<=8 and table.concat(list,",")==m.source_builds)
 need(m.image_key==prefix..m.release_id.."-"..m.release_seq.."-"..m.image_sha256.."/sysupgrade.bin")
 uint(m.image_bytes,33554432);uint(m.ci_run_id,9007199254740991);uint(m.artifact_id,9007199254740991)
 return m
end
function M.compat(m,installed)
 need(installed.board==m.board and installed.profile==m.profile and installed.target==m.target and installed.bootloader==m.bootloader and installed.layout_id==m.layout_id and installed.restore_schema==m.restore_schema)
 -- R09 contract currently supports only 25.12.6 -> 25.12.6.
 need(installed.openwrt_release=="25.12.6" and m.openwrt_release=="25.12.6")
 need(build(installed.build))
 if installed.build==m.target_build then return "installed" end
 for s in m.source_builds:gmatch("[^,]+") do if s==installed.build then return "update" end end
 need(false)
end
function M.layout(raw)
 -- Accepted stock AX3000T geometry; not inferred from a manifest label.
 local kernel,ubi=0,0
 for line in raw:gmatch("[^\n]+") do
  local id,size,erase,name=line:match('^(mtd%d+):%s+([0-9a-fA-F]+)%s+([0-9a-fA-F]+)%s+"([^"]+)"$')
  if name=="ubi_kernel" then
   need(id=="mtd8" and tonumber(size,16)==35651584 and tonumber(erase,16)==131072);kernel=kernel+1
  elseif name=="ubi" then
   need(id=="mtd9" and tonumber(size,16)==81788928 and tonumber(erase,16)==131072);ubi=ubi+1
  end
 end
 need(kernel==1 and ubi==1)
 return "ax3000t-stock-nmbm-v1"
end
return M
