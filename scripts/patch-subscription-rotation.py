#!/usr/bin/env python3
"""R05 rotation patch for the exact R0.4.1 installed integration, offline only."""
import argparse,pathlib
p=argparse.ArgumentParser()
p.add_argument("root",type=pathlib.Path)
p.add_argument("--upstream",action="store_true")
a=p.parse_args()
root=a.root.resolve()
if root==pathlib.Path("/"):raise SystemExit("refusing live root")
base=root/"luci-app-passwall2/root" if a.upstream else root
def once(s,old,new):
    if s.count(old)!=1:raise SystemExit("rotation context mismatch: "+old[:100])
    return s.replace(old,new,1)
def subscribe(s):
    s=once(s,'local c_config = api.c_config','''local c_config = api.c_config
-- Outer invocation serializes with Curator/reset; child owns stock subscription lock.
local rotation_dir = os.getenv("XVCORE_REFRESH_DIR")
local function rotation_managed()
 local pool=api.uci:get("vless-node-curator","main","pool_section") or "youtube_leastload"
 return api.uci:get(c_config,pool,"type")=="sing-box" and api.uci:get(c_config,pool,"protocol")=="_urltest"
    and api.get_app_path("sing-box")=="/usr/bin/xvcore"
    and api.uci:get("xvcore","transport","enabled")=="1"
end
if arg[1]=="start" and rotation_managed() and not rotation_dir then
 if not arg[2] or not arg[2]:match("^[%w_@,%[%]%-]+$") then os.exit(1) end
 local mode=arg[3] or ""
 if mode~="" and mode~="manual" and mode~="cron" then os.exit(1) end
 local rc=luci.sys.call("/usr/libexec/xvcore-refresh-rotation start "..string.format("%q",arg[2]).." "..string.format("%q",mode))
 os.exit(rc==0 and 0 or 1)
end''')
    s=once(s,'if not arg[1] then os.exit(0) end','''if not arg[1] then os.exit(0) end
if arg[1]=="start" and (not arg[2] or arg[2]=="") then
 log(0,"xvcore: missing subscription source");os.exit(1)
end''')
    s=once(s,'update_lock:seek(0, "set")\nuci:revert(c_config)','''update_lock:seek(0, "set")
if rotation_dir then
 assert(rotation_dir:match("^/tmp/xvcore%-refresh%.[%w]+$") and arg[1]=="start","invalid refresh context")
 assert(luci.sys.call("/usr/libexec/xvcore-refresh-rotation prepare "..rotation_dir)==0,"rotation preparation failed")
 uci=require("uci").cursor(rotation_dir.."/config",rotation_dir.."/delta")
 local rotation=require("luci.passwall2.xvcore_rotation")
 -- Rebind subscribe.lua aliases and PassWall API callbacks to the private cursor.
 -- Native UCI has no LuCI :section() method.
 uci_get,uci_set,uci_del,uci_foreach,uci_save=rotation.bind_uci(api,uci,c_config)
end
uci:revert(c_config)''')
    s=once(s,'local restart_required = false','''local restart_required = false
local rotation_apply_action = nil''')
    s=once(s,'uci:section(c_config, "nodes", api.gen_random_char(), values)','''local created
            if rotation_dir then
                local rotation=require("luci.passwall2.xvcore_rotation")
                local section_id
                for _=1,8 do
                    local candidate=api.gen_random_char()
                    if candidate and candidate~="" and not uci_get(candidate) then
                        section_id=candidate
                        break
                    end
                end
                assert(section_id,"unable to allocate unique staged node ID")
                created=rotation.add_node_section(uci,c_config,values,section_id)
                assert(created,"staged subscription node creation failed")
            else
                uci:section(c_config, "nodes", api.gen_random_char(), values)
            end''')
    s=once(s,'''if config.xvcore_managed and (not config.newNodes or #config.newNodes == 0) then
					uci:revert(c_config)
					error("xvcore: subscription refresh would empty managed URLTest pool; old configuration retained", 0)
				end''','''if config.xvcore_managed and (not config.newNodes or #config.newNodes == 0) then
                    if rotation_dir then
                        local rotation=require("luci.passwall2.xvcore_rotation")
                        local seed=rotation.seed(api,uci,nodes,managed_group,xvsettings,xvdecode,rotation_dir)
                        if seed then config.newNodes={seed} end
                    end
					if not config.newNodes or #config.newNodes==0 then
						uci:revert(c_config)
						error("xvcore: subscription refresh would empty managed URLTest pool; old configuration retained", 0)
					end
				end''')
    # Commit private staging only after actual update_node and metadata succeeded.
    s=once(s,'''		if nodes_changed or next(info_changed) then
			uci_save(true)
			restart_required = nodes_changed''','''		if nodes_changed or next(info_changed) then
			uci_save(true)
            if rotation_dir then
                rotation_apply_action = nodes_changed and "restart" or "metadata"
            else restart_required = nodes_changed end''')
    s=once(s,'''update_lock:close()
if restart_required then
	local action = arg[3] == "cron" and " cron" or ""
	luci.sys.call("/etc/init.d/passwall2 restart" .. action .. " > /dev/null 2>&1 &")
end''','''update_lock:close()
if rotation_dir and rotation_apply_action then
    -- Apply/restart only after close(): init.d keeps its stock _sub_rule.lock wait.
    assert(luci.sys.call("/usr/libexec/xvcore-refresh-rotation apply "..rotation_dir.." "..rotation_apply_action)==0,
        "xvcore: staged subscription apply failed")
elseif restart_required then
	local action = arg[3] == "cron" and " cron" or ""
	luci.sys.call("/etc/init.d/passwall2 restart" .. action .. " > /dev/null 2>&1 &")
end''')
    return s
