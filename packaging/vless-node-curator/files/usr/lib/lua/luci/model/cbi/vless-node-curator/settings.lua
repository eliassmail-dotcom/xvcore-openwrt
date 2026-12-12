local sys = require "luci.sys"

m = Map("vless-node-curator", "VLESS Node Curator", "Отбор VLESS-узлов заданной группы. Изменения перезапускают службу; текущий пул автоматически проверяется на соответствие исключениям. Скоростные тесты учитывают активность VLESS (после проверки счётчиков) либо ТВ.")

local function cfg(option, default)
  local value = m.uci:get("vless-node-curator", "main", option)
  return value and value ~= "" and tostring(value) or tostring(default)
end

local function duration(option, default)
  local value = cfg(option, default)
  local seconds = tonumber(value)
  if seconds and seconds > 0 then
    if seconds % 3600 == 0 then return (seconds / 3600) .. " ч" end
    if seconds % 60 == 0 then return (seconds / 60) .. " мин" end
  end
  return value .. " с"
end

local function scaled(option, default, divisor)
  local value = cfg(option, default)
  local number = tonumber(value)
  return number and string.format("%g", number / divisor) or "неверная настройка"
end

s = m:section(NamedSection, "main", "curator", "Основные настройки")
s.addremove = false
s.anonymous = true

o = s:option(Flag, "enabled", "Автозапуск службы")
o.enabled = "1"
o.disabled = "0"
o.default = "1"
o.rmempty = false

o = s:option(Flag, "health_enabled", "Аварийный мониторинг YouTube")
o.enabled = "1"
o.disabled = "0"
o.default = "1"
o.rmempty = false
o.description = "Отдельный процесс проверяет YouTube, в том числе во время теста скорости. Подтверждённый сбой при доступном основном интернете прерывает тест и запускает лёгкую проверку узлов. Параметры ниже взяты из текущей конфигурации."

o = s:option(DummyValue, "health_policy", "Аварийная политика")
o.cfgvalue = function()
  return "Пауза между проверками: " .. duration("health_interval", 300)
    .. " · запросов: " .. cfg("health_attempts", 3)
    .. " · требуется успехов: " .. cfg("health_success_required", 2)
    .. " · перепроверка сбоя через " .. duration("health_recheck_delay", 30)
    .. " · минимум между аварийными поисками: " .. duration("emergency_cooldown", 900)
    .. " · защита аварийного пула от плановой замены: " .. duration("recovery_hold", 1800)
    .. ". Без проверенной замены прежний пул сохраняется."
end
o:depends("health_enabled", "1")

o = s:option(ListValue, "interval", "Интервал полного теста")
o:value("7200", "2 часа")
o:value("14400", "4 часа")
o:value("21600", "6 часов")
o:value("43200", "12 часов")
o:value("86400", "24 часа")
o.default = "7200"
o.rmempty = false

o = s:option(ListValue, "selection_strategy", "Стратегия отбора")
o:value("youtube_fast", "Только YouTube выше порога")
o:value("youtube_any", "Только доступные YouTube, скорость не ограничивать")
o:value("youtube_fast_else_all_fast", "YouTube выше порога, иначе все выше порога")
o.default = "youtube_fast_else_all_fast"
o.rmempty = false
o.description = "В нормальном режиме требуются последовательные подтверждения. Если в рабочем пуле не осталось ни одного узла с требуемой скоростью, режим восстановления допускает одно полноценное измерение плюс обязательную проверку YouTube. Исключения действуют во всех режимах."

o = s:option(ListValue, "fallback_speed_interval", "Полный тест общего резерва")
o:value("21600", "Не чаще раза в 6 часов")
o:value("43200", "Не чаще раза в 12 часов")
o:value("86400", "Не чаще раза в 24 часа")
o.default = "43200"
o.rmempty = false
o:depends("selection_strategy", "youtube_fast_else_all_fast")
o.description = "Между полными тестами используются сохранённые результаты резерва; аварийная проверка доступности остаётся быстрой и не ограничивается этим интервалом."

o = s:option(ListValue, "speed_max_age", "Срок годности скорости")
o:value("43200", "12 часов")
o:value("86400", "24 часа")
o:value("172800", "48 часов")
o.default = "86400"
o.rmempty = false
o.description = "При недоступности Ookla последняя скорость временно сохраняется, но после этого срока перестаёт допускать узел в скоростной пул."

