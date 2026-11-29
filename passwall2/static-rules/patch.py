#!/usr/bin/env python3
"""Patch official PassWall source for explicit-address rules only. Offline."""
import argparse,pathlib,subprocess,re
p=argparse.ArgumentParser()
p.add_argument("upstream",type=pathlib.Path)
a=p.parse_args()
root=a.upstream.resolve()
if root==pathlib.Path("/") or subprocess.check_output(["git","-C",str(root),"rev-parse","HEAD"],text=True).strip()!="8900ebcb1daeffce1aabe069b6b5af96901e5ffc":
    raise SystemExit("Unexpected source tree")
base=root/"luci-app-passwall2"
edits={}
def one(s,old,new):
    if s.count(old)!=1: raise SystemExit("Context mismatch: "+old[:90])
    return s.replace(old,new,1)
def sub(s,pat,repl):
    s,n=re.subn(pat,repl,s,flags=re.M|re.S)
    if n!=1: raise SystemExit("Context mismatch: "+pat[:90])
    return s
def edit(path,fn):
    f=base/path
    edits[f]=fn(f.read_text())
def make(s):
    return one(one(s,"+geoview +v2ray-geoip +v2ray-geosite","+geoview"),"PKG_RELEASE:=1\n","PKG_RELEASE:=2\n")
def controller(s):
    s=sub(s,r'\tif api\.finded_com\("geoview"\) then\n\t\tentry\([^\n]*"geoview"[^\n]*\n\tend\n',"")
    s=sub(s,r'\t--\[\[geoview\]\]\n\tentry\([^\n]*"geo_view"[^\n]*\n\n',"")
    # Remove the data-management RPC endpoints, keep rule editor endpoints.
    for name in ["update_rules","rollback_rules"]:
        s=sub(s,r'^\tentry\([^\n]*call\("'+name+r'"\)[^\n]*\n',"")
    return s
def rule(s):
    s=sub(s,r'^-- \[\[ Rule Settings \]\]--\n.*?(?=if true then\n\tm:appendTemplate\("/rule/shunt_rule_list"\))',"-- Static rules: retain the existing rule list and editor.\n")
    return s
def shunt(s):
    s=one(s,'translate("Enable GeoIP Data Parsing")','translate("Preload static IP addresses")')
    return one(s,'translate("Analyzes and preloads GeoIP data to enhance the shunt performance.")','translate("Preloads explicit IP addresses and CIDR ranges. Keep the existing setting to preserve routing behavior.")')
def editor(s):
    s=one(s,'local datatypes = api.datatypes','local datatypes = api.datatypes\nlocal static = require "luci.passwall2.static_rules"')
    s=one(s,'\t\tif flag == false and v:find("geoip:") and v:find("geoip:") == 1 then\n\t\t\tflag = true\n\t\tend\n','')
    s=one(s,'\tlocal hosts= {}','\tif static.has_reference(value) then return nil, translate("Only explicit domains are supported.") end\n\tlocal hosts= {}')
    s=one(s,'\tlocal ipmasks= {}','\tif static.has_reference(value) then return nil, translate("Only explicit IP addresses and CIDR ranges are supported.") end\n\tlocal ipmasks= {}')
    # Keep stock syntax checking; remove examples for unsupported sources.
    s=one(s,'.. "</li><li>" .. translate("GeoIP") .. ": geoip:private"\n','')
    s=sub(s,r'^.. "<li>" \.\. translate\("Pre-defined domain list:.*?\n',"")
    s=sub(s,r'^.. "<li>" \.\. translate\("GeoIP: such as.*?\n',"")
    s,n=re.subn(r'^\.\. "<li>"\n\t\.\. translate\("Sing-Box rule-set:.*?^\.\. "</li>"\n',"",s,flags=re.M|re.S)
    if n!=2: raise SystemExit("Rule-set help mismatch")
    return s
edit("Makefile",make)
edit("luasrc/controller/passwall2.lua",controller)
edit("luasrc/model/cbi/passwall2/client/rule.lua",rule)
edit("luasrc/model/cbi/passwall2/client/include/shunt_options.lua",shunt)
edit("luasrc/model/cbi/passwall2/client/shunt_rules.lua",editor)
# All updater invocations, including stale cron/manual calls, become harmless.
# No UCI migration or file deletion is performed by the package code.
edit("root/usr/share/passwall2/rule_update.lua",lambda s: '#!/usr/bin/lua\n-- Static rules variant: no automatic or manual geodata downloads.\nreturn\n')
helper=pathlib.Path(__file__).resolve().parent/"static_rules.lua"
edits[base/"luasrc/passwall2/static_rules.lua"]=helper.read_text()
for f,s in edits.items(): f.write_text(s)
print("Static-only source variant prepared; firewall and route generators untouched")
