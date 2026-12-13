local M=dofile(arg[1])
local function row(t,id,o) o[".type"]=t;o[".name"]=id;return o end
local function base()
 return {row("defaults","d",{input="REJECT"}),row("zone","lan",{name="lan",network={"lan"}}),
  row("zone","wan",{name="wan",network={"wan","wan6"},masq="1"}),
  row("forwarding","f",{src="lan",dest="wan"}),
  row("rule","stock",{name="Allow-DHCP-Renew",src="wan",proto="udp",dest_port="68",target="ACCEPT"})}
end
local function source()
 local s=base()
 s[3].network={"wan","wan6","wwan"};s[3].masq_dest={"!192.168.0.0/24"}
 s[#s+1]=row("forwarding","duplicate",{src="lan",dest="wan"})
 local function add(name,o)
  o.name=name;o.src="wan";o.src_ip="192.168.0.0/24";o.target="ACCEPT"
  s[#s+1]=row("rule","custom"..#s,o)
 end
 add("Allow-mDNS-from-Router1",{proto="udp",dest_port="5353",family="ipv4"})
 add("Allow-Router1-to-Router2-LAN",{proto="all",dest="lan",dest_ip="192.168.1.0/24"})
 add("Allow-Router1-to-OpenWrt-Admin",{proto="tcp",dest_port={"22","80","443"}})
 add("Allow-Router1-to-OpenWrt-Ping",{proto="icmp"})
 s[#s+1]=row("include","passwall2",{path="/tmp/ignored"})
 s[#s+1]=row("include","passwall2_server",{path="/tmp/ignored"})
 return s
end
local p=M.plan(base(),source());assert(#p.add==4 and #p.delete==0)
local b=base();b[3].network=p.network;b[3].masq_dest=p.masq_dest
for _,r in ipairs(p.add) do b[#b+1]=r end
b[#b+1]=row("forwarding","extra",{src="lan",dest="wan"})
p=M.plan(b,source());assert(#p.add==0 and #p.delete==1 and p.delete[1]=="extra")
local function rejects(change)
 local s=source();change(s);assert(not pcall(M.plan,base(),s))
end
rejects(function(s) s[3].network={"wan","wan6","wwan","guest"} end)
rejects(function(s) s[6].dest="guest" end)
rejects(function(s) s[7].src_ip="0.0.0.0/0" end)
rejects(function(s) s[8].dest_ip="0.0.0.0/0" end)
rejects(function(s) s[9].dest_port="22 80 443 8080" end)
rejects(function(s) s[10].proto="all" end)
rejects(function(s) s[#s+1]=s[7] end)
rejects(function(s) s[1].input="ACCEPT" end)
rejects(function(s) s[5].target="DROP" end)
rejects(function(s) s[#s+1]=row("include","other",{path="/tmp/foreign"}) end)
print("R09 firewall policy fixtures PASS")
