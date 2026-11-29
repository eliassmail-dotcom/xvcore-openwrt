#!/usr/bin/env python3
"""Real JSON parsing through lua-cjson, substituting only the LuCI JSON binding."""
import copy,json,pathlib,subprocess,tempfile,os
checker=pathlib.Path("luci-app-xvcore/root/usr/libexec/xvcore-check-probe").resolve()
base={"inbounds":[{"type":"socks","tag":"socks-in","listen":"127.0.0.1","listen_port":49401}],
      "outbounds":[{"type":"vless","tag":"leaf","server":"example.org","server_port":443,"uuid":"11111111-1111-4111-8111-111111111111","detour":"direct","domain_resolver":{"server":"local"}},
                   {"type":"direct","tag":"direct","routing_mark":255}],
      "route":{"final":"leaf","rules":[{"action":"sniff","inbound":"socks-in"}],"default_domain_resolver":{"server":"local"}},
      "dns":{"servers":[{"type":"local","tag":"local"},{"type":"udp","tag":"direct","server":"192.0.2.53","server_port":53,"detour":"direct"}],"rules":[],"reverse_mapping":True}}
def altered(f):
    x=copy.deepcopy(base); f(x); return x
def custom(x):
    x["outbounds"][0]["domain_resolver"]["server"]="node_dns"
    x["dns"]["servers"].append({"type":"https","tag":"node_dns","server":"192.0.2.53","server_port":443,"path":"/dns-query","domain_resolver":"local","detour":"direct"})
    x["dns"]["rules"]=[{"action":"route","server":"node_dns","domain":"example.org"}]
valid_custom=altered(custom)
cases=[
("stock",base,True,49401),
("scoped-bootstrap",valid_custom,True,49401),
("empty-routes",altered(lambda x:x["route"].update(rules=[])),True,49401),
("wrong-port",base,False,49402),
("direct-bypass",altered(lambda x:x["route"]["rules"].append({"domain":["www.youtube.com"],"outbound":"direct"})),False,49401),
("explicit-direct",altered(lambda x:x["route"]["rules"].append({"action":"route","outbound":"direct"})),False,49401),
("logical-bypass",altered(lambda x:x["route"]["rules"].append({"type":"logical","mode":"and","rules":[{"domain":"www.youtube.com"}],"outbound":"direct"})),False,49401),
("route-options",altered(lambda x:x["route"]["rules"].append({"action":"route-options","override_address":"192.0.2.1"})),False,49401),
("resolve-dns",altered(lambda x:x["route"]["rules"].append({"action":"resolve","server":"local"})),False,49401),
("hijack-dns",altered(lambda x:x["route"]["rules"].append({"action":"hijack-dns"})),False,49401),
("sniff-with-outbound",altered(lambda x:x["route"]["rules"][0].update(outbound="direct")),False,49401),
("unexpected-sniff-scope",altered(lambda x:x["route"]["rules"][0].update(inbound="another")),False,49401),
("rule-set",altered(lambda x:x["route"].update(rule_set=[{"tag":"other"}])),False,49401),
("dns-default-direct",altered(lambda x:x["dns"].update(final="direct")),False,49401),
("dns-rule-target",altered(lambda x:x["dns"].update(rules=[{"action":"route","server":"local","domain":"www.youtube.com"}])),False,49401),
("dns-unknown-server",altered(lambda x:x["dns"]["servers"].append({"type":"local","tag":"unknown"})),False,49401),
("dns-resolver-unknown",altered(lambda x:x["outbounds"][0].update(domain_resolver={"server":"unknown"})),False,49401),
("dns-redirect-custom",altered(lambda x:(custom(x),x["dns"]["rules"][0].update(domain="www.youtube.com"))),False,49401),
("dns-custom-default",altered(lambda x:(custom(x),x["dns"].update(final="node_dns"))),False,49401),
("unmarked-direct",altered(lambda x:x["outbounds"][1].update(routing_mark=0)),False,49401),
("unexpected-outbound",altered(lambda x:x["outbounds"].append({"type":"block","tag":"block"})),False,49401),
("external-listener",altered(lambda x:x["inbounds"][0].update(listen="0.0.0.0")),False,49401),
("unexpected-endpoint",altered(lambda x:x.update(endpoints=[{"type":"wireguard"}])),False,49401),
("unexpected-root-lx",altered(lambda x:x.update(lx={"detour":{"strip":{}}})),False,49401),
("non-array-rules",altered(lambda x:x["route"].update(rules={"bad":{}})),False,49401),
]
with tempfile.TemporaryDirectory() as tmp:
    root=pathlib.Path(tmp); (root/"luci").mkdir()
    (root/"luci/jsonc.lua").write_text('return {parse=require("cjson").decode}\n')
    env=dict(os.environ,LUA_PATH=str(root/"?.lua")+";;")
    for name,value,expected,port in cases:
        f=root/"probe.json"; f.write_text(json.dumps(value))
        r=subprocess.run(["lua5.1",str(checker),str(f),str(port)],env=env,capture_output=True)
        assert r.returncode==(0 if expected else 1),(name,r.returncode,r.stderr)
        print(name,"PASS")
    f.write_text("{invalid")
    assert subprocess.run(["lua5.1",str(checker),str(f),"49401"],env=env).returncode==1
print(f"{len(cases)+1} probe regression tests passed")
