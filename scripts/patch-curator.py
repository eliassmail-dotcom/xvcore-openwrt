#!/usr/bin/env python3
"""Adapt a staging copy of Curator v2.6.2, retaining ranking and speed code."""
import argparse, pathlib, re
p=argparse.ArgumentParser()
p.add_argument("root",type=pathlib.Path,help="offline root containing installed files; never the live root")
a=p.parse_args()
root=a.root.resolve()
if root==pathlib.Path("/"): raise SystemExit("Refusing live root")
def edit(name, transform):
    path=root/name
    text=path.read_text()
    new=transform(text)
    if new==text: raise SystemExit("No change: "+name)
    return path,new
def once(s, old, new):
    if s.count(old)!=1: raise SystemExit("Curator context mismatch: "+old[:100])
    return s.replace(old,new,1)
def worker(s):
    if "VLESS Node Curator v2.6.2:" not in s: raise SystemExit("Unsupported Curator version")
    if "xvcore_pool_field()" in s: raise SystemExit("Already patched")
    helper=r'''
# Select the existing PassWall backend; do not change ranking or policy.
xvcore_pool_field() {
  case "$(uci -q get "passwall2.$1.protocol")" in
    _urltest) printf '%s' urltest_node;;
    _balancing) printf '%s' balancing_node;;
    *) return 1;;
  esac
}
xvcore_pool_members() {
  local field
  field=$(xvcore_pool_field "$1") || return 1
  uci -q get "passwall2.$1.$field"
}
xvcore_test_pid() {
  local p
  p=$(netstat -nlpt 2>/dev/null | awk -v port="127.0.0.1:$1" '$4==port && $7~/^[0-9]+\/(xray|sing-box|xvcore)$/ {split($7,a,"/");print a[1];exit}')
  [ -n "$p" ] && tr '\0' ' ' <"/proc/$p/cmdline" 2>/dev/null | grep -Fq -- "$TEST_CFG" || return 1
  printf '%s' "$p"
}
xvcore_test_mark() {
  case "$(uci -q get "passwall2.$1.type")" in
    Xray|xray) jsonfilter -q -i "$TEST_CFG" -e '@.outbounds[*].streamSettings.sockopt.mark' 2>/dev/null | grep -qx 255;;
    sing-box) lua /usr/libexec/xvcore-check-probe "$TEST_CFG" "$2";;
    *) return 1;;
  esac
}
'''
    s=once(s,"probe_node_youtube() {",helper+"\nprobe_node_youtube() {")
    old=r'TEST_PID=$(netstat -nlpt 2>/dev/null | sed -n "s/.*127\.0\.0\.1:$port .* \([0-9][0-9]*\)\/xray/\1/p" | head -n1)'
    if s.count(old)!=2: raise SystemExit("Probe process context mismatch")
    s=s.replace(old,'TEST_PID=$(xvcore_test_pid "$port")')
    old="jsonfilter -q -i \"$TEST_CFG\" -e '@.outbounds[*].streamSettings.sockopt.mark' 2>/dev/null |"
    s=once(s,old+' grep -qx 255 || { cleanup_test; return 2; }','xvcore_test_mark "$node" "$port" || { cleanup_test; return 2; }')
    s=once(s,old+'\n    grep -qx 255 || { cleanup_test; MEASURE_RESULT=', 'xvcore_test_mark "$node" "$port" || { cleanup_test; MEASURE_RESULT=')
    old='uci -q get passwall2.$(getcfg pool_section youtube_leastload).balancing_node'
    if s.count(old)!=3: raise SystemExit("Unexpected pool reader count")
    s=s.replace(old,'xvcore_pool_members "$(getcfg pool_section youtube_leastload)"')
    old='uci -q get "passwall2.$section.balancing_node"'
    if s.count(old)!=3: raise SystemExit("Unexpected pool reader count")
    s=s.replace(old,'xvcore_pool_members "$section"')
    s=once(s,'uci -q get passwall2.$section.balancing_node','xvcore_pool_members "$section"')
    s=once(s,'section newfallback id speed before ok cfgdir uniqfile fp','section newfallback id speed before ok cfgdir uniqfile fp poolfield backend')
    s=once(s,'[ "$(uci -q get passwall2.$section.protocol)" = _balancing ] || return 1','''poolfield=$(xvcore_pool_field "$section") || return 1
  backend=$(uci -q get "passwall2.$section.type")
  case "$poolfield:$backend" in balancing_node:Xray|balancing_node:xray|urltest_node:sing-box) :;; *) return 1;; esac''')
    s=once(s,'txuci -q delete "passwall2.$section.balancing_node"','txuci -q delete "passwall2.$section.$poolfield"')
    s=once(s,'txuci -q add_list "passwall2.$section.balancing_node=$id"','txuci -q add_list "passwall2.$section.$poolfield=$id"')
    s=once(s,"pidof xray >/dev/null || { log 'validation: Xray is not running'; ok=0; }",'''case "$backend" in
      Xray|xray) pidof xray >/dev/null || ok=0;;
      sing-box) pidof sing-box >/dev/null || pidof xvcore >/dev/null || ok=0;;
      *) ok=0;;
    esac''')
    s=once(s,'''    jsonfilter -q -i "$f" -e '@.routing.balancers[*].tag' 2>/dev/null | \\
      grep -qxF "balancer-$section" && return 0''','''    case "$(xvcore_pool_field "$section")" in
      balancing_node) jsonfilter -q -i "$f" -e '@.routing.balancers[*].tag' 2>/dev/null |
        grep -qxF "balancer-$section" && return 0;;
      urltest_node) jsonfilter -q -i "$f" -e '@.outbounds[*].tag' 2>/dev/null |
        grep -qxF "urltest-$section" && return 0;;
    esac''')
    # Configuration changes invalidate historical measurements for the new transport.
    s=once(s,'''  uci -q show "passwall2.$1" | sed "s/^passwall2\\.$1\\.//" | grep -v -E '^remarks=|^passwall2\\.' | LC_ALL=C sort | sha256sum | cut -d ' ' -f1''','''  {
    uci -q show "passwall2.$1" | sed "s/^passwall2\\.$1\\.//" | grep -v -E '^remarks=|^passwall2\\.'
    if [ "$(uci -q get "passwall2.$1.type")" = sing-box ]; then
      uci -q show xvcore
      sha256sum /usr/bin/xvcore 2>/dev/null || :
    fi
  } | LC_ALL=C sort | sha256sum | cut -d ' ' -f1''')
    # Always use SOCKS even if the caller's environment has NO_PROXY.
    marker='--socks5-hostname "127.0.0.1:
    return once(s,'[ "$mode" = manual ] && ids=$(uci -q get "$pkg.$section.balancing_node")','''field=balancing_node
[ "$(uci -q get "$pkg.$section.protocol")" != _urltest ] || field=urltest_node
[ "$mode" = manual ] && ids=$(uci -q get "$pkg.$section.$field")''')
def reset(s):
    if s.count("pidof xray 2>/dev/null || true")!=2: raise SystemExit("Reset context mismatch")
    return s.replace("pidof xray 2>/dev/null || true","pidof xray sing-box xvcore 2>/dev/null || true")