def init_script(s):
    s=once(s,'''restart() {
	local action=${2:-$1}
	[ "$action" = "restart" ] && action=
	local refresh_mode=0
	if [ "$action" = "xvcore-refresh" ]; then
		action=
		refresh_mode=1
	fi
	set_lock || {''')
    s=once(s,'''\t\tlog_i18n 0 "The script is already running, do not run it again. Exit."
\t\t[ "$action" = "boot" ] && return 1
\t\treturn 0
\t}
\tlocal update_status=1''','''\t\tlog_i18n 0 "The script is already running, do not run it again. Exit."
\t\t[ "$refresh_mode" -eq 1 ] && return 75
\t\t[ "$action" = "boot" ] && return 1
\t\treturn 0
\t}
\tlocal update_status=1''')
    old='''\tlocal update_status=1
	for i in $(seq 1 300); do
		PASSWALL2_UPDATE_LOCK="${LOCK_PATH}/${CONFIG}_sub_rule.lock" lua -e '
			local nixio = require "nixio"
			local file = nixio.open(os.getenv("PASSWALL2_UPDATE_LOCK"), "a")
			if not file then os.exit(2) end
			os.exit(file:lock("tlock") and 0 or 1)
		'
		update_status=$?
		[ "$update_status" -ne 1 ] && break
		sleep 2
	done
	if [ "$update_status" -ne 0 ]; then
		log_i18n 0 "Failed or timed out waiting for subscription/rule updates. Restart cancelled."
		unset_lock
		return 1
	fi'''
    new='''	if [ "$skip_subscription_lock" -ne 1 ]; then
		local update_status=1
		for i in $(seq 1 300); do
			PASSWALL2_UPDATE_LOCK="${LOCK_PATH}/${CONFIG}_sub_rule.lock" lua -e '
				local nixio = require "nixio"
				local file = nixio.open(os.getenv("PASSWALL2_UPDATE_LOCK"), "a")
				if not file then os.exit(2) end
				os.exit(file:lock("tlock") and 0 or 1)
			'
			update_status=$?
			[ "$update_status" -ne 1 ] && break
			sleep 2
		done
		if [ "$update_status" -ne 0 ]; then
			log_i18n 0 "Failed or timed out waiting for subscription/rule updates. Restart cancelled."
			unset_lock
			return 1
		fi
	fi'''
    s=once(s,old,new)
    return s

