#!/usr/bin/env python3
"""Create the no-geoview source variant. Never edit the router or its UCI."""
import argparse, pathlib, subprocess, re
p=argparse.ArgumentParser()
p.add_argument("upstream",type=pathlib.Path)
a=p.parse_args()
root=a.upstream.resolve()
if root==pathlib.Path("/"): raise SystemExit("Refusing live root")
pin="8900ebcb1daeffce1aabe069b6b5af96901e5ffc"
if subprocess.check_output(["git","-C",str(root),"rev-parse","HEAD"],text=True).strip()!=pin:
    raise SystemExit("Unexpected official source commit")
base=root/"luci-app-passwall2"
edits={}
def one(s,old,new):
    if s.count(old)!=1: raise SystemExit("Unexpected source context: "+old[:80])
    return s.replace(old,new,1)
def regex(s,pattern,repl):
    s,n=re.subn(pattern,repl,s,count=0,flags=re.M|re.S)
    if n!=1: raise SystemExit("Unexpected source context: "+pattern[:80])
    return s
def edit(rel,fn):
    path=base/rel
    edits[path]=fn(path.read_text())
def make(s):
    s=one(s,"+geoview +v2ray-geoip +v2ray-geosite","+v2ray-geoip +v2ray-geosite")
    return one(s,"PKG_RELEASE:=1\n","PKG_RELEASE:=2\n")
def controller(s):
    s=regex(s,r'\tif api\.finded_com\("geoview"\) then\n\t\tentry\([^\n]*"geoview"[^\n]*\n\tend\n',"")
    s=regex(s,r'\t--\[\[geoview\]\]\n\tentry\([^\n]*"geo_view"[^\n]*\n\n',"")
    return regex(s,r'^function geo_view\(\)\n.*?(?=^function subscribe_del_node\(\))',"")
def shunt(s):
    return regex(s,r'^if api\.is_finded\("geoview"\) then\n.*?\nend\n\n(?=shunt_group = add_option)',"")
edit("Makefile",make)
edit("luasrc/controller/passwall2.lua",controller)
edit("luasrc/model/cbi/passwall2/client/include/shunt_options.lua",shunt)
# Retain the component registry entry for optional runtime callers; only hide
# its path/update controls (the UI iterates com.order).
edit("luasrc/passwall2/com.lua",lambda s:one(s,'\t"geoview",\n',""))
deleted=[base/"luasrc/model/cbi/passwall2/client/geoview.lua",base/"luasrc/view/passwall2/rule/geoview.htm"]
for path in deleted:
    if not path.is_file(): raise SystemExit("Missing Geo View page "+str(path))
# All contexts validated before writing.
for path,s in edits.items(): path.write_text(s)
for path in deleted: path.unlink()
print("No-geoview candidate source prepared; runtime and UCI unchanged")
