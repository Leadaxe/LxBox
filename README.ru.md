# L×Box

[English](README.md) | **Русский**

[![GitHub](https://img.shields.io/badge/GitHub-Leadaxe%2FLxBox-blue)](https://github.com/Leadaxe/LxBox)
[![License](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)
[![Version](https://img.shields.io/github/v/release/Leadaxe/LxBox?label=version)](https://github.com/Leadaxe/LxBox/releases)
[![Dart](https://img.shields.io/badge/Dart-3.11%2B-blue)](https://dart.dev/)

**Одна кнопка для новичка — практически безграничные возможности для эксперта.**

L×Box — бесплатный VPN- и прокси-клиент для Android с открытым исходным кодом на базе ядра [sing-box-lx](https://github.com/Leadaxe/sing-box-lx), форка [sing-box](https://sing-box.sagernet.org/).

Первый защищённый туннель запускается одним нажатием — через бесплатный Cloudflare WARP. Никаких сложных настроек: установите приложение и пользуйтесь. Подписка добавляется обычной ссылкой и сразу готова к работе.

Опытным пользователям L×Box даёт полный контроль над сетевым трафиком:

- более 12 протоколов, работающих одновременно в любых комбинациях, включая WireGuard · AmneziaWG · Tailscale · VLESS (Reality, XHTTP) · Shadowsocks · Trojan · VMess · Hysteria2 · TUIC · OpenVPN;
- любые сочетания серверов, многоступенчатые цепочки туннелей, балансировка трафика и автовыбор соединения;
- маршрутизация по приложениям, доменам, IP-адресам и другим признакам;
- тонкая настройка DNS;
- инструменты анализа и профилирования сетевого трафика.

Вы сами решаете, насколько глубоко погружаться в настройки. Без рекламы, без телеметрии, без аккаунта L×Box. Интерфейс на русском и английском.

<p align="center">
  <a href="https://f-droid.org/ru/packages/com.leadaxe.lxbox/"><img src="https://f-droid.org/badge/get-it-on-ru.png" alt="Доступно на F-Droid" height="80"></a>
  <a href="https://play.google.com/store/apps/details?id=com.leadaxe.lxbox"><img src="https://play.google.com/intl/en_us/badges/static/images/badges/ru_badge_web_generic.png" alt="Доступно в Google Play" height="80"></a>
  <a href="https://github.com/Leadaxe/LxBox"><img src="docs/badges/get-it-on-github.png" alt="Get it on GitHub" height="80"></a>
</p>

**[Скачать последний релиз](https://github.com/Leadaxe/LxBox/releases/latest)** | **[English README](README.md)** | **[Руководство пользователя](docs/USER_GUIDE.ru.md)** | **[Поддержать проект](docs/DONATE.ru.md)** | **[Реестр публичных серверов](docs/PUBLIC_SOURCES.ru.md)**

---

## Для чего L×Box

- **VLESS, WARP и Tailscale одновременно.** Android разрешает только один активный `VpnService`, поэтому приложение VLESS, приложение Cloudflare WARP и приложение Tailscale вместе не работают: кто стартовал последним, тот и забирает туннель. L×Box запускает все три как исходящие и endpoint'ы внутри одного ядра, а правила маршрутизации решают, куда идёт трафик.
- **Прокси через WARP.** Трафик выходит через ваш сервер VLESS, а затем через Cloudflare WARP, и сайт назначения не видит адрес VPS. Собирается как **цепочка** (явный многохоповый маршрут в интерфейсе) или как **detour** (один узел идёт через другой). Оба варианта проверяются до сборки конфига: детектор циклов и задержка по каждому хопу.
- **Tailnet с телефона без приложения Tailscale.** Endpoint `tailscale` работает внутри ядра: MagicDNS, exit node и пинг устройств.
- **Устойчивые протоколы.** REALITY, XHTTP, фрагментация TLS, ECH, отпечатки uTLS, обфускация AmneziaWG 1.x/2.0 и MASQUE поверх QUIC — настраивается на каждом узле.
- **Много подписок.** Импорт по URL, из файла, по QR или вставленной ссылке; схлопывание повторов, выключение отдельных серверов, переписывание правилами фильтра, автообновление по шести триггерам с защитой от лишних запросов.
- **Беречь батарею.** Ядро приостанавливает недоступные туннели вместо повторных попыток в цикле, а автообновление подписок не шлёт запросы пачкой.

## Частые вопросы

**L×Box бесплатный?** Да — свободный и открытый, лицензия GPL-3.0, без рекламы, трекеров, аналитики и без учётной записи.

**Чем отличается от sing-box for Android (SFA)?** SFA — эталонный клиент команды SagerNet: ему отдают сырой JSON. У L×Box полный интерфейс для подписок, узлов, маршрутизации, DNS и диагностики и своё ядро (`sing-box-lx`): AmneziaWG 2.0, нативный XHTTP, исходящий MASQUE, round-robin-балансировщик и idle-suspend простаивающих туннелей. Сырой JSON тоже работает — есть редактор конфига и закрепление конфига.

**Чем отличается от Hiddify, NekoBox или Karing?** Тем, куда может вести правило. В этих клиентах правило отправляет трафик в Proxy, Direct или Block. В L×Box правило отправляет трафик в Направление — именованную группу серверов, и одновременно работает любое число Направлений: разные приложения и сайты в одно и то же время выходят через разные серверы. Прокси, Cloudflare WARP, AmneziaWG и узел Tailscale работают вместе в одном VPN-слоте Android, между ними строятся цепочки, а по каждому соединению видно, какое правило и какой выход сработали.

L×Box поставляет свой форк ядра — [sing-box-lx](https://github.com/Leadaxe/sing-box-lx). На него опираются и другие проекты: Hiddify в [благодарностях](https://github.com/hiddify/hiddify-app#️-acknowledgements) называет `Leadaxe/sing-box-lx` и `Leadaxe/utls-lx` среди проектов, чьи наработки вошли в его собственный форк sing-box (на ноябрь 2026).

**Нужен root?** Нет.

**Есть Cloudflare WARP?** Да — одно нажатие «Получить WARP» регистрирует учётную запись и создаёт ключи WireGuard или MASQUE на устройстве. Приватный ключ не покидает телефон. Ключи лицензии WARP+ поддерживаются.

**Где скачать?** [GitHub Releases](https://github.com/Leadaxe/LxBox/releases/latest), [F-Droid](https://f-droid.org/ru/packages/com.leadaxe.lxbox/) и [Google Play](https://play.google.com/store/apps/details?id=com.leadaxe.lxbox).

---

## Назначение и условия использования

**L×Box — профессиональный инструмент настройки сетевой безопасности, маршрутизации и проверки работоспособности сети.**

Использование L×Box разрешается только при строгом соблюдении законов страны, на территории которой инструмент применяется. Любое использование в нарушение этих законов запрещено. Полную ответственность за соблюдение законодательства несёт пользователь.

---

## Скриншоты

<p align="center">
<img src="docs/screenshots/home.jpg" width="240" alt="Главный экран"/>
<img src="docs/screenshots/routing.jpg" width="240" alt="Маршрутизация"/>
<img src="docs/screenshots/statistics.jpg" width="240" alt="Статистика"/>
</p>
<p align="center">
<img src="docs/screenshots/speed_test.jpg" width="240" alt="Тест скорости"/>
<img src="docs/screenshots/dns_settings.jpg" width="240" alt="Настройки DNS"/>
<img src="docs/screenshots/vpn_settings.jpg" width="240" alt="Настройки VPN"/>
</p>
<p align="center">
<img src="docs/screenshots/routing_rules.jpg" width="240" alt="Правила маршрутизации"/>
<img src="docs/screenshots/app_picker.jpg" width="240" alt="Выбор приложений"/>
<img src="docs/screenshots/app_settings.jpg" width="240" alt="Настройки приложения"/>
</p>

---

## Возможности

Каждая возможность ниже описана как спецификация «чёрного ящика» в
**[каталоге фич](docs/spec/features/README.ru.md)**: что она обещает
пользователю, что принимает и отдаёт, где заканчивается. За точным
поведением — туда; разделы ниже — обзор.

| Область | Спецификация |
|---------|--------------|
| Подписки, файловые и вставленные источники, автообновление, отключение узлов | [001-SUBSCRIPTIONS](docs/spec/features/001-SUBSCRIPTIONS/FEATURE.ru.md) |
| Импорт ссылок и конфигов: VLESS, VMess, Trojan, Shadowsocks, Hysteria2, TUIC, AnyTLS, NaïveProxy, SSH, SOCKS, HTTP, WireGuard, AmneziaWG, MASQUE, Tailscale, Xray и sing-box JSON | [002-NODE_IMPORT](docs/spec/features/002-NODE_IMPORT/FEATURE.ru.md) |
| Сборка конфига sing-box: шаблон, переменные, жизненный цикл настроек | [003-CONFIG_BUILD](docs/spec/features/003-CONFIG_BUILD/FEATURE.ru.md) |
| Правила маршрутизации, пресеты, кэш rule-set, Направления | [004-ROUTING](docs/spec/features/004-ROUTING/FEATURE.ru.md) |
| DNS: серверы, правила, группы, FakeIP, кэш | [005-DNS](docs/spec/features/005-DNS/FEATURE.ru.md) |
| Detour, цепочки хопов, балансировка | [006-DETOUR_AND_BALANCE](docs/spec/features/006-DETOUR_AND_BALANCE/FEATURE.ru.md) |
| Главный экран: список узлов, фильтры, сортировка, папки, активный узел | [007-NODE_LIST](docs/spec/features/007-NODE_LIST/FEATURE.ru.md) |
| Свои узлы, настройки узла, мастер добавления сервера | [008-NODE_EDITOR](docs/spec/features/008-NODE_EDITOR/FEATURE.ru.md) |
| Пинг, URLTest, диагностика узла, автоотключение, тест скорости | [009-NODE_HEALTH](docs/spec/features/009-NODE_HEALTH/FEATURE.ru.md) |
| Туннель: запуск и остановка, режимы VPN и Proxy, автозапуск, сон, восстановление | [010-VPN_SERVICE](docs/spec/features/010-VPN_SERVICE/FEATURE.ru.md) |
| Раздельное туннелирование по приложениям | [011-SPLIT_TUNNELING](docs/spec/features/011-SPLIT_TUNNELING/FEATURE.ru.md) |
| Живой статус, соединения, статистика, трафик по приложениям, трасса DNS | [012-LIVE_STATE](docs/spec/features/012-LIVE_STATE/FEATURE.ru.md) |
| Журналы, отчёты о сбоях, дамп диагностики, Debug API | [013-DIAGNOSTICS](docs/spec/features/013-DIAGNOSTICS/FEATURE.ru.md) |
| Quick Connect, Intent API, интеграция с Tasker | [014-AUTOMATION](docs/spec/features/014-AUTOMATION/FEATURE.ru.md) |
| Cloudflare WARP: регистрация в один тап, узлы WireGuard и MASQUE | [015-WARP](docs/spec/features/015-WARP/FEATURE.ru.md) |
| Обход DPI: фрагментация TLS, приёмы с SNI, ECH, REALITY, XHTTP | [016-DPI_HARDENING](docs/spec/features/016-DPI_HARDENING/FEATURE.ru.md) |
| Резервная копия, восстановление, перенос на десктоп, контракт хранения | [017-BACKUP_AND_STORAGE](docs/spec/features/017-BACKUP_AND_STORAGE/FEATURE.ru.md) |
| Наборы настроек (workspaces) | [018-WORKSPACES](docs/spec/features/018-WORKSPACES/FEATURE.ru.md) |
| Редактор конфига и закрепление конфига | [019-CONFIG_EDITOR](docs/spec/features/019-CONFIG_EDITOR/FEATURE.ru.md) |
| Настройки приложения, тема, локализация, первый запуск, проверка обновлений | [020-APP_SHELL](docs/spec/features/020-APP_SHELL/FEATURE.ru.md) |
| Шаблон конфига, его язык и язык пресетов; расширение клиента через шаблон | [024-TEMPLATE](docs/spec/features/024-TEMPLATE/FEATURE.ru.md) |
| Реестр контракта: схемы протоколов, санитайзинг узлов, гейт сборки, коды предупреждений | [025-CONTRACT_REGISTRY](docs/spec/features/025-CONTRACT_REGISTRY/FEATURE.ru.md) |
| Направления: адресаты маршрутизации vpn-N, direct-out, block | [026-DIRECTIONS](docs/spec/features/026-DIRECTIONS/FEATURE.ru.md) |
| Debug API: локальный HTTP-интерфейс для автоматизации и диагностики | [027-DEBUG_API](docs/spec/features/027-DEBUG_API/FEATURE.ru.md) |
| Профайлер трафика: журнал соединений по приложениям, атрибуция, трасса DNS | [028-TRAFFIC_PROFILER](docs/spec/features/028-TRAFFIC_PROFILER/FEATURE.ru.md) |
| Локализация: языки, модель «английский как ключ», процесс перевода | [029-LOCALIZATION](docs/spec/features/029-LOCALIZATION/FEATURE.ru.md) |
| Tailscale: телефон как узел вашей сети tailnet внутри VPN | [030-TAILSCALE](docs/spec/features/030-TAILSCALE/FEATURE.ru.md) |

<details>
<summary><strong>Серверы и подписки</strong> — все источники прокси в одном месте</summary>

Добавляйте серверы по URL подписки, прямой ссылке, WireGuard URI/INI, Amnezia `vpn://`-ссылке, raw sing-box JSON — отдельным outbound'ом или **конфигом целиком**, из которого приезжают узлы, группы автовыбора и цепочки detour — или через **Import from file…** (локальный `.txt`/`.json`; файл более чем с одной нодой становится файловой подпиской). Умный диалог вставки определяет формат автоматически и показывает превью. Включение/отключение подписок без удаления. Офлайн-rehydrate — ноды восстанавливаются из кеша тела при старте приложения.

- **13 протоколов**: VLESS (вкл. постквантовое шифрование ML-KEM-768), VMess, Trojan, Shadowsocks, Hysteria2, **TUIC v5**, **NaïveProxy**, **AnyTLS**, SSH, SOCKS, WireGuard (вкл. **AmneziaWG / AWG 2.0** — `awg://` URI, AmneziaWG `.conf`, **Amnezia `vpn://`-ссылки**, JSON), **MASQUE** (Cloudflare WARP — `masque://`, QUIC/HTTP-3), **Tailscale** (endpoint sing-box, который сам входит в ваш tailnet; пресет Tailscale даёт каждому узлу его MagicDNS-сервер и ведёт трафик tailnet к нему через `preferred_by`, без жёстких правил `.ts.net` и маршрутов `100.64.0.0/10`)
- Форматы: Base64, Xray JSON Array (вкл. цепочки dialerProxy и все протоколы массива), plain text, sing-box JSON — outbound, массив, конфиг целиком или массив конфигов, с группами и цепочками `detour`
- **Дедупликация узлов** — один сервер, перечисленный в подписке несколько раз, становится одним узлом
- **Авто-узлы** — провайдерский пункт «Авто | Лучший сервер» приезжает одним узлом с пулом внутри: в строке виден режим и состав (`🔀 [15/7]` — балансировка, `🎯 [3]` — один быстрейший). Свой авто-узел можно собрать в папке: «Add auto node…» — членство по regex-правилу, списку галочками или «все серверы папки»
- **Отключение отдельных узлов** — переключатель у каждого узла подписки; выбор привязан к устойчивому хешу узла и переживает обновления, перезапуски и переименования у провайдера
- **Filters — правила обработки подписки** — применяются при импорте и каждом обновлении: условия `путь оператор значение` (contains/equals/regex, Not, AND/OR), действия **Disable** / **Enable** (последнее сработавшее правило побеждает — связка «выключить всё → включить NL» работает как белый список) / **Replace** (замена значения по пути, с карманами `$1`,`$2`… из regex-групп). Вкладка **Matches** показывает эффект правила до сохранения
- **Inspect node** — тап по узлу подписки: вкладка JSON (как узел уходит в конфиг) и Source (исходный фрагмент подписки); у Source галка **Decode base64** для закодированных тел
- **Fetch identity** — User-Agent / HWID / device-заголовки настраиваются per-подписка (Default = глобальные, Custom = свой набор); панели с HWID-гейтом вместо заглушки «App not supported» отдают реальные узлы
- **«При обновлении»** — реакция на новый состав узлов: только пересобрать конфиг (по умолчанию), пересобрать и перезагрузить ядро, или ничего не делать; срабатывает лишь когда состав действительно изменился
- **Test servers** — пинг узлов подписки или папки без запуска VPN; при работающем VPN — явный гейт «Stop VPN / Cancel» вместо вранья поверх туннеля
- **Файловая подписка** — многоузловой локальный файл живёт как подписка с бейджем `file`; **Edit source…** меняет URL или переключает online↔file без пересоздания
- Per-subscription интервал обновления (1–168 ч), заголовок `profile-update-interval` уважается; опция «обновлять и выключенные подписки»
- Subtitle строки подписки: `124 nodes · 🔄 24h · 🕐 3h ago · (2 fails)`; имя из `Content-Disposition` (RFC 5987)
- **Get WARP** — Cloudflare WARP в один тап (WireGuard или MASQUE), см. ниже
- **Tailscale** — телефон входит в вашу сеть tailnet как узел, см. ниже
</details>

<details>
<summary><strong>Get WARP</strong> — Cloudflare WARP в один тап, ключи генерятся на устройстве</summary>

Пункт **Get WARP** на экране серверов → регистрируется туннель к Cloudflare и добавляется как узел. Без копипасты конфигов с чужих сайтов-генераторов.

- **Транспорт**: **WireGuard** (по умолчанию) или **MASQUE** (CONNECT-IP поверх QUIC/HTTP-3, fallback HTTP/2 — часто выходит с заграничного IP и выглядит для DPI как обычный HTTPS). Для MASQUE выбираются h3/h2, SNI, idle/keep-alive.
- **Регистрация на устройстве**: приватный ключ генерится на телефоне и не покидает его — в Cloudflare (`api.devices.cloudflare.com`; запасной хост `api.cloudflareclient.com`, если первый недоступен — оба перечислены в asset `warp_endpoints.json`) уходит только публичный (WireGuard — X25519, MASQUE — ECDSA P-256). Чужие воркеры-генераторы не используются: они отдают приватник, сгенерированный на их сервере.
- **Add Amnezia obfuscation** (транспорт WireGuard): маскирует WARP-handshake от DPI junk-трафиком, имитирующим QUIC-Initial (по умолчанию) или SIP; SNI, level и Jc/Jmin/Jmax — под *Advanced*. Включайте, когда чистый WARP режут или троттлят.
- **Persistent keepalive** — поле в *Advanced* (по умолчанию 25 с): без него оператор закрывает UDP-маппинг NAT при простое, и узел молча отваливается.
- **Свой endpoint** — ручной `IP:port` под *Advanced*; у MASQUE — выбор порта из проверенных рабочих.
- **SCAN WARP** — кнопка **Make experiment** в визарде создаёт папку-эксперимент: генерирует пул WARP-вариантов (WireGuard / AWG / MASQUE h2/h3) по диапазонам адресов Cloudflare и прогоняет пингом; мёртвые узлы выключаются сами. Поиск рабочего эндпоинта на конкретной сети без ручного перебора.
- **WARP+** (опционально): license key под *Advanced* привязывает WARP+ (Argo Smart Routing). Пусто = бесплатный WARP.
- **Идемпотентность**: повторный тап переиспользует закешированный аккаунт; *Re-register* создаёт новый.
- См. [спеку WARP](docs/spec/tasks/025F-warp-integration/spec.md)
</details>

<details>
<summary><strong>Tailscale</strong> — телефон как узел вашей сети tailnet</summary>

**Add server → Tailscale** собирает endpoint `tailscale`: auth key, hostname, control URL. Узел работает внутри ядра, приложение Tailscale не нужно.

- **Пресет «Tailscale networks»**, включён по умолчанию, обслуживает каждый узел Tailscale в конфиге: адреса сети идут через узел, имена сети разрешает MagicDNS самого узла. Узел исключается переключателем **Skip presets**.
- **Exit node**: узел с заданным `exit_node` это обычный выход, он виден в Направлениях и в автовыборе. Узел без него даёт доступ только в сеть.
- **NETWORKS** на главном экране показывает узлы без выхода и их состояние: `running`, `sign-in needed`, `stopped`.
- **Вкладка Network** узла: состояние, вход и выход из аккаунта, свой узел, устройства сети, выбор exit node, пинг устройства с путём (напрямую или через ретранслятор).
- См. спеки: [пресет Tailscale](docs/spec/tasks/578-tailscale-preset-template-for-each.md), [NETWORKS на главном экране](docs/spec/tasks/579-networks-pseudo-direction.md), [вкладка Network](docs/spec/tasks/581-tailscale-network-tab.md)
</details>

<details>
<summary><strong>Автообновление подписок</strong> — 6 триггеров, жёсткие гейты против спама</summary>

Подписки обновляются в фоне без спама провайдерам. Каждый запрос зажат в рамки, процессов в свободном полёте нет.

- **Триггеры**: запуск приложения · возврат из фона · через 2 мин после активации туннеля · раз в час · сразу по остановке туннеля · ручной ⟳ (force)
- **Гейты**: `minRetryInterval=15min` (переживает рестарт через `lastUpdateAttempt`), `maxFailsPerSession=5`, `10s ± 2s` между подписками, dedup-флаги от параллельных прогонов и двойных кликов
- Crash-safe init sweep: зависший `inProgress` на диске сбрасывается в `failed`
- Пересборка конфига **никогда** не ходит в сеть — только локальная сборка из загруженных узлов
- См. [спеку автообновления](docs/spec/tasks/027F-subscription-auto-update/spec.md)
</details>

<details>
<summary><strong>Главный экран</strong> — подключение и управление узлами</summary>

Запуск/остановка туннеля одним нажатием с анимированным статусом. Выбор Направления, сортировка узлов по пингу/имени/вручную, массовый пинг. Панель трафика с реалтайм-скоростью, числом соединений и аптаймом.

- **Строка узла**: `[ACTIVE] ПРОТОКОЛ · · · 50MS` — лейбл протокола из типа outbound, пинг справа с цветом по задержке; подзаголовок `ПРОТОКОЛ · транспорт · security` (`VLESS·xhttp·TLS`, `WG·awg2`) — видно, что внутри узла, не открывая JSON
- **Авто-узлы в списке** — строка показывает режим и живой состав пула (`🔀 [15/7]` с флагами стран); экран деталей узла знает про режимы urltest
- **⚠-граф зависимостей** — если узел с пингом ERR является detour'ом для других узлов или DNS-серверов, у имени появляется ⚠; тап открывает список пострадавших с путём зависимости, для DNS-ветки — баннер
- **Пинг per-Направление** — у каждого Направления свои замеры (адрес/таймаут проверки настраиваются per-Направление); непроверенный в этом Направлении узел показывает замер из другого — приглушённо и со значком `~`
- **Filter workspace**: фильтр-панель **Regex · Protocol · Subscribes · Settings** + сводка чипами; у каждой категории своя `!`-инверсия; чипы по транспорту/безопасности (`tcp`/`ws`/`grpc`/`quic`/`xhttp` + `TLS`/`Reality`/`awg`…); фильтры запоминаются per-Направление; regex регистронезависим во всех точках
- **Detour-фильтр tri-state**: показать всё / скрыть detour / только detour
- **Направления** — сколько угодно групп-маршрутов с произвольными тегами (add/rename/delete; `vpn-1` неудаляем), у каждого regex-фильтр узлов, опциональный auto-двойник (`<tag>-auto`, Fastest или Load balance), Include block и другие Направления, стоящие выше по списку
- **Пустое состояние** — при нуле серверов главный экран показывает полноэкранный гайд со ссылкой в Servers и восстановлением из бэкапа вместо мёртвой кнопки Start
- Сортировка Custom с ручным порядком переживает рестарт; long-press: Ping · Use this node · View JSON · Copy URI; «Поделиться URL» без промежуточного диалога
</details>

<details>
<summary><strong>Quick Connect</strong> — VPN без открытия приложения</summary>

- **Плитка в шторке** — тап = вкл/выкл, живой статус (`Connected` / `Connecting…` / …). Добавление через App Settings → General → Quick connect (на Android 13+ системный промпт).
- **Long-press по иконке** на рабочем столе → **Toggle VPN**.
- **Кнопки в уведомлении** — **Stop** / **Reconnect** прямо в постоянном уведомлении; работают даже при убитом UI-процессе.
- Первый запуск коротко показывает приложение ради системного VPN-диалога (требование Android); дальше — без вспышек UI. Плитка переживает OOM-kill сервиса и не врёт «Connected».
</details>

<details>
<summary><strong>Маршрутизация</strong> — единая модель правил</summary>

Блокировка рекламы, прямая маршрутизация .ru-доменов, BitTorrent через выбранное Направление, per-app, приватные подсети. Каждое пользовательское правило — единая модель со всеми match-полями параллельно (ИЛИ внутри категории, И между — формула sing-box).

- **4 вкладки**: Directions (Направления) · Presets (read-only каталог → Copy to Rules) · Rules (ваш реестр) · Tunnel apps (split-tunneling уровня ОС)
- **Match-поля**: domain / domain_suffix / domain_keyword, ip_cidr, порты и диапазоны, packages (per-app), протоколы приложений (tls/quic/bittorrent/…), **тип трафика tcp/udp/icmp** (например, UDP напрямую, TCP через туннель), ip_is_private и source_ip_is_private, **inbound** (пакет пришёл через TUN или через локальный прокси), **тип сети** Wi-Fi / Cellular / Ethernet с **Metered networks only** и **wifi_ssid / wifi_bssid**, **Domain regex** и **Package name regex**, remote .srs rule-set
- **Traffic Processing** — закреплённый пресет предобработки первым в списке: sniff, Hijack DNS, резолв адресатов и их настройки в одном месте; выключить/удалить/подвинуть нельзя — на нём держится остальная маршрутизация
- **Action** — Направление, direct или Reject; **Resolve only** (у правил с доменами) только резолвит, маршрут выбирают следующие правила
- **Секция DNS & Resolve** — Answer: Default (DNS Final) / **Dedicated server** (парное DNS-правило резолвит домены правила) / **Fixed IP** (отвечает на домены правила заданными адресами, как запись hosts); **Force IPv4 (drop AAAA)**; **Resolve before routing** со Strategy и полным набором resolve-опций sing-box (DNS-сервер, кэш, TTL, client subnet, таймаут)
- **Raw-JSON правило** — правило можно написать сырым фрагментом `route.rules` для полей, которых нет в форме; синтаксис проверяется при вводе
- **SRS только локально** — без авто-обновлений, ручное скачивание через ☁, правило заблокировано, пока нет кэша
- Drag-reorder, long-press → Delete с подтверждением, dirty-aware save («Discard changes?»), вкладка View с готовым sing-box-фрагментом
- Fallback для несматченного трафика (`route.final`)
- См. [спеку пользовательских правил](docs/spec/tasks/030F-custom-routing-rules/spec.md), [спеку кэша rule-set](docs/spec/tasks/011F-local-ruleset-cache/spec.md)
</details>

<details>
<summary><strong>Балансировка нагрузки</strong> — трафик по пулу серверов</summary>

Auto-группа Направления умеет не только выбирать один быстрейший узел, но и **раскидывать соединения по пулу** из N серверов (round-robin), сохраняя липкость сессий — TLS/авторизация не прыгают между IP.

- **Четыре режима** в редакторе Направления → *Include auto*: **Fastest** (`least_test`) — один лучший узел по задержке; **Load balance** (`round_robin`) — соединения ротируются по пулу живых узлов; **Hold until failure** — текущий узел держится до отказа; **Priority failover** — первый живой узел по порядку списка, с возвратом к более высокому, когда тот оживёт
- **Pool size** — размер пула; **Pool tolerance** — `0` держать пул полным (скорость неважна), `>0` вытеснять медленные в пользу быстрых
- **Sticky session by** — чипы `process` / `domain` / `source ip` / `dest ip` / `dest port`; ключ `process + domain` сажает все соединения одного приложения к одному сайту на тот же сервер пула. Без чипов — чистая ротация
- **View pool** — long-press по auto-узлу → живой пул: `слот · узел · delay`
- На базе балансировщика ядра sing-box-lx (фиксированные слоты, ленивый health-check, slot-hash-липкость)
- См. [спеку балансировщика](docs/spec/tasks/208-urltest-balancer-round-robin.md)
</details>

<details>
<summary><strong>Wi-Fi-зависимая маршрутизация</strong> — разные правила в разных сетях</summary>

Правила вида «в этой Wi-Fi-сети → напрямую» задаются постоянно, без временных хаков. Поля `wifi_ssid` / `wifi_bssid` объединяются по И с остальными условиями правила:

- `wifi_ssid: [HomeWiFi] → direct` — дома мимо VPN
- `wifi_ssid: [OfficeWiFi] AND domain: [*.bank.com] → direct` — банкинг напрямую только в офисной сети
- `rule_set: [geosite-ru] AND wifi_ssid: [HomeWiFi] → ru-direct` — гео-маршрутизация per-Wi-Fi

В редакторе — чипы **Add current** (текущая сеть), **Pick saved** (история посещённых), **Manual**; гейты разрешений Android учтены. История сетей пишется только при явном opt-in (App Settings → Diagnostics), сеть попадает в неё после ≥5 минут на ней, максимум 50 записей.

- См. [спеку условий Wi-Fi](docs/spec/tasks/051-custom-rule-wifi-conditions.md), [обзор фичи](docs/spec/tasks/051-wifi-aware-routing-guide.md)
</details>

<details>
<summary><strong>Цепочки хопов</strong> — маршрут через несколько серверов как источник</summary>

Цепочка — **третий вид источника**, рядом с подписками и серверами: явный маршрут «вы → хоп 1 → хоп 2 → цель», который эмитится одним outbound'ом типа `chain`. Цепочки живут в общем списке источников равноправными строками — включаются, перетаскиваются и ловятся фильтрами как всё остальное.

**Цепочка против detour** — цепочка это **маршрут (источник)**; detour — **свойство отдельного узла** («этот сервер ходит через тот»). Цепочка нужна, когда вы строите сам маршрут; detour — когда одному серверу нужна прослойка перед ним.

- **Позиции в порядке пакета** — `[0]` это первый хоп от вас. Позиция — узел, группа или **Направление**; Направление-хоп делает эту ступень переключаемой на лету
- **Правила состава** — минимум две позиции; без пустых, дублей и самоссылок; вложенная цепочка только позицией 0; ссылка только на цепочку, объявленную **выше** по списку (порядок и исключает циклы)
- **Редактор — единственный рубеж** — этот класс ошибок `sing-box check` пропускает, а `run` роняет, поэтому форма проверяет инварианты старта ядра до того, как конфиг вообще соберётся
- **Послойная диагностика** — узел цепочки → «Диагностика»: каждый хоп с накопленной задержкой и своей ценой (`67 ms → 91 ms (+24) → 96 ms (+5)`). Цена хопа — это разность соседних слоёв, а не собственный замер. Мёртвый слой показывает текст ошибки ядра и помечает всё за собой «не достигнут»
- **Удаление источника вычищает его позиции** из цепочек, со счётчиком на виду; цепочка, упавшая ниже двух позиций, не собирается до починки. Обновление подписки позиции не трогает
- **Полевые правила** — MASQUE позади TCP-хопа требует `vhttp: auto`; WireGuard за TCP-хопом — сервера, реально проксирующего UDP
- Требует ядра **sing-box-lx v1.14.0-lx.27** или новее (пин — `v1.14.8-lx.52`)
</details>

<details>
<summary><strong>Detour</strong> — цепочки серверов («ходить через»)</summary>

Один сервер выходит в интернет через другой: `вы → A → B → интернет`. Зачем: выйти с IP нужной страны через быстрый ближний сервер, пробить блокировку самого сервера или сделать двойной прыжок ради приватности.

- **Единый пикер целей** — detour назначается одному серверу (Node Settings), всей подписке или папке (вкладка Settings), отдельному члену папки; цель — другой сервер, член той же папки или **Направление**
- **Detour-Направления** — галка «Use as detour» делает Направление переключаемой прослойкой: какой именно сервер внутри Направления будет использоваться, решает ядро; Направление при этом остаётся доступно правилам и route final (⚙ в имени)
- **Цепочки** — A через B, B через C; внутри папки цепочки строятся прямо между членами; превью цепочки показывается в настройках подписок и папок
- **Детектор циклов** — замкнутое кольцо останавливает сборку конфига с перечислением виновников; тап по виновнику ведёт к владельцу узла
- **⚠-граф зависимостей** — мёртвый узел, через который ходят другие, помечается на главном экране (см. Главный экран)
- **AmneziaWG поверх WireGuard-детура** работает (ядровый guard снят после end-to-end проверки)
- Вся цепочка живёт внутри одного туннеля L×Box — это не VPN-поверх-VPN на уровне ОС и дешевле по ресурсам
</details>

<details>
<summary><strong>DNS</strong> — группы серверов, отказоустойчивый резолв</summary>

Каталог DNS-серверов (Cloudflare, Google, Yandex, Quad9, AdGuard, OpenDNS — UDP/DoT/DoH) плюс кастомные через JSON. У каждого сервера выбирается Направление (**Outbound/detour**): DNS может ходить и напрямую, и через туннель.

- **DNS-группы** — несколько серверов под одним тегом со стратегией выбора: **Stable** (держится за рабочий), **Fastest** (гонка, липнет к победителю), **Parallel** (каждый запрос гонкой). Своя группа создаётся в редакторе DNS-сервера: тип **Group** рядом с UDP/TLS/HTTPS, участники — галочками из ваших серверов, стратегия и **Error TTL / Win TTL**. Ошибки участников помнятся с TTL — оживший путь сам возвращается в строй; выключенный участник не ломает конфиг (пропускается при сборке с предупреждением, при включении встаёт на место). В списке — бейдж `GROUP · режим · N`, при поднятом туннеле видно текущую цель и состояние участников (ошибки, RTT). Группа ставится всюду, где ставится сервер: дефолтный резолвер, цель DNS-правила
- **Shield DNS** — дефолт свежей установки: группа `dns_shield` из пяти провайдеров, трёх транспортов (UDP/DoT/DoH) и двух путей (напрямую и через VPN) — ни один единичный отказ не выносит резолв целиком
- **ru-DNS тремя путями** — пресет «Ru internet segment» резолвит ru-домены группой `dns_ru` (UDP через Направление пресета, DoT через `vpn-1`, DoH напрямую): мёртвая нода в Направлении не подвешивает ru-сайты
- **Трасса групп в профайлере** — у DNS-события видно, через какую группу шёл запрос, кто из участников ответил и с каким RTT
- **DNS Rules** — отдельный реордер-список: свои правила (**Add user rule**, JSON-фрагмент `dns.rules`), правила включённых пресетов и шаблона, и зеркала DNS-блоков правил маршрутизации — сгруппированы и редактируются на стороне правила-родителя
- DNS Final и Default Domain Resolver — резолвер приложений и внутренний резолвер ядра задаются отдельно
</details>

<details>
<summary><strong>Обход DPI</strong> — приёмы против блокировок</summary>

Три ортогональных приёма — комбинируются на одном outbound.

- **TLS Fragment** — разбивает ClientHello по TCP-сегментам
- **TLS Record Fragment** — разбивает handshake на несколько TLS-записей
- **Mixed-case SNI** — рандомизирует регистр `server_name` (`WwW.gOoGle.CoM`); обходит наивный exact-match DPI региональных провайдеров (по RFC 6066 поле case-insensitive, поведение сервера не меняется). Против фильтрации класса GFW неэффективен
- Все приёмы применяются только к первому хопу (внутренние хопы идут внутри туннеля, локальный DPI их не видит)
- См. [спеку обхода DPI](docs/spec/tasks/020F-security-and-dpi-bypass/spec.md), [спеку обфускации SNI](docs/spec/tasks/028F-antidpi-sni-obfuscation/spec.md)
</details>

<details>
<summary><strong>Haptic feedback</strong> — вибро на события туннеля</summary>

Короткая вибрация на переходах VPN, ошибках и тапах. Уважает системную настройку Android Touch feedback.

- Tap Start/Stop → лёгкий tick; подключение → средний impact; отключение пользователем → лёгкий
- Revoke / heartbeat-fail (только первый, не на каждый тик) → тяжёлый
- Авто-триггеры не вибрируют; throttle 100 мс защищает от спама
- Тумблер в App Settings → Feedback (по умолчанию on)
</details>

<details>
<summary><strong>Тест скорости</strong> — измерение соединения</summary>

Встроенный тест скорости с 10 серверами по миру. Per-server пинг меряет задержку до конкретного сервера скачивания. Параллельные потоки загрузки, upload-тест, история за сессию.

- Серверы: Cloudflare, Hostkey (5 городов), Selectel, Tele2, OVH, ThinkBroadband
- Настраиваемые потоки (1/4/10), метод upload per-server
- История с именем сервера
</details>

<details>
<summary><strong>Статистика и соединения</strong> — что происходит в туннеле</summary>

Три вкладки: **Stats** (реалтайм-трафик по Направлениям с раскрывающимися карточками) · **Conns** (живые соединения) · **Profiler** (запись всех соединений и DNS-резолвов).

- Каждое соединение: хост, протокол, правило, трафик, длительность, цепочка прокси, приложение-владелец с launcher-иконкой; закрытие отдельных соединений
- **Detail sheet** — тап по соединению → все метаданные + Copy JSON для баг-репортов
- **Однобокие соединения** — TCP с трафиком только в одну сторону (↑>0, ↓0) подсвечены с бейджем One-way — признак блокировки
- **Profiler** — system-wide запись: каждый TCP/UDP-open и DNS-резолв на устройстве в реальном времени; фильтры по типу события / приложению / домену-IP; агрегация по домену или IP с CNAME-цепочками, outbound'ами и байтами; детектор проблем (`dnsTimeout`, `tcpReset`); длительность коротких соединений — по меткам ядра
- **Детектор здоровья DNS** — постоянный монитор долей ошибок резолва с баннером решений
- Трасса DNS-групп в деталях DNS-события
</details>

<details>
<summary><strong>Диагностика</strong> — экран Debug, краш-репорты, pprof</summary>

Боковое меню → **Debug**: четыре вкладки.

- **Log** — журнал приложения и ядра; live-тумблер verbose снимает фильтр TRACE/DEBUG без перезапуска
- **Crashes** — отчёты о падениях ядра: Go-трейс сохраняется файлом (в logcat он не попадает — stderr на Android уходит в `/dev/null`), после падения на главном экране появляется плашка; архив уезжает в «Share dump»
- **OOM** — снимки сторожа памяти ядра: memstats, лог и конфиг на момент срабатывания; просмотр, отправка, очистка
- **Profiling** — Go-pprof с живого ядра прямо на устройстве: CPU (10 с), Heap inuse, Allocations, Goroutines; `.pb`-файлы открываются `go tool pprof`
- **Самовосстановление** — если прошлый запуск кончился падением ядра, приложение сбрасывает служебные кэши ядра до старта (битый `cache.db` — частая причина «падает сразу»); конфиги и настройки не трогаются
- Причина неудачного старта — в `last_start_error` (Debug API)
- Для скриптовой диагностики — [Debug API](docs/api/debug-api-reference.md): HTTP-поверхность управления (CRUD подписок и правил, start/stop, конфиг, логи, профайлер)
</details>

<details>
<summary><strong>Настройки VPN</strong> — тюнинг движка</summary>

Три вкладки:

- **Режим работы** — **VPN** (системный туннель, по умолчанию) / **Local proxy** (без туннеля: локальный HTTP+SOCKS-прокси, приложения направляются на него вручную; VPN-слот Android свободен — уживается с другим VPN) / **VPN + Proxy** (одновременно). Прокси-порт настраивается; доступ только с устройства или из локальной сети — LAN-вариант строго с авторизацией по паролю. Трафик туннеля и прокси разводится inbound-матчером правил. Здесь же `Allow VPN bypass`, `Keep VPN on exit` и `System HTTP proxy`
- **System** — **Memory limit**: порог по памяти самого ядра (рантайм Go), Auto — без порога, или 200–768 MB, применяется к работающему ядру сразу; **Tunnel sleep mode** (`never` / `lazy` только в Doze / `always` при выключенном экране)
- **Core** — настройки ядра sing-box карточками: General, Network (в том числе Align MTU to the path), TUN (в том числе список CIDR **Bypass the tunnel** и Split default route), TLS Fragmentation (серверы без detour), **Sniff guard** (прячет первый пакет рукопожатия от релеев, перенаправляющих по SNI), **WireGuard** (Suspend idle tunnels 30 с / Suspend active-route tunnels 5 мин, ленивая сборка, лимит собранных туннелей), QUIC (MASQUE idle timeout)

Все изменения автосохраняются. Параметры URLTest для авто-выбора узла. Блок разрешений (Battery / Notifications / Location / Wi-Fi) — в App Settings → Diagnostics.
</details>

<details>
<summary><strong>Редактор конфига</strong> — для продвинутых</summary>

Просмотр и правка raw sing-box JSON. Построчный редактор: подсветка только видимых строк, номера строк, конфиги на сотни килобайт не вешают UI и клавиатуру; ошибки JSON5 при сохранении показываются с координатами. Конфиги свыше 1 МБ открываются read-only с подсказкой (Share → внешний редактор → Load from file). Сохранение, вставка из буфера, загрузка из файла, шаринг.
</details>

<details>
<summary><strong>Настройки приложения</strong></summary>

- **Язык** — System default / English / Русский; переключается на лету, переведены и нативные поверхности (шторка, плитка, ярлыки). Технические поверхности (логи, Debug API, automation-события) намеренно английские
- Тема: системная / светлая / тёмная
- Автозапуск туннеля при загрузке; туннель переживает закрытие приложения
- **Автоперезапуск VPN при смене настроек** — не жать «Restart» руками; плашка «перезапустите VPN» сверяется с работающим ядром и не появляется, если применять нечего
- **First-run wizard** — онбординг: уведомления → battery optimization → плитка Quick Settings
- **Battery optimization** и **App info (OEM power settings)** — статус + шорткаты в системные вайтлисты
- **Auto-ping after connect** — пинг активного Направления через 5 с после подключения
- **Interrupt connections on switch** — при смене узла рвать соединения группы, чтобы трафик сразу перешёл (по умолчанию off); повторный выбор уже активного узла — no-op
- Haptic feedback, Quick connect, Backup & restore (снапшот подписок, Направлений, цепочек, правил и настроек с предпросмотром перед восстановлением)
</details>

---

## Поддерживаемые протоколы

| Протокол    | URI-схема                          | Транспорт                                      |
| ----------- | ---------------------------------- | ---------------------------------------------- |
| VLESS       | `vless://`                         | TCP, WebSocket, gRPC, H2, HTTPUpgrade, **XHTTP**, REALITY; постквантовое шифрование **ML-KEM-768** (`mlkem768x25519plus`) |
| VMess       | `vmess://` (v2rayN base64)         | TCP, WebSocket, gRPC, H2, HTTPUpgrade, **XHTTP** |
| Trojan      | `trojan://`                        | TCP, WebSocket, gRPC                           |
| Shadowsocks | `ss://` (SIP002 + legacy + SS2022) | TCP, UDP, SIP003-плагины                       |
| Hysteria2   | `hy2://` / `hysteria2://`          | QUIC, Salamander obfs                          |
| **TUIC v5** | `tuic://`                          | QUIC, BBR/CUBIC/NewReno, zero-RTT              |
| **NaïveProxy** | `naive+https://`                | Настоящий Chrome TLS через cronet, `extra-headers` |
| **AnyTLS**  | `anytls://`                 | TLS (вкл. REALITY, uTLS, ALPN), idle-сессии    |
| SSH         | `ssh://`                           | TCP, host key / password / private key         |
| SOCKS       | `socks://` / `socks5://`           | TCP, auth                                      |
| WireGuard / **AmneziaWG** | `wireguard://`, `awg://`, INI / `.conf`, **Amnezia `vpn://`** | UDP, multi-peer, **обфускация AWG 1.x/2.0** (jc/jmin/jmax, s1–s4, h1–h4 вкл. **диапазоны `N-M`**, i1–i5), авто-MTU 1280 |
| **MASQUE** (Cloudflare WARP) | `masque://` | QUIC / HTTP-3 (RFC 9484 CONNECT-IP), fallback HTTP/2, pinning ECDSA P-256 |
| **TrustTunnel** (AdGuard) | `tt://` | HTTP/2 или HTTP/3 (QUIC) поверх TLS, Basic auth; ссылка может нести самоподписанный сертификат |
| **Tailscale** | sing-box JSON, визард | WireGuard mesh, MagicDNS, exit node, ретрансляторы DERP |

**XHTTP** — нативный транспорт (Xray splithttp: `mode` auto/packet-up/stream-up/stream-one) с полным клиентским набором полей: placement'ы session/seq/uplink (path/query/header/cookie), ключи, метод upload, X-Padding obfs-режим (`repeat-x`/`tokenish`) и packet-up-tuning — читаются из плоских query-параметров и из `extra` (URL-encoded JSON). Работает с TLS и Reality, несовместим с XTLS-Vision (ограничение протокола).

Подробная документация: [docs/PROTOCOLS.md](docs/PROTOCOLS.md)

---

## Архитектура

Спецификации лежат в [`docs/spec/`](docs/spec/README.ru.md): фичи как чёрные ящики в `features/`, история реализации в `tasks/`.

L×Box построен вокруг **3-слойного parser/builder pipeline**:

```
UI / Controller
  │
  ▼
parseFromSource(source)  ← HTTP fetch + body_decoder + типизированный parser
  │                         returns: List<NodeSpec>, meta, rawBody
  ▼
ServerList (sealed)      ← SubscriptionServers | UserServer
  │ .build(ctx)            применяет tagPrefix, detour policy, allocateTag
  ▼
buildConfig(lists, settings)  ← template + post-steps (DPI, DNS, rules)
  │                              returns: BuildResult{ config, validation, warnings }
  ▼
sing-box JSON
```

- **Bundled-ядро** — [sing-box-lx](https://github.com/Leadaxe/sing-box-lx), форк sing-box ветки 1.14 с собственными расширениями: AmneziaWG 2.0, нативный XHTTP, round-robin-балансировщик, idle-suspend простаивающих туннелей, MASQUE / CONNECT-IP outbound, DNS-группы, доступ к конфигу работающего ядра, краш- и OOM-репорты. Управляющий канал — libbox `CommandClient` (без Clash API, без открытого порта). Точная версия пинится в [`app/android/libbox.version`](app/android/libbox.version); AAR скачивается из GitHub Releases форка скриптом `scripts/fetch-libbox.sh` с проверкой SHA256
- **Sealed `NodeSpec`** — 12 протоколов, полиморфный `emit(vars)` / `toUri()` (round-trip-инвариант)
- **`EmitContext`** — пробрасывает шаблонные vars в per-node emit
- **`ValidationResult`** — типизированные проблемы: dangling refs, пустой urltest, невалидный selector default

Полная картина: [Архитектура](docs/ARCHITECTURE.md).

---

## Разработка

Spec-driven development — спецификации документируют каждую возможность.
Полная карта документации: **[docs/README.md](docs/README.md)**.

| Документ                                     | Описание                                                  |
| -------------------------------------------- | --------------------------------------------------------- |
| [Индекс документации](docs/README.md)        | Карта всех доков — начинать отсюда                        |
| [Поддержать проект](docs/DONATE.ru.md)      | Способы поддержки: криптовалюта и как помочь не деньгами |
| [Руководство пользователя](docs/USER_GUIDE.ru.md) | Как это работает: ступени трафика, Направления, цепочки, detour, DNS — не про код, про логику. Плюс рецепты: раздача VPN по Wi-Fi через прокси, связка с ByeDPI |
| [Автоматизация](docs/AUTOMATION.md)          | Управление L×Box из Tasker / MacroDroid через Public Intent API (команды + события, Wi-Fi-триггеры) |
| [Debug API](docs/api/debug-api-reference.md) | HTTP-поверхность управления и диагностики (CRUD подписок и правил, start/stop, конфиг, логи, профайлер) |
| [Безопасность](docs/SECURITY.md)             | Модель угроз — защита от утечек, локальная поверхность атаки, секреты на устройстве |
| [Документация протоколов](docs/PROTOCOLS.md) | URI-форматы, параметры, маппинг в sing-box                |
| [Архитектура](docs/ARCHITECTURE.md)          | 3-слойный pipeline, потоки данных, нативный bridge        |
| [Сборка](docs/BUILD.md)                      | Инструкции по сборке, CI, подпись APK, local-build marker |
| [Руководство разработчика](docs/DEVELOPMENT_GUIDE.md) | Принципы, тестирование, организация спек        |
| [Список изменений](CHANGELOG.md)             | История релизов                                           |
| [Release notes](docs/releases/)              | Подробные заметки per-версия (EN + RU)                    |

### Локальная сборка

```bash
./scripts/build-local-apk.sh
```

Скрипт оборачивает `flutter build apk --release` с `--dart-define`'ами, которые подмешивают git describe. About-экран показывает розовую плашку **🧪 LOCAL BUILD · N commits since vX.Y.Z** — чтобы отличать от CI-билдов.

---

## Безопасность

- **Только TUN inbound по умолчанию** — прокси-порты на localhost не открываются, пока прокси-режим не включён явно; LAN-доступ к прокси — только с авторизацией
- **Управляющий канал** — libbox `CommandClient` внутри процесса (без сетевого Clash API, без открытого порта/секрета)
- **VPN Service** не экспортирован (`android:exported="false"`)
- Подробнее — [SECURITY.md](docs/SECURITY.md)

---

## Лицензия

L×Box распространяется на условиях [GNU General Public License v3.0](LICENSE).

Коммерческая лицензия от Leadaxe возможна **только на собственный код Leadaxe в L×Box**. L×Box линкуется с [`libbox`](https://github.com/SagerNet/sing-box) (sing-box, GPLv3), поэтому собранный L×Box в любом случае остаётся под GPLv3 — коммерческая лицензия только от Leadaxe не делает L×Box пригодным для проприетарного продукта. Область применения и ограничения: [LICENSING.md](LICENSING.md). Запросы: [ledaxe@gmail.com](mailto:ledaxe@gmail.com).