def worker(s):
    if 'xvcore_test_pid()' not in s or 'xvcore_test_mark()' not in s:raise SystemExit("require patched R0.4.1 Curator")
    start=s.index("measure_node() {")
    end=s.index("\nconfig_hash()",start)
    m=s[start:end]
    m=once(m,'port=$(free_port) || { MEASURE_RESULT=\'error|0|0\'; return; }','''if [ -n "${ROTATION_CFG:-}" ]; then port="$ROTATION_PORT"; else
    port=$(free_port) || { MEASURE_RESULT='error|0|0'; return; }
  fi''')
    a=m.index('  XRAY_LOCATION_ASSET=')
    b=m.index('  i=1\n',a)
    original=m[a:b]
    m=m[:a]+'''  if [ -n "${ROTATION_CFG:-}" ]; then
    TEST_CFG="$RUN_DIR/probe.json"; TEST_LOG="$RUN_DIR/probe.log"
    [ -r "$ROTATION_CFG" ] && cp "$ROTATION_CFG" "$TEST_CFG" || return 2
    lua /usr/libexec/xvcore-check-probe "$TEST_CFG" "$port" || return 2
    rotation_resources || return 75
    /usr/bin/xvcore check -c "$TEST_CFG" >"$TEST_LOG" 2>&1 || return 2
    rotation_resources || return 75
    /usr/bin/xvcore run -c "$TEST_CFG" >>"$TEST_LOG" 2>&1 8>&- 9>&- &
    TEST_PID=$!
    ROTATION_PID=$TEST_PID
    printf '%s\\n' "$TEST_PID" >"$RUN_DIR/core.pid"
  else
'''+original+'''  fi
'''+m[b:]
    m=once(m,'TEST_PID=$(xvcore_test_pid "$port")','''if [ -n "${ROTATION_CFG:-}" ]; then
      rotation_resources || return 75
      [ "$(xvcore_test_pid "$port")" = "$ROTATION_PID" ] && break
    else
      TEST_PID=$(xvcore_test_pid "$port")
    fi''')
    # The original loop would break merely because the newly spawned PID is nonempty.
    m=once(m,'    [ -n "$TEST_PID" ] && break','    [ -z "${ROTATION_CFG:-}" ] && [ -n "$TEST_PID" ] && break')
    m=once(m,'''  xvcore_test_mark "$node" "$port" || { cleanup_test; MEASURE_RESULT='error|0|0'; return; }''','''  if [ -n "${ROTATION_CFG:-}" ]; then
    [ "$(xvcore_test_pid "$port")" = "$ROTATION_PID" ] || return 2
    [ "$(readlink "/proc/$ROTATION_PID/exe")" = /usr/bin/xvcore ] || return 2
    lua /usr/libexec/xvcore-check-probe "$TEST_CFG" "$port" || return 2
  else
    xvcore_test_mark "$node" "$port" || { cleanup_test; MEASURE_RESULT='error|0|0'; return; }
  fi''')
    m=once(m,'''  [ "$probe" = 204 ] || { cleanup_test; MEASURE_RESULT='unavailable|0|0'; return; }''','''  [ "$probe" = 204 ] || { cleanup_test; MEASURE_RESULT='unavailable|0|0'; return; }
  if [ -n "${ROTATION_CFG:-}" ]; then
    rotation_resources || return 75
    probe=$(curl -4 -sS --noproxy "" --socks5-hostname "127.0.0.1:$port" --connect-timeout 5 --max-time 8 -o /dev/null -w '%{http_code}' https://www.youtube.com/generate_204 2>/dev/null || true)
    [ "$probe" = 204 ] || { cleanup_test; MEASURE_RESULT='unavailable|0|0'; return; }
  fi''')
    s=s[:start]+m+s[end:]
    marker='# Manual CLI requests must respect a reset in progress as well as LuCI requests.'
    s=once(s,marker,'''# Only the serialized refresh parent may request a staged probe.
rotation_resources() {
  resource_ok || return 1
  awk '/^MemAvailable:/ {exit !($2>=51200)}' /proc/meminfo || return 1
  [ "$(df -k /overlay | awk 'END{print $4}')" -ge 10240 ] || return 1
}
rotation_core_count() {
  local p exe count=0
  for p in /proc/[0-9]*/exe; do
    exe=$(readlink "$p" 2>/dev/null) || continue
    case "$exe" in /usr/bin/xvcore|/usr/bin/sing-box|/usr/bin/xray) count=$((count+1));; esac
  done
  printf '%s\\n' "$count"
}
rotation_measure() {
  local dir="$2" rc
  [ "$#" = 3 ] && [ "$dir" = "${XVCORE_REFRESH_DIR:-}" ] && [ "$3" = 49300 ] || return 2
  case "$dir" in /tmp/xvcore-refresh.*) ;; *) return 2;; esac
  [ -f "$dir/prepared" ] && [ ! -e "$TX_PENDING" ] || return 2
  rotation_context || return 75
  netstat -lnt | grep -q ":$3 " && return 75
  RUN_DIR=$(mktemp -d "$dir/probe.XXXXXX") || return 2
  rotation_watch() {
    local owner="$1" pid
    while kill -0 "$owner" 2>/dev/null; do
      if ! rotation_resources; then
        if [ -r "$RUN_DIR/core.pid" ]; then
          pid=$(cat "$RUN_DIR/core.pid")
          case "$pid" in ''|*[!0-9]*) ;; *)
            if [ "$(readlink "/proc/$pid/exe" 2>/dev/null)" = /usr/bin/xvcore ] &&
               tr '\\000' '\\n' <"/proc/$pid/cmdline" 2>/dev/null | grep -qxF "$RUN_DIR/probe.json"; then
              kill "$pid" 2>/dev/null || :
            fi;;
          esac
        fi
        kill -TERM "$owner" 2>/dev/null || :
        return
      fi
      sleep 1
    done
  }
  rotation_watch "$$" 8>&- 9>&- & ROTATION_WATCH=$!
  trap 'kill "$ROTATION_WATCH" 2>/dev/null || :; wait "$ROTATION_WATCH" 2>/dev/null || :; cleanup_all' EXIT
  trap 'exit 143' HUP INT TERM
  ROTATION_CFG="$dir/candidate.json"; ROTATION_PORT="$3"
  OOKLA_CACHE="$dir/ookla-cache"; [ -f "$OOKLA_CACHE" ] || cp /etc/vless-node-curator/ookla-servers-fallback "$OOKLA_CACHE" 2>/dev/null || :
  measure_node rotation; rc=$?
  [ "$rc" = 0 ] && rotation_resources && [ "$(rotation_core_count)" = 1 ] || return 75
  printf '%s\\n' "$MEASURE_RESULT"
}
rotation_context() {
  [ -n "${XVCORE_REFRESH_DIR:-}" ] && [ "$(rotation_core_count)" = 1 ] && rotation_resources || return 1
  local p pid="" cfg=/tmp/etc/passwall2/acl/acl_default.json pool
  for p in /proc/[0-9]*/exe; do
    [ "$(readlink "$p" 2>/dev/null)" = /usr/bin/xvcore ] || continue
    pid=${p#/proc/}; pid=${pid%/exe}
  done
  [ -n "$pid" ] && tr '\\000' '\\n' <"/proc/$pid/cmdline" | grep -qxF "$cfg" || return 1
  pool=$(getcfg pool_section youtube_leastload)
  lua /usr/libexec/xvcore-verify-rotation-pool "$cfg" "$pool" || return 1
}
rotation_verify() {
  rotation_context && route_youtube_ok
}
'''+marker)
    s=once(s,'  recover) recover_transaction ;;','''  recover) recover_transaction ;;
  rotation-measure) rotation_measure "$@" ;;
  rotation-context) rotation_context ;;
  rotation-verify) rotation_verify ;;''')
    return s
sub=base/"usr/share/passwall2/subscribe.lua"
init=base/"etc/init.d/passwall2"
changes={sub:subscribe(sub.read_text()),init:init_script(init.read_text())}
if not a.upstream:
    w=root/"usr/libexec/vless-node-curator";changes[w]=worker(w.read_text())
for f,s in changes.items():f.write_bytes(s.encode())
