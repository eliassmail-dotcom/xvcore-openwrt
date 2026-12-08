# Материалы для фикса Issue #6 и диагностики транзакции 2026-12-07

Ветка: `evidence/r07-curator-materials` (от `main`, независимо от PR #5).

Источник: живой продакшн-роутер (Xiaomi AX3000T / OpenWrt 24.10.7 / PassWall 2 + xvcore
`sing-box 1.14.4-lx.38-openwrt-ram-experiment`). Материалы собраны 2026-12-08.

## Санитизация

Все адреса узлов заменены на `node-XX.sanitized.invalid` / `node-domain-XX.sanitized.invalid`,
UUID — на `00000000-0000-0000-0000-XXXXXXXXXXXX`, пароли / reality-ключи / URL подписки —
на `REDACTED-*`. Замена сквозная и согласованная между всеми файлами: структура маршрутизации,
теги, связи outbound и программная логика сохранены. Автоскан на утечки пройден: секретов,
UUID и неожиданных публичных IP в файлах нет.

## Состав

| Путь | Что это |
|---|---|
| `sources/usr/libexec/vless-node-curator` | worker Curator (~64 КБ) |
| `sources/usr/libexec/vless-node-curator-tx` | транзакционный компонент (CLI-обёртка) |
| `sources/usr/lib/lua/vless_curator_tx.lua` | оригинальная библиотека транзакций (durable-журнал; требуется `require "vless_curator_tx"`; добавлена 2026-12-09 по запросу для R07) |
| `sources/etc/init.d/vless-node-curator` | init-скрипт |
| `sources/usr/libexec/vless-node-curator-policy` | policy-компонент |
| `sources/usr/libexec/vless-node-curator-speed-policy` | speed-policy |
| `sources/usr/libexec/vless-node-curator-vless-activity` | vless-activity |
| `sources/usr/libexec/vless-node-curator-current-node` | current-node |
| `sources/usr/libexec/vless-node-curator-reset` | reset |
| `live-json/shunt-acl-default.json` | live JSON ядра в режиме шунта (текущий) |
| `live-json/direct-acl-default.json` | live JSON в режиме прямого VLESS-узла |
| `live-json/shunt-acl-default-2112.json` | копия shunt JSON из архива инцидента (21:12) |
| `tx/tx-pending-sanitized.json` | архивная транзакция 2026-12-07 (санирована) |
| `tx/tx-extract.md` | метаданные tx, хэши, unified diff before→after, наблюдения |
| `logs/curator-loop.log` | журнал аварийного цикла 2026-12-08 11:18–20:20 |
| `logs/passwall2.log` | журнал PassWall 2 с ~20:03 2026-12-08 |
| `logs/shunt-dns-debug.log` | диагностический журнал DNS-инцидента (Issue #7) |

`direct-acl-default.json` захвачен контролируемым переключением глобального узла
2026-12-08 ~22:15 с немедленным возвратом шунта; оба режима проверены (HTTP 204).

## Ключевые наблюдения

1. **Запись транзакции не содержит полей phase/stage**, времени последнего перехода,
   PID или подтверждения рестарта — компонент не может определить стадию остановки
   из самой записи. См. `tx/tx-extract.md`.
2. Tx создана 2026-12-07 21:55:32 (+03), архивация 22:19:56 (~24 мин спустя).
   Diff before→after — ротация urltest-пула: `fallback_node` сменён, из списка
   `urltest_node` убраны два узла.
3. Аварийный цикл 2026-12-08: ~200 рестартов PassWall за ~8.5 ч после ручного обхода
   владельцем управляемой группы (Issue #6).

## Что не сохранилось

- Журнал Curator за 2026-12-07 22:10–22:40 (не пережил отключение электричества).
- Системный журнал с загрузки 2026-12-08 (буфер `logread` начинается с ~21:10) —
  сообщения `recover_transaction` при загрузке не сохранились.
- Подтверждение смены PID ядра после запроса рестарта 2026-12-07 — не зафиксировано.
