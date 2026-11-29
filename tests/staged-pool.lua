-- Synthetic UCI cursor; the test cannot write a router configuration.
package.preload["luci.passwall2.xvcore_compat"]=function()return dofile("passwall2/xvcore_compat.lua")end
package.preload["luci.passwall2.xvcore"]=function()return dofile("passwall2/xvcore.lua")end
package.preload["luci.passwall2.api"]=function()return {base64Decode=function(x)return x end}end
package.preload["luci.jsonc"]=function()return {parse=function()return {}end}end
package.preload["vless_curator_policy"]=function()return {exclusions=function()return {}end,excluded=function()return false end}end
package.preload["nixio.fs"]=function()return {lstat=function(p)return {type=p:match("/etc/config/") and "reg" or "dir"}end}end
local data,writes,commits
local function copy(t) if type(t)~="table" then return t end;local x={};for k,v in pairs(t)do x[k]=copy(v)end;return x end
local function leaf(id,t,tr,group)
 return {[".name"]=id,[".type"]="nodes",type=t,protocol="vless",group=group,remarks="YouTube "..id,address="example.org",port="443",uuid="11111111-1111-4111-8111-111111111111",transport=tr}
end
local function reset()
 writes=0;commits=0
 data={passwall2={pool={[".name"]="pool",[".type"]="nodes",type="Xray",protocol="_balancing",balancing_node={"keep","bad"},fallback_node="keep",probeUrl="https://example.org/generate_204",useCustomProbeUrl="1",probeInterval="5m"},
 keep=leaf("keep","Xray","raw","test"),xh=leaf("xh","Xray","xhttp","test"),bad=leaf("bad","Xray","mkcp","test"),other=leaf("other","Xray","raw","other"),
 subscription={[".name"]="subscription",[".type"]="subscribe_list",remark="test",vless_type="xray",md5="old"},
 route={[".name"]="route",[".type"]="nodes",protocol="_shunt",some_rule="pool"},
 global_app={[".name"]="global_app",[".type"]="global_app"}},
 ["vless-node-curator"]={main={node_group="test",pool_section="pool"}},xvcore={transport={enabled="0",ip_race="1",finalmask="1"}}}
end
package.preload["uci"]=function()return {cursor=function(conf,delta)
 assert(conf=="/tmp/xvcore-stage-test/etc/config" and delta=="/tmp/xvcore-stage-test/uci-delta")
 return {get=function(_,c,s,o)return data[c][s] and data[c][s][o]end,get_all=function(_,c,s)return copy(data[c][s])end,
 foreach=function(_,c,t,fn)for _,s in pairs(data[c])do if not t or s[".type"]==t then fn(copy(s))end end;return true end,
 set=function(_,c,s,o,v)writes=writes+1;data[c][s][o]=copy(v);return true end,
 delete=function(_,c,s,o)writes=writes+1;data[c][s][o]=nil;return true end,
 commit=function(_,c)commits=commits+1;return true end}
end}end
local function run(mode,...)
 _G.arg={mode,"/tmp/xvcore-stage-test",...}
 return pcall(dofile,"scripts/prepare-pool.lua")
end
reset();assert(run("plan"));assert(writes==0 and commits==0)
reset();assert(run("stage"));assert(data.passwall2.keep.type=="sing-box" and data.passwall2.keep.transport=="tcp")
assert(data.passwall2.xh.type=="sing-box" and data.passwall2.bad.type=="Xray" and data.passwall2.other.type=="Xray")
assert(data.passwall2.pool.protocol=="_urltest" and data.passwall2.pool.type=="sing-box" and #data.passwall2.pool.urltest_node==1 and data.passwall2.pool.urltest_node[1]=="keep")
assert(data.passwall2.route.some_rule=="pool" and data.passwall2.subscription.vless_type=="sing-box" and data.passwall2.subscription.md5==nil)
assert(data.passwall2.global_app.sing_box_file=="/usr/bin/xvcore" and data.xvcore.transport.enabled=="1" and commits==2)
assert(data.passwall2.pool.urltest_interval=="5m" and data.passwall2.pool.urltest_url=="https://example.org/generate_204")
reset();assert(run("stage","xh"));assert(data.passwall2.pool.urltest_node[1]=="xh")
reset();data.passwall2.route.some_rule="keep";assert(not run("stage") and writes==0)
reset();assert(not run("stage","bad") and writes==0)
reset();data.passwall2.pool.balancing_node={"bad"};assert(not run("stage") and writes==0)
reset();data.passwall2.pool.balancing_node={"bad"};assert(run("plan") and writes==0 and commits==0)
print("7 staging scenarios passed: plan, stable IDs, explicit seed, external reference, rejected candidate, empty pool")
