module("luci.controller.vless_node_curator", package.seeall)

local http = require "luci.http"
local sys = require "luci.sys"
local fs = require "nixio.fs"
local uci = require("luci.model.uci").cursor()
local dsp = require "luci.dispatcher"

local function read_number(path)
  local v = fs.readfile(path)
  return tonumber(v and v:match("%d+")) or 0
end

local function fmt_time(epoch)
  epoch = tonumber(epoch) or 0
  return epoch > 0 and os.date("%Y-%m-%d %H:%M:%S", epoch) or "—"
end

local policy = require "vless_curator_policy"
local function is_technical(remark)
  return policy.excluded(remark, policy.exclusions(uci))
end

-- Inventory is independent from measurements. Include excluded VLESS nodes for
-- observability, but never allow the selection policy to promote them.
local function get_candidates()
  local group = uci:get("vless-node-curator", "main", "node_group") or "Nodes"
  local match = uci:get("vless-node-curator", "main", "name_match") or "YouTube"
  local rows, by_id = {}, {}
  uci:foreach("passwall2", "nodes", function(s)
    local id, remark = s[".name"], s.remarks or "Без названия"
    if s.protocol == "vless" and s.group == group then
      local primary = policy.primary(remark, match)
      local row = {
        id=id, remark=remark, scope=primary and "youtube" or "fallback",
        excluded=is_technical(remark) or not policy.backend_ok(uci,s), status="never", speed=0, streak=0,
        available_streak=0, youtube_ok=false, updated=0, speed_updated=0,
        in_pool=false
      }
      rows[#rows + 1] = row
      by_id[id] = row
    end
  end)
  table.sort(rows, function(a,b) return a.remark < b.remark end)
  return rows, by_id
end

local function load_state(rows, by_id)
  local path = uci:get("vless-node-curator", "main", "state_file") or "/etc/vless-node-curator/state.tsv"
  local group = uci:get("vless-node-curator", "main", "node_group") or "Nodes"
  local content = fs.readfile(path) or ""
  for line in content:gmatch("[^\n]+") do
    local f = {}
    for value in (line .. "\t"):gmatch("(.-)\t") do f[#f + 1] = value end
    local id = f[1]
    local row = id and by_id[id]
    if not row and id then
      local node = uci:get_all("passwall2", id)
      if node and node.protocol == "vless" and node.group == group and policy.backend_ok(uci,node) and not is_technical(node.remarks) then
        row = { id=id, remark=node.remarks or "Без названия", scope="fallback", status="never", speed=0, streak=0, available_streak=0, youtube_ok=false, updated=0, speed_updated=0, in_pool=false }
        rows[#rows + 1] = row; by_id[id] = row
      end
    end
    if row then
      row.status = f[2] or "unknown"
      row.speed = tonumber(f[3]) or 0
      row.streak = tonumber(f[4]) or 0
      row.updated = tonumber(f[5]) or 0
      row.speed_updated = tonumber(f[8]) or ((row.status == "ok") and row.updated or 0)
      row.youtube_ok = f[6] == "1"
      row.available_streak = tonumber(f[7]) or 0
    end
  end
end

function index()
  if not fs.access("/etc/config/vless-node-curator") then return end
  local e = entry({"admin", "services", "vless-node-curator"}, alias("admin", "services", "vless-node-curator", "status"), _("VLESS Node Curator"), 91)
  e.dependent = true
  e.acl_depends = { "luci-app-passwall2" }
  entry({"admin", "services", "vless-node-curator", "status"}, call("action_status"), "Состояние", 1).leaf = true
  entry({"admin", "services", "vless-node-curator", "settings"}, cbi("vless-node-curator/settings"), "Настройки", 2).leaf = true
  entry({"admin", "services", "vless-node-curator", "run"}, post("action_run")).leaf = true

  entry({"admin", "services", "vless-node-curator", "run-all"}, post("action_run_all")).leaf = true
  entry({"admin", "services", "vless-node-curator", "force-run"}, post("action_force_run")).leaf = true
  entry({"admin", "services", "vless-node-curator", "current-node"}, post("action_current_node")).leaf = true
  entry({"admin", "services", "vless-node-curator", "start"}, post("action_service", "start")).leaf = true
  entry({"admin", "services", "vless-node-curator", "stop"}, post("action_service", "stop")).leaf = true
  entry({"admin", "services", "vless-node-curator", "restart"}, post("action_service", "restart")).leaf = true
  entry({"admin", "services", "vless-node-curator", "clear-log"}, post("action_clear_log")).leaf = true
  entry({"admin", "services", "vless-node-curator", "reset-measurements"}, post("action_reset_measurements")).leaf = true
  entry({"admin", "services", "vless-node-curator", "reset-status"}, call("action_reset_status")).leaf = true
  entry({"admin", "services", "vless-node-curator", "dismiss-reset"}, post("action_dismiss_reset")).leaf = true
end

local function reset_busy()
  return sys.call("flock -n /var/run/vless-node-curator-reset.flock true >/dev/null 2>&1") ~= 0
end

function action_reset_status()
  http.header("Cache-Control", "no-store")
  http.prepare_content("application/json")
  http.write_json({running = reset_busy(), status = (fs.readfile("/tmp/vless-node-curator-reset.status") or ""):gsub("%s+$", "")})
end

function action_dismiss_reset()
  if not reset_busy() then fs.remove("/tmp/vless-node-curator-reset.status") end
  http.redirect(dsp.build_url("admin", "services", "vless-node-curator", "status"))
end

function action_status()
  local rows, by_id = get_candidates()
  load_state(rows, by_id)
  local section = uci:get("vless-node-curator", "main", "pool_section") or "youtube_leastload"
  local field = uci:get("passwall2", section, "protocol") == "_urltest" and "urltest_node" or "balancing_node"
  local raw_pool = uci:get_list("passwall2", section, field) or {}
  local pool, seen = {}, {}
  for _, id in ipairs(raw_pool) do if not seen[id] then pool[#pool+1]=id; seen[id]=true end end
  local pool_mode = uci:get("passwall2", section, "node_add_mode") or "batch"
  if pool_mode == "manual" then
    for _, id in ipairs(pool) do
      if not by_id[id] then
        local node = uci:get_all("passwall2", id)
        if node and node.protocol == "vless" then
          local row = { id=id, remark=node.remarks or "Без названия", scope="fallback", excluded=is_technical(node.remarks), outside_group=true, status="never", speed=0, streak=0, available_streak=0, youtube_ok=false, updated=0, speed_updated=0, in_pool=true }
          rows[#rows + 1] = row; by_id[id] = row
        end
      elseif by_id[id] then by_id[id].in_pool = true end
    end
  else
    for _, row in ipairs(rows) do row.in_pool = true end
  end
  local pool_members = {}
  if pool_mode == "manual" then
    for _, id in ipairs(pool) do
      local node = by_id[id]
      pool_members[#pool_members + 1] = {
        name = uci:get("passwall2", id, "remarks") or id,
        speed = node and node.speed or 0,
        speed_updated = node and node.speed_updated or 0
      }
    end
  end
  -- UI-only ordering: all displayed positive speeds are compared together,
  -- regardless of confirmation streak or speed_updated. A partial probe may
  -- show a measured speed without refreshing speed_updated; that timestamp
  -- must affect promotion eligibility, NOT the visual order of the table.
  -- Failed/unmeasured nodes remain dimmed at the end; excluded nodes are last.
  local function display_rank(row)
    if row.excluded then return 3 end
    local v = tonumber(row.speed) or 0
    if v > 0 and row.status ~= "unavailable" and row.status ~= "error" and row.status ~= "never" then
      return 1
    end
    return 2
  end
  table.sort(rows, function(a,b)
    local ar, br = display_rank(a), display_rank(b)
    if ar ~= br then return ar < br end
    if ar == 1 then
      local av, bv = tonumber(a.speed) or 0, tonumber(b.speed) or 0
      if av ~= bv then return av > bv end
    end
    if a.scope ~= b.scope then return a.scope == "youtube" end
    if a.remark ~= b.remark then return a.remark < b.remark end
    return a.id < b.id
  end)
  local last = read_number(uci:get("vless-node-curator", "main", "last_run_file") or "/etc/vless-node-curator/last_run")
  local pool_source_mode, pool_source_scope, pool_source_count, pool_source_time = "unknown", "unknown", 0, "—"
  local pool_status_path = uci:get("vless-node-curator", "main", "pool_status_file") or "/etc/vless-node-curator/pool-status.tsv"
  local pool_status = fs.readfile(pool_status_path)
  if pool_status then
    local epoch, mode, scope_name, count = pool_status:match("^(%d+)\t([^\t]+)\t([^\t]+)\t([^\n]+)")
    pool_source_mode = mode or pool_source_mode
    pool_source_scope = scope_name or pool_source_scope
    pool_source_count = tonumber(count) or pool_source_count
    pool_source_time = fmt_time(epoch)
  end
  local interval = tonumber(uci:get("vless-node-curator", "main", "interval")) or 7200
  local strategy = uci:get("vless-node-curator", "main", "selection_strategy") or "youtube_fast_else_all_fast"
  local threshold = tonumber(uci:get("vless-node-curator", "main", "threshold_mbps")) or 30
  local speed_max_age = tonumber(uci:get("vless-node-curator", "main", "speed_max_age")) or 86400
  local fast_in_pool = 0
  local now = os.time()
  if pool_mode == "manual" then
    for _, id in ipairs(pool) do
      local node = by_id[id]
      if node and not node.excluded and node.status == "ok" and node.youtube_ok
        and node.speed >= threshold and node.speed_updated > 0
        and now >= node.speed_updated and now - node.speed_updated <= speed_max_age then
        fast_in_pool = fast_in_pool + 1
      end
    end
  end
  local pool_size = tonumber(uci:get("vless-node-curator", "main", "pool_size")) or 3
  local quality_reason = "normal"
  if strategy == "youtube_any" then
    quality_reason = "disabled"
  elseif pool_mode ~= "manual" then
    quality_reason = "unknown"
  elseif #raw_pool == 0 then
    quality_reason = "empty"
  elseif fast_in_pool == 0 then
    quality_reason = pool_source_mode == "emergency" and "emergency-no-fast" or "no-fast-member"
  elseif pool_source_mode == "speed-recovery" and #raw_pool < pool_size then
    -- Matches the daemon's top-up condition. This is a condition, not a
    -- claim that a worker is currently running.
    quality_reason = "top-up"
  elseif fast_in_pool < #pool then
    quality_reason = "mixed"
  end
  local strategy_labels = {
    youtube_fast = "Только YouTube выше порога",
    youtube_any = "Только доступные YouTube, без порога скорости",
    youtube_fast_else_all_fast = "YouTube выше порога, иначе все выше порога"
  }
  local scope = (fs.readfile("/etc/vless-node-curator/last_scope") or "youtube"):gsub("%s+$", "")
  local enabled = uci:get("vless-node-curator", "main", "enabled") == "1"
  local health_enabled = uci:get("vless-node-curator", "main", "health_enabled") ~= "0"
  local health_state, health_time, health_stale = "Ожидает первой проверки", "—", false
  local health = fs.readfile("/tmp/vless-node-curator-health")
  if health then
    local epoch, status = health:match("^(%d+)\t([^\n]+)")
    health_time = fmt_time(epoch)
    local names = { ok="Маршрут доступен", recovered="Восстановился при перепроверке", outage="Подтверждён сбой; аварийное восстановление запрошено", upstream="Сбой основного интернета/wwan; аварийный поиск не запускался" }
    health_state = names[status] or status or health_state
    local seconds = tonumber(uci:get("vless-node-curator", "main", "health_interval")) or 300
    if seconds < 1 then seconds = 300 end
    epoch = tonumber(epoch) or 0
    health_stale = epoch == 0 or now - epoch > seconds * 2 + 60 or epoch > now + 60
  end
  local running = sys.call("ps w | grep -q '[v]less-node-curator daemon'") == 0
  local locked = sys.call("flock -n /var/run/vless-node-curator.flock true >/dev/null 2>&1") ~= 0
  local reset_status = (fs.readfile("/tmp/vless-node-curator-reset.status") or ""):gsub("%s+$", "")
  local logpath = uci:get("vless-node-curator", "main", "log_file") or "/tmp/vless-node-curator.log"
  local log = fs.readfile(logpath) or ""
  if log == "" then log = "Журнал пока пуст." end
  local current_path = "/tmp/vless-node-curator-current-node"
  local current_node, current_time, current_samples = "Ещё не определялся", "—", ""
  local current = fs.readfile(current_path)
  if current then
    local epoch, status, node, samples = current:match("^(%d+)\t([^\t]+)\t([^\t]*)\t?([^\n]*)")
    current_time = fmt_time(epoch)
    current_samples = samples or ""
    if status == "ok" and node and node ~= "" then
      current_node = node
    elseif status == "busy" then
      current_node = "Недоступно во время скоростного теста"
    else
      current_node = "Не удалось определить — повторите"
    end
  end
  local lines = {}
  for line in log:gmatch("[^\n]+") do lines[#lines + 1] = line end
  while #lines > 100 do table.remove(lines, 1) end
  require("luci.template").render("vless-node-curator/status", {
    data = {
      rows = rows, enabled = enabled, running = running, locked = locked,
      health_enabled = health_enabled,
      health_state = health_state,
      health_time = health_time,
      health_stale = health_stale,
      last = fmt_time(last), next = last > 0 and fmt_time(last + interval) or "Ожидает свободного окна",
      interval_hours = interval / 3600,
      strategy = strategy_labels[strategy] or strategy,
      scope = scope == "all-fast" and "общий резерв" or "YouTube",
      threshold = threshold,
      fast_in_pool = fast_in_pool,
      quality_reason = quality_reason,
      confirm = tonumber(uci:get("vless-node-curator", "main", "confirm_runs")) or 2,
      pool_mode = pool_mode,
      pool_members = pool_members,
      pool_count = pool_mode == "manual" and #pool or #rows,
      pool_source_mode = pool_source_mode,
      pool_source_scope = pool_source_scope,
      pool_source_count = pool_source_count,
      pool_source_time = pool_source_time,
      current_node = current_node,
      current_node_time = current_time,
      current_node_samples = current_samples,
      reset_status = reset_status,
      reset_running = reset_busy(),
      reset_requested = http.formvalue("reset") == "1",
      log = table.concat(lines, "\n")
    }
  })
end

function action_reset_measurements()
  if not reset_busy() then sys.call("/usr/libexec/vless-node-curator-reset >/dev/null 2>&1 &") end
  http.redirect(dsp.build_url("admin", "services", "vless-node-curator", "status") .. "?reset=1")
end

function action_run()
  if not reset_busy() then sys.call("/usr/libexec/vless-node-curator run-once >/dev/null 2>&1 &") end
  http.redirect(dsp.build_url("admin", "services", "vless-node-curator", "status"))
end

function action_run_all()
  if not reset_busy() then sys.call("/usr/libexec/vless-node-curator run-all >/dev/null 2>&1 &") end
  http.redirect(dsp.build_url("admin", "services", "vless-node-curator", "status"))
end

function action_force_run()
  if not reset_busy() then sys.call("/usr/libexec/vless-node-curator force-run >/dev/null 2>&1 &") end
  http.redirect(dsp.build_url("admin", "services", "vless-node-curator", "status"))
end

function action_current_node()
  if reset_busy() then
    http.redirect(dsp.build_url("admin", "services", "vless-node-curator", "status"))
    return
  end
  local cmd = "/usr/libexec/vless-node-curator-current-node"
  local result = sys.exec(cmd .. " 2>/dev/null") or ""
  result = result:gsub("[\r\n]+$", "")
  local now = os.time()
  local status, node, samples = result:match("^([^\t]+)\t?([^\t]*)\t?([^\t]*)$")
  status = status or "not_determined"
  local f = io.open("/tmp/vless-node-curator-current-node", "w")
  if f then
    f:write(string.format("%d\t%s\t%s\t%s\n", now, status, node or "", samples or ""))
    f:close()
  end
  http.redirect(dsp.build_url("admin", "services", "vless-node-curator", "status"))
end

function action_service(cmd)
  if not reset_busy() and (cmd == "start" or cmd == "stop" or cmd == "restart") then
    sys.call("/etc/init.d/vless-node-curator " .. cmd .. " >/dev/null 2>&1")
  end
  http.redirect(dsp.build_url("admin", "services", "vless-node-curator", "status"))
end

function action_clear_log()
  if not reset_busy() then
    local path = uci:get("vless-node-curator", "main", "log_file") or "/tmp/vless-node-curator.log"
    sys.call("flock -x /var/run/vless-node-curator-log.flock sh -c ': > \"$1\"' sh " .. require("luci.util").shellquote(path))
  end
  http.redirect(dsp.build_url("admin", "services", "vless-node-curator", "status"))
end
