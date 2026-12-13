#!/usr/bin/env python3
"""Overlay exact service entry-point gates onto actual package-produced files."""
import pathlib,re,sys
G="/usr/libexec/xvcore-r09/startup-gate"
SPEC={
 "etc/init.d/mdns-repeater":("mdns-repeater",["start_service"]),
 "etc/init.d/uhttpd":("uhttpd",["start_service"]),
 "etc/init.d/vless-node-curator":("vless-node-curator",["start_service"]),
 "etc/init.d/passwall2":("passwall2",["boot_func","start","restart"]),
 "etc/init.d/passwall2_server":("passwall2_server",["boot_func","start"]),
 "usr/share/passwall2/app.sh":("passwall2",["start"]),
 "etc/hotplug.d/iface/98-passwall2":("passwall2",[]),
 "etc/hotplug.d/ntp/30-passwall2-resync":("passwall2",[]),
}
def patch(path,src):
    svc,funcs=SPEC[path]
    if G in src: raise ValueError("unexpected preexisting gate")
    if not funcs:
        first,tail=src.split("\n",1)
        if not first.startswith("#!"): raise ValueError("missing shebang")
        return first+"\n"+G+" "+svc+" || exit 0\n"+tail
    for name in funcs:
        pattern=r"(?m)^"+re.escape(name)+r"\(\)[ \t]*\{[ \t]*\n"
        matches=list(re.finditer(pattern,src))
        if len(matches)!=1: raise ValueError("unexpected start function context: "+path+" "+name)
        end=matches[0].end()
        src=src[:end]+"\t"+G+" "+svc+" || return 0\n"+src[end:]
    return src
if __name__=="__main__":
    src,dst=map(pathlib.Path,sys.argv[1:3])
    for path in SPEC:
        original=(src/path).read_text()
        result=patch(path,original)
        p=dst/path;p.parent.mkdir(parents=True,exist_ok=True)
        p.write_text(result);p.chmod(0o755)
