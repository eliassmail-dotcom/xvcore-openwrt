# xv. Core for OpenWrt

Автономный транспортный слой для существующего VPN-шлюза телевизора (PassWall 2 + VLESS Node Curator). Не заменяет архитектуру управления VPN.

**Статус: R05-ротация и YouTube на ТВ прошли live-приёмку на целевом роутере 2026-12-01.** Это подтверждает конкретный принятый срез на Xiaomi AX3000T, но не означает публикацию универсального установочного релиза или автоматическое принятие новых версий всех компонентов. Полные SHA-256 критичных runtime-файлов сняты 2026-12-01; package-level inventory и provenance остаются частичными. См. [эксплуатационный runbook](docs/MAINTENANCE-R05.md).

- `main` — проверенные стабильные релизы; первоначально только контракт проекта.
- `develop` — разработка интеграции, тесты и release candidates.
- Ядро: [sing-box/platform/openwrt-xvcore](https://github.com/eliassmail-dotcom/sing-box/tree/platform/openwrt-xvcore), исходная база LX.38, SHA `4dea079f1275d6a31f314ac22ba3416c94458314`.
- Цель: Xiaomi AX3000T / OpenWrt 24.10.7 / Linux ARM64 Cortex-A53.

## Эксплуатация и обновления

- [MAINTENANCE-R05.md](docs/MAINTENANCE-R05.md) — единая точка входа для сопровождения.
- [PASSWALL2-UPSTREAM-R05.md](docs/PASSWALL2-UPSTREAM-R05.md) — обновление PassWall 2 и повторное применение интеграции.
- [XVCORE-UPDATE-R05.md](docs/XVCORE-UPDATE-R05.md) — обновление бинарника и совместимости JSON.
- [CURATOR-UPDATE-R05.md](docs/CURATOR-UPDATE-R05.md) — офлайн-патчинг Curator и сохранение state.
- [ROTATION-UPDATE-R05.md](docs/ROTATION-UPDATE-R05.md) — шесть runtime-файлов и live-приёмка.
- [HEALTH-AND-RECOVERY-R05.md](docs/HEALTH-AND-RECOVERY-R05.md) — мониторинг, reset и восстановление.
- [Runtime inventory snapshot](deployment/r05-runtime-inventory.lock) — полные SHA-256 критичных файлов живого роутера; package-level inventory остаётся частичным.

## Границы
Сохраняем импорт/фильтрацию подписок, правила, DNS, firewall, LuCI и пулы PassWall; измерения скорости, политику ранжирования, транзакции и восстановление Curator. Точечные изменения только для передачи транспортных параметров и совместимости с xv. Core. Единая локальная настройка ядра без отдельного демона. Не используем Яндекс Cloud, генератор YC, iOS, удалённые SRS или обязательное автообновление. Xray сохраняется для отката.

## Структура будущего комплекта
`core/`, `passwall2/`, `curator/`, `luci-app-xvcore/`, `scripts/`, `tests/`, `docs/`, `.github/workflows/`.

Разработчик готовит код, сборку, тесты и пакет; Оператор устанавливает, проверяет на устройстве, возвращает диагностику и сопровождает. Установка только после проверки ресурсов, резервной копии и возможности независимого отката. Production — только после подтверждённой приёмки на роутере.

На роутере также установлен, но не используется `xray-core 26.11.9-r1`: активный транспорт PassWall 2 — `/usr/bin/xvcore`. Не удалять Xray автоматически; возможную очистку рассматривать отдельно.

Не коммитить действующие подписки, UUID, ключи, конфиги пользователя, приватные бэкапы и журналы с секретами.