o = s:option(Value, "threshold_mbps", "Минимальная скорость, Мбит/с")
o.datatype = "range(10,200)"
o.default = "30"
o.rmempty = false
o.description = "Порог применяется к суммарной скорости параллельных потоков. Их число и минимальный объём указаны в разделе «Нагрузка одного узла». В плановом режиме требуется несколько подтверждений; при деградации скорости достаточно одного полного успешного замера и свежей проверки YouTube."

o = s:option(ListValue, "confirm_runs", "Последовательных подтверждений")
o:value("2", "2 проверки")
o:value("3", "3 проверки")
o.default = "2"
o.rmempty = false

o = s:option(ListValue, "degraded_cache_age", "Свежесть замера для восстановления скорости")
o:value("1800", "30 минут")
o:value("3600", "1 час")
o:value("7200", "2 часа")
o.default = "7200"
o.rmempty = false
o.description = "При активном ТВ используются только недавние полноценные успешные измерения и свежая проверка YouTube. Старый замер не гарантирует достаточную скорость сейчас."
o:depends("selection_strategy", "youtube_fast_else_all_fast")

o = s:option(ListValue, "degraded_probe_budget", "Лимит новых тестов при деградации")
o:value("2", "2 резервных узла")
o:value("3", "3 резервных узла")
o:value("4", "4 резервных узла")
o:value("5", "5 резервных узлов")
o.default = "3"
o.rmempty = false
o.description = "Вместо полного прогона 20 узлов проверяются наиболее перспективные. Как только найдены два быстрых, пул заменяется без ожидания остальных. Если найден один, он также допускается."
o:depends("selection_strategy", "youtube_fast_else_all_fast")

o = s:option(ListValue, "pool_size", "Максимальный размер пула")
o:value("2", "2 узла")
o:value("3", "3 узла")
o.default = "3"
o.rmempty = false

o = s:option(DummyValue, "safe_scope", "Область тестирования")
o.cfgvalue = function()
  return "Основной конкурс: VLESS · группа «" .. cfg("node_group", "Nodes")
    .. "» · «" .. cfg("name_match", "YouTube")
    .. "» в названии. Общий резерв доступен соответствующей стратегии и аварийному восстановлению, если основной пул не проходит проверку. Исключения действуют всегда."
end

o = s:option(DummyValue, "test_load", "Нагрузка одного узла")
o.cfgvalue = function()
  return "Проверка YouTube и загрузка с рабочего Ookla-сервера · потоков: " .. cfg("flows", 4)
    .. " · минимум на поток для зачёта: " .. scaled("ookla_min_bytes", 3500000, 1000000)
    .. " МБ · тайм-аут потока: " .. duration("flow_timeout", 60)
    .. ". Фактический трафик зависит от загружаемого файла; данные не сохраняются."
end

o = s:option(Flag, "tv_guard_enabled", "Защита просмотра при измерениях")
o.enabled = "1"
o.disabled = "0"
o.default = "1"
o.rmempty = false
o.description = "Приостанавливать плановые тяжёлые тесты и плановые перестановки при активности VLESS. Экстренное восстановление доступно. На неподтверждённом nft-источнике используйте совместимый Wi-Fi-предохранитель."

o = s:option(ListValue, "traffic_guard_backend", "Источник активности")
o:value("wifi", "Телевизор: Wi-Fi (режим совместимости)")
o:value("nft", "Прокси: счётчики PassWall2 nftables")
o.default = "wifi"
o.rmempty = false
o.description = "Выбирайте nft только после проверки при живом воспроизведении YouTube. В режиме nft нулевой счётчик допускает перестановку лишь после подтверждённой тишины; при сбое счётчиков используется Wi-Fi-резерв."
o:depends("tv_guard_enabled", "1")

o = s:option(Value, "tv_mac", "MAC телевизора (резервная Wi-Fi-проверка)")
o.datatype = "macaddr"
o.placeholder = "AA:BB:CC:DD:EE:FF"
o.rmempty = false
o:depends("tv_guard_enabled", "1")
o.description = "Только одно устройство. Адрес применяется к старому механизму iw, если nft недоступен или выбран режим совместимости."

