[English](F-INDEX.md) · [Русский](F-INDEX.ru.md)

# Старые спеки фич (индекс `F`) — исторический индекс

> Бывший `docs/spec/features/README.md`. Папки перенесены в `tasks/` как `NNNF-name/`
> с сохранением номера (см. [`README.md`](README.ru.md) → «индекс `F`»). Актуальные
> описания фич пишутся заново в [`../features/`](../features/README.ru.md); этот список —
> карта источников для ревизии и таблиц ревизий в `FUNCTIONS/`.


Спецификации функциональности: пользовательские сценарии, поведение UI/ядра, ограничения, критерии готовности.

**Имя папки:** `NNN <название с пробелами>` — см. [`../README.md`](../README.ru.md). Внутри — `spec.md`, при необходимости `plan.md` и `tasks.md`.

**Правила (см. [`../README.md`](../README.ru.md) и [`../tasks/054-spec-reorg-features-vs-tasks.md`](../tasks/054-spec-reorg-features-vs-tasks.md)):**
- В `features/` лежат **только живые продуктовые / архитектурные** концепции.
- Исторические решения (MVP scope, начальный стек), миграции, рефакторы, superseded спеки — в [`../tasks/`](../tasks/).
- Номера монотонные «вперёд». Освобождённые номера (001, 002, 004, 005, 013, 039, 041) — **не переиспользуются**, чтобы archive-ссылки не ломались.

## Индекс