def controller(s):
    return once(s,'  local raw_pool = uci:get_list("passwall2", section, "balancing_node") or {}','''  local field = uci:get("passwall2", section, "protocol") == "_urltest" and "urltest_node" or "balancing_node"
  local raw_pool = uci:get_list("passwall2", section, field) or {}''')
changes=[edit("usr/libexec/vless-node-curator",worker),
         edit("usr/libexec/vless-node-curator-current-node",current),
         edit("usr/libexec/vless-node-curator-reset",reset),
         edit("usr/lib/lua/luci/controller/vless_node_curator.lua",controller)]
for path,new in changes: path.write_text(new)

    if s.count(marker)!=5: raise SystemExit("Unexpected SOCKS curl count")
    s=s.replace(marker, '--noproxy "" '+marker)
    return s
def current(s):
    return once(s,'[ "$mode" = manual ] && ids=$(uci -q get "$pkg.$section.balancing_node")','''field=balancing_node
[ "$(uci -q get "$pkg.$section.protocol")" != _urltest ] || field=urltest_node
[ "$mode" = manual ] && ids=$(uci -q get "$pkg.$section.$field")''')
def reset(s):
    if s.count("pidof xray 2>/dev/null || true")!=2: raise SystemExit("Reset context mismatch")
    return s.replace("pidof xray 2>/dev/null || true","pidof xray sing-box xvcore 2>/dev/null || true")
def controller(s):
    return once(s,'  local raw_pool = uci:get_list("passwall2", section, "balancing_node") or {}','''  local field = uci:get("passwall2", section, "protocol") == "_urltest" and "urltest_node" or "balancing_node"
  local raw_pool = uci:get_list("passwall2", section, field) or {}''')
changes=[edit("usr/libexec/vless-node-curator",worker),
         edit("usr/libexec/vless-node-curator-current-node",current),
         edit("usr/libexec/vless-node-curator-reset",reset),
         edit("usr/lib/lua/luci/controller/vless_node_curator.lua",controller)]
for path,new in changes: path.write_text(new)