o = s:option(ListValue, "traffic_release_hold", "Тишина VLESS для перестановки")
o:value("15", "15 секунд")
o:value("30", "30 секунд")
o:value("60", "60 секунд")
o.default = "30"
o.rmempty = false
o:depends("traffic_guard_backend", "nft")

o = s:option(ListValue, "traffic_activity_kbps", "Порог активности индикатора VLESS")
o:value("1", "1 кбит/с (рекомендуется)")
o:value("4", "4 кбит/с")
o:value("16", "16 кбит/с")
o.default = "1"
o.rmempty = false
o:depends("traffic_guard_backend", "nft")
o.description = "Счётчики прозрачного прокси могут отражать только пакеты на входе в TPROXY. Это индикатор активности, НЕ реальная скорость видео."

o = s:option(DummyValue, "vless_activity_state", "Состояние VLESS")
o.cfgvalue = function()
  if cfg("traffic_guard_backend", "wifi") ~= "nft" then return "Работает Wi-Fi-предохранитель" end
  local result = sys.exec("/usr/libexec/vless-node-curator-vless-activity status 2>/dev/null") or ""
  return (result:gsub("%s+$", "")) ~= "" and result:gsub("%s+$", "") or "Нет достоверных данных, действует Wi-Fi-резерв"
end

o:depends("traffic_guard_backend", "nft")

o = s:option(DummyValue, "guards", "Предохранители")
o.cfgvalue = function()
  return "Свободная RAM ≥ " .. scaled("min_mem_kb", 51200, 1024)
    .. " МиБ · температура < " .. scaled("max_temp_millic", 75000, 1000)
    .. " °C при доступном датчике · повтор отложенного теста через " .. duration("retry_interval", 900)
end

o = s:option(DummyValue, "tv_policy", "Если активность ТВ неизвестна")
o.cfgvalue = function()
  return "Если статистика nft отсутствует, изменилась или сбросилась при рестарте PassWall2, используется прежний iw-предохранитель. Нулевые значения не трактуются как подтверждённая тишина до непрерывного периода ожидания. При неизвестной активности плановый рестарт откладывается."
end

o = s:option(DummyValue, "transaction_recovery", "Восстановление после сбоя")
o.cfgvalue = function()
  return "Если сбой произойдёт после успешной проверки нового пула, но до фиксации завершения операции, при следующем запуске может вернуться предыдущий пул. Это безопасный откат неподтверждённого изменения; следующий штатный цикл сможет выбрать новый пул заново. При конфликте с внешними изменениями настроек автоматическое восстановление останавливается и требует разбора журнала."
end

o = s:option(DummyValue, "retention", "Журнал")
o.cfgvalue = function()
  local path = cfg("log_file", "/tmp/vless-node-curator.log")
  return path .. " · срок хранения: " .. duration("log_retention", 86400)
    .. (path:match("^/tmp/") and " · очищается после перезагрузки" or "")
end

o = s:option(DummyValue, "reset_help", "Сброс измерений")
o.cfgvalue = function() return "На вкладке «Состояние» нажмите «Сбросить измерения». Настройки, текущий пул и аварийная защита сохраняются; результаты, серии проверок и журнал куратора удаляются." end

o = s:option(DynamicList, "exclude_substrings", "Исключения по названию узла")
o.description = "Каждая строка — обычная подстрока, не регулярное выражение. Совпадение без учёта регистра для русского и английского текста. Действует во всех режимах. Пустой список разрешает все названия."
o.rmempty = true
function o.validate(self, value, section)
  if type(value) == "table" then
    for _, item in ipairs(value) do if #item > 120 or item:find("[%c]") then return nil, "До 120 байт, без управляющих символов" end end
  elseif value and (#value > 120 or value:find("[%c]")) then return nil, "До 120 байт, без управляющих символов" end
  return value
end

o = s:option(Value, "switch_gain_percent", "Улучшение скорости для смены пула, %")
o.datatype = "range(0,100)"
o.default = "15"
o.description = "Если все действующие узлы ещё проходят отбор, смена состава требует такого улучшения суммарной измеренной скорости. Восстановление доступности и скорости не ограничивается этим порогом."

function m.on_after_commit(self)
  sys.call("/etc/init.d/vless-node-curator restart >/dev/null 2>&1")
end

return m
