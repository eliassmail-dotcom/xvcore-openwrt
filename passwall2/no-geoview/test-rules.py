#!/usr/bin/env python3
"""Run stock gen_shunt_list functions with fake UCI and firewall commands.
No root, no real firewall, no actual subscriptions or rules are used.
"""
import pathlib,subprocess,sys
root=pathlib.Path(sys.argv[1])
for backend in ["nftables","iptables"]:
    source=(root/"root/usr/share/passwall2"/(backend+".sh")).read_text()
    start=source.index("gen_shunt_list() {")
    end=source.index("\n}\n",start)+3
    fn=source[start:end]
    mock=r'''
CONFIG=passwall2
config_n_get() {
 case "$1:$2" in
  node:protocol) echo _shunt;;
  node:enable_geoview_ip) echo "$FLAG";;
  node:default_node) echo _direct;;
  node:rule) echo _direct;;
  rule:ip_list) printf '%s\n' "$IPLIST";;
 esac
}
first_type() { [ "$HAS_GEO" = 1 ] && echo /usr/bin/geoview; }
uci() { echo 'passwall2.rule=shunt_rules'; }
get_cache_var() { :; }
set_cache_var() { :; }
gen_nftset() { echo "set:$1"; }
insert_nftset() { sed "s/^/element:$1:/"; }
ipset() { case "$*" in *create*) echo "set:$*";; *) cat;; esac; }
get_geoip() { [ "$2" = ipv4 ] && echo 198.51.100.0/24; }
'''
    def run(flag,has_geo,ips):
        env={"PATH":"/usr/bin:/bin","FLAG":str(flag),"HAS_GEO":str(has_geo),"IPLIST":ips}
        return subprocess.check_output(["bash","-c",mock+"\n"+fn+"\ngen_shunt_list node list4 list6\nprintf 'routes:%s|%s\\n' \"$list4\" \"$list6\""],env=env,text=True)
    a,b=run(0,1,"192.0.2.0/24"),run(0,0,"192.0.2.0/24")
    assert a==b,(backend,a,b)
    a,b=run(1,1,"192.0.2.0/24"),run(1,0,"192.0.2.0/24")
    assert a!=b and "192.0.2.0/24" in a and "192.0.2.0/24" not in b,(backend,a,b)
    a,b=run(1,1,"geoip:cn"),run(1,0,"geoip:cn")
    assert a!=b and "198.51.100.0/24" in a and "198.51.100.0/24" not in b,(backend,a,b)
    print(backend+": static flag=0 unchanged; flag=1 loses static preload and GeoIP expansion")