| # | Папка | Кратко | Статус |
|---|-------|--------|--------|
| 003 | [`003 home screen/`](003F-home-screen/) | Главный экран: группы, узлы, контекст-меню, traffic bar, сортировка, node filter | Реализовано |
| 006 | [`006 servers ui/`](006F-servers-ui/) | UI подписок: detail view, toggles, context menu, paste dialog | Реализовано |
| 007 | [`007 config editor/`](007F-config-editor/) | Форматирование JSON в редакторе конфига | Реализовано |
| 008 | [`008 ping and node management/`](008F-ping-and-node-management/) | Mass ping, ping settings, URLTest config, цветовая индикация | Реализовано |
| 009 | [`009 ux and theme/`](009F-ux-and-theme/) | Dark theme, pull-to-refresh, autosave | Реализовано |
| 010 | [`010 quick start and offline/`](010F-quick-start-and-offline/) | Quick Start, auto-refresh, subscription caching | Реализовано |
| 011 | [`011 local ruleset cache/`](011F-local-ruleset-cache/) | Локальный кэш remote .srs rule set файлов | Реализовано |
| 012 | [`012 native vpn service/`](012F-native-vpn-service/) | Нативный VPN-сервис, auto-connect on boot | Реализовано |
| 014 | [`014 dns settings/`](014F-dns-settings/) | DNS серверы, правила, strategy, presets | Реализовано |
| 015 | [`015 speed test/`](015F-speed-test/) | Built-in speed test: ping, download, upload | Реализовано |
| 016 | [`016 statistics and connections/`](016F-statistics-and-connections/) | Statistics by outbound, live connections | Реализовано |
| 017 | [`017 custom nodes and node settings/`](017F-custom-nodes-and-node-settings/) | Custom nodes, overrides, node settings (tag, detour) | Реализовано |
| 018 | [`018 detour server management/`](018F-detour-server-management/) | Multi-hop chains, jump server naming & visibility | Реализовано |
| 019 | [`019 wireguard endpoint/`](019F-wireguard-endpoint/) | WireGuard URI + INI → sing-box endpoint | Реализовано |
| 020 | [`020 security and dpi bypass/`](020F-security-and-dpi-bypass/) | Security hardening, TLS fragment | Частично |
| 021 | [`021 ci cd pipeline/`](021F-ci-cd-pipeline/) | GitHub Actions: checks, build, release | Реализовано |
| 022 | [`022 app settings/`](022F-app-settings/) | Theme, auto-start on boot, keep VPN on exit | Реализовано |
| 023 | [`023 debug and logging/`](023F-debug-and-logging/) | Debug screen, log level, sing-box log viewer | Частично |
| 024 | [`024 load balance/`](024F-load-balance/) | Load Balance через PuerNya fork | Спека |
| 025 | [`025 warp integration/`](025F-warp-integration/) | Cloudflare WARP регистрация и интеграция (one-tap Get WARP) | Реализовано |
| 026 | [`026 parser v2/`](026F-parser-v2/) | Sealed `NodeSpec` + 3-слойный pipeline parser/builder | Реализовано |
| 027 | [`027 subscription auto update/`](027F-subscription-auto-update/) | Auto-refresh подписок: 4 триггера + spam-gates | Реализовано |
| 028 | [`028 antidpi sni obfuscation/`](028F-antidpi-sni-obfuscation/) | Mixed-case SNI как post-step | Реализовано |
| 029 | [`029 haptic feedback/`](029F-haptic-feedback/) | Тактильный отклик на ключевых действиях | Реализовано |
| 030 | [`030 custom routing rules/`](030F-custom-routing-rules/) | Unified `CustomRule` + inline и SRS-rules | Реализовано |
| 031 | [`031 debug api/`](031F-debug-api/) | Localhost HTTP-сервер для интроспекции | Реализовано |
| 032 | [`032 quick connect/`](032F-quick-connect/) | QS-tile + home shortcut | Реализовано |
| 033 | [`033 preset bundles/`](033F-preset-bundles/) | Селектор preset-бандлов | Реализовано |
| 034 | [`034 app icon/`](034F-app-icon/) | Финальная иконка приложения | Реализовано |
| 035 | [`035 mcp server/`](035F-mcp-server/) | MCP-обёртка над Debug API | Спека |
| 036 | [`036 update check/`](036F-update-check/) | Проверка обновлений на launch + manual | Реализовано |
| 037 | [`037 naive proxy/`](037F-naive-proxy/) | NaïveProxy outbound: parser + emit + share-URI | Реализовано |
| 038 | [`038 crash diagnostics/`](038F-crash-diagnostics/) | Crash diagnostics (merged into §043 diagnostics platform) | Реализовано |
| 040 | [`040 backup restore ui/`](040F-backup-restore-ui/) | Backup & restore UI | Реализовано |
| 042 | [`042 health watchdog/`](042F-health-watchdog/) | Health watchdog (heartbeat metrics + auto-recovery) | Реализовано |
| 043 | [`043 applog per-source quotas/`](043F-applog-per-source-quotas/) | Diagnostics platform (Debug API + AppLog + Crash diagnostics) | Реализовано |
| 044 | [`044 per-app traffic profiler/`](044F-per-app-traffic-profiler/) | Per-app traffic profiler | Реализовано (v1.7.0) |
| 045 | [`045 tls ech/`](045F-tls-ech/) | TLS ECH (Encrypted Client Hello) | Спека |
| 046 | [`046 tunnel apps split-tunneling/`](046F-tunnel-apps-split-tunneling/) | Tunnel apps: OS-level split-tunneling | Реализовано (v1.7.1) |
| 047 | [`047 public intent api/`](047F-public-intent-api/) | Public Intent API (Tasker / automation) | Спека |
| 048 | [`048 home-node-filters/`](048F-home-node-filters/) | Фильтры узлов на главном экране (`NodeFilter`) | Реализовано |
| 070 | [`070 sort-options/`](070F-sort-options/) | Опции сортировки узлов | Реализовано |
| 071 | [`071 manual-node-reorder/`](071F-manual-node-reorder/) | Ручной порядок узлов (drag-reorder) | Реализовано |
| 074 | [`074 add-server-wizard/`](074F-add-server-wizard/) | Мастер добавления сервера | Реализовано |
| 076 | [`076 settings-and-config-lifecycle/`](076F-settings-and-config-lifecycle/) | Жизненный цикл настроек и сборки конфига | Реализовано |
| 097 | [`097 awg2-amneziawg2/`](097F-awg2-amneziawg2/) | AmneziaWG / AWG2 + XHTTP (core-swap на sing-box-lx) | Реализовано (v2.0.0) |
| 105 | [`105 support-message/`](105F-support-message/) | Сообщение поддержки | Реализовано (v2.0.0) |
| 117 | [`117 dns-rework/`](117F-dns-rework/) | DNS-rework под sing-box 1.14 | Реализовано (v2.0.6) |
| 118 | [`118 subscription-fetch-identity/`](118F-subscription-fetch-identity/) | Идентичность fetch'а подписок (User-Agent и пр.) | Реализовано (v2.0.6) |
| 119 | [`119 vpn-mode/`](119F-vpn-mode/) | VPN Mode (vpn / proxy / vpn_proxy), data-driven вкладка | Реализовано |
| 120 | [`120 template-engine-typed-vars-and-if/`](120F-template-engine-typed-vars-and-if/) | Типизированный движок шаблона + декларативный `#if` | Реализовано |
| 121 | [`121 libbox-1.14-adoption/`](121F-libbox-1.14-adoption/) | Адаптация на ядро sing-box 1.14 (libbox 1.14 API) | Реализовано |
| 122 | [`122 commandclient-migration/`](122F-commandclient-migration/) | Переход управляющего канала на libbox CommandClient (отказ от Clash API) | Реализовано |
| 123 | [`123 subscription-model/`](123F-subscription-model/) | Модель подписок BoxService / CommandClient (три клиента, энергомодель) | Реализовано |
| 124 | [`124 background-mode-tunnel-sleep/`](124F-background-mode-tunnel-sleep/) | Tunnel sleep mode (`never`/`lazy`/`always`): pause/wake туннеля ради батареи; инвариант «нет утечки на паузе» | Реализовано |
| 125 | [`125 configurable-channels/`](125F-configurable-channels/) | Настраиваемые каналы роутинга (CRUD ≤10, node_filter, auto-двойник) | Реализовано (v2.6.0) |
| 126 | [`126 first-run-wizard/`](126F-first-run-wizard/) | Мастер первого запуска | Реализовано (v2.8.0) |
| 127 | [`127 xhttp-full-url-params/`](127F-xhttp-full-url-params/) | Полный XHTTP: URL-параметры транспорта | Реализовано (v2.8.0) |
| 128 | [`128 idle-suspend/`](128F-idle-suspend/) | Idle-suspend туннеля (`route.lx_idle_suspend`, kernel SPEC 020) | Реализовано (v2.8.2) |
| 129 | [`129 file-subscription/`](129F-file-subscription/) | Подписка из файла (`file:<uuid>`) + редактируемый источник online↔file | Реализовано (v2.8.2) |
| 130 | [`130 masque-warp-transport/`](130F-masque-warp-transport/) | MASQUE-транспорт для WARP (QUIC/CONNECT-IP) | Реализовано (v2.9.0) |
| 234 | [`234 server-folders/`](234F-server-folders/) | Папки серверов (folder): контейнер ручных серверов, per-member toggle, перенос между папками | Реализовано |
| 236 | [`236 folder-server-testing/`](236F-folder-server-testing/) | Test servers в папке: headless probe (CommandServer без tun), пороги шкалы, disable slow / delete unreachable / sort by ping | Реализовано |
| 248 | [`248 detour-channels/`](248F-detour-channels/) | Detour-каналы: канал §125 с галкой «Use as detour» как переключаемая прослойка для detour серверов/папок/подписок (⚙; галка = разрешение, целью правил канал остаётся — §274; циклы ловит fatal-детектор §254) | Реализовано |
| 392 | [`392 node-diagnostics/`](392F-node-diagnostics/) | Diagnostics на экране узла: GET через узел по тегу (kernel SPEC 058 `GetURLViaOutbound`) с показом сырого ответа — exit-IP/гео/`warp=`; ветка probe (VPN off) ↔ боевое ядро (VPN on) | DEVICE-PENDING |
| 393 | [`393 directions/`](393F-directions/) | Directions: рефакторинг каналов, бэкап v1.1, цепочки, паритет с лаунчером | ТЗ |
| 439 | [`439 storage-contract-1-0/`](439F-storage-contract-1-0/) | Хранение `lxbox_settings.json` в форме записей контракта 1.0 (`sources[]`, `rules[]`, `dns{}`), миграция при загрузке с копией `.v0.bak`, ссылки на узлы `{folder_id, tag}` (NodeLink), экспорт LX Backup — срез хранения | Реализовано, DEVICE-PENDING (2.23.3) |
| 417 | [`417 workspaces/`](417F-workspaces/) | Workspaces: именованные копии состояния (настройки + кэш подписок + .srs); Load = автосохранение текущего → копия → перечитать без рестарта → пересборка → VPN; Save as; без переезда файлов | DEVICE-PENDING |
| 554 | [`554 schema-driven-node-editor/`](554F-schema-driven-node-editor/) | Редактор узла по схеме реестра: форма строится из схемы, проверка — санитайзер | Сырая идея, на доработку |
| 584 | [`584 openvpn-import/`](584F-openvpn-import/) | Импорт профилей OpenVPN `.ovpn` → endpoint `openvpn-client`: файл, вставка или подписка, опознание по содержимому, форма нового узла и настройки готового; разбор общий с лаунчером | Реализовано 22.12.2026 |

## Демотированные / superseded (теперь в `../tasks/`)

| Старый № | Что было | Куда переехало |
|----------|----------|----------------|
| 001 | Mobile stack decision | [`../tasks/055-mobile-stack-decision/`](../tasks/055-mobile-stack-decision/) |
| 002 | MVP scope | [`../tasks/056-mvp-scope-historical/`](../tasks/056-mvp-scope-historical/) |
| 004x | Subscription parser v1 (superseded by §026) | [`../tasks/057-subscription-parser-v1-superseded/`](../tasks/057-subscription-parser-v1-superseded/) |
| 005x | Config generator v1 (superseded by §026) | [`../tasks/058-config-generator-wizard-v1-superseded/`](../tasks/058-config-generator-wizard-v1-superseded/) |
| 013 | Routing v1 (superseded by §030) | [`../tasks/059-routing-v1-superseded/`](../tasks/059-routing-v1-superseded/) |
| 039 | libbox 1.13 migration (one-shot) | [`../tasks/060-libbox-1-13-migration/`](../tasks/060-libbox-1-13-migration/) |
| 041 | DNS rules refactor (live spec → §014) | [`../tasks/061-dns-rules-refactor/`](../tasks/061-dns-rules-refactor/) |
