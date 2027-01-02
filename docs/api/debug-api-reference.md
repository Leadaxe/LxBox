# Debug API reference — curl cheatsheet

| Поле | Значение |
|------|----------|
| Статус | Reference |
| Дата | 2026-09-29 |
| Версия API | совместим со [`spec 031`](../spec/tasks/031F-debug-api/spec.md) |
| Clash API | удалён (переход на CommandClient); роутов `/clash/*` и `/state/clash` нет — `404 not_found` |

Compact curl-ready reference для **Debug API** — HTTP-сервера L×Box на `127.0.0.1:9269`, который пробрасывается через `adb forward`. Полные объяснения полей/middleware/архитектуры — в [spec 031](../spec/tasks/031F-debug-api/spec.md); здесь — «что послать чтобы получить нужное».

## Setup (one-time)

1. В App: Settings → Developer → **Debug API toggle ON** → Copy token.
2. На хосте:

```bash
adb forward tcp:9269 tcp:9269
TOK="<paste from Copy button>"
BASE="http://127.0.0.1:9269"
HDR="Authorization: Bearer $TOK"
```

Sanity check:
```bash
curl -s "$BASE/ping"
# → {"pong":true,"server":"lxbox-debug","uptime_seconds":N}
```

Актуальную поверхность API можно всегда увидеть через самодокументируемый `GET /help` (тоже без auth):
```bash
curl -s "$BASE/help"            # human-readable cheatsheet
curl -s "$BASE/help?format=json" | jq   # machine-readable для auto-tooling
```

Все нижеследующие endpoints требуют `$HDR`. Общие rules:
- Content-type ответа: `application/json; charset=utf-8`.
- Write'ы (PUT/POST/PATCH/DELETE) возвращают `{"ok":true, "action":"<name>", ...extras}` или 4xx/5xx с `{"error":{"code":"...","message":"..."}}`.
- Любой write опционально принимает `?rebuild=true` — после успешного write'а регенерирует sing-box конфиг через `SubscriptionController.generateConfig()` + `HomeController.saveParsedConfig()`. Ответ расширяется `rebuilt:bool + config_bytes:N` (или `rebuild_error:str`).
- **Правка, с которой ядро не примет конфиг, не сохраняется** — см. [ниже](#правка-которую-ядро-не-примет).

## Подписка взята не целиком

Серверов в приложении не больше бюджета узлов (`/settings/node_budget`). Не
вошла подписка целиком — рядом с `nodes_count` стоят `nodes_total` (сколько
прислал провайдер) и `nodes_cut` (почему взяты не все и где предел). Поля есть
в ответах `POST /subs`, `GET /subs`, `GET /subs/{id}` и загрузки с `wait`;
подписка вошла вся — их нет.

## Правка, которую ядро не примет

Правка настроек выполняется на копии. Из копии собирается весь конфиг, и ядро
проверяет его (`Libbox.checkConfig`, без туннеля, работающий VPN не трогается).
Принятая копия становится настройками. Отказ:

```json
{"error": {"code": "core_refused",
           "message": "the core does not accept the config with this change: <слова ядра>. Nothing was changed"},
 "field": "domains"}
```

Статус 422, на диск и на экран не попало ничего. `field` — поле запроса; если
полей несколько, его нет.

| Случай | Что происходит |
|---|---|
| Конфиг не принимался и до правки | сохранено, старая ошибка — в `core_error_before` |
| Ядро не ответило за 10 с | сохранено, в ответе `core_check` |
| Конфиг не собрался | сохранено, с `?rebuild=true` в ответе `rebuild_error` |
| Среди добавленных или включённых серверов есть негодные | сохранено; негодные выключены, с причиной — `core_rejected: [{tag, reason}]`. Негодны все — 422; у подписки сохраняется и тогда |
| Настройки всё время меняет кто-то ещё | три попытки, потом 409, не сохранено ничего |

Правка человека, сделанная в окне, пока ядро думает, не теряется: правка из API
повторяется поверх неё.

Ядро не спрашивают: удаление, выключение (`{"enabled": false}`), перестановка и
перенос, загрузка и обновление подписок, восстановление копии и снапшота,
настройки, которые в конфиг не идут. `PUT /config` проверяется целиком, как
прислан.

## Security model — root-доступ by design

> **Debug API — это полноценный «рутовый» доступ над приложением, намеренно.**
> Он by design даёт прямой доступ ко **всему состоянию, включая секреты в
> открытом виде**. Это осознанное проектное решение, а **не** уязвимость.

- `GET /config` отдаёт **raw sing-box JSON as-is** — с `private_key`, `password`,
  UUID нод в открытом виде.
- `GET /backup/export?include=storage` отдаёт весь `SettingsStorage.exportRaw()`.
- `GET /state/subs?reveal=true` отдаёт **полные URL подписок** (с секретами).
- `PUT /config` / `POST /backup/import` / все CRUD-роуты полностью перезаписывают состояние.

**Единственная граница безопасности:**
1. **Bearer-токен** (`debug_token`, ротируемый через App Settings → Developer).
2. **Bind на `127.0.0.1`** (доступ только с устройства / через `adb forward`).
3. **Toggle default-OFF** — API выключен, пока юзер явно не включил.

Маскирование секретов (scrubber в `GET /state/storage`, URL-mask по умолчанию в
`GET /state/subs`) — это **UX-удобство** «не светить секрет случайно в скопированном
логе», а **не** security-граница: маску всегда можно снять (`reveal=true`, raw
`/config`). Не путать одно с другим.

**Для будущих аудитов/ревью:** прямой доступ к секретам за токеном — намеренный
дизайн; **не** помечать его как security-находку и **не** закрывать / делать
маскирование обязательным. Аудит безопасности Debug API должен проверять саму
границу (стойкость/ротацию токена, bind-адрес, default-OFF, отсутствие обхода
auth), а не факт, что за границей всё открыто.

---

## Index

- [Поля тела запроса](#поля-тела-запроса)
- [State & introspection](#state--introspection)
- [Config](#config)
- [Logs](#logs)
- [Actions — триггеры](#actions--триггеры)
- [Rules CRUD — `/rules/*`](#rules-crud--rules)
- [Subscriptions CRUD — `/subs/*`](#subscriptions-crud--subs)
  - [Identity подписки](#identity-подписки)
  - [Import rules CRUD — `/subs/{id}/rules`](#import-rules-crud--subsidrules)
  - [`reveal` и `warnings` у одной записи](#reveal-и-warnings-у-одной-записи)
- [Nodes — `/nodes/*`](#nodes--nodes)
- [Directions CRUD — `/directions/*`](#directions-crud--directions)
- [Снапшоты — `/snapshots/*`](#снапшоты--snapshots)
- [Workspaces — `/workspaces/*`](#workspaces--workspaces)
- [Mixins CRUD — `/mixins/*`](#mixins-crud--mixins)
- [Auto groups CRUD — `/groups/*`](#auto-groups-crud--groups)
- [Chains CRUD — `/chains/*`](#chains-crud--chains)
- [Folders CRUD — `/folders/*`](#folders-crud--folders)
- [Core-rejected nodes — `/core_reject/*`](#core-rejected-nodes--core_reject)
- [WARP — `/warp`](#warp--warp)
- [Pool — `/pool`](#pool--pool)
- [Impair — `/impair/*`](#impair--impair)
- [Settings writes — `/settings/*`](#settings-writes--settings)
- [Wi-Fi history — `/wifi_history`](#wi-fi-history--wifi_history)
- [Files](#files)
- [Backup — `/backup/*`](#backup--backup)
- [Раздел Diagnostics — `/diagnostics/*`](#раздел-diagnostics--diagnostics)
- [Соединения, сборка, справочник настроек](#соединения-сборка-справочник-настроек)
- [Diagnostics — `/diag/*`](#diagnostics--diag)
- [Nudges feed — `/nudges/*`](#nudges-feed--nudges)
- [Сеть Tailscale — `/tailscale`](#сеть-tailscale--tailscale)
- [Taildrop — `/taildrop/*`](#taildrop--taildrop)
- [Profiler — `/profiler/*`](#profiler--profiler)
- [Assistant — `/assistant/*`](#assistant--assistant)
- [Common errors](#common-errors)
- [Синхронизация с `/help`](#синхронизация-с-help)

---

## Поля тела запроса

Поле тела, которое маршрут не применит, → 400 с его именем, ничего не записано:

- **неизвестное поле**, в том числе внутри вложенного объекта: ответ перечисляет
  допустимые (`warp` с `licenceKey` → `unknown field(s) licenceKey; allowed:
  licenseKey, obfuscate, …`);
- **поле не этой записи:** `url` у одиночного сервера или папки;
- **поле не этого запроса:** `quicParams` без `"obfuscate": true`,
  `name_fallback` вместе с `url`, `name` у текста Taildrop.

Ответ `GET` можно отправить обратно в `PATCH`/`PUT` той же записи. Счётчики,
состояния и время не сравниваются и не применяются. Прочее поле только для
чтения (`title`, `kind`, `allow_lan`…) принимается без изменений, изменённое →
400.

Исключения: внутри `storage` и `vpn_settings` у `/backup/import` неизвестные
ключи не применяются и перечисляются в ответе (бэкап мог сделать другой выпуск);
тело `/impair/{tag}/set` целиком уходит в ядро. Маршруты, которые тела не читают
(`/action/*` и другие с параметрами в адресе), его не проверяют.

---

## State & introspection

| Endpoint | Что отдаёт |
|---|---|
| `GET /ping` | `{pong,server,uptime_seconds}` — **без auth** |
| `GET /help` | `?format=text\|json` — самодокументируемая карта всей поверхности API. **Без auth** (второй no-auth endpoint). `json` — для auto-tooling, `text` (default) — human-readable cheatsheet. |
| `GET /state` | full HomeState: tunnel/busy/config_length/**running_config_length** (null = снапшота ядра нет; вместе с `config_length` показывает расхождение running↔saved)/active_in_group/selected_group/last_delay/ping_busy/traffic/… `last_start_error` + `last_start_error_at` (ISO-8601 / null): last VPN start/stop failure reason; after a core-reject guard run — the error the run ended with (a `checkConfig` rejection, "Couldn't rebuild the config after the core rejected it", the last core rejection on Stop at the round limit), not the first start's; cleared only by a successful start; in-memory (empty after process restart). В отличие от `last_error` не затирается UI-consume (`clearError`) — живёт до следующего успешного старта. |
| `GET /state` (поля `nodes_count`, `servers_in_settings`) | `nodes_count` — узлы выбранного Направления в работающем ядре; VPN выключен — `null` (раньше `0`). `servers_in_settings` — все серверы в настройках, VPN включён или нет |
| `GET /state` (поле `group_selected`) | `тег группы → выбранный узел` для **каждой** selector/urltest-группы (Направления и их `-auto`-двойники) из дерева групп ядра; `active_in_group` — то же, но только для `selected_group`. Пустой объект — туннель down или дерево групп ещё не пришло; группа без выбора не попадает. |
| `GET /state` (поле `tailscale`) | узлы Tailscale: `тег → {backend_state, devices}` (состояние узла из `SubscribeTailscaleStatus` и число устройств сети). Имён устройств, адресов, имени сети, владельцев и ссылки входа нет (раздел 9 спеки 581). Пусто — VPN выключен или подписка не поднята (нет узла NETWORKS и не открыта вкладка Network). |
| `GET /state` (поле `endpoint_states`) | карта `тег → состояние` WG/AWG-endpoint'ов: `never_built` / `building` / `up` / `asleep` / `torn_down` / `down`. Снимается unary-pull'ом `GetOutbounds` на heartbeat-тике (5 с) — единственный путь, где ядро эти поля заполняет (поток `SubscribeOutbounds` и дерево групп их не несут). Пусто = туннель down, ядро не отдало, либо endpoint'ов в конфиге нет. |
| `GET /state/subs` | массив подписок (без цепочек, весь список у `GET /subs`), `?reveal=true` показывает clear URLs |
| `GET /state/rules` | массив custom rules (форма — как у `GET /rules`); у `kind=srs` вложенный `srs:{cached,path,mtime}` |
| `GET /state/storage` | весь `SettingsStorage._cache` в форме хранения 1.0 (`storage_version`, `sources[]`, `rules[]`, `dns{}`) со scrubber'ом: `vars.debug_token` → `***`, `url` подписки — маской, `origin.raw` сервера → `origin.raw_bytes`, `nodes[]` папки → `nodes_count`. Ключей `server_lists` / `custom_rules` / `dns_options` / `chains` больше нет — [STORAGE.md](../STORAGE.md#storage-form-and-migration-439) |
| `GET /state/vpn` | `{auto_start,keep_on_exit,allow_bypass,current_session_allow_bypass,background_mode,is_ignoring_battery_optimizations}`. `current_session_allow_bypass` это **runtime applied** значение (snapshot из последнего `VpnService.Builder.allowBypass()` в `establish()`); может отличаться от persisted `allow_bypass` если юзер поменял toggle без VPN reload. `false` пока VPN never started или после `stop`. |
| `GET /state/config_locked` | `{locked: bool}` — текущее состояние auto-rebuild lock'а |
| `GET /device` | `{android_version, sdk_int, manufacturer, model, device, abi, app_version, app_build, core_version, package_name, locale, timezone, is_ignoring_battery_optimizations, network_type, uptime_seconds}` |

```bash
curl -s -H "$HDR" "$BASE/state" | jq '{tunnel,active_in_group,nodes_count,groups}'
curl -s -H "$HDR" "$BASE/state/subs" | jq 'map({id,title,enabled,nodes_count})'
curl -s -H "$HDR" "$BASE/state/storage" | jq '.vars | keys'   # маскирование всегда, `reveal` не поддерживается
# Форма хранения и источники: цепочки в sources[] в порядке списка
curl -s -H "$HDR" "$BASE/state/storage" | \
  jq '{v: .storage_version, sources: [.sources[] | {kind, id, name, tag}], rules: (.rules | length)}'
```

---

## Config

| Endpoint | Метод | Назначение |
|---|---|---|
| `GET /config` | GET | raw JSON **сохранённого** конфига (as-is из памяти HomeController; при живом туннеле может опережать ядро) |
| `GET /config/pretty` | GET | тот же JSON с indent: 2 |
| `GET /config/path` | GET | `{app_documents_dir,note}` — путь Flutter dir, не sing-box (см. note) |
| `GET /config/running` | GET | снапшот конфига **работающего ядра** (RPC ядра `GetRunningConfig`). Re-marshal распарсенных options (post-override tun, omitempty) — diff с `/config` только семантический. `409 conflict` = туннель down / ядро < `lx.16-rc.3` / снапшот ещё не подтянут lazy-fetch'ем |
| `PUT /config` | PUT | **прямой override** — body = raw sing-box JSON объект. `HomeController.saveParsedConfig(raw)` минуя `buildConfig`. |

```bash
# Backup + restore flow
curl -s -H "$HDR" "$BASE/config" > /tmp/cfg.json

# Правим вручную (например, добавили поле в experimental)
jq '.experimental.foo = "bar"' /tmp/cfg.json > /tmp/cfg.mod.json

# Override
curl -X PUT -H "$HDR" -H "Content-Type: application/json" \
  --data-binary "@/tmp/cfg.mod.json" "$BASE/config"
# → {"ok":true,"action":"config-put","bytes":74138,"tunnel_up_when_saved":true,
#    "note":"override is temporary — POST /action/rebuild-config will overwrite it ..."}
```

**Quirks:**
- Body до 1 MiB; валидация — только парсинг (`jsonDecode` must give object).
- Если `tunnel_up` — TUN перезапустится под новый config автоматически (`saveParsedConfig` делает reload).
- **Override временный по умолчанию.** Любой последующий `rebuild-config` (включая `?rebuild=true` на других CRUD) перегенерит из settings и сотрёт override.
- **Чтобы pin'нуть постоянно** — перед `PUT /config` поставить `PUT /settings/config_locked {"locked": true}`. После этого `SubscriptionController.generateConfig()` возвращает null silently на любой rebuild trigger, custom config удерживается. Снять lock через `{"locked": false}` + `POST /action/rebuild-config` чтобы вернуться к обычному flow.

### Pin custom config flow

Use-case: тест экспериментальных sing-box features (Tailscale outbound, custom DNS shapes, и т.п.) которые наш parser/builder не понимает.

```bash
# 1. Lock auto-rebuild
curl -X PUT -H "$HDR" -H "Content-Type: application/json" \
  -d '{"locked":true}' "$BASE/settings/config_locked"
# → {"ok":true,"action":"settings-config-locked","locked":true}

# 2. Get current config + edit
curl -s -H "$HDR" "$BASE/config" > /tmp/cfg.json
# ... добавить tailscale outbound в /tmp/cfg.json через jq/manual ...

# 3. Push back
curl -X PUT -H "$HDR" -H "Content-Type: application/json" \
  --data-binary "@/tmp/cfg.json" "$BASE/config"

# 4. (Optional) Start VPN если был down
curl -X POST -H "$HDR" "$BASE/action/start-vpn"

# 5. Observe sing-box behavior через logs
curl -s -H "$HDR" "$BASE/logs?source=core&q=tailscale" | jq

# 6. Когда наигрался — unlock
curl -X PUT -H "$HDR" -H "Content-Type: application/json" \
  -d '{"locked":false}' "$BASE/settings/config_locked"

# 7. Любое UI-действие или rebuild restore'ит обычный config
curl -X POST -H "$HDR" "$BASE/action/rebuild-config"

# Состояние lock'а в любой момент
curl -s -H "$HDR" "$BASE/state/config_locked"
# → {"locked":false}
```

---

## Logs

Per-source quotas в `AppLog` — `app=1000`, `core=500` ring-buffer'ы независимы. K-way merge на read'е, direct lookup для filtered. Persistent split: `applog.txt` + `corelog.txt`, по 200 lines / 64KB на файл.

| Endpoint | Метод | Query |
|---|---|---|
| `GET /logs` | GET | `limit=N` (default 200, max 1500), `source=app\|core` (без — merged), `q=<substr>`, `level=error,warning,info,debug` (comma-separated) |
| `GET /logs/app` | GET | Alias для `/logs?source=app`. Те же query params (`level`/`q`/`limit`). |
| `GET /logs/core` | GET | Alias для `/logs?source=core`. Sing-box internal logs (router/dns/inbound/outbound/dial/...). **Требует `core_logs_enabled=true`** — иначе только наши broadcast'ы (`status=...`). |
| `POST /logs/clear` | POST | `source=app\|core` (опц., без — clear всё) |

**Sing-box logs (`source=core`)** — поток приходит через `PlatformInterface.writeDebugMessage` → EventChannel `lxbox/coreLog` → `ClashLogPump` → AppLog. Filter в Kotlin отсеивает TRACE/DEBUG (volume reduction). `parseLevel` определяет уровень regex'ом по форматам `INFO[NNNN]` (default formatter после strip ANSI) или `WARN<spaces>` (terminal mode). Включается через [`/settings/core_logs_enabled`](#settings-writes--settings) — изменение применяется только после **полного рестарта процесса** (`Libbox.setup` one-shot per process; stop/start VPN не помогает — service пересоздаётся, но Application/libbox остаются).

```bash
# Только core warn/error для post-mortem диагностики
curl -s -H "$HDR" "$BASE/logs/core?level=warning,error&limit=100" | jq '.[]'

# Поиск по substring — все dial errors
curl -s -H "$HDR" "$BASE/logs/core?q=dial&level=warning,error" | jq '.[].message'

# Только app, без core-spam
curl -s -H "$HDR" "$BASE/logs/app?limit=20" | jq '.[-5:]'

# Очистить только core (app-логи остаются)
curl -X POST -H "$HDR" "$BASE/logs/clear?source=core"
```

---

## Actions — триггеры

Все POST'ы. Response `{ok,action,...}`.

Параметры `/action/*` читаются из адреса и из JSON-тела (`{"wait": 30}`); есть и там, и
там — главнее адрес. Незнакомое в теле вызову не мешает, оно названо в ответе: `ignored`.
Исключение — `/action/check-config`: его тело и есть конфиг.
У всех `DELETE` параметры тоже читаются и из тела, но незнакомое — 400, ничего не
удалено.

| Endpoint | Query | Что делает |
|---|---|---|
| `POST /action/urltest` | `tag=<node>` \| `group=<tag>` \| `all=true` \| `cancel=1` | единый URLTest-диспатч (ровно один scope): `tag` — single-node; `group` — групповой URLTest ядра (force-тест ВСЕХ членов + переселект на живой узел; fire-and-forget — `ok` значит «команда принята», результат смотреть через `GET /state` → `active_in_group`; URL — из конфига группы, не из ping settings; 409 если tunnel down); `all` — mass-ping всех нод активной группы (параллельность `ping_options.concurrency`); `cancel=1` — отмена in-flight mass-ping (epoch-bump; уже запущенные групповые прогоны в ядре не отменяет). → `{ok,action,scope,...}` |
| `POST /action/urltest-all` | — | групповой URLTest ядра (как `urltest?group=`) для **каждой** urltest-группы текущего состояния, последовательно; fire-and-forget. Не mass-ping узлов (`urltest?all=true`), селекторы Направлений не трогает. Общий обработчик с Intent `URLTEST_ALL` и командой плагина `urltest-all`. 409 если tunnel down; нет urltest-групп — не ошибка (`groups:0`). → `{ok, action:"urltest-all", groups:N}` |
| `POST /action/switch-node` | `tag=<tag>`, опц. `group=<selector>` | selector switch на node в группе главного экрана. 409 если не выбрана группа. С `group` — выбор внутри этого селектора (например, вложенного Направления), группа главного экрана не меняется; 404 — нет такой группы, 409 — туннель не поднят или ядро отвергло выбор |
| `POST /action/set-group` | `group=<tag>` | смена активной группы |
| `POST /action/start-vpn` | `wait` | `runCoreRejectGuard(guard=false)` → прежний `home.start()` через Activity (может показать consent-диалог), **без** цикла страховки. Публичный Intent API этот путь не зовёт — native `LxBoxIntentReceiver` идёт в `BoxVpnService.start` напрямую. При поднятом VPN ничего не делает и изменённый конфиг не применяет: для этого `reload-vpn` или `reconnect` |
| `POST /action/start-vpn-headless` | `guard=true`, `wait` | старт VPN **без** Activity/consent, прямо через `BoxVpnService.start()`. Работает только если VPN-разрешение уже выдано (`VpnService.prepare()==null`). Для self-test/automation. → `{"ok":true,"action":"start-vpn-headless","started":<bool>,"needs_consent":<bool>}`. `guard=true` — старт **через страховку** асинхронно: тот же автомат, что на кнопке Start, но реальные старты — headless (`startVpnHeadless`, не Activity) → `{guard:true, started:true, async:true}` сразу; фазу/исход читать через `GET /core_reject` (409 если прогон уже идёт). Диалога предела на экране нет — `POST /core_reject/prompt?answer=keep` можно заранее или пока висит вопрос. Без флага — как старт с плитки: отказ ядра чинит служба VPN и повторяет старт один раз |
| `POST /action/check-config` | `timeout_ms=<N>` | `Libbox.checkConfig`: с телом запроса проверяет **этот** JSON; без тела — **текущий собранный** конфиг на диске (не пересобранный на лету). Та же проверка, которой страховка крутит тихий цикл, но одним выстрелом и без туннеля. → `{config_ok:<bool>, error, ms, bytes}`, где `error` — **сырой** текст ядра (его и разбирает PARSING_PRINCIPLES §9). Сервер однопоточный, поэтому ждём с потолком: `timeout_ms` по умолчанию 10000, не больше таймаута запроса; не успели — 409 |
| `POST /action/stop-vpn` | `wait` | `BoxVpnService.stop()` (кооперативный). Ответ приходит, когда VPN остановлен и ядро закрыто: `POST /folders/{id}/probe` и другие вызовы, которым нужен выключенный VPN, можно слать следом. Ждёт до 10 с, `wait=<1..60>` меняет срок. → `{"ok":true,"action":"stop-vpn","already_stopped":<bool>,"waited_ms":<N>}`; `already_stopped:true` — VPN был выключен до вызова. Не успел → 504 `{"error":{"code":"not_stopped","message":"…"},"state":"…","waited_ms":<N>}`, остановка может ещё идти. Идущий прогон страховки гасится, как `POST /core_reject/cancel`: исход `stopped_by_user`, финального старта нет. Так же действуют кнопка Stop, плитка QS, Intent API и Locale |
| `POST /action/reconnect` | `wait` | Stop→Start одной командой под общим busy-wrap. Если туннель down — делегирует в `start()`. Изменённый конфиг сначала проверяет ядро: если не приняло, VPN не останавливается, причина — в `error`. → `{"ok":true,"action":"reconnect","error"?:<текст ядра>}` |
| `POST /action/reload-vpn` | `wait` | in-place reload sing-box runtime **без** убийства Android-сервиса (cooldown-gated через `canReload`; туннель дропается ~3с). Изменённый конфиг сначала проверяет ядро. `applied:false` — reload не выполнен: недоступен (не connected / в cooldown) или ядро не приняло конфиг (VPN остаётся на прежнем, причина — в `error`). → `{"ok":true,"action":"reload-vpn","applied":<bool>,"error"?:<текст ядра>}` |
| `POST /action/clear-error` | — | сброс `lastError`-баннера программно (после того как automation обработала/спровоцировала ошибку). → `{"ok":true,"action":"clear-error"}` |
| `POST /action/force-stop-vpn` | — | жёсткий teardown → `stopSelf` (не кооперативный). Освобождает порт CommandServer при зависшем `stop-vpn`. → `{"ok":true,"action":"force-stop-vpn","native_ok":<bool>}` |
| `POST /action/set-transient-timeout` | `connecting=<ms>` \| `stopping=<ms>` | override порогов transient-timeout (connecting/stopping). Оба параметра опциональны, но минимум один обязателен; значения — положительные ms. → `{"ok":true,"action":"set-transient-timeout","connecting_ms":N,"stopping_ms":N}` |
| `POST /action/emulate-error` | `kind=<k>` | демо `humanizeError` в `/logs`. `kind`: `socket\|timeout\|http-401\|http-404\|http-410\|http-429\|http-503\|format\|fs\|plain\|all` |
| `POST /action/reset-network` | — | light recovery: closeAllConnections + DNS cache flush + dialer rebind. БЕЗ recreate'а box/Service/TUN. Требует tunnel up (409 если down). → `{"ok":true,"action":"reset-network","native_ok":<bool>}` |
| `POST /action/rebuild-config` | — | `SubscriptionController.generateConfig()` + save |
| `POST /action/refresh-subs` | `force=true\|false`, `wait=true` или `1..60` | загрузить подписки, которым пора; `force=true` — все включённые, а при настройке «Update disabled subscriptions» и выключенные. Без `wait` ответ приходит **до** загрузки. С `wait` — после загрузки и разбора: `{loaded: [{id, title, last_update_status, last_update_at, nodes_count, problem?}], changed, failed, skipped}`; не загрузилась ни одна — 502; не успели — 504 `still_loading`, загрузка идёт дальше; уже идёт другой проход — 409. параметры — см. ниже |
| `POST /action/download-srs` | `ruleId=<id>` | скачать .srs для custom rule |
| `POST /action/clear-srs` | `ruleId=<id>` | удалить cached .srs |
| `POST /action/toast` | `msg=<str>&duration=short\|long` | Toast на устройстве (до 200 chars) |
| `POST /action/check-updates` | — | force update check (обход 24h cap + `auto_check_updates`). → `{ok, action, kind, tag, name, html_url, published_at, dismissed, local_version, message}` (поля tag..dismissed — только при `kind=update-available`; зеркалит UI «Check now»). Primary `api.github.com` → fallback `raw.githubusercontent.com/.../docs/latest.json`. |
| `POST /action/preview-empty-state` | `on=true\|false` | UI-only override: HomeScreen рендерит empty-state как при чистой инсталляции, реальные данные не трогаются. Полезно для скриншотов / regression UX. |
| `POST /action/pathmtu` | `target=<host\|ip>` (по умолчанию `8.8.8.8`), `limit=<576..9000>` (свой потолок поиска; без него — MTU интерфейса) | замер Path MTU мимо туннеля (ICMP-эхо с DF на физической сети, бинарный поиск до MTU интерфейса; с `limit` размеры пробуются до него, в том числе выше MTU интерфейса), без ядра, при любом состоянии VPN. Синхронно, до ~25 с. → `{ok, action, target, ip, iface, transport, iface_mtu, vpn_running, path_mtu, status: ok\|unreachable\|no_network\|below_floor\|cancelled\|error, recommend: {wireguard, masque}\|null, probes: [{size, status: ok\|timeout\|too_big\|error, rtt_ms}]}`. `path_mtu` — размер IP-пакета целиком; `recommend` только при `status: ok`: WireGuard/AWG = `path_mtu − 60` (IPv4-цель) / `− 80` (IPv6), MASQUE = `path_mtu − 79 (IPv6-цель − 99)`. |
| `POST /action/quic-knobs` | `gso=on\|off` и/или `ecn=on\|off` (минимум один) | env-ручки quic-go для полевой A/B-диагностики offload-гипотез (hysteria2/tuic/masque-h3 мертвы на вендорском ядре). `off` = принудительно выключить (env `QUIC_GO_DISABLE_GSO/ECN=true`), `on` = вернуть авто-детект (env снят; именно unset, не `false` — честнее в `/state`-археологии). Действует только на **НОВЫЕ** QUIC-сокеты — после переключения нужен `reload-vpn`/`reset-network`. Работает и без поднятого туннеля (static `Libbox.setQuic*Disabled`, Go-side `os.Setenv`). `native_ok:false` по ручке = AAR без этих ручек (нет экспорта). → `{ok, action:"quic-knobs", gso?:{disabled,native_ok}, ecn?:{disabled,native_ok}}` |

**`wait=<1..60>`** (секунды) у `start-vpn`, `start-vpn-headless`, `reconnect` и `reload-vpn`: ответ приходит, когда VPN подключился.
Без `wait` ответ прежний — сразу, до подключения.

- Подключился — обычный ответ и `"connected":true,"waited_ms":<N>`. У `reconnect` и `reload-vpn` прежнее соединение не считается: нужен
  новый подъём или законченный перезапуск ядра. У `start-vpn` годится уже поднятый VPN.
- `start-vpn` и `start-vpn-headless` всегда, с `wait` и без, отвечают
  `already_running`: `true` — VPN был включён до вызова, ничего не запущено и
  изменённый конфиг не применён (`reload-vpn` или `reconnect`); `false` — не был.
  Подключение ещё шло — `already_running: false`, `already_connecting: true`:
  вызов присоединился к нему.
- Не подключился — 504 `{"error":{"code":"not_connected","message":"…"},"state":"<состояние>","reason"?:"<причина>","waited_ms":<N>}`.
  Ошибка старта, отказ ядра принять конфиг и нет разрешения VPN — сразу, без ожидания срока.
- Не целое число от 1 до 60 — 400, команда не выполняется. Предел времени запроса растёт на `wait`.

```bash
# Типичный flow диагностики
curl -X POST -H "$HDR" "$BASE/action/refresh-subs?force=true"
curl -X POST -H "$HDR" "$BASE/action/rebuild-config"
curl -X POST -H "$HDR" "$BASE/action/urltest?group=vpn-1-auto"   # urltest-двойник Направления: `<tag>-auto`; тег с не-ASCII — URL-энкодить (см. Tips)
curl -s -H "$HDR" "$BASE/state" | jq '{active:.active_in_group,err:.last_error}'

# Sanity что трогаешь правильный девайс
curl -X POST -H "$HDR" "$BASE/action/toast?msg=hello%20from%20debug%20API"

# Path MTU мимо туннеля (до ~25 с): итог и рекомендация MTU узлам
curl -s -X POST -H "$HDR" "$BASE/action/pathmtu?target=1.1.1.1" | jq '{status,iface,iface_mtu,path_mtu,recommend}'
```

---

## Rules CRUD — `/rules/*`

Custom routing rules. `id` = UUID v4, генерится сервером при create. Wire-level shape см. в `/state/rules` или ниже.

| Endpoint | Метод | Body |
|---|---|---|
| `/rules` | GET | — |
| `/rules` | POST | CustomRule ([поля](#поля-правила)); лишнее поле → 400 |
| `/rules/{id}` | GET | — |
| `/rules/{id}` | PATCH | любой subset полей; лишнее поле или не тот тип → 400, ничего не записано |
| `/rules/{id}` | DELETE | — |
| `/rules/reorder` | POST | `{"order":[id1,id2,...]}` — должен содержать все текущие ID |
| `/rules/move` | POST | `{"id":"<uuid>","after":"<uuid>"\|null}` — зеркало drag'n'drop в UI |

`/rules/move` отличается от `reorder` тем, что не требует полного списка:
правило встаёт на `target.num + 1`, соседи сдвигаются только если это число
занято. `after: null` — в начало пользовательской зоны. Закреплённые правила
двигать нельзя — запрос отклоняется.

**Создать:**
```bash
curl -X POST -H "$HDR" -H "Content-Type: application/json" \
  -d '{
    "name":"No telemetry",
    "enabled":true,
    "kind":"inline",
    "domain_suffixes":["app-measurement.com","firebase.io","googleanalytics.com"],
    "outbound":"reject"
  }' \
  "$BASE/rules?rebuild=true"
# → {"id":"abc-123","name":"No telemetry",...,"rebuilt":true,"config_bytes":72559}
```

**Частичный апдейт:**
```bash
curl -X PATCH -H "$HDR" -H "Content-Type: application/json" \
  -d '{"enabled":false}' \
  "$BASE/rules/abc-123"

# Добавить домен к существующему правилу (replace массива, не append)
curl -X PATCH -H "$HDR" -H "Content-Type: application/json" \
  -d '{"domain_suffixes":["app-measurement.com","firebase.io","googleanalytics.com","segment.io"]}' \
  "$BASE/rules/abc-123?rebuild=true"
```

**Порядок (priority):**
```bash
ORDER_JSON=$(curl -s -H "$HDR" "$BASE/rules" | jq '{order: [.[].id] | reverse}')
curl -X POST -H "$HDR" -H "Content-Type: application/json" \
  -d "$ORDER_JSON" "$BASE/rules/reorder"
```

Storage order = sing-box `route.rules[]` order (за вычетом 3 system rules
`resolve` / `sniff` / `dns hijack` которые builder всегда вставляет первыми).
Rules матчатся **first-wins** сверху вниз, так что reorder напрямую влияет
на приоритет. Order соблюдается **между kind'ами** (`preset` / `inline` /
`srs`) — раньше builder делал 2 прохода и cross-kind ordering терялся, теперь
порядок единый ([спека](../spec/tasks/062-custom-rules-unified-order.md)).

#### Поля правила

Условия и `outbound` лежат на **верхнем уровне** тела. `GET /state/storage`
показывает правила в форме хранения, с вложенным `body`, — для `/rules` она не
годится: `POST` с `body` → 400.

Обязательны `name` и хотя бы одно условие (у `preset` — `preset_id`, у `json` —
`json`):
```json
{
  "name": "string",                 // required, non-empty
  "enabled": true,
  "kind": "inline|srs|preset|json", // default inline; json — сырое тело route.rule в поле "json": объект или массив объектов = ОДНО правило из нескольких частей (пустой массив, элемент не объект, "refs" в элементе → 400)
  "num": 42,                        // только в ответе (ось порядка; null — ещё не размечено); двигать — /rules/move
  "preset_id": "<id>",              // required при kind=preset
  "vars_values": {"var":"val"},     // preset-only: overrides шаблонных vars
  "dns": {"enabled": true, "server_tag": "<tag>", "force_ipv4": false, "block_https": false, "fixed_ips": ["192.168.1.10"]}, // inline/srs DNS-опция: dedicated server + Force IPv4 (drop AAAA) + Block HTTPS/SVCB records (действует при условии по домену) + ответ фиксированным IP (непустой fixed_ips, приоритетнее enabled; отдельного флага нет); поля независимы, server_tag обязателен лишь при enabled=true
  "domains": ["exact.domain"],
  "domain_suffixes": [".ru","xn--p1ai"],
  "domain_keywords": ["tracker"],
  "domain_regexes": ["^ads[0-9]+\\."],
  "ip_cidrs": ["10.0.0.0/8"],
  "ports": ["443","80"],
  "port_ranges": ["8000:9000",":3000"],
  "packages": ["org.mozilla.firefox"],
  "package_regexes": ["^org\\.example\\."],
  "protocols": ["tls","quic"],      // subset of sing-box known (tls/quic/http/...)
  "network": ["tcp","udp"],         // L4 transport, subset of tcp/udp/icmp
  "ip_is_private": false,
  "source_ip_cidrs": ["192.168.1.0/24"], // inline/srs: source-ось
  "source_ip_is_private": false,
  "inbounds": ["tun-in"],           // inline/srs: матч по inbound
  "wifi_ssids": ["HomeWiFi"],       // inline/srs, нужны location-permissions
  "wifi_bssids": ["aa:bb:cc:dd:ee:ff"], // формат валидируется, нормализуется в lower-case
  "network_type": ["cellular"],     // inline/srs: wifi | cellular | ethernet | other, разрешений не нужно
  "network_is_expensive": true,     // inline/srs: только лимитная сеть
  "srs_url": "https://...rule-set.srs", // srs: первый набор
  "srs_urls": ["https://a.srs","https://b.srs"], // srs: все наборы по порядку; главнее srs_url
  "resolve": {"only": false, "strategy": "ipv4_only", "server_tag": "<tag>", "timeout": "5s"}, // inline/srs; null — снять
  "outbound": "vpn-1|direct-out|reject" // inline/srs; default direct-out; json — только при "@outbound" в частях; preset — vars_values.outbound
}
```

| `kind` | Поля кроме `name`, `enabled`, `kind` |
|---|---|
| `inline`, `srs` | все условия, `srs_url`, `srs_urls`, `outbound`, `dns`, `resolve`. Вид вычисляется: есть наборы — `srs`, нет — `inline`; `kind` можно не писать, а не совпавший с полями → 400. Добавить набор к правилу с доменами — `PATCH` с `srs_urls`, домены остаются |
| `preset` | `preset_id`, `vars_values`; выход — `"vars_values": {"outbound": "vpn-1"}`. У переменной с закрытым списком (`dns_ip`, `sniff_timeout` и подобные) значение не из списка → 400 с перечнем допустимых; имя, которого у пресета нет, → 400 с перечнем имён; уже стоящее у правила `PATCH` не сверяет |
| `json` | `json`, `outbound` |

**Что отклоняется с 400 до записи:**

- неизвестное поле, в том числе внутри `dns` и `resolve`, — ответ называет его и
  перечисляет допустимые;
- поле другого вида: `srs_url` или `outbound` у `preset`, `domains` у `json`;
- правило `inline`/`srs` без единого условия. Такое правило не ловит всё:
  сборка его пропускает, экран правила не сохраняет. `PATCH` не даёт снять
  последнее условие, но правило, которое уже пустое, переименовать и выключить
  можно;
- порт в `ports` не из 0–65535 (диапазон — в `port_ranges`);
- `id` в теле `PATCH`, не равный `id` в пути.

**Вложенные объекты заменяются целиком.** `resolve`, `dns` и `vars_values` в
`PATCH` — это новое значение всего поля: чтобы сменить один ключ, пришлите и
остальные из `GET /rules/{id}`. Правило только по IPv4:
`PATCH /rules/{id} {"resolve": {"strategy": "ipv4_only"}}`.

`body` — дерево условий: группы `{"type":"logical","mode":"and"|"or","rules":[…]}` и
`"invert": true`, наборы — `refs`. Заменяется целиком; плоские условия рядом → 400,
направление остаётся в `outbound`. `update_interval_hours` — период обновления
наборов правила (0 — никогда).

**Ответ `GET /rules/{id}` можно отправить обратно** в `PATCH` и `POST`. Поля
только для чтения принимаются и не применяются: `id`, `num`, `srs`, `preset`,
`ready`, `effective_outbound`, а из ответов записи ещё `rebuilt`,
`config_bytes`, `rebuild_error`. Исключение — правило с группами условий,
инверсией или условиями вне списка выше: у него в ответе есть `body`. `PATCH`
принимает `body` только без изменений, `POST` такого правила → 400: условия из
`body` были бы потеряны.

В ответе у `kind=srs` дополнительно `srs:{cached,path,mtime}`; у `kind=preset`
вместо `outbound` — `effective_outbound`, плюс `preset:{…}` и `ready`.
Пустые массивы и выключенные флаги в ответе не эмитятся.

**Quirks:**
- PATCH с wrong type (`{"enabled":"yes"}`) → 400 `bad_request`.
- `outbound: "reject"` — sentinel, маппится на `{action:"reject"}` в routing rules.
- Массивы PATCH'ятся **replace**-семантикой, не append.

---

## Subscriptions CRUD — `/subs/*`

Подписки + inline user-servers. Поля `sections` в ответе нет: секции
узла упразднены.

У `UserServer` и у члена папки (`GET /folders/{id}`) есть поля
записи (bool, read-only, PATCH их не принимает):

- `skip_tailscale_presets` (до контракта 1.1.126 — `skip_presets`): `true` —
  узел не обслуживает пресет `tailscale`; меняется переключателем
  Skip Tailscale presets на экране узла;
- `allow_local`, `allow_lan`, `allow_gateway` — что пресет `tunnel-ingress`
  разрешает пирам туннеля (WireGuard, OpenVPN, OpenConnect); меняются
  тумблерами блока Incoming connections from this tunnel.

```bash
# узлы с отметкой «пропустить пресеты Tailscale»
curl -s -H "$HDR" "$BASE/subs" \
  | jq '.[] | select(.kind=="UserServer") | {id, skip_tailscale_presets}'
```

У каждой записи `/subs` (подписка, папка, одиночный сервер) и у члена
папки есть поле `tls` — переопределение ручек раздела TLS Fragmentation:
`{fragment, record_fragment, fallback_delay, mixed_case_sni}`, не заданное
поле — `null`, запись без политики — `{}`. У подписки и папки это уровень
источника, у одиночного сервера и члена папки — узловой. Сборка разрешает
каждое поле отдельно: узел → источник → глобальные `vars`.

`PATCH /subs/{id}` и `PATCH /folders/{id}/members/{idx}` принимают `tls` —
объект: ключа нет — поле не меняется, `null` — сброс в «наследовать».
Неизвестный ключ, значение не того типа или `fallback_delay`, которую ядро не
разберёт как длительность (`500`, `fast`), → 400, ничего не меняется.
Config-significant → `?rebuild=true`, чтобы применить.

```bash
# выключить фрагментацию одному члену папки при глобально включённой
curl -s -X PATCH -H "$HDR" "$BASE/folders/$FID/members/0?rebuild=true" \
  -d '{"tls":{"fragment":false,"record_fragment":false}}' | jq '.member.tls'
```

**`GET /subs` отдаёт ВЕСЬ список источников** в порядке `sources[]`, тот
же, что видит пользователь на экране Servers: подписки, серверы, папки **и
цепочки** одним массивом. Раньше ответ нёс только контейнеры, а цепочки жили в
отдельном `/chains` — смешанный порядок диска этим API нельзя было ни прочитать,
ни выразить.

Каждая запись несёт `source_key` — ключ её места в списке: `id:<uuid>` у
контейнера, `chain:<tag>` у цепочки. Его принимает `POST /subs/reorder`.

| `kind` | Что это | Поля |
|---|---|---|
| `SubscriptionServers` / `UserServer` / `FolderServers` | контейнер узлов | полный shape записи (как `/state/subs`) |
| `SourceChain` | цепочка (такая же запись списка) | `id` = тег, `title`, `enabled`, `nodes_count` = `hops_count` = число позиций |
| `Unreadable` | запись, которую кодек не читает | `record_kind` — её `kind` с диска, `enabled: false` |

У `SubscriptionServers` в записи есть `announce` — описание подписки из
заголовка `announce`, расшифрованное и нормализованное; нет — `""`.

Маршрут цепочки (позиции, `strip`, `rewrite`) здесь НЕ разворачивается: его
читает и правит `/chains/{tag}` — `/subs` отвечает за состав и порядок списка.

`GET /state/subs` цепочек НЕ включает: это снимок состояния контроллера
подписок (fetch-состояние, счётчики узлов), а не список источников.

| Endpoint | Метод | Body |
|---|---|---|
| `/subs` | GET | `?reveal=true` — clear URLs |
| `/subs` | POST | `{"input":"<url\|URI\|WG-ini\|JSON-outbound>"}` → 201 `{id, kind, tags, nodes_count, last_update_status, problem?}` (одна запись) или `{ids, count, tags}`; 201 значит «адрес сохранён», а не «серверы есть»: их число — `nodes_count`, почему их нет — `problem` (есть и в `GET /subs/{id}`); `tags` — итоговые теги узлов в конфиге (с эмодзи и префиксом); `impair` сохраняет тег как передан |
| `/subs/{id}` | GET | `?reveal=true`, `?warnings=true` — см. ниже. У подписки без своего имени `title` пустой, а `shown_as` — имя, под которым её видно в списке |
| `/subs/{id}` | PATCH | subset: `replace` (папка и подписка одной группой: `{mode, tag, auto}`, `null` — снять), у сервера `allow_local`/`allow_lan`/`allow_gateway`/`own_routes`/`skip_tailscale_presets`, `raw` (только одиночный сервер, см. [ниже](#тело-одиночного-сервера--raw))/name/enabled/tag_prefix/update_interval_hours/override_detour/register_detour_{servers,in_auto}/use_detour_servers/replace_detour_chain/detour_only_missing/url + on_update_action/import_rules_enabled/identity + `tls` (частичная правка, `null` — наследовать). `override_detour` — ссылка на узел `{folder_id?, tag}`, `null` снимает |
| `/subs/{id}` | DELETE | `?target=T` — у одиночного сервера: куда перейдут правила, `route_final` и DNS-серверы на его узлах: `direct-out`, включённые Направления, `vpn-1` (иное — 400); `healed {target, tags}` в ответе. На сервер ссылаются, а `target` нет — 409, ничего не удалено; ссылки — в `conflicts` (`{kind: rule \| route_final \| dns_server, name}`) |
| `/subs/{id}/refresh` | POST | загрузить подписку заново. Без `wait` ответ приходит **до** загрузки. `wait=true` (45 с) или `1..60` — после загрузки и разбора: `{last_update_status, last_update_at, nodes_count, changed}`; не загрузилась — 502 (прежние серверы остаются), не успела — 504 `still_loading`. Конфиг не пересобирается. 409 для UserServer |
| `/subs/reorder` | POST | `{"order":[source_key,...]}` — ключи ЛЮБОГО рода (`id:<uuid>` / `chain:<tag>`), состав обязан совпасть с текущим списком. Голый uuid тоже принимается (прежняя форма). Одна запись на диск |

### `reveal` и `warnings` у одной записи

**`?reveal=true`** теперь отдаёт `raw` и у одиночного `UserServer` — текст
узла, как он сохранён. Раньше сырое тело показывал только член папки, и
сличить разбор с источником у одиночной записи было нечем. Несёт
credentials, поэтому симметрично папке: только под `reveal`.

**`?warnings=true`** добавляет `origin_kind`, `source_kind` и ключ
`warnings` — предупреждения разбора **по узлам**:

```jsonc
{
  "id": "…", "kind": "SubscriptionServers", …,
  "origin_kind": "uri",
  "source_kind": "uri_lines",
  "warnings": {
    "🇩🇪 Frankfurt": [
      {
        "code": "reality_fp_not_chrome",
        "severity": "warning",
        "path": "tls.utls.fingerprint",
        "value": "safari",
        "applied": true,
        "title_en": "…", "text_en": "…"
      }
    ],
    "Tokyo": [],
    "Tokyo-2": []
  }
}
```

**Ключ — сырой тег узла в контейнере** (`containerRawTags`, NODE_LINK §2.2) — тот же
адрес, по которому узел виден в `nodes[]`, `GET /nodes/link?tag=` и
`POST /action/switch-node?tag=`. У тёзок провайдера (все узлы зовутся
`proxy`; дубль `vpn://`↔`amneziawg://` под одним именем) ключи различаются
так же, как в списке узлов: `X`, `X-2`, `X-3`.

Раньше карта ключевалась СЫРЫМ `NodeSpec.tag` и у тёзок теряла
записи last-write-wins: у 12 узлов ответ отдавал 8 ключей, а `nodes_count`
оставался верен — счётчик расходился со списком. Форма ответа не менялась
(тот же объект «тег → список»), и у записи без тёзок ключи дословно те же,
что и раньше. Инвариант: **`warnings.length == nodes_count`**.

У члена папки адрес — тег как есть (NODE_LINK §2.2, у ссылки побеждает
первый), поэтому тёзки-члены получают суффикс с **индексом узла** (`X#3`), а
безымянный узел — ключ `#<индекс>`. Индекс тот же, которым член папки
адресуется в `/folders/*` (поле `index`), так что узел в ответе не только
присутствует, но и находится; ключ при этом не притворяется тегом, по
которому его можно позвать в `switch-node`.

Все узлы присутствуют; у узла без предупреждений — пустой список. Тексты — **пиненный
английский**: ответ не должен зависеть от локали устройства, а проверять надо
резолв кода и подстановки, а не вёрстку. У предупреждений, чей текст пока
живёт классом приложения (не кодом реестра), `code`/`path`/`value`/`title_en`
— `null`, а `text_en` есть всегда (`NodeWarning.renderEn()`). По мере
перевода классов на `RegistryWarning` форма ответа не меняется — у кода
просто появляются `path`/`value`.

`applied` (bool) есть у каждой записи: `false` — правило реестра не
применено, потому что тело узла авторское (свой сервер или член папки с
голым sing-box JSON) и правило мягкое; тело ушло в ядро как написано.
У классов приложения и у применённых кодов — `true`. В отчёте сборки
(`emitWarnings`) такая строка кончается пометкой `(not applied)`.

По умолчанию выключено: на 500 узлах это лишний вес.

**Добавить подписку:**
```bash
curl -X POST -H "$HDR" -H "Content-Type: application/json" \
  -d '{"input":"https://provider.example/sub/abc123"}' \
  "$BASE/subs"
# → {"ok":true,"action":"subs-add","id":"<new>","kind":"SubscriptionServers"}
```

**Отказ `addFromInput`** — запись не создаётся, `400 bad_request`.
В теле, кроме `error.message` (базовая фраза без деталей), массив `dropped`
с причинами отбраковки (код реестра; `value` у секретных полей — `***`):

```json
{
  "error": {
    "code": "bad_request",
    "message": "addFromInput rejected: Could not parse direct link"
  },
  "dropped": [
    {
      "code": "type_invalid",
      "path": "address",
      "value": "1.2.3.4/64",
      "title_en": "Field address removed: wrong type"
    }
  ]
}
```

Если ввод не распознан как ссылка/JSON (нет причины разбора), `dropped`
отсутствует.

**Inline single server (SS URI):**
```bash
curl -X POST -H "$HDR" -H "Content-Type: application/json" \
  -d '{"input":"ss://YWVzLTI1Ni1nY206dGVzdA@1.2.3.4:8080#my-node"}' \
  "$BASE/subs?rebuild=true"
# → {"ok":true,"action":"subs-add","id":"...","kind":"UserServer","rebuilt":true,...}
```

**JSON outbound (sing-box шаблон):**
```bash
JSON='{"input": '$(jq -Rs . <<<'{"type":"vless","tag":"my-node","server":"1.2.3.4","server_port":443,"uuid":"..."}')'}'
curl -X POST -H "$HDR" -H "Content-Type: application/json" -d "$JSON" "$BASE/subs"
```

**WireGuard INI** (multi-line — приклеиваем через jq для корректного JSON escape):
```bash
WG_INI='[Interface]
PrivateKey = ABC=
Address = 10.0.0.2/32
[Peer]
PublicKey = XYZ=
Endpoint = wg.example.com:51820
AllowedIPs = 0.0.0.0/0'
jq -n --arg input "$WG_INI" '{input: $input}' | \
  curl -X POST -H "$HDR" -H "Content-Type: application/json" \
    --data-binary @- "$BASE/subs"
```

**Сменить URL + refresh:**
```bash
# PATCH не триггерит fetch автоматически
curl -X PATCH -H "$HDR" -H "Content-Type: application/json" \
  -d '{"url":"https://new-provider/sub/xyz"}' \
  "$BASE/subs/<id>"
# Fetch руками
curl -X POST -H "$HDR" "$BASE/subs/<id>/refresh"
# Подождать и проверить
sleep 3
curl -s -H "$HDR" "$BASE/state/subs" | jq '.[] | select(.id=="<id>") | {title, nodes_count, last_update_status}'
```

**Reorder:** то же что у rules.

### `override_detour` ссылкой на узел (NodeLink)

С 2.23.3 detour источника — не финальный тег конфига, а ссылка
`{folder_id?, tag}` (D-112, [STORAGE.md → Node references](../STORAGE.md#node-references--nodelink-439-d-112)). Та же форма в ответах
`/subs` и `/state/subs` (`override_detour` и `detour_policy.override_detour`,
`null` — detour нет).

| Цель | Ссылка |
|---|---|
| член папки | `{"folder_id":"<id папки>","tag":"<сырой тег, до префикса>"}` |
| узел или группа подписки | `{"folder_id":"<id подписки>","tag":"<сырой тег>"}` |
| одиночный сервер | `{"tag":"<его финальный тег>"}` |
| Направление, `direct-out`, цепочка | `{"tag":"vpn-2"}` |

- Строка читается терпимо: как `{tag}`, а у папки — как сырой тег её члена,
  если такой член есть.
- Резолв — только на сборке. Ссылка не разрешилась — detour снимается, узел
  **остаётся и ходит напрямую**, предупреждение `detour_unavailable`. Из
  конфига выпадают только узел с detour на себя и участники кольца.
- `tag_prefix` одиночного сервера входит в его корневой адрес: смена префикса
  через этот PATCH переписывает ссылки на сервер. `DELETE /subs/{id}` гасит
  ссылки на узлы источника (detour снимается, позиция уходит из цепочек).
- `tag_prefix` папки: сервер, чьё новое финальное имя занято вне папки, сразу
  получает свободный сырой тег (`DE` → `DE-2`); ссылки, правила и DNS-серверы
  идут за ним, остальные серверы папки имён не меняют.

```bash
# detour подписки через член папки Jump (сырой тег члена, без префикса папки)
curl -X PATCH -H "$HDR" -H "Content-Type: application/json" \
  -d '{"override_detour":{"folder_id":"<folder id>","tag":"Jump"}}' \
  "$BASE/subs/<id>?rebuild=true"
# → {..., "override_detour":{"folder_id":"<folder id>","tag":"Jump"}, ...}

# Через Направление
curl -X PATCH -H "$HDR" -H "Content-Type: application/json" \
  -d '{"override_detour":{"tag":"vpn-2"}}' "$BASE/subs/<id>"

# Снять detour
curl -X PATCH -H "$HDR" -H "Content-Type: application/json" \
  -d '{"override_detour":null}' "$BASE/subs/<id>"
```

### Тело одиночного сервера — `raw`

`PATCH /subs/{id}` с `raw` меняет сам узел, если запись — одиночный сервер
(`UserServer`). `raw` — **строка**: ссылка, WireGuard `.conf`, JSON sing-box или
Xray. Сохраняется так же, как на вкладке Source экрана узла.

```bash
# Прочитать узел, поправить address, mtu и allowed_ips, отправить обратно
curl -s -H "$HDR" "$BASE/subs/<id>?reveal=true" | jq '{raw: (.raw | fromjson
    | .address = ["10.7.0.9/32"]
    | .mtu = 1280
    | .peers[0].allowed_ips = ["10.7.0.0/24"]
    | tojson)}' \
  | curl -s -X PATCH -H "$HDR" -H "Content-Type: application/json" \
      -d @- "$BASE/subs/<id>?rebuild=true" | jq '{id, rebuilt}'
```

- id, место в списке, `enabled`, `override_detour`, `tls` и ссылки на узел
  остаются. Новый тег в `raw` переименовывает узел, ссылки идут за ним.
- Имя после правки уже носит другой свой сервер (вне папок или в папке,
  выключенный тоже), Направление, цепочка или группа → 409, прежний узел цел;
  свободное имя — в поле `suggested` рядом с `error`. Так же, если имя
  повторялось и до правки. `force` этого не снимает.
- Изменённое тело снимает вердикт `core_reject` и включает узел обратно; явный
  `enabled` в том же запросе сильнее.
- Другой тип протокола (был `vless`, прислан `trojan`) → 409, прежний узел цел;
  с `"force": true` в теле запроса узел заменяется. `force` без `raw` → 400.
- Пустой или неразобранный текст, несколько узлов → 400, отказ ядра → 422, прежний
  узел цел. Папка или подписка → 409; член папки правится через
  `PATCH /folders/{id}/members/{idx}`.
- Части документа вне `outbounds`/`endpoints` не хранятся — в ответе
  `"raw_extras_dropped": true`.
- Тело запроса проверяется целиком до первой правки: негодное поле → 400, и
  остальные поля не применены.
- `raw` есть в ответе только с `?reveal=true`: он несёт ключи.

### Identity подписки

`identity` — **тристейт**, поэтому не `null`-как-обычно:

| body | результат |
|---|---|
| ключ отсутствует | не трогаем |
| `"identity": null` | Custom → Default (глобальная идентичность) |
| `"identity": {...}` | Custom + наложение переданных полей **поверх слепка** |

Объект — патч, а не полная замена: при переходе в Custom слепок сначала
инициализируется копией глобальных значений, потом накладываются переданные
ключи. Поля: `user_agent`, `send_hwid`, `hwid`, `device_os`, `ver_os`,
`device_model`; неизвестный ключ → 400.

```bash
# Включить x-hwid ТОЛЬКО этой подписке (глобальные subscription_* не трогаются).
# Типовой кейс: Remnawave-панель с HWID-гейтом отдаёт заглушку
# `vless://0000…#App not supported`, пока не увидит x-hwid.
curl -X PATCH -H "$HDR" -H "Content-Type: application/json" \
  -d '{"identity":{"send_hwid":true,"hwid":"'$(uuidgen | tr A-Z a-z)'"}}' \
  "$BASE/subs/<id>"
curl -X POST -H "$HDR" "$BASE/subs/<id>/refresh?wait=true"
curl -s -H "$HDR" "$BASE/subs/<id>" | jq '{nodes_count,identity}'

# Обратно на глобальную идентичность
curl -X PATCH -H "$HDR" -H "Content-Type: application/json" \
  -d '{"identity":null}' "$BASE/subs/<id>"
```

`on_update_action` — `rebuild|reload|none`; в отличие от толерантного
парса storage, мусор здесь → 400 (иначе опечатка молча дала бы дефолт).

### Import rules CRUD — `/subs/{id}/rules`

Правила обработки узлов на импорте. Упорядоченная коллекция
без id → адресация **позиционным индексом**, как у членов папки: после
`DELETE`/`reorder` индексы съезжают, следующий вызов строить по снапшоту
`rules` из ответа (его возвращает каждый write). Не-подписка (UserServer /
папка) → 409.

| Endpoint | Метод | Body |
|---|---|---|
| `/subs/{id}/rules` | GET | — → `{import_rules_enabled, rules:[{index,usable,…}]}` |
| `/subs/{id}/rules` | POST | shape правила; `?index=N` — вставка в позицию (default: в конец), 201 |
| `/subs/{id}/rules/{idx}` | GET | — |
| `/subs/{id}/rules/{idx}` | PATCH | subset полей правила |
| `/subs/{id}/rules/{idx}` | DELETE | — |
| `/subs/{id}/rules/reorder` | POST | `{"order":[старые индексы]}` — полная перестановка |

Shape правила = `ImportRule.toJson()` (тот же, что в storage/backup):
`conditions[]` (`path`, `op`: `contains|equals|matches`, `pattern`, `negate`,
`case_sensitive`), `match`: `all|any`, `action`: `replace|disable|enable`,
`target_path`, `replacement`, `replace_mode`: `set|substitute`, `substitute`,
`create_missing` (default `true`; `false`: `set` leaves nodes without the field unchanged),
`enabled`. Enum'ы и имена полей проверяются строго → 400.

```bash
# «Все узлы с ⚡ в теге — выключить»
curl -X POST -H "$HDR" -H "Content-Type: application/json" \
  -d '{"conditions":[{"path":"tag","op":"contains","pattern":"⚡"}],"action":"disable"}' \
  "$BASE/subs/<id>/rules"
# → 201 {"ok":true,"index":0,"usable":true,"rules":[…]}

# Подменить SNI у всех узлов конкретного хоста
curl -X POST -H "$HDR" -H "Content-Type: application/json" \
  -d '{"conditions":[{"path":"server","op":"equals","pattern":"bad.example"}],
       "action":"replace","target_path":"tls.server_name","replacement":"good.example"}' \
  "$BASE/subs/<id>/rules"

curl -s -H "$HDR" "$BASE/subs/<id>/rules" | jq '.rules[] | {index,usable,action}'
curl -X POST -H "$HDR" -H "Content-Type: application/json" \
  -d '{"order":[1,0]}' "$BASE/subs/<id>/rules/reorder"
```

**Порядок значим:** правила применяются последовательно, последнее сработавшее
`enable`/`disable` побеждает — «выключить всё» первым правилом + точечные
`enable` дальше = whitelist.

`"usable": false` — правило распарсилось, но на импорте будет пропущено
(например Replace без `target_path`). Это не ошибка: недособранное правило
легально и в UI-редакторе.

**Когда применятся:** на **следующем** refresh — существующие ноды на месте не
переразбираются. Поэтому `?rebuild=true` на rules-write'ах
почти бесполезен (конфиг соберётся из старых нод), хотя и принимается для
единообразия. Порядок: правки правил → `POST /subs/{id}/refresh?wait=true` →
`POST /action/rebuild-config`.

**Quirks:**
- `url`, `update_interval_hours`, `on_update_action`, `import_rules_enabled`, `identity` есть только у подписки: для сервера и папки → 400.
- Без `reveal` ответ несёт маску `url`. Присланная обратно, она адрес не меняет. Ссылка на открытый сайт (GitHub, Wikipedia, `t.me`…) видна целиком, скрыты только пароль и ключ в параметрах.
- `replace_detour_chain` и `detour_only_missing` — bool, вместе один режим: как `override_detour` сочетается с detour, который у узла уже есть. `replace_detour_chain: true` — заменяет его; `detour_only_missing: true` — такой узел идёт своим путём, без `override_detour`; оба `false` (умолчание) — телефон → `override_detour` → имеющийся detour → узел. Включённый флаг снимает другой, оба `true` — 400. Личный detour члена папки уступает только замене. В ответах `/subs` и `/folders` оба лежат в `detour_policy`. Config-significant → `?rebuild=true`, чтобы применить.
- `POST /subs/{id}/refresh` на UserServer → 409 `conflict` (нечего фетчить).
- `POST /subs` с `?rebuild=true` **не ждёт fetch'а** — fetch асинхронный, rebuild'ит с текущими nodes (которых ещё нет → config без этих outbound'ов). Делай последовательно: `POST /subs` → `POST /subs/{id}/refresh?wait=true` → `POST /action/rebuild-config`.

---

## Nodes — `/nodes/*`

Узел глазами **эмиттера**, а не хранения. В `/subs/{id}` узел виден
так, как лежит (`raw`, секции, поля записи); здесь — тем, что приложение
отдаст наружу. Между двумя сторонами стоит эмиттер, и расхождение заметно
только когда обе читаются рядом.

| Endpoint | Метод | Что делает |
|---|---|---|
| `/nodes/link?tag=<tag>` | GET | экспорт узла ссылкой — ровно то, что кладёт в буфер `Copy link` (`NodeSpec.toUri()`) |
| `/nodes/{tag}/copy` | POST | копия сервера, как Duplicate в меню: следующей строкой, **выключена**, имя «X #2» или `{"name":"..."}` (занято → 409). Узел подписки — одиночным сервером. → 201 `{tag, entry_id, member?, kind, enabled:false}`. Включить: `PATCH /subs/{id}` или `/folders/{id}/members/{idx}` `{"enabled":true}`. Ссылка с ключом не нужна и в ответ не попадает |
| `/nodes/{tag}` | PATCH | `{"detour": "<tag>" \| {folder_id?, tag} \| null}`: detour узла по тегу. Одиночный сервер — его `override_detour`, член папки — `detour` члена (self / цикл → 400); узел подписки → 409 (detour общий у подписки: `PATCH /subs/{id}`); узла нет → 404. Ответ `{ok, tag, entry_id, kind, detour}`, `?rebuild=true`. Вместо `detour` — `handshake_detour` в том же виде (за запрос одно поле): через кого открывается WARP по MASQUE — сервер, Направление или группа серверов. Другой протокол, HTTP/2, свой detour или detour папки, петля, нет такого сервера, цепочка, Направление с Block → 400 с причиной; узел подписки → 409. Ещё поле — `vhttp` (`"auto"` \| `"h3"` \| `"h2"`): версия HTTP узла WARP по MASQUE, прочий текст узла не меняется. `"auto"` — сначала HTTP/3, а если не подключается, HTTP/2; в ссылку пишется словом, потому что ссылка без `vhttp` значит `h3`. `"h2"` вместе с `handshake_detour` → 400. `null` — то же, что `"auto"`. Если адрес не принимает выбранную версию или порта нет в списке HTTP/2, в ответе `http_hint` `{text, use:{server,port}}`: чем заменить; сам адрес не меняется. Третье поле — `handshake_detour_warmup` (`"auto"` \| true \| false, по умолчанию `"auto"`): прогрев прямой линии узла WARP по MASQUE. `"auto"` — с прогревом и без него по очереди, `true` — при каждом открытии (если туннель открывается, а потом замолкает), `false` — никогда. `true` и `false` пишутся в тело узла (запись-ссылка становится JSON), `"auto"` ключ снимает; `/subs` и `/folders` отдают те же три значения; ядро старше 1.15.0-lx.1-rc.14 ключа не получает. Рядом — `handshake_detour_mode` (`"auto"` \| `"h3"` \| `"h2"`, по умолчанию `"auto"`): как WARP открывается через `handshake_detour`. `"auto"` — сначала по UDP этого сервера, не вышло — через временный туннель HTTP/2; `"h3"` — только UDP, без него узел не откроется; `"h2"` — сразу временный туннель, серверу хватит TCP. Хранится и виден там же, где прогрев; ядру старше 1.15.0-lx.1-rc.19 не пишется, в ответе тогда `warning`. Четвёртое — `sni` (имя \| null): SNI узла WARP по MASQUE, прочий текст узла не меняется; `null` убирает имя, ядро берёт `www.cloudflare.com`. Пятое — `warp_profile` (true \| false \| null): официальный формат WARP у узла WARP по WireGuard (ключ ядра `"profile": "cloudflare"`, ядро 1.15.0-lx.1-rc.15). Хранится в записи узла и важнее `profile` в его тексте; `null` — умолчание приложения, сейчас выключено; ядру старше ключ не пишется. Виден у таких узлов в `/subs` и `/folders`. Шестое — `server` и `port` (вместе или по одному): адрес сервера WARP по любому протоколу, прочий текст узла не меняется; известные адреса и шлюзы NAT64 — `GET /warp/servers`; блок оттуда в `server` ставит случайный свой адрес; блок другого протокола → 400. Любой другой адрес и порт тоже принимаются. Седьмое — `direct_via_detour` (true \| false), только Tailscale: прямые соединения между устройствами тоже идут через detour узла, свой или папки. Хранится в записи узла, виден у узлов Tailscale в `/subs` и `/folders`. Порт для входящих (`listen_port`, `relay_server_port`) или свой `wireguard_dialer.detour` в тексте узла → 400 с причиной; без detour сохраняется с `warning` и действует, когда detour появится. Ключ `handshake_detour` в тексте узла не действует: `raw` с ним → 400. У нового сервера (`POST /subs`, `POST /folders/{id}/members`) `handshake_detour` и `detour` судятся по вставленному тексту: сервер с таким тегом в нём есть → связь остаётся, нет → убирается, в ответе `links_removed: [{tag, field, target}]` |

```bash
curl -s -H "$HDR" "$BASE/nodes/link?tag=vpn-1-node-7&reveal=true" | jq
# → {"tag":"node-7","protocol":"vless","uri":"vless://…","private_key":false}
curl -s -H "$HDR" "$BASE/nodes/link?tag=vpn-1-node-7" | jq
# → {"tag":"node-7","protocol":"vless","private_key":false,"error":"reveal required"}
```

- `tag` принимается и «как в конфиге» (с префиксом подписки), и голым: экран
  адресует узлы первым, хранение — вторым. Звенья цепочки тоже ищутся.
- `uri` несёт credentials → только с `?reveal=true` (симметрично `/subs/{id}` и
  `raw` члена папки). Без флага → `{error:"reveal required"}`.
- `private_key: true` — ссылка несёт приватный ключ владельца. На экране это
  поднимает диалог; здесь предупреждение не теряется, а становится
  данными.
- Узел найден, но ссылкой не выражается (группы round_robin и прочие узлы,
  собранные приложением без текста) → `{tag, protocol, error:"node has no
  link form"}`, а **не** 404: узел есть, ответ обязан отличать «нет узла» от
  «нет ссылки».
- Узла с таким тегом нет → 404.

---

## Directions CRUD — `/directions/*`

Направления роутинга (`directions[]` в storage). Обёртка над
`SettingsStorage.getDirections / addDirection / updateDirection /
deleteDirection` — семантика идентична UI: `vpn-1` неудаляем и всегда enabled,
удаление/выключение Направления деградирует rules-ссылки (route_final /
custom-rule outbound) на `vpn-1` (необратимо), detour-ссылки
(корневые `{tag}` на Направление в `override_detour` источника и `detour` члена
папки) снимаются (None). Shape ресурса —
storage-JSON Направления (`Direction.toJson()`, snake_case), включая поле
`detour` (Направление как detour-прослойка).

> **Путь переименован.** До v2.21.0 эти же ресурсы жили под
> `/channels/*` («каналы роутинга»). Путь сменился на `/directions/*` **без
> алиаса**: старый `/channels` отдаёт 404, а не редирект. Скрипты правятся
> заменой сегмента пути — тела запросов и ответов те же, только имя сущности
> в тексте другое. Данные мигрируют сами (ключ storage `channels` →
> `directions`, one-shot).

**Теги произвольные, потолка нет**: `vpn-N` — обычные теги, а не
фиксированный словарь; лимит в 10 Направлений снят. POST без `tag` выдаёт
первый свободный `vpn-N`, присланный `tag` принимается как есть. Отвергнутый
тег → 409 с машинной причиной в сообщении: `empty` | `reserved`
(`direct-out`/`block`/`dns-out`/…) | `duplicate` | `auto_twin` (столкновение с
существующим двойником `<tag>-auto`).

| Endpoint | Метод | Body |
|---|---|---|
| `/directions` | GET | — ; в ответе ещё поля только для чтения, см. ниже |
| `/directions/{tag}` | GET | tag = тег Направления (`vpn-1` или произвольный) |
| `/directions` | POST | опц. `{"label":"...","tag":"..."}` + любые PATCH-поля; без `tag` — первый свободный `vpn-N`, 201 |
| `/directions/{tag}` | PATCH | subset: `label,enabled,include_direct,include_block,node_filter,node_filter_invert,default_filter,include,interrupt_exist_connections,auto,detour` |
| `/directions/{tag}` | DELETE | опц. `?target=` — цель замены (по умолчанию `vpn-1`) |
| `/directions/reorder` | POST | `{"order":["vpn-1",...]}` — ровно текущие теги; ссылка `include` вниз → 409 |

Только для чтения в `GET`:
- `exit_count`, `exits` — сколько у Направления выходов и их теги (в списке до
  50, у одного Направления до 1000); `exits_from` — откуда: `core` — работающее
  ядро, `config` — последний собранный конфиг, когда VPN выключен. `null` —
  неизвестно: Направление выключено или конфига ещё нет. `config_stale: true` —
  настройки новее; список обновит `POST /action/rebuild-config`, а при
  включённом VPN — ещё и его перезапуск.
- `auto_selected` — `true`: выбран автоузел Направления, `false`: другой выход;
  поля нет — VPN выключен или выбор ещё не известен.

Все write'ы принимают `?rebuild=true` (порядок Направлений = порядок эмита в
конфиге, так что reorder тоже config-significant).

```bash
# Список
curl -s -H "$HDR" "$BASE/directions" | jq 'map({tag,label,enabled})'

# Создать Направление с фильтром по немецким нодам и urltest-двойником
curl -X POST -H "$HDR" -H "Content-Type: application/json" \
  -d '{"label":"Germany","node_filter":"DE|Frankfurt","auto":{"interval":"3m"}}' \
  "$BASE/directions?rebuild=true"
# → 201 {"tag":"vpn-2","label":"Germany",...,"rebuilt":true,...}

# Создать Направление с произвольным тегом (потолка в 10 нет)
curl -X POST -H "$HDR" -H "Content-Type: application/json" \
  -d '{"tag":"ru-exit","label":"RU exit","node_filter":"RU"}' \
  "$BASE/directions?rebuild=true"

# Включить round_robin балансировщик на Направлении
curl -X PATCH -H "$HDR" -H "Content-Type: application/json" \
  -d '{"auto":{"mode":"round_robin","balancer":{"pool":4}}}' \
  "$BASE/directions/vpn-2?rebuild=true"

# Снять галку auto (убрать urltest-двойник)
curl -X PATCH -H "$HDR" -H "Content-Type: application/json" \
  -d '{"auto":null}' "$BASE/directions/vpn-2"

# Состав: предложить внутри vpn-2 опциями другие Направления
curl -X PATCH -H "$HDR" -H "Content-Type: application/json" \
  -d '{"include":["ru-exit"],"include_direct":true}' \
  "$BASE/directions/vpn-2?rebuild=true"

# Разрешить Направление как detour-мишень: появляется в пикерах
# detour; целью правил остаётся, существующие ссылки правил не трогаются
curl -X PATCH -H "$HDR" -H "Content-Type: application/json" \
  -d '{"detour":true}' "$BASE/directions/vpn-2?rebuild=true"
# → {"tag":"vpn-2",...,"detour":true,"healed":{"rules":0,"detours":0,"includes":0,"chain_positions":0,"dns_servers":0},"rebuilt":true,...}
```

**Quirks:**
- `auto` в PATCH — **merge**, не replace: `{"auto":{"url":...}}` меняет только
  `url`, остальные urltest-опции (и вложенный `balancer{}`) сохраняются.
  Полный reset — прислать все поля явно. `"auto": null` — снять галку.
- `tag` immutable (системный id) → передан в PATCH → 400. Юзер-имя — `label`.
- `include` — теги **других** Направлений, предлагаемых опциями внутри
  этого (и группы свёрток источников). Законны только Направления **выше** по
  списку — UX-правило, порядок исключает циклы. `include` в
  POST/PATCH, называющий Направление не выше, само Направление или
  неизвестный тег, → 409 `conflict`; `/directions/reorder`, ставящий
  существующую ссылку вниз, → 409 `conflict`; хранилище не меняется. Тело
  409 рядом с `error` несёт нарушенные пары:
  `{"conflicts":[{"direction":"vpn-2","includes":"vpn-3","reason":"not_above"}]}`
  (`reason`: `not_above` / `self` / `unknown`; у reorder — только
  `not_above`). Ссылка вниз из старого бэкапа reorder не блокирует, сборка
  снимает её с предупреждением.
- `PATCH vpn-1 {"enabled":false}` и `DELETE /directions/vpn-1` → 409 `conflict`.
- `detour`: можно и у `vpn-1`. Сохранение, после которого главное Направление
  осталось бы без серверов, — 409 `conflict`.
  `include_block` с `detour` совместим (409 и тихая нормализация сняты):
  оба поля принимаются и сохраняются в любой комбинации.
- **Переименование при смене `detour`**: префикс `⚙ ` в `label`
  зарезервирован как маркер detour-Направления (как ⚙-метка в тегах
  detour-серверов). `detour:true` дописывает его в сохранённый `label`,
  `detour:false` срезает; присланный `label` нормализуется так же (маркер у
  не-detour Направления молча срезается). Ответ мутации несёт УЖЕ
  нормализованный `label` — он может отличаться от присланного; скрипты,
  матчащие Направления, должны ключеваться по `tag` (он для этого и immutable).
- Ответы мутаций (POST/PATCH/DELETE) содержат `"healed": {"rules": N,
  "detours": M, "includes": K, "chain_positions": C, "dns_servers": D}` —
  счётчики вылеченных ссылок (API-аналог
  UI-SnackBar'а): `rules` — route_final / custom-rule outbound (у пресета —
  переменные типа `outbound`) → `vpn-1` при disable, → цель `target` при
  delete (detour flag-set НЕ heal-триггер — Направление
  остаётся целью правил, `rules` при `{"detour":true}` всегда 0);
  `dns_servers` — DNS-серверы, которые называли Направление, → `vpn-1`
  при disable, → `target` при delete: переменная типа `outbound` у template
  (значение, равное умолчанию шаблона, снимается), `body.detour` у user;
  `target` (только DELETE) — куда перешли `rules` и `dns_servers`; `detours` —
  корневые `{tag}` на Направление в `override_detour` / `detour` члена →
  снимаются (disable, delete, detour flag-unset); пара `{folder_id, tag}`
  адресует узел и Направлением не бывает; `includes` — вычистка тега из `include[]` остальных
  Направлений. Ссылкой «на Направление» считается его tag И tag
  urltest-двойника `<tag>-auto`.
- **Цель замены при удалении** — `DELETE /directions/{tag}?target=T`: одна
  цель для правил, route_final и DNS-серверов, называвших Направление или его
  `<tag>-auto`. Допустимо всё, что предлагает пикер цели правила (`direct-out`,
  включённые Направления и `vpn-1`, `block`), кроме самого Направления и его
  `-auto`; иное → 400 `bad_request`, ничего не удалено. Без параметра —
  `vpn-1`. Удаления групп из ссылок в Debug API нет.
- **Удаление** вычищает тег из `include[]` всех остальных Направлений,
  **выключение — нет**: `include` переживает disable, билдер просто
  деградирует эмитируемую группу.
- Выключение Направления (enabled:false) деградирует ссылки сразу и
  **необратимо** — повторное включение старую ссылку не воскрешает.
- `node_filter`/`default_filter` валидируются как regex → битый паттерн 400
  (иначе уронил бы сборку конфига).
- POST проверяет тело целиком до создания: негодное поле (например невалидный
  regex в `node_filter`) → 400, Направление не создано.

---

## Снапшоты — `/snapshots/*`

Всё состояние приложения под именем и возврат к нему без перезапуска
приложения: настройки, источники, правила, наборы правил, кэш подписок,
собранный конфиг, выбранные серверы, VPN включён или выключен.

| Путь | Метод | Тело / ответ |
|---|---|---|
| `/snapshots` | GET | — → `{snapshots:[{name, saved_at, workspace, vpn_up, size_bytes}]}` |
| `/snapshots` | POST | `{"name":"..."}` → 201; имя занято → 409 |
| `/snapshots/{name}/restore` | POST | — → `{ok, restored, vpn_up, vpn_error?}` |
| `/snapshots/{name}` | DELETE | — → список |

- Возврат стирает всё, что изменили после снапшота. Открытые экраны, кроме
  AI-чата, закрываются; работающий VPN один раз перезапускает ядро. Ответ
  приходит, когда VPN снова в прежнем состоянии, до 60 с.
- `vpn_error` — настройки вернулись, а VPN нет, с причиной.
- Не возвращаются: отправленное наружу, сохранённые файлы, очищенный журнал.
- `ai_step`, `ai_start` и `ai_last` ведёт AI-чат: их видно и можно вернуть, создать и
  удалить нельзя (409).
- Снапшоты лежат вне настроек: в Workspaces и в бэкап не попадают.

## Workspaces — `/workspaces/*`

Рабочие пространства: именованные копии настроек, тел подписок и наборов
правил. Адрес записи — имя (в пути — в URL-кодировке).

| Endpoint | Method | Body |
|---|---|---|
| `/workspaces` | GET | — → `{current, workspaces:[{name, current, saved_at, size_bytes}]}` |
| `/workspaces` | POST | `{"name":"..."}` → 201: копия текущего состояния под новым именем |
| `/workspaces/{name}` | PATCH | `{"name":"новое"}` |
| `/workspaces/{name}` | DELETE | — |

- Создание не меняет текущее пространство и не трогает VPN (в отличие от
  «Save as» на главном экране, после которого текущим становится копия).
- Занятое имя → 409, недопустимое (пустое, длиннее 64 знаков, `/`, `\`, точка
  в начале) → 400, неизвестное → 404, удаление текущего → 409. Пока
  пространство загружается → 409.
- Переключение между пространствами через API недоступно: его делает человек
  на главном экране.

## Mixins CRUD — `/mixins/*`

Миксины: хранимые операции над итоговым конфигом ядра (`mixins[]` в
storage, `docs/STORAGE.md`). Применяются по порядку списка последним шагом
сборки — после санитайзера графа, до валидатора. Ресурс — `Mixin.toJson()`:
`{id, name, enabled, target, op, value}`.

| Endpoint | Метод | Body |
|---|---|---|
| `/mixins` | GET | — (порядок = порядок применения) |
| `/mixins/{id}` | GET | — |
| `/mixins` | POST | `{"target":"...","op":"...","value":<json>,"name"?:"...","enabled"?:bool}` → 201, в конец списка |
| `/mixins/{id}` | PATCH | subset: `name,enabled,target,op,value`; `id` неизменяем |
| `/mixins/{id}` | DELETE | — |
| `/mixins/reorder` | POST | `{"order":[id,...]}` — ровно текущие id |
| `/mixins/{id}/preview` | GET | — |

Все write'ы принимают `?rebuild=true`. Запись проверяет синтаксис пути и
глагол: ошибка → 400 (`field "target": syntax error at N: …`, `field "op" must
be one of append|prepend|before|after|set|merge|remove`); у `remove` значение —
`true` или список ключей. Совпадение цели при записи НЕ требуется: цель может
появиться после другого миксина; отказ виден при сборке.

**Язык пути.** Сегменты через точку; `имя[N]` — элемент списка; `имя[f=v,g.h=w]`
— элементы, у которых верны все условия (число с числом, `true`/`false`, иначе
строки с учётом регистра; поле-список — «содержит»); значение — всё до `,` или
`]`, пробелы внутри допустимы; числовой сегмент после точки — индекс
(`outbounds.0`); пустой путь — корень; путь с `$` зарезервирован (400).

**Глаголы.** `append`/`prepend` — в один список (значение-список — по
элементам); `before`/`after` — на уровень элементов списка перед первым / после
последнего совпавшего; `set` — замена каждого совпавшего; `merge` — слияние
объектов вглубь (список значения заменяет список цели); `remove` — `true`
снимает узел, список ключей (`"tls.utls"`) — только их.

**Отказ на сборке** (нет совпадений, тип цели, синтаксис, дубль тега в
`inbounds` / `outbounds`+`endpoints` / `dns.servers`) — fatal: конфиг не
собирается, `rebuild_error` / `lastError` несут
`Mixin "<name>": <target>: no match` или `Mixin "<name>": duplicate tag "x" in outbounds`.

**Preview** — то же, что показывает форма миксина:

```json
{"id": "…", "matches": 1, "issue": null,
 "fragment": {"parent_path": "route.rules",
              "rows": [{"marker": " ", "text": "{\"action\":\"sniff\",…}", "value": {…}},
                       {"marker": "+", "text": "{\"inbound\":[\"dns-in\"],…}", "value": {…}}]}}
```

`marker`: `" "` без изменений, `+` вставлен, `~` изменён, `-` удалён (у `-`
`value` — удалённое). Цель-скаляр под `set` — одна строка `было → стало`.
`issue` — `{reason, message}` или `null`. База — конфиг последней сборки ДО
миксинов плюс включённые миксины выше этого (собранный конфиг уже несёт
миксин, и предпросмотр по нему применил бы его дважды); сборки в сессии не
было → 409.

---

## Auto groups CRUD — `/groups/*`

Группы автовыбора в корне списка серверов (экран «Auto group»): группа сама
выбирает одного из своих членов. Имена полей — как у `GET /state/groups`
лаунчера. Группу внутри папки правит `PATCH /folders/{id}/members/{idx}` полями
`tag` и `group`.

| Endpoint | Метод | Body |
|---|---|---|
| `/groups` | GET | — → `[{tag, enabled, group_type, members, strategy}]` |
| `/groups/{tag}` | GET | 404, если группы нет |
| `/groups` | POST | `{tag?, enabled?, members?, strategy?}` → 201; без `tag` — `group-N`, режим новой группы — `failover` |
| `/groups/{tag}` | PATCH | subset тех же полей: `members` заменяется целиком, поля `strategy` ложатся поверх прежних, `tag` переименовывает (ссылки идут следом) |
| `/groups/{tag}` | DELETE | `?target=T` — куда перейдут правила, `route_final` и DNS-серверы (по умолчанию `vpn-1`); detour через группу снимается, итог в `healed` |

Члены: `{"type":"node","folder_id"?,"tag"}`, `{"type":"direction","tag"}`,
`{"type":"folder"|"subscription","folder_id","filter"?,"invert"?}`; строка —
корневое имя. Нет такого члена, петля или негодный параметр → 400, занятое имя
→ 409; ничего не записано.

## Chains CRUD — `/chains/*`

**Цепочки хопов**, третий вид источника рядом с
подписками и серверами (записи `kind: chain` в `sources[]` в
storage, отдельного ключа и поля `order` нет). Цепочка — это явный маршрут
`вы → хоп 1 → хоп 2 → цель`, который эмитится одним outbound'ом
`type: "chain"`. Не путать с detour: **цепочка — это источник (маршрут)**, а
detour — свойство отдельного узла. Позиция цепочки — узел, группа или
Направление.

**Порядок списка нормативен**: цепочка может ссылаться только на цепочки,
объявленные **выше** неё, — так исключаются циклы. `hops` — позиции в
**порядке пакета**: `hops[0]` — первый хоп от клиента.

**позиция — ссылка `{folder_id?, tag}`**, как `override_detour` у `/subs`:
член папки, узел или группа подписки — `{folder_id: <id папки или подписки>,
tag: <сырой тег, до префикса>}`; одиночный сервер, Направление, `direct-out`,
другая цепочка — `{tag}`. Строка читается как `{tag}`. Сборка резолвит ссылки в
финальные теги; не разрешившаяся позиция роняет цепочку целиком.

Ответ `GET /chains`, `GET /chains/{tag}` и мутаций: `tag`, `enabled` +
канон `source_chain.schema.json` (`rewrite`, `hops` ссылками). Поля `idle_timeout`,
`strip_evasion`, `strip` сняты с 2.26.0: в ответе их нет, в теле — 400. Поля `order` нет: место цепочки — её индекс в
списке. Поля `label` нет: имя цепочки — её тег; `label` в теле
POST/PATCH — 400.

| Endpoint | Метод | Body |
|---|---|---|
| `/chains` | GET | — |
| `/chains/{tag}` | GET | 404, если тега нет |
| `/chains` | POST | опц. `{"tag":"..."}` + любые PATCH-поля; без `tag` — первый свободный `chain-N`, 201 |
| `/chains/{tag}` | PATCH | subset: `tag,enabled,hops,rewrite,folder_id` (`folder_id` — перенос в папку, `null` — в корень); `tag` переименовывает на месте, ссылки на старый тег переписываются, ответ — с новым тегом |
| `/chains/{tag}` | DELETE | `?target=T` — куда перейдут правила, `route_final` и DNS-серверы на цепочке: `direct-out`, включённые Направления, `vpn-1` (по умолчанию `vpn-1`, иное — 400); `healed.target` в ответе |
| `/chains/{tag}/probe` | GET | `?url=&timeout_ms=` — послойная проба |

Тег цепочки проверяется против **и** цепочек, **и** Направлений (два
outbound'а с одним тегом роняют конфиг): отвергнутый → 409 с той же машинной
причиной, что у Направлений (`empty` | `reserved` | `duplicate` |
`auto_twin`). Body без `hops` создаёт пустую цепочку — как и в UI.

Write'ы проходят **тот же гейт, что и форма редактора**; блокирующая находка →
400 с её кодом:

| Код | Что нарушено |
|---|---|
| `tooFewHops` | меньше двух позиций |
| `emptyHop` | пустая позиция |
| `duplicateHop` | позиция повторяется |
| `selfReference` | цепочка ссылается на себя |
| `nestedNotFirst` | вложенная цепочка не на позиции 0 |
| `forwardChainReference` | ссылка на цепочку, объявленную ниже по списку |
| `tagEmpty` / `tagTaken` | тег пустой / занят |

Предупреждения и справки формы write **не** блокируют (та же граница, что у
кнопки «сохранить»): `detourAtEntry`, `detourIgnoredOnLink`, `missingHops`,
`masqueFixedH3OnLink`, `wgBehindTcpHop`. Сняты: блокирующий
`realityUtlsStripped`, а также `stripKeptForHop` и `tunnelOnLink` (ядро
v1.14.4-lx.37-rc.2 не принимает `strip` цепочки и не копирует узлы на позициях).

Этот класс ошибок `sing-box check` **пропускает**, а `run` роняет, — поэтому
гейт стоит на записи, а не на сборке.

```bash
# Список (порядок нормативен)
curl -s -H "$HDR" "$BASE/chains" | jq 'map({tag,enabled,hops})'

# Создать цепочку из двух хопов (порядок = порядок пакета):
# одиночный сервер de-frankfurt-01 и узел подписки nl-ams-02 (сырой тег)
curl -X POST -H "$HDR" -H "Content-Type: application/json" \
  -d '{"hops":[{"tag":"de-frankfurt-01"},{"folder_id":"<subscription id>","tag":"nl-ams-02"}]}' \
  "$BASE/chains?rebuild=true"
# → 201 {"tag":"chain-1",...,"hops":[{"tag":"de-frankfurt-01"},{"folder_id":"<subscription id>","tag":"nl-ams-02"}]}

# Переставить позиции / добавить третий хоп (Направление)
curl -X PATCH -H "$HDR" -H "Content-Type: application/json" \
  -d '{"hops":[{"tag":"de-frankfurt-01"},{"tag":"vpn-2"},{"folder_id":"<subscription id>","tag":"nl-ams-02"}]}' \
  "$BASE/chains/chain-1?rebuild=true"

# Послойная проба (нужен живой VPN)
curl -s -H "$HDR" "$BASE/chains/chain-1/probe" | jq '.layers'
```

**`GET /chains/{tag}/probe` — послойная диагностика.** Меряет **префиксы**
маршрута: слой `k` — путь от клиента через позицию `k`. Ядро регистрирует для
каждого слоя тег `<chain>#<k>` — это документированный контракт ядра
(`config.ChainLayerTag`), общий с десктопным лаунчером. **Цена хопа — это
разность соседних слоёв, а не собственный замер**: хоп нельзя померить в
отрыве от пути к нему.

- Требует **работающего VPN** (иначе 409): теги слоёв существуют только в
  запущенном ядре.
- Позиции берутся из **собранного** конфига; 409, если цепочки в нём нет
  (выключена, деградирована, ни разу не собиралась).
- Прогон **последовательный** — худший случай `позиции × timeout_ms`; на
  длинных цепочках снижай `timeout_ms`, чтобы уложиться в 30-секундный таймаут
  запроса. Дефолты `url`/`timeout_ms` — из глобальных `ping_options`.
- Ответ: `layers[{pos, tag, probe_tag, cumulative_ms?, delta_ms?, error?,
  not_reached?}]`. **Первый упавший слой несёт текст ошибки ядра, а всё, что
  за ним, помечается `not_reached`** — «где рвётся маршрут» видно сразу.

**Quirks:**
- `tag` в PATCH переименовывает цепочку; ссылки на старый тег переписываются.
- `rewrite` — merge-patch по RFC 7396, по одному на тип outbound'а, хранится
  дословно.
- **DELETE снимает позиции с этим тегом из других цепочек**, сами цепочки
  остаются: цепочка ниже двух позиций перестаёт собираться, цепочка из трёх и
  более позиций собирается укороченной. Ответ: `healed.chain_positions` — сколько
  позиций снято, `chains_touched` — какие цепочки задеты.
- Удаление узла или источника (`DELETE /subs/{id}`, `DELETE
  /folders/{id}/members/{idx}`) снимает позиции-ссылки на его узлы из всех
  цепочек; переименование узла правкой тела и перенос переписывают их.
- Требование к ядру: `type: chain` есть с **sing-box-lx v1.14.0-lx.27**
  (в v2.21.0 пин — `v1.14.0-lx.28-rc.1`). На более старом ядре цепочки не
  собираются.
- Полевые правила (проверено на живых прогонах): **MASQUE позади TCP-хопа
  требует `vhttp: auto`** (фиксированный `h3` шлёт QUIC-датаграммы через
  TCP-хоп без бюджета хендшейка → стабильный `deadline`); **WireGuard за
  TCP-хопом требует сервера с реальным UDP-проксированием** — у WG
  альтернативной ноги нет, а детектора «сервер не умеет UDP» не существует.

---

## Folders CRUD — `/folders/*`

Папки серверов (запись `kind: folder` в `sources[]`, члены —
`nodes[]`) поверх публичных методов `SubscriptionController`. Папка — это entry
общего списка `/subs` (kind=`FolderServers`): **meta папки
(name/enabled/tag_prefix/detour_policy, общий detour — `override_detour`)
правится через `PATCH /subs/{id}`**, `/folders/*` добавляет только
папко-специфичные операции.

**`detour` члена — ссылка `{folder_id?, tag}`** (форма та же, что у
`override_detour`, см. `/subs`): сосед по папке — `{"folder_id":"<id этой
папки>","tag":"<сырой тег соседа>"}`, Направление или одиночный сервер —
`{"tag":"..."}`, `null` снимает. Строка читается как сырой тег соседа, если такой
член есть, иначе как `{tag}`. В GET `detour` — ссылка или `null`. Не разрешившийся
на сборке detour снимается: узел остаётся в конфиге и ходит напрямую.

**Члены адресуются позиционным индексом** (у `FolderMember` нет id): после
remove/ungroup/reorder индексы съезжают — каждый write-ответ возвращает свежий
снапшот папки (`folder`), по нему строить следующий вызов. `raw` члена несёт
credentials (URI/ключи) → по умолчанию скрыт, `?reveal=true` показывает
(симметрия со скраббером `/state/storage`).

| Endpoint | Метод | Body |
|---|---|---|
| `/folders` | GET | `?reveal=true` — с raw членов |
| `/folders` | POST | `{"name":"..."}` → 201 |
| `/folders/{id}` | GET | — |
| `/folders/{id}/copy` | POST | копия папки с серверами, как Duplicate: следующей строкой, **выключена**. Тело необязательно: `{"name", "tag_prefix"}`, без них оба получают «#2». Ссылки внутри папки ведут в копию; свёртка в группу и цепочки не копируются. → 201 новая папка + `from` |
| `/folders/{id}` | DELETE | `?keep_servers=true` — вынести членов одиночными серверами (default false — удалить совсем); `?target=T` — куда перейдут правила, `route_final` и DNS-серверы на удалённых серверах, как у `DELETE /subs/{id}` (ссылаются, а `target` нет — 409); `healed {target, tags}` в ответе |
| `/folders/{id}/members` | POST | ровно одно из: `{"input":"<uri\|WG-ini\|JSON>","name_fallback"?}` (paste) или `{"url":"..."}` (одноразовый снапшот: URL не хранится, авто-обновления нет) |
| `/folders/{id}/members/{idx}` | PATCH | subset `{raw,enabled,detour,tls}`, переключатели узла (`allow_local`, `allow_lan`, `allow_gateway`, `own_routes`, `skip_tailscale_presets`), у узла автовыбора — `{tag, group}` (`tls` — узловая политика, правила как у `PATCH /subs/{id}`). Запрос проверяется целиком до первой правки: любой отказ — ничего не изменено. `raw` проверяется как [у одиночного сервера](#тело-одиночного-сервера--raw): пустой или неразобранный текст, несколько узлов → 400; отказ ядра → 422; занятое имя → 409 с `suggested`; другой тип протокола → 409, пока в теле нет `"force": true`. `raw` узлу автовыбора → 409 всегда: удалите его и добавьте сервер. `skip_tailscale_presets` и `allow_*` в GET read-only, PATCH не принимает |
| `/folders/{id}/members/{idx}` | DELETE | `?target=T` — как у `DELETE /folders/{id}`; `healed {target, tags}` в ответе |
| `/folders/{id}/members/reorder` | POST | `{"order":[старые индексы в новом порядке]}` — полная перестановка |
| `/folders/{id}/members/{idx}/ungroup` | POST | член → одиночный сервер сразу после папки |
| `/folders/{id}/members/{idx}/move` | POST | `{"to":"<folder id>"}` — в другую папку |
| `/folders/{id}/move-server` | POST | `{"server_id":"<subs entry id>"}` — одиночный сервер въезжает в папку |
| `/folders/{id}/probe` | POST | опц. `{"url":"...","timeout_ms":N}` — headless «Test servers» |

Все write'ы принимают `?rebuild=true`.

```bash
# Создать папку + накидать серверов paste'ом
FID=$(curl -s -X POST -H "$HDR" -H "Content-Type: application/json" \
  -d '{"name":"My folder"}' "$BASE/folders" | jq -r .id)
curl -X POST -H "$HDR" -H "Content-Type: application/json" \
  -d '{"input":"vless://uuid@h1.example:443?security=tls#Alpha\nvless://uuid@h2.example:443?security=tls#Beta"}' \
  "$BASE/folders/$FID/members?rebuild=true"
# → 201 {"ok":true,"action":"folder-members-add","added":2,"folder":{...}}

# Личный detour члена 1 (Beta) через члена 0 (Alpha) — ссылка парой
curl -X PATCH -H "$HDR" -d "{\"detour\":{\"folder_id\":\"$FID\",\"tag\":\"Alpha\"}}" "$BASE/folders/$FID/members/1"
# → {..., "folder":{..., "members":[..., {"index":1,"detour":{"folder_id":"<FID>","tag":"Alpha"},...}]}}
# Снять личный detour, выключить члена 1
curl -X PATCH -H "$HDR" -d '{"detour":null}' "$BASE/folders/$FID/members/1"
curl -X PATCH -H "$HDR" -d '{"enabled":false}' "$BASE/folders/$FID/members/1"

# Прогнать Test servers — результаты сразу в ответе
curl -s -X POST -H "$HDR" -d '{"timeout_ms":2000}' "$BASE/folders/$FID/probe" | \
  jq '{summary, results: [.results[] | {index,tag,status,delay_ms}]}'
# → {"summary":{"ok":1,"failed":1},"results":[{"index":0,"tag":"Alpha","status":"ok","delay_ms":184},...]}

# Распустить папку, сохранив серверы одиночными записями
curl -X DELETE -H "$HDR" "$BASE/folders/$FID?keep_servers=true&rebuild=true"
```

**Probe:**
- Статусы: `ok` (+`delay_ms`), `failed` (+`message`), `broken` (raw не
  парсится), `invalid` (нода не собирается в конфиг), `not_in_config`,
  `pending` (тест не дошёл/отменён).
- При **остановленном** VPN поднимается отдельная headless probe-сессия —
  тестируются ВСЕ члены (включая выключенных). При **запущенном** VPN тест
  идёт через боевое ядро — выключенные члены не в конфиге → `not_in_config`.
- Detour папки и личные detour членов применяются так же, как у
  кнопки в UI. У члена с detour в результате поле `detour`: `applied`
  (+`detour_via` — тег узла-цели, через который шла проба) или `unapplied`
  (Направление, `-auto`, цепочка, группа, выключенная цель, цель со своим
  detour — член проверен напрямую). У члена без detour полей нет.
- Синхронный запрос: worst-case ~`members/6 × timeout_ms`. Папка на 60+ членов
  с дефолтным timeout 3000мс может упереться в request-timeout сервера (30с) —
  снижай `timeout_ms`.

**Quirks:**
- entry существует, но не папка → 409 `conflict` (не 404) — ловит путаницу
  `/subs/{id}` vs `/folders/{id}`.
- `PATCH .../members/{idx}` с битым `raw` → 400, старый член не трогается.
- `move-server` принимает только одиночный `UserServer` (подписка в папку не
  кладётся — составом владеет источник) → иначе 409.
- `ungroup` / `delete?keep_servers=true`: личный detour члена переезжает в
  `override_detour` одиночного сервера; папочные tag_prefix/policy не
  наследуются.
- URL-снапшот с недоступным URL → 502 `upstream_error` (сетевой fetch).

---

## Core-rejected nodes — `/core_reject/*`

Страховка «узел, который не приняло ядро, выключается сам». Ядро
отказало, назвав узел → приложение выключает этот узел, кладёт рядом причину
и тихо перепроверяет конфиг, пока он не станет чистым.

**Одно нажатие Start = ДВА реальных старта ядра** (сигнальный и финальный),
между ними — тихий цикл `checkConfig` без туннеля; каждый круг цикла выключает
ровно один узел. Поэтому `phase`, прошедшая
`signal_start → checking → final_start → done` с непустым `disabled`, —
нормальный успех, а не сбой.

| Endpoint | Метод | Что |
|---|---|---|
| `/core_reject` | GET | состояние автомата текущего (или последнего) прогона |
| `/core_reject/nodes` | GET | **все** вердикты, стоящие в хранении: `[{source, tag, reason}]` |
| `/core_reject/banner` | GET | плашка «выключено N»: `{visible, count, nodes:[{tag,reason}]}` |
| `/core_reject/banner/dismiss` | POST | закрыть плашку (идемпотентно) |
| `/core_reject/prompt` | GET | вопрос про предел кругов: `{pending, count, limit}` |
| `/core_reject/prompt?answer=stop\|keep` | POST | ответить на него за человека; `keep` можно поставить в очередь заранее |
| `/core_reject/cancel` | POST | отменить идущий прогон — то же, что нажатие кнопки в фазе цикла |
| `/core_reject/reset` | POST | сбросить состояние прогона в памяти (`phase→idle`, `round→0`); вердикты в хранилище и плашка не трогаются. 409 если прогон уже идёт |
| `/core_reject/enable?tag=<tag>` | POST | снять вердикт руками (emitted-тег ядра или сырой тег идентичности) |
| `/core_reject/notifications[?tag=<tag>]` | GET | что нарисуют строка и карточка узла: `[{code, severity, params, title_en, text_en}]` |

`GET /core_reject`:

```json
{
  "phase": "checking",
  "round": 3,
  "round_limit": 10,
  "disabled": [{"tag": "vpn-1-node-7", "reason": "unknown method: rc4-md5"}],
  "outcome": null,
  "error": ""
}
```

| Поле | Что |
|---|---|
| `phase` | `idle` \| `signal_start` \| `checking` \| `awaiting_prompt` \| `final_start` \| `done` |
| `round` | круг тихой проверки; `0` — цикл ещё не начинался |
| `round_limit` | после этого числа кругов автомат спрашивает человека |
| `disabled` | узлы, выключенные **этим прогоном**, в порядке отказов ядра |
| `outcome` | `null` до конца прогона, затем `started_clean` \| `started_with_disabled` \| `failed` \| `stopped_by_user` |
| `error` | текст ошибки прогона; пусто у успеха и у `failed`, когда пересобрать конфиг не удалось; у `stopped_by_user` — последний отказ ядра, если прогон остановлен ответом Stop на пределе кругов, пусто при отмене |

**Прогон vs хранение.** `/core_reject` живёт в памяти — после перезапуска
процесса он пуст. Стоящие вердикты лежат рядом с узлами и перезапуск
переживают: их отдаёт `/core_reject/nodes`, где `source` — отображаемое имя
записи (у одиночного сервера — label/tag узла, а не пустой `list.name`).

**Плашка** поднимается только на `outcome=started_with_disabled`: VPN поднят,
но не тем составом, который задавал человек. Уходит при × (`dismiss`), Stop/
Disconnected, следующем Start или перезапуске процесса; вердикты на
узлах при этом не снимаются. После Stop `GET /core_reject/banner` отдаёт
`visible: false`. `dismiss` закрывает сообщение, а не отменяет решение.

**Вопрос про предел.** `count` — число ИЗ ТЕКСТА диалога, то есть предел
кругов, а не счётчик выключенных. `keep` снимает предел до конца этого Start,
`stop` заканчивает прогон: VPN не поднят, выключенные остаются выключенными.
Ответ принимается и query-параметром, и телом `{"answer":"..."}`.

**Отмена.** Во время тихого цикла кнопка на главном экране остаётся на своём
месте и становится отменой — иконка остановки, подпись та же
(`Checking servers… (N disabled)`). `POST /core_reject/cancel` делает ровно то
же самое снаружи: текущий круг доигрывает (прерывать ядро на середине
`checkConfig` нечем), следующий не начинается, исход — `stopped_by_user`. Если
в этот момент висел вопрос про предел, он закрывается ответом `stop`. Без
идущего прогона — 409.

**`/core_reject/notifications` — проверка рендера без экрана.** Тексты
приходят ДАННЫМИ контракта (`registry/warnings.json`), поэтому проверять надо
резолв кода, а не вёрстку: если `core_rejected` не нашёлся в реестре,
`title_en` вернётся самим кодом. Ответ пиненно английский — machine-поверхность
не должна зависеть от локали устройства. Без `tag` — карта `{tag: [...]}` по
всем узлам, у которых хранимые записи есть.

```bash
# Довести ядро до отказа и смотреть, что делает автомат
curl -X POST -H "$HDR" "$BASE/core_reject/prompt?answer=keep"   # снять предел заранее
curl -X POST -H "$HDR" "$BASE/action/start-vpn-headless?guard=true"
curl -s -H "$HDR" "$BASE/core_reject" | jq

# Если автомат уперся в предел кругов — ответить за человека
curl -s -H "$HDR" "$BASE/core_reject/prompt" | jq
curl -X POST -H "$HDR" "$BASE/core_reject/prompt?answer=keep"

# Что в итоге выключено и почему (переживает перезапуск процесса)
curl -s -H "$HDR" "$BASE/core_reject/nodes" | jq

# Что увидит человек на строке узла — код, severity и оба текста
curl -s -H "$HDR" "$BASE/core_reject/notifications?tag=vpn-1-node-7" | jq

# Вернуть узел руками
curl -X POST -H "$HDR" "$BASE/core_reject/enable?tag=vpn-1-node-7"
curl -X POST -H "$HDR" "$BASE/core_reject/banner/dismiss"
```

**Quirks:**
- `POST /core_reject/prompt?answer=keep` без висящего вопроса → `{queued:true}`
  (ответ ждёт следующего `askPrompt`). `answer=stop` без вопроса → 409.
- `POST /action/start-vpn-headless?guard=true` при уже идущем прогоне → 409.
- `answer` вне `stop|keep` → 400; `keep_checking` принимается синонимом `keep`.
- `POST /core_reject/enable` с тегом, которого нет ни у одного узла → 404.
- `GET /core_reject/notifications?tag=` с тегом без хранимых записей → 404
  (пустой список значил бы «узел есть, записей нет» — это разные факты).

---

## WARP — `/warp`

Регистрация Cloudflare WARP-ноды (тот же путь, что кнопка **Get WARP** в UI). Приватный ключ X25519 генерится на устройстве, регистрация уходит в Cloudflare, готовая нода добавляется в подписки автоматически.

| Endpoint | Метод | Body |
|---|---|---|
| `/warp` | POST | все поля опциональны (см. ниже). `?rebuild=true` — регенерит config + reload ядра |

Body (все поля опциональны):
```json
{
  "licenseKey": "...",        // null/пусто → free WARP
  "endpoint": "IP:port",      // default engage.cloudflareclient.com:2408
  "obfuscate": false,         // QUIC masquerade (AmneziaWG-обфускация)
  "forceNew": false,          // игнор кэша, повторная регистрация
  "quicParams": {             // только при obfuscate: true, иначе 400
    "sni": "www.google.com",
    "ip": "quic",             // quic|...
    "ib": "chrome",           // chrome|firefox|curl
    "jc": 4, "jmin": 40, "jmax": 70
  }
}
```

```bash
# Free WARP одной командой + сразу в конфиг
curl -X POST -H "$HDR" -H "Content-Type: application/json" \
  -d '{}' "$BASE/warp?rebuild=true"
# → {"ok":true,"action":"warp-add","warp_plus":false,
#    "obfuscated":false,"endpoint":"...","address":"...","rebuilt":true,...}  (status 201)
```

В ответе `POST /warp` поле `registration` — попытка регистрации этого вызова (формат как у
`/warp/last-attempt`), `null`, если взят сохранённый аккаунт. При ошибке текст `400` несёт
стадии по хостам.

### Стадии регистрации

| Endpoint | Метод | Body / ответ |
|---|---|---|
| `/warp/last-attempt` | GET | `{attempt: {...} \| null}` — последняя попытка регистрации |
| `/warp/servers` | GET | `tag` опционален. Списки Server и Port настроек сервера WARP: `{network_ipv6, wireguard:{direct[], blocks[], nat64_list[], ports, fallback_ports?, nat64_ports}, masque:{…, blocks[], reliable_ports}}`. У MASQUE в `direct` и `blocks`: `http` — версии HTTP, по которым адрес открывает туннель (`h3`, `h2`), `handshake_detour` — годится ли он для Handshake detour. `network_ipv6` — IPv6 в сети телефона без VPN, `null` — неизвестно. `zero_trust` — адреса клиента Cloudflare Zero Trust: обычный сервер WARP по MASQUE там не открывается, кубик их не берёт; `needs_ipv6` — адрес или блок IPv6. `blocks` — `{block, needs_ipv6?, zero_trust?}`, у MASQUE ещё `http` и `handshake_detour`: блок адресов, его принимает поле `server` в `PATCH`. `reliable_ports` — надёжные порты, первый — самый надёжный; остальные по HTTP/3 открываются не в каждой сети. Списки сервера с `tag` зависят от его версии HTTP. С `tag` — списки этого сервера, его `server`, `port`, у MASQUE `vhttp` и `http_hint` (см. `PATCH /nodes/{tag}`), `nat64` (шлюз или `null`), `ipv6_warning` (адресу нужен IPv6, а в сети его нет и detour не задан) и `detour_hint` `{kind: network\|noIpv6\|detour\|detourNoIpv6, text, warning, use_as_detour?}`. Ставится через `PATCH /nodes/{tag}` `{"server","port"}` |

Регистрация идёт так: сначала все хосты API как есть, потом второй круг — только хостам, у
которых TCP встал, а TLS не прошёл, — с ClientHello, разложенным в две TLS-записи. Хост, который
ответил, обслуживает и остальные запросы (MASQUE enroll, license) в том же режиме.

Попытка (`attempt`): `started_at`, `finished_at`, `network_type`, `ok`, `final_host`,
`final_mode` (`plain` \| `split`), `split_used`, `split_method` (только при втором круге),
`bypassed` (прошло только вторым кругом), `attempts[]` — `{host, mode, address, http_status,
ok, stages: [{stage: DNS|TCP|TLS|HTTP|Response, ms, error?}]}`. Та же запись попадает в лог и в
дамп (`warp_last_registration`).

```bash
curl -X POST -H "$HDR" -d '{"forceNew":true}' "$BASE/warp"   # → registration: {...}
curl -H "$HDR" "$BASE/warp/last-attempt"
```

### Быстрый старт — `/warp/quick`

То же, что вкладка `Auto` мастера Get WARP: регистрации (сначала кеш), по 15 кандидатов на
транспорт (AmneziaWG и MASQUE) проверяются по очереди, ответившие узлы ложатся в новую папку
`WARP` (` 2`, ` 3`…, если имя занято). VPN не запускает. Синхронный: отвечает итогом, лимит
запроса 420 с. Затем до трёх серверов через шлюз NAT64 с другой страной выхода — `nat64[]` в ответе
(`name`, `added`, `tag?`, `gateway?`, `loc?`, `colo?`, `delay_ms?`, `reason?`, `tried?`); без них итог тот же.

| Endpoint | Метод | Body |
|---|---|---|
| `/warp/quick` | POST | все поля опциональны: `retry` (`awg` \| `masque` — повторить один транспорт и добавить в папку прошлого запуска), `url` (URL проверки), `timeout_ms` (на кандидата, > 0) |

Ответ: `ok`, `steps[]` (`id`, `label`, `state`, `from_cache?`, `bypassed?`, `error?`,
`diagnosis?`, `attempt?`), `transports[]`, `outcome`, `folder?`. При включённом VPN — `409`,
`outcome` = `vpn_running`, ничего не добавлено. VPN L×Box выключен, а сеть приложения идёт через другой
VPN (чужой или оставшийся) — тоже `409`, `outcome` = `other_vpn`, регистрации и проверки нет.

```bash
curl -X POST -H "$HDR" -d '{}' "$BASE/warp/quick"
curl -X POST -H "$HDR" -d '{"retry":"masque"}' "$BASE/warp/quick"
```

---

## Pool — `/pool`

Read-only снапшот пула round_robin-балансировщика. Зеркалит UI «View pool» (`HomeController.getPool` → `CcChannel.getPool` → ядро GetPool RPC). Для отладки балансировщика без UI-попапа.

| Endpoint | Метод | Query |
|---|---|---|
| `/pool` | GET | `tag=<autoTag>` (обязателен) → `{tag, count, shiftedKeys, markedKeys, frozen, frozenSeconds, slots:[{slot,tag,delay,alive,quarantined,connections,confirmedFailures}]}` |

- `tag` — auto-двойник round_robin-Направления (напр. `vpn-1-auto`).
- `delay==0` → нода мёртвая / не измерена.
- Самовосстановление пула (ядро): у слота `quarantined` (узел выведен из ротации; `delay` при этом не нулевой), `connections` / `confirmedFailures` (счётчики слота); у группы `shiftedKeys` (сдвинутые ключи закрепления), `markedKeys` (ключи с пометкой «проблема в адресе»), `frozen` и `frozenSeconds` (остаток заморозки; `0` при `frozen: true` — до конца прогона после смены сети). Вне round_robin и на ядре без `GetPoolState` — нули.
- Не-round_robin группа / пул не готов → `slots: []` (не ошибка).
- CC-клиент недоступен (туннель down) → **409** `conflict` (раньше тихо отдавал `count:0`, что путало диагностику).

```bash
curl -s -H "$HDR" "$BASE/pool?tag=vpn-1-auto" | jq '{tag,count,slots}'
```

---

## Impair — `/impair/*`

Управление тестовым outbound ядра `impair` на лету (ядро с `v1.14.4-lx.37-rc3`). Что это и какие у него ключи —
[документация ядра `lx-impair`](https://github.com/Leadaxe/sing-box-lx/blob/lx/docs-lx/lx-impair.md)
(Keys, Sublinks, Schedule, рецепты). В интерфейсе LxBox его нет; узел
`impair` добавляется как любой сервер — `POST /subs` с JSON outbound.

| Endpoint | Метод | Тело → ответ |
|---|---|---|
| `/impair/{tag}` | GET | — → статус ядра как есть |
| `/impair/{tag}/set` | POST | запись расписания без `at` (`link_params` и/или `sublinks`) → статус |
| `/impair/{tag}/schedule` | POST | `{"entries": [...], "start": ""\|"now"\|"first_use", "repeat": ""\|"60s"}`; `entries: []` — сброс → статус |

Тег — как в конфиге, URL-encoded. Коды: неверное тело → 400; туннель не
поднят → 409; тега нет → 404; не `impair` → 400; ядро без ручки → 501.
Пути, тела и коды — как у Debug API лаунчера.

### Сценарий теста целиком

Узел `impair` создаётся, ставится в путь трафика, меняется на ходу и
удаляется только через Debug API. Нужно ядро rc3 (для `/impair/*`).

Грабли (эмулятор, 26.11):
- трафик слать из `adb shell` **без** `adb root`: трафик root идёт мимо
  VpnService, пул его не видит;
- по умолчанию трафик идёт в первое Направление (`route.final`), а не в
  выбранное на главном — тестовые сайты завести в своё Направление правилом
  (`POST /rules`, `outbound: <направление>`, затем `/rules/move` наверх);
- `reload-vpn` сбрасывает всё, что поставлено на лету (`set`/`schedule`), —
  ставить заново после каждого перезапуска;
- для карантина нужны **новые** ключи: ядро уводит сайты с плохого узла, и на
  тех же доменах отказы перестают набираться. Каждый раунд — свои хосты,
  например `r<N>x<i>.1.1.1.1.nip.io` (порт 80 на 1.1.1.1 отвечает);
- заморозку `impair` не даёт — она по сигналу платформы: смена сети эмулятора
  (`cmd netpolicy set metered-network '"AndroidWifi"' true`, вернуть `undefined`).

```bash
# 1. Создать impair (тег остаётся как передан) и поставить его над узлом Alpha:
#    detour impair → Alpha (impair видит домены, гасит одиночные сайты).
#    Ключ "detour" в самом JSON разбор не принимает — detour ставится отдельно.
curl -s -X POST -H "$HDR" "$BASE/subs" -d "$(jq -n --arg i \
  '{"type":"impair","tag":"imp-test","seed":1,"link_params":{"delay":"30ms"}}' '{input:$i}')"
# → 201 {"id":"<impId>","kind":"UserServer","tags":["imp-test"], ...}
curl -s -X PATCH -H "$HDR" "$BASE/nodes/imp-test?rebuild=true" -d '{"detour":"⚡ Alpha"}'
# → {"ok":true,"tag":"imp-test","kind":"UserServer","detour":{"tag":"⚡ Alpha"}, ...}

# 1'. Или impair под узлом: detour impair снять, detour узла Alpha → impair
#     (impair видит только сервер узла)
curl -s -X PATCH -H "$HDR" "$BASE/nodes/imp-test" -d '{"detour":null}'
curl -s -X PATCH -H "$HDR" "$BASE/nodes/$(jq -rn '"⚡ Alpha"|@uri')?rebuild=true" -d '{"detour":"imp-test"}'
# → {"ok":true,"tag":"⚡ Alpha","kind":"UserServer","detour":{"tag":"imp-test"}, ...}

# 2. Направление round_robin из impair-узлов (фильтр по тегу) и его пул
curl -s -X POST -H "$HDR" "$BASE/directions?rebuild=true" -d '{"tag":"imp-lab","label":"Impair lab",
  "node_filter":"^imp-","auto":{"mode":"round_robin","balancer":{"pool":3}}}'
curl -s -X POST -H "$HDR" "$BASE/action/reload-vpn"
curl -s -H "$HDR" "$BASE/pool?tag=imp-lab-auto" | jq '.slots'

# 3. Линия на ходу
curl -s -X POST -H "$HDR" "$BASE/impair/imp-test/schedule" -d '{"start":"now","repeat":"2m","entries":[
  {"at":"0s","link_params":{"outage":false}},{"at":"80s","link_params":{"outage":true}}]}'
# → статус: {"tag":"imp-test", ..., "schedule":{"entries":2,"repeat":"2m0s","round":0, ...}}

# 4. Замеры
curl -s -H "$HDR" "$BASE/impair/imp-test" | jq '{link_params, counters, schedule}'
curl -s -H "$HDR" "$BASE/pool?tag=imp-lab-auto" | jq '.slots[] | {tag, delay, quarantined, confirmedFailures}'
curl -s -X POST -H "$HDR" "$BASE/action/urltest?tag=imp-test"
curl -s -H "$HDR" "$BASE/state" | jq '{delay_by_direction, last_delay, traffic}'
# соединения через узел: включить профайлер до трафика, потом отобрать по outbound_chain
curl -s -X POST -H "$HDR" "$BASE/profiler/live/start"
curl -s -H "$HDR" "$BASE/profiler/live?seconds=300" \
  | jq '[.events[] | select((.outbound_chain // []) | index("imp-test")) | {kind, domain, up_bytes, down_bytes, duration_ms, issues}]'

# 5. Сброс линии, снять detour, удалить
curl -s -X POST -H "$HDR" "$BASE/impair/imp-test/schedule" -d '{"entries":[]}'
curl -s -X PATCH -H "$HDR" "$BASE/nodes/$(jq -rn '"⚡ Alpha"|@uri')?rebuild=true" -d '{"detour":null}'
curl -s -X DELETE -H "$HDR" "$BASE/subs/<impId>?rebuild=true"
```

Соединения по узлу — из `/profiler/live`: у каждого события `outbound_chain`
(для `round_robin` — фактический узел), `up_bytes`, `down_bytes`, `duration_ms`,
`issues`; отбор по узлу — в скрипте (пример выше). Профайлер включать до трафика.

---

## Settings writes — `/settings/*`

Scoped writes на `SettingsStorage`. Generic `PUT /state/storage?key=X` **намеренно нет** — blocklist и типизация кастомные per-key.

| Endpoint | Метод | Body |
|---|---|---|
| `/settings/route_final` | PUT | `{"outbound":"<tag>"}` (пустая строка = дефолт) |
| `/settings/node_sort` | GET | →`{"ok":true,"mode":"<str>","order":["tag",...]}` — режим сортировки списка нод + ручной порядок. |
| `/settings/node_sort` | PUT | `{"mode": "<str>", "order"?: ["tag",...]}`. `mode` = `""` (не выбран)/`defaultOrder`/`latencyAsc`/`nameAsc`/`manual`, другое → 400 с перечнем, ничего не записано; `order` опц. (для manual). UI-only (не config-significant). → `{ok, action:"settings-node-sort", mode, order_count}`. |
| `/settings/enabled_groups` | GET | →`{"ok":true,"groups":["tag",...]}` — членство preset-групп в selector'е. **Legacy** — см. PUT-примечание. |
| `/settings/enabled_groups` | PUT | 409: сборка берёт состав из Направлений, список старой формы до конфига не доходит. Включить и выключить — `PATCH /directions/{tag}` `{"enabled": …}` |
| `/settings/vpn_mode` | GET | →`{"ok":true,"vpn_mode":{...}}` — текущий `VpnModeConfig`. |
| `/settings/vpn_mode` | PUT | частичное обновление (copyWith поверх текущего): `mode`/`proxy_protocol`/`proxy_port`/`proxy_listen`/`proxy_auth`/`proxy_user`/`proxy_pass`/`system_proxy_enabled`; имена из ответа (`proxy_auth_enabled`, `proxy_username`, `proxy_password`) тоже принимаются. **Валидация:** `mode` — `vpn`\|`proxy`\|`vpn_proxy`, `proxy_listen` — IPv4, `proxy_port` — 1024..65535, `proxy_protocol` — `mixed`\|`http`\|`socks`; невалидное → 400. запись идёт через `VpnSettingsFacade` (единый путь с UI) — на смену режима зеркалит native `has_tun` (гейтит `VpnService.prepare`), при auth+пустом пароле генерит его. **Config-significant** (меняет inbounds) → `?rebuild=true`. → `{ok, action:"settings-vpn-mode", vpn_mode, ...rebuild-extras}`. |
| `/settings/mtu` | GET | Размер пакета везде, где его задаёт приложение: `{tun, nodes:[{node,type,mtu,source_id,member?,editable}]}`. `tun` — интерфейс VPN телефона; у узлов `wireguard` и `masque` он свой, `mtu: null` — не задан, выбирает ядро. |
| `/settings/mtu` | PUT | `{"tun":1280..65535}` или `{"node":"<тег>","mtu":576..9000}`. Вступает в силу после `rebuild-config` и `reload-vpn`. Узел подписки, одно имя у нескольких узлов → 409; узла с MTU нет → 404. Размеры даёт `POST /action/pathmtu` (`recommend`). |
| `/settings/vars/{key}` | PUT | `{"value":"<str>"}`. Для ключей с side-effect-hook (`app_language`) запись идёт через владеющий сервис, не через голый `setVar` — см. «Side-effect vars» ниже. У переменной шаблона с закрытым списком (`tun_stack`, `log_level`, `dns_strategy`, `mtu_align`, `wg_build_max` и другие) значение не из списка → 400 с перечнем допустимых, ничего не записано. `tun_stack`: `go`, `system`; прежние `gvisor` и `mixed` принимаются и записываются как `go`, в ответе `value` — записанное. Открытый список (`urltest_interval` и подобные) и переменная без списка принимают любую строку. |
| `/settings/vars/{key}` | DELETE | — (удаляет ключ; не пишет пустую строку). Для hook-ключей = сброс к дефолту через тот же сервис. |
| `/settings/dns_options/servers` | GET | → `{servers:[{tag, index, kind, enabled, record, used_by:[{kind,name}], turn_off_needs_target}]}` в порядке списка; `record` — запись хранилища как лежит; `turn_off_needs_target` — выключить без `?target=` нельзя. |
| `/settings/dns_options/servers/{tag}` | GET | → один такой сервер. Тег пресетного — с пространством: `ru-direct:dns_ru`. Тег в пути кодируется: `Home%20tailnet-dns`. |
| `/settings/dns_options/servers` | POST | Одна запись в конец списка или после `"after":"<тег>"\|null` (`null` — первой): `{kind:"user", tag, enabled?, body, description?}` или `{kind:"template", tag, vars?}` из `GET /catalog/dns_servers`. Тег занят → 409, `kind:"preset"` → 400. → 201, сервер. |
| `/settings/dns_options/servers/{tag}` | PATCH | Только меняемые поля: `enabled`, `description`, `body` и `vars` (сливаются по ключам, `null` убирает ключ), `tag` (только `kind:"user"`, ссылки переходят на новый). `"enabled": false` у сервера, на который ссылаются, → 409 с `conflicts`, с `?target=<тег>` ссылки переходят на него. Группу без единого включённого члена не включить → 409. |
| `/settings/dns_options/servers/{tag}` | DELETE | Сервер, на который ссылаются, без `?target=<тег>` → 409 с `conflicts`, ничего не удалено. → `{ok, action, tag, moved?:{target, refs}}`. Своя правка сервера пресета удаляется в сервер пресета (`action:"dns-server-reset"`). |
| `/settings/dns_options/servers/move` | POST | `{"tag","after":"<тег>"\|null}`; `null` — в начало. → `{ok, order:[tag]}`. |
| `/settings/dns_options/rules` | GET | → `{rules:[{key, index, kind, name, enabled, record}]}` в порядке списка. |
| `/settings/dns_options/rules/{key}` | GET | → одно правило. |
| `/settings/dns_options/rules` | POST | Одно правило в начало списка или после `"after":"<key>"`: `{kind:"user", name, enabled?, body}` (`body` — правило sing-box с `server`). Имена серверов и наборов пресета — полные (`ru-direct:yandex_doh`): однозначное короткое (`yandex_doh`) становится полным, это видно в ответе; имени нет или оно есть в нескольких пресетах → 400. Сервер выключен — правило сохраняется, в ответе `note`. Такое же правило уже есть → 409. |
| `/settings/dns_options/rules/{key}` | PATCH | `name`, `enabled`, `body` (сливается по ключам, `null` убирает ключ). Имена — как у POST. |
| `/settings/dns_options/rules/{key}` | DELETE | → `{ok, action, key, kind, name}`. |
| `/settings/dns_options/rules/move` | POST | `{"rule":"<key>","after":"<key>"\|null}`. Правила пресетов двигаются одной группой. → `{ok, order:[…]}`. |
| `/settings/dns_options/servers` | PUT | `{"servers":[<запись dns.servers[]>]}` — только записи формы 1.0, как их отдаёт `GET /state/storage` → `dns.servers`: `{kind:"user", tag, enabled, body, description?}` (`body` — partial sing-box без `tag`), `{kind:"preset", ref:"<preset_id>:<tag>", enabled}` (`<tag>` — тег внутри пресета; вся строка — тег сервера в конфиге, например `ru-direct:dns_ru`; повтор пространства `ru-direct:ru-direct:…` ранних сборок 2.23.3 читается как одно), `{kind:"template", tag, enabled, vars?}` (значение `vars` не из закрытого списка переменной, например `dns_ip`, → 400 с перечнем; сохранённая запись принимается обратно). **Список заменяется целиком: сервер, которого в теле нет, удаляется** (`removed` в ответе); для одного сервера — вызовы выше. Форма 2.23.2 (`kind: inline`, `varValues`, снимок без `kind`) → 400 с образцом записи, хранение не трогается. → `{ok, action:"settings-dns-servers", count, removed:[tag]}`. Путь URL прежний: это адрес API, не ключ файла. |
| `/settings/dns_options/rules` | PUT | `{"rules":[<запись dns.rules[]>]}` — только записи формы 1.0: `{kind:"user", name, enabled, body}` (`body` — правило sing-box с `server`), `{kind:"preset", ref:"<preset_id>", enabled}`, `{kind:"srs", name, id, …}`, `{kind:"template", name, enabled}`. Форма 2.23.2 (`kind: inline` с `rule`, `presetId`) и строка JSON (`rules_json`) → 400 с образцом записи. Имена — как у POST; уже сохранённая запись принимается обратно. **Правило, которого в теле нет, удаляется** (`removed`: имя, `ref` или `key`). → `{ok, action:"settings-dns-rules", count, removed:[…]}`. |
| `/settings/config_locked` | PUT | `{"locked": true\|false}` — toggle auto-rebuild lock. true → `generateConfig` возвращает null silently, custom config через `PUT /config` не перетирается UI. |
| `/settings/core_logs_enabled` | GET | →`{"enabled": bool}` — текущее состояние forwarding'а sing-box логов в `/logs/core`. |
| `/settings/core_logs_enabled` | PUT | `{"enabled": true\|false}` — включить/выключить forward. **Требует полного рестарта процесса** (`am force-stop` + relaunch, либо UI Quit & reopen) — `Libbox.setup` one-shot per process, stop/start VPN **не** перечитывает флаг. Default false. Storage в SharedPreferences (`boxvpn_boot.core_logs_enabled`), не в `lxbox_settings.json`. |
| `/settings/core_logs_verbose` | GET | →`{"enabled": bool}` — состояние live-снятия TRACE/DEBUG-фильтра ядра. |
| `/settings/core_logs_verbose` | PUT | `{"enabled": true\|false}` — пропускать TRACE/DEBUG-строки ядра в `/logs/core`. В отличие от `core_logs_enabled` **применяется мгновенно** (volatile в BoxService, без рестарта); бессилен при выключенном `core_logs_enabled` (ядро не форвардит вообще). Буфер core (500 строк) на живом трафике в verbose живёт секунды — включать точечно, снимать лог сразу. Default false. Storage в SharedPreferences (`boxvpn_boot.core_logs_verbose`). |
| `/settings/ping_options` | GET | →URLTest defaults `{url?, timeout_ms?, concurrency?, groups?}` (пустой map если не set'нуто — caller fall-through на template default). |
| `/settings/ping_options` | PUT | body `{url?, timeout_ms?, concurrency?, groups?}` — **overwrite целиком** (не merge). Неизвестное поле, в том числе внутри `groups.<tag>` и `presets[i]`, → 400: замена целиком стёрла бы прежнее значение. `concurrency` — number, читатель приводит к 1..100. `url` — string, `timeout_ms` — number, `groups` — object (иначе 400). → `{ok, action:"settings-ping-options", url, timeout_ms, groups_count}`. |
| `/settings/node_budget` | GET | →`{ok, value, default, min}` — бюджет узлов приложения: `value` — действующее значение (нет ключа = `default` 1000), `min` = 1, верхнего потолка нет. |
| `/settings/node_budget` | PUT | body `{"value": <number>\|null}` — `null` снимает ключ (= 1000), число меньше 1 → 1, не число → 400. Контроллер подписок пересчитывает доли и перерезает подписки из кэша тела (без сети). → `{ok, action:"settings-node-budget", value}`. |
| `/settings/ping_options/groups/{tag}` | GET | override этой группы или **404** если override нет. |
| `/settings/ping_options/groups/{tag}` | PUT | body `{url?, timeout_ms?}` — минимум одно поле (read-modify-write). → `{ok, action:"settings-ping-options-group-put", group, ...}`. |
| `/settings/ping_options/groups/{tag}` | DELETE | снять override группы. → `{ok, action:"settings-ping-options-group-delete", group}`. |
| `/settings/tun_apps` | GET | →`{"mode":"off\|allow\|deny", "packages":[...]}` — OS-level split-tunneling. |
| `/settings/tun_apps` | PUT | `{"mode":"off\|allow\|deny", "packages":["pkg1","pkg2",...]}` — Replace целиком. Дубликаты в `packages` schлопываются (idempotent). Пустые строки skip'аются. `mode` вне `off\|allow\|deny` → 400 (валидатор `TunAppsConfig.isValidMode`); невалидный package-name → 400. Response: `{ok, action, mode, count, rebuild_needed: true, ...rebuild-extras}`. **Требует full VPN restart** для apply (Android tun creates только на `establish()`). |
| `/settings/vpn/allow_bypass` | GET | →`{"enabled": bool}` |
| `/settings/vpn/allow_bypass` | PUT | `{"enabled": true\|false}` — Native (`VpnService.Builder.allowBypass()`). Применяется при следующем `establish()` (start или reload VPN). Default false (strict tunnel). |
| `/settings/app` | GET, PUT | `{auto_start, notification_stop, notification_restart, notification_send, memory_limit, theme}` — любое подмножество, действует сразу. `memory_limit`: `auto`, `200`, `384`, `512`, `768`; `theme`: `system`, `light`, `dark`. |
| `/settings/vpn/allow_tailscale_ssh` | GET | →`{"enabled": bool}` — разрешён ли ядру SSH-сервер Tailscale (`ssh_server` узла). |
| `/settings/vpn/allow_tailscale_ssh` | PUT | `{"enabled": true\|false}` — Default false. Действует после перезапуска VPN; при работающем VPN главный экран показывает плашку. Значение хранится на устройстве: в `/backup/export`, снимки и рабочие пространства не входит, `/backup/import` его не ставит. Не записалось → 409. |
| `/settings/vpn/keep_on_exit` | GET | →`{"enabled": bool}` — VPN остаётся активным когда app закрывается. |
| `/settings/vpn/keep_on_exit` | PUT | `{"enabled": true\|false}` — Effect at app exit; live-reload не нужен. |
| `/settings/vpn/background_mode` | GET | →`{"mode": "never"\|"lazy"\|"always"}` — Foreground-service режим. |
| `/settings/vpn/background_mode` | PUT | `{"mode": "never"\|"lazy"\|"always"}` — `never` — туннель всегда активен (default); `lazy` — pause только в deep Doze; `always` — pause при выключении экрана. `mode` вне набора → 400 (валидатор `BackgroundMode.isValid`; в отличие от чтения, где мусор молча fallback'ит в `never`). Применяется при следующем VPN connect. |
| `/settings/rebuild-config` | POST | — (alias для `/action/rebuild-config`) |

**DNS по одной записи.** Меняется одна запись, остальные лежат в файле теми же
байтами и в том же порядке, с ключами прежних версий.

- Адрес правила — `key` (`r-…`): своего id у записи нет, имя бывает пустым и
  повторяется. `key` считается из содержимого без `enabled`, поэтому не зависит
  от места и выключателя: предыдущий вызов сдвинул список — следующий всё равно
  попадёт в своё правило или получит 404. После правки `name` или `body` он
  новый, приходит в ответе. Вместо `key` годятся имя, `ref` пресета и `id`
  srs-правила, если подходят одному правилу; иначе 409 с перечнем в `conflicts`.
  У одинаковых по содержимому правил в адресе номер и их число: `r-…-2of3`; ушло
  одно — адреса остальных новые. Создать второе такое же или поменять одинаковые
  местами → 409.
- `conflicts[].kind` у сервера: `dns_final`, `dns_default_domain_resolver`,
  `dns_rule`, `rule` (DNS и Resolve правила маршрутизации, JSON-правило,
  переменная пресета), `dns_group`, `dns_server` (`domain_resolver`), `node`
  (`domain_resolver` своего узла), `mixin`, `preset`. `fixed: true` — место в
  шаблоне, `target` его не переводит: такой сервер можно только выключить.
- Замена — включённый сервер списка, который сам на удаляемом не держится; для
  резолверов и групп не `fakeip` и не `hosts`. Негодная → 400 с перечнем годных.
- Выключить можно члена группы, в которой остаются другие включённые.
- Запись пресета (`kind:"preset"`) здесь не удаляется и не выключается: сборка
  вернула бы её. 400 называет готовый вызов — `PATCH /rules/{id}` с
  `vars_values`, где `dns_enable` = `"false"`, а у пресета без него
  `{"enabled": false}`.

**Route final:**
```bash
curl -X PUT -H "$HDR" -H "Content-Type: application/json" \
  -d '{"outbound":"direct-out"}' \
  "$BASE/settings/route_final?rebuild=true"
```

**Custom vars** (template interpolation):
```bash
curl -X PUT -H "$HDR" -H "Content-Type: application/json" \
  -d '{"value":"tls"}' \
  "$BASE/settings/vars/route-strategy"

# Посмотреть все vars
curl -s -H "$HDR" "$BASE/state/storage" | jq '.vars'

# Удалить var (getVar с default вернёт default)
curl -X DELETE -H "$HDR" "$BASE/settings/vars/route-strategy"
```

**Side-effect vars:** часть ключей нельзя писать голым `setVar` —
сторадж разошёлся бы с живым состоянием до следующего полного старта. Для них
в vars-handler'е стоит per-key registry (мутации только через
владеющий сервис); generic-путь для остальных ключей не меняется.

- `app_language` (`system` | `en` | `ru`) — язык приложения (см.
  [STORAGE.md](../STORAGE.md#vars--template-vars--app-flags)). `PUT` диспатчится
  в `LocaleController.set()`: полный пайплайн смены локали — persist +
  native-зеркало (`boxvpn_boot.app_language`, notification/тайл/shortcuts
  перештамповываются при живом VPN) + `LocaleManager` на Android 13+ + rebuild
  UI. Невалидное значение → 400. `DELETE` = `set('system')` (ключ остаётся со
  значением `system`).

```bash
# Переключить приложение на русский (эффект мгновенный, без рестарта)
curl -X PUT -H "$HDR" -H "Content-Type: application/json" \
  -d '{"value":"ru"}' \
  "$BASE/settings/vars/app_language"

# Невалидное значение → 400
curl -X PUT -H "$HDR" -H "Content-Type: application/json" \
  -d '{"value":"de"}' \
  "$BASE/settings/vars/app_language"
# → 400 {"error":{"code":"bad_request","message":"app_language must be \"system\", \"en\" or \"ru\""}}

# Вернуть системный язык
curl -X DELETE -H "$HDR" "$BASE/settings/vars/app_language"
```

**Blocklist (409 `conflict`):** Ключи ниже нельзя менять через API — управляются UI App Settings → Developer.
- `debug_token`
- `debug_enabled`
- `debug_port`

```bash
curl -X PUT -H "$HDR" -H "Content-Type: application/json" -d '{"value":"evil"}' \
  "$BASE/settings/vars/debug_token"
# → 409 {"error":{"code":"conflict","message":"var \"debug_token\" is managed via App Settings UI only"}}
```

**DNS servers** (записи `dns.servers[]`; PUT заменяет список целиком, поэтому
удобнее взять текущий из `/state/storage` и дописать):
```bash
curl -s -H "$HDR" "$BASE/state/storage" | \
  jq '{servers: (.dns.servers + [
        {"kind":"user","tag":"dns-local","enabled":true,"body":{"type":"udp","server":"192.168.1.1"}}
      ])}' | \
  curl -X PUT -H "$HDR" -H "Content-Type: application/json" \
    --data-binary @- "$BASE/settings/dns_options/servers?rebuild=true"
# → {"ok":true,"action":"settings-dns-servers","count":N,...}

# Форма 2.23.2 отвергается
curl -X PUT -H "$HDR" -H "Content-Type: application/json" \
  -d '{"servers":[{"kind":"inline","tag":"dns-local","enabled":true,"body":{"type":"udp","server":"192.168.1.1"}}]}' \
  "$BASE/settings/dns_options/servers"
# → 400 {"error":{"code":"bad_request","message":"dns server \"dns-local\": unknown kind \"inline\"; expected a record like {\"kind\":\"user\",...} (kind user|preset|template)"}}
```

**DNS rules** (записи `dns.rules[]`):
```bash
curl -s -H "$HDR" "$BASE/state/storage" | \
  jq '{rules: (.dns.rules + [
        {"kind":"user","name":"local","enabled":true,"body":{"domain_suffix":[".local"],"server":"dns-local"}}
      ])}' | \
  curl -X PUT -H "$HDR" -H "Content-Type: application/json" \
    --data-binary @- "$BASE/settings/dns_options/rules?rebuild=true"
```

**Core logs forwarding** — диагностика sing-box internals:
```bash
# Текущее состояние
curl -s -H "$HDR" "$BASE/settings/core_logs_enabled" | jq
# {"enabled": false}

# Включить
curl -X PUT -H "$HDR" -H "Content-Type: application/json" \
  -d '{"enabled":true}' \
  "$BASE/settings/core_logs_enabled"
# → {"ok":true,"action":"settings-core-logs-enabled","enabled":true,
#    "note":"...force-stop & reopen the app to apply (Libbox.setup is
#     one-shot per process — stop/start VPN does NOT re-apply)"}

# Применить — полный рестарт процесса (stop/start VPN НЕ помогает:
# Libbox.setup читает флаг один раз за жизнь процесса)
adb shell am force-stop com.leadaxe.lxbox
# ... затем relaunch приложения (или UI: App Settings → Diagnostics → Quit & reopen)

# Теперь sing-box logs наполняют /logs/core
curl -s -H "$HDR" "$BASE/logs/core?level=warning,error&q=dial" | jq
```

**VPN System toggles** — то же что VPN Settings → System в UI:
```bash
# Snapshot всех VPN-system флагов одним запросом
curl -s -H "$HDR" "$BASE/state/vpn" | jq
# {"auto_start":false,"keep_on_exit":false,
#  "allow_bypass":false,"current_session_allow_bypass":false,
#  "background_mode":"never","is_ignoring_battery_optimizations":true}
#
# mismatch allow_bypass != current_session_allow_bypass значит юзер
# поменял toggle, но VPN не reload'ил — runtime всё ещё со старым значением.
# Например `allow_bypass=false, current_session_allow_bypass=true` →
# `setAllowBypass(false)` записал в SharedPreferences, но `establish()` от
# прошлого start'а ещё с allowBypass()=true. Сделай stop+start чтобы apply.

# Allow VPN bypass — apps могут использовать ConnectivityManager в обход tun
curl -X PUT -H "$HDR" -H "Content-Type: application/json" \
  -d '{"enabled":true}' "$BASE/settings/vpn/allow_bypass"
# Эффект на следующем establish() — нужен reload VPN.

# Keep VPN on exit — туннель не падает при закрытии app
curl -X PUT -H "$HDR" -H "Content-Type: application/json" \
  -d '{"enabled":true}' "$BASE/settings/vpn/keep_on_exit"

# Tunnel sleep mode — never|lazy|always
curl -X PUT -H "$HDR" -H "Content-Type: application/json" \
  -d '{"mode":"lazy"}' "$BASE/settings/vpn/background_mode"
```

---

## Wi-Fi history — `/wifi_history`

Список «известных» сетей `[{ssid, bssid, last_seen}]` для editor'а custom rules (`Pick saved` picker когда пишешь правило с условием `wifi_ssid` / `wifi_bssid`). Naturally заполняется через native `WifiNetworkObserver` (`NetworkCallback` listener, 5-min stickiness debounce) когда `auto_record_wifi_history` toggle ON в App Settings → Diagnostics. Через API можно injectить / удалять записи без UI flow — например для тестов или восстановления после wipe'а.

Storage: var `wifi_history` в `lxbox_settings.json` (JSON-encoded array). Cap **50 записей**, LRU evict by `last_seen`. BSSID нормализуется к lower-case при upsert. Composite key `(ssid, bssid)` — две сети с одинаковым ssid и разными bssid считаются разными.

| Endpoint | Метод | Body / response |
|---|---|---|
| `/wifi_history` | GET | →`[{ssid, bssid, last_seen}]` (newest first) |
| `/wifi_history` | POST | body `{"ssid":"...","bssid":"..."}` (`bssid` опц.). Upsert — если `(ssid, bssid)` уже есть, обновляет `last_seen`; иначе вставляет первым. → `{ok, action, ssid, bssid}`, status 201 |
| `/wifi_history` | DELETE | body `{"ssid":"...","bssid":"..."}` (`bssid` опц.). Remove конкретной записи. → `{ok, action, ssid, bssid}` |
| `/wifi_history/all` | DELETE | — clear all. → `{ok, action}` |

```bash
# Список
curl -s -H "$HDR" "$BASE/wifi_history" | jq
# [{"ssid":"HomeWiFi","bssid":"aa:bb:cc:dd:ee:ff","last_seen":"2026-05-10T12:34:56.789Z"}, ...]

# Inject запись (например для test fixture перед запуском smoke-теста)
curl -X POST -H "$HDR" -H "Content-Type: application/json" \
  -d '{"ssid":"OfficeWiFi","bssid":"11:22:33:44:55:66"}' \
  "$BASE/wifi_history"

# Удалить конкретную запись
curl -X DELETE -H "$HDR" -H "Content-Type: application/json" \
  -d '{"ssid":"OfficeWiFi","bssid":"11:22:33:44:55:66"}' \
  "$BASE/wifi_history"

# Wipe всё (например при сбросе настроек)
curl -X DELETE -H "$HDR" "$BASE/wifi_history/all"
```

**Quirks:**
- `POST` с пустым `ssid` → 400 BadRequest.
- `DELETE /wifi_history` с пустым `ssid` → 400 (используй `/wifi_history/all` для full wipe).
- Cap не строгий: если придёт `POST` когда уже 50 записей, новая вставляется в head, последняя выпадает. Не атомарно с UI — гонка возможна, но не критична (обе ветки сходятся к корректному состоянию).

---

## Files

Read-only file access.

| Endpoint | Query |
|---|---|
| `GET /files/srs` | `ruleId=<id>` → octet-stream .srs |
| `GET /files/srs/list` | — |
| `GET /files/local` | `name=<name>` (whitelist: `cache.db`, `CrashReport-lxbox.log`, `CrashReport-lxbox.log.old`, legacy `stderr.log` — ядро после libbox 1.14 его не пишет) |
| `GET /files/external` | legacy alias for `/files/local`, ради обратной совместимости |
| `GET /files/crash/list` | архив краш-репортов ядра: `[{name, size, mtime, core_version?, kind?}]`, новые первыми; `kind:"dir"` — репорт-каталог `<таймстамп>/{go.log,metadata.json,configuration.json}` (`size` — размер `go.log`); `[]` если крашей не было |
| `GET /files/crash` | `name=<repo>` → тело архивного репорта; у каталога — `&file=go.log\|metadata.json\|configuration.json` (default `go.log`, только basename) |
| `GET /files/oom/list` | OOM-снапшоты ядра: `[{name, size, mtime, memory_usage, ...}]`, новые первыми |
| `GET /files/oom` | `name=<snapshot>` → файл снапшота; по умолчанию `metadata.json`, иначе `&file=heap.pb\|allocs.pb\|goroutine.pb\|go.log\|configuration.json\|connections.json` (клиент передаёт только basename) |

```bash
curl -s -H "$HDR" "$BASE/files/srs/list" | jq
curl -s -H "$HDR" "$BASE/files/srs?ruleId=abc-123" > /tmp/rule.srs

# Текущий краш-репорт ядра (Go-stderr, internal app-scoped storage)
curl -s -H "$HDR" "$BASE/files/local?name=CrashReport-lxbox.log" | tail -30

# OOM-снапшот: сначала список, потом heap-профиль конкретного
curl -s -H "$HDR" "$BASE/files/oom/list" | jq
curl -s -H "$HDR" "$BASE/files/oom?name=<snapshot>&file=heap.pb" > /tmp/heap.pb
```

---

## Backup — `/backup/*`

Symmetric с UI `BackupScreen` (см. [спеку бэкапа](../spec/tasks/040F-backup-restore-ui/spec.md)). Wire-format — single, без `version` поля в конверте; форму блока `storage` задаёт его `storage_version`. Legacy `{vars, server_lists}` на корне конверта не поддерживается. Это внутренний бэкап LxBox, не LX Backup 1.0 для лаунчера.

| Endpoint | Что отдаёт / принимает |
|---|---|
| `GET /backup/export?include=storage,vpn_settings[&from=v0_bak]` | Snapshot. `include` опц., default — обе части. `from=v0_bak` — блок `storage` из `lxbox_settings.json.v0.bak` (форма 2.23.2 на момент миграции) вместо живого хранения; копии нет → 404; другое значение `from` → 400 |
| `POST /backup/import?merge=&rebuild=` | Восстановление. Body `{storage?, vpn_settings?}`; нет ни того ни другого или `storage` пуст → 400, ничего не меняется. Блок `storage` без `storage_version` (форма 2.23.2) сначала мигрирует; ссылки на узлы — тем же словарём, что при старте (тела подписок из `sub_cache`); ответ `applied.migrated` + `applied.migration`. Ключи, которых приложение не знает, не применяются и перечислены в `applied.dropped_keys` и `applied.vpn_settings_dropped`. Настройка, чьё значение не из её закрытого списка (бэкап другой версии), не применяется: остаётся действующее значение, а если его нет — умолчание; она названа там же, в `dropped_keys`: `vars.tun_stack`, `rules.<preset_id>.vars.<имя>`, `dns.servers.<тег>.vars.<имя>`, `node_sort_mode`, `vpn_mode.mode`. `tun_stack` `gvisor` и `mixed` читаются как `go`; неизвестное поле рядом со `storage` → 400 |

**Format**:
```json
{
  "app": "lxbox",
  "kind": "backup",
  "created_at": "2026-05-10T...",
  "source_app_version": "2.23.3+22303502",
  "storage": { ...lxbox_settings.json целиком: storage_version, vars, sources,
               rules, dns, tun_apps, directions, route_final, ... },
  "vpn_settings": {
    "auto_start": false,
    "keep_on_exit": false,
    "background_mode": "never",
    "core_logs_enabled": false,
    "allow_bypass": false
  }
}
```

- **`storage`** — глубокая копия `lxbox_settings.json` (все top-level keys плюс nested `vars` map), без скраббера. Включает `storage_version`, `sources`, `rules`, `dns`, `tun_apps`, `vars.wifi_history` и любые будущие top-level keys без правок API. Форма — [STORAGE.md](../STORAGE.md#storage-form-and-migration-439).
- **`vpn_settings`** — native-side `boxvpn_boot` SharedPreferences (BootReceiver читает at boot-time из Kotlin, не вынесено в Flutter storage).

```bash
# Бэкап (всё)
curl -s -H "$HDR" "$BASE/backup/export" > /tmp/lxbox-backup.json

# Только Flutter storage без VPN system toggles
curl -s -H "$HDR" "$BASE/backup/export?include=storage" > /tmp/lxbox-storage.json

# Восстановление + rebuild config (replace)
curl -X POST -H "$HDR" -H "Content-Type: application/json" \
  --data-binary @/tmp/lxbox-backup.json \
  "$BASE/backup/import?rebuild=true"

# Merge mode — слияние: добавляется то, чего нет; своё остаётся (счётчики — applied.merge)
curl -X POST -H "$HDR" -H "Content-Type: application/json" \
  --data-binary @/tmp/lxbox-backup.json \
  "$BASE/backup/import?merge=true"
```

**форма 2.23.2 и откат.** Блок `storage` без `storage_version` (снятый на
2.23.2 и раньше) принимается и мигрирует до allowlist'а:

```bash
curl -X POST -H "$HDR" -H "Content-Type: application/json" \
  --data-binary @/tmp/lxbox-backup-2.23.2.json \
  "$BASE/backup/import?rebuild=true" | jq '.applied | {migrated, migration}'
# → {"migrated": true,
#    "migration": {"migrated": true,
#                  "info": ["sources: 3 subscriptions, …", "rules: 12 rules → 13 records", "dns: 5 servers, 4 rules", …],
#                  "warnings": [ … ]}}
# Блок формы 1.0 → "migrated": false, ключа migration нет (если нет предупреждений)
```

Копия исходника первой миграции — для стендов, где нужно вернуться на 2.23.2.
2.23.2 читает этот конверт своим `POST /backup/import`; бэкап формы 1.0 версия
2.23.2 не читает (allowlist отбросит `sources`, `rules`, `dns`,
`storage_version`).

```bash
curl -s -H "$HDR" "$BASE/backup/export?include=storage&from=v0_bak" > /tmp/lxbox-v0.json
# 404 — устройство не мигрировало с формы 2.23.2 (чистая установка 2.23.3)
```

После записи главный экран пересоздаётся и читает настройки заново (`applied.remounted: true`). Ответ приходит до конца и при этом: сервер API не перезапускается, пока порт и токен те же.

`merge=false` (default) — replace всего документа (категорий у запроса нет; замена по категориям — только у UI-импорта); `merge=true` — слияние, то же, что Merge в UI: списки по идентичности записи (источники по `id`, цепочки / Направления / DNS-серверы по тегу, правила по `ref` пресета, `id` или содержимому; новые — в конец, правила — в конец пользовательской зоны `num`), Tunnel apps — объединение пакетов, режим получателя, если не `off`; скаляры, `vars` и `vpn_settings` — значение получателя, отсутствующий ключ — из файла. Если маршрутизация устройства совпадает с новой установкой этой версии, ключи Routing тела (`rules`, `directions`, `dns`, `tun_apps`, `route_final`, `vpn_mode`, `mixins` и их маркеры миграций) заменяют ключи устройства целиком, как при замене. Ответ: `applied.merge` = `{sources, rules, directions, dns_servers, dns_rules, tun_apps, mixins, keys}` по `{added, kept}` и `taken_from_file` — список ключей, взятых из тела целиком (пустой при обычном слиянии), `applied.vpn_settings_kept`. Кеши (cache.db, stderr.log, SRS-blob, runtime node-tags) в backup не входят — restore их пересоздаёт.

---

## Раздел Diagnostics — `/diagnostics/*`

Те же тесты, что на экране Diagnostics. Проваленный тест — не ошибка запроса:
ответ 200, причина в `error`. Path MTU — `POST /action/pathmtu`.

| Запрос | Тело | Ответ |
|---|---|---|
| `GET /diagnostics/targets` | — | готовые адреса: `url_checks`, `stun_servers`, `network_quality_configs`, `speed_test_servers`, `speed_test_streams`, `path_mtu_target` |
| `POST /diagnostics/url-check` | `{url, app?, depth?, fresh?, udp?, headers?, exit?, max_bytes?}` | `{ok, failed_at, findings, stages, reply}` — как адрес проходит через работающее ядро |
| `POST /diagnostics/route` | `{url, app?, udp?}` | куда пойдёт адрес, сайт не открывается: `{outcome, dns, rule, route, path, rule_set, rule_sets, findings}`. `rule_set` — набор, из-за которого сработало правило, `rule_sets` — все наборы, где лежит адрес; `rule.final` — ни одно правило не сработало. `rule.index` — место в конфиге ядра, а не в `GET /rules`. `findings`: `rule_not_evaluated: <причина>: <правило>`. Без VPN — `outcome: vpn_off` |
| `POST /diagnostics/stun` | `{server?, exit?}` | `{external_addr, latency_ms, nat_mapping, nat_filtering, verdict, stages}`, до 30 с |
| `POST /diagnostics/network-quality` | `{config?, exit?}` | скорость и отклик под нагрузкой (RPM); ~20 с, десятки мегабайт трафика |
| `POST /diagnostics/speed-test` | `{server?, streams?, upload?}` | `{ping_ms, download_mbps, upload_mbps, exit}`; до 2 минут, до сотен мегабайт; работает и без VPN |
| `GET /diagnostics/time?server=` | — | часы телефона и точное время: `{offset_ms, precision_ms, source, within_limit, advice}` |
| `POST /diagnostics/keys` | `{kind: wireguard\|uuid, private_key?}` | `{private_key, public_key}`, `{public_key}` или `{uuid}`; нигде не сохраняется |
| `POST /diagnostics/rule-sets` | `{target}` | наборы правил, где лежит домен или IP: `{matches, checked, not_checked, dns_error}` |
| `POST /diagnostics/dns` | `{name, types?, server?, system?}` | ответы сети телефона, ядра и выбранного сервера: `{answers, verdict, signs}` |
| `POST /diagnostics/whois` | `{target}` | владелец, регистратор, даты; для IP — владелец, сеть, страна |
| `POST /diagnostics/exits` | `{url, direction?, exits?, limit?, wait?, direct?}` | через какой сервер адрес открывается: `{direct, results, summary, not_checked, complete}` |

- `depth`: `full` (по умолчанию), `connect`, `route` — какое правило и какой
  выход, без соединения, `dns` — какой сервер ответил и что.
- `/diagnostics/route` — когда нужны правило, набор, сервер и адрес от DNS: ответ
  готовый, сайт не открывается. `url-check` с `depth: route` — когда нужны этапы
  теста соединения.
- `udp` — маршрут для UDP (звонки, игры), только `route` и `dns`; `url` может
  быть `хост:порт`. Проходит ли UDP на деле — `/diagnostics/stun`.
- `app` — пакет, чей трафик изображает тест; `fresh` — мимо DNS-кэша; `exit` —
  узел или группа вместо правил (только `full`).
- Время, ключи, наборы, DNS, WHOIS, маршрут и обход серверов без VPN отвечают
  200: чего без ядра нет, названо в `outcome: vpn_off`.
- `offset_ms` — часы телефона минус точное время: минус — отстают. Предел —
  30 с (`limit_ms`). Время спрашивается у `time.cloudflare.com`,
  `time.google.com`, `pool.ntp.org`, без ответа — у сайтов Cloudflare, Google и
  Яндекса.
- Наборы: `matched_by` — совпал сам домен или его адрес (`ip`); `conditional` —
  у правила набора есть и другие условия (порт, программа, сеть). Причины
  `not_checked`: `not_downloaded`, `unreadable`, `too_large`.
- DNS: `verdict` — `same`, `different` (у больших сайтов обычно), `suspicious`
  (причина в `signs`: `private_address`, `stub_address`, `wrong_certificate`),
  `incomplete`. `intercepted` — запрос на порт 53 при включённом VPN: ответить
  могло ядро. Имя получают все три источника, выбранный сервер по умолчанию —
  Cloudflare.
- При включённом VPN мимо него ничего не идёт, пока не попросить: сеть телефона в
  `dns` — `system: true`, прямая попытка в `exits` — `direct: true`; тогда имя сайта
  увидит оператор. Не спрошенное — объект с `outcome: not_asked` и пустыми полями. При
  выключенном VPN оба включены.
- WHOIS: домен или IP уходит реестру его зоны (`server`).
- Обход: по умолчанию 20 серверов выбранной группы, 25 с, по 3 разом, несколько
  килобайт на сервер. Выбор серверов не меняется; `ok` — сайт ответил по HTTP,
  код — в `http_status`. Коды 403, 407, 429, 451 (сайт отказал) и 5xx (ошибка сайта) в
  `summary` — `refused`, остальные ответы — `opened`: 401 и 404 значат, что сайт
  достигнут; `failed` — HTTP-ответа нет.
- Остальные без VPN — 409, кроме `speed-test`. Второй тест того же вида, пока идёт
  первый, — 409 (`url-check`, `speed-test`).

## Соединения, сборка, справочник настроек

| Запрос | Что делает |
|---|---|
| `GET /connections[?q=&limit=]` | живые соединения ядра, новые сверху: `id, app, domain, destination, network, rule, chain, up, down, started_at` |
| `POST /connections/close` | `{"id": "…"}` или `{"all": true}` |
| `POST /action/clear-dns-cache` | сбросить DNS-кэш работающего ядра, соединения остаются |
| `GET /nodes/status?tag=` | WG/AWG-узел в работающем ядре: `state`, `idle_s`, `peers[{endpoint, last_handshake_s_ago, rx, tx, …}]`; `last_handshake_s_ago: null` — рукопожатия в этом сеансе не было. Узел WARP по MASQUE отвечает `{tag, type: "masque-client", state, transport, connected_s_ago, last_error, last_error_s_ago, http3_error, http3_error_s_ago, handshake_detour, handshake_detour_udp, handshake_detour_tunnel, handshake_detour_moved, handshake_detour_failure, handshake_detour_stage}`: `handshake_detour_*` — открытие через jump-сервер (ядро с 1.15.0-lx.1-rc.19): `udp` — `ok`, `failed`; `tunnel` (временный, по HTTP/2) — `failed`, `open`, `ok`; `moved` — перешло ли на прямую линию; `failure` — `helper`, `no_udp`, `server_no_http2`, `server_no_http3`, `handshake`, `direct_line`; `stage`, пока открывается, — `udp`, `tunnel`, `moving`; `state` — `connecting`, `up`, `down`, `asleep`; нет значения — `null`; ошибки остаются и после удачной попытки, при `up` они прошлые. Узел другого типа и VPN выключен — 409 |
| `POST /nodes/test[?direction=&source=&protocol=&name=&fastest=&wait=]` | замерить серверы работающего VPN, дождаться конца и получить таблицу: `{ok, complete, summary{total, answered, no_answer, not_measured}, delays_ms{тег: мс}, no_answer[], not_measured[]}`, быстрые сверху. Подробно — ниже |
| `GET /build` | что последняя сборка не взяла в конфиг и почему: узлы, источники, цепочки, правила и DNS-серверы без цели, Направления без узлов, шаблон. `built: false` — сборки с запуска не было |
| `GET /catalog/vars`, `/catalog/presets`, `/catalog/dns_servers` `[?q=]` | что бывает в настройках: имена, допустимые значения, умолчания. Значения секретов — с `reveal=true` |
| `GET\|POST /subs/{id}/nodes` | узлы подписки `{node, protocol, enabled, off_reason?}`; `POST {"enabled", "nodes"?}` переключает названные или все. `off_reason` — у выключенного: `off_by_default` (Tailscale, OpenConnect или сервер за таким звеном: подписка приносит их выключенными), `core_rejected`, `switched_off` (человек или правило импорта). Незнакомое имя — 404, ничего не меняется |

**`POST /nodes/test`.** Без отбора — все серверы работающего конфига, не только выбранного
Направления. `direction` (тег или имя), `source` (подписка или папка, id или имя) и `name` (маска,
`*` — что угодно, регистр не важен) можно повторять, `protocol` — список через запятую. Внутри
одного отбора — «или», между разными — «и». `fastest=N` — сколько самых быстрых показать, меряются
все подходящие; без него до 50. В `no_answer` и `not_measured` до 20 имён, `summary` считает всех.
`wait` — срок, 1–60 с, без него 25: не успели все — `complete: false` и то, что измерено. VPN
выключен или замер уже идёт (в том числе с экрана) — 409, идущий не прерывается. Ничего не подошло —
`total: 0`; неизвестные Направление или источник — 404. Сервер вызов не
выбирает и автовыбор групп не запускает; Auto при этом может сменить сервер по своим проверкам, как
и без вызова.

`GET /device` отдаёт и `permissions`: `notifications`, `location_precise`,
`location_always`, `nearby_wifi`, `location_switch_on` — без геолокации не
работают правила по Wi-Fi.

## Diagnostics — `/diag/*`

| Endpoint | Что отдаёт |
|---|---|
| `GET /diag/dump` | Полный JSON-pack от `DumpBuilder.build()` (то же что UI ⤴ Share) |
| `GET /diag/exit-info` | `ApplicationExitInfo` (5 последних экзитов; API 30+, иначе `[]`) |
| `GET /diag/logcat?count=N&level=L` | Logcat tail нашего процесса (N=50..5000, level=V/D/I/W/E/F, default E) |
| `GET /diag/stderr` | Текущий краш-репорт ядра `filesDir/CrashReport-lxbox.log` (Go panic stacktrace, через `StderrReader`); пустое тело — паник в текущей сессии не было. Архив прошлых — `/files/crash/list` |
| `GET /diag/applog?prev=true\|false\|all` | AppLog entries с фильтром по `fromPreviousSession` |
| `GET /diag/pprof?profile=P&query=Q` | pprof-снапшот через libbox PProfServer (туннель должен быть up). `P` = `goroutine\|profile\|heap\|allocs\|block\|mutex\|threadcreate` (default `goroutine`); `query` — сырой pprof-query без `?` (напр. `gc=1`/`debug=2`/`seconds=10`), дефолт зависит от профиля (`goroutine→debug=2`, `profile→seconds=10`, `heap→gc=1`). `goroutine?debug=*` отдаёт `text/plain`, остальное — `.pb` для `go tool pprof`. |

```bash
# Полный диагностический pack
curl -s -H "$HDR" "$BASE/diag/dump" -o /tmp/lxbox-dump.json

# Что система знает о последних крахах
curl -s -H "$HDR" "$BASE/diag/exit-info" | jq '.[].reason'

# Logcat нашего процесса (FATAL EXCEPTION + native backtrace)
curl -s -H "$HDR" "$BASE/diag/logcat?count=2000&level=W" | grep -E 'FATAL|DEBUG|tombstoned'

# Только pre-crash JVM-events предыдущей сессии
curl -s -H "$HDR" "$BASE/diag/applog?prev=true" | jq
```

---

## Nudges feed — `/nudges/*`

Лента nudges: показ сообщений из `nudges.json` по очереди, с
гейтами по версии и времени активности. Сообщения приходят в чат «L×Box».

| Endpoint | Метод | Что |
|---|---|---|
| `/nudges/state` | GET | сырой `nudges_state.json` (`read`/`arrived`/`baseline`/`active`) + `app_version` + `total_active_seconds` |
| `/nudges/reset` | POST | стереть `read`/`arrived`/`baseline`/кэш — лента начинается заново. `?keep_active=false` обнуляет и счётчик активности |
| `/nudges/preview` | POST | тело = **одно** сообщение в формате ленты → сразу открывается чат «L×Box» с ним, **все гейты обходятся** |

Параметры `/nudges/preview`:

| Параметр | По умолчанию | Что делает |
|---|---|---|
| `dry` | `true` | прочитанным **не** отмечается; `?dry=false` — отмечается |

⚠ `/nudges/preview` требует живого UI-процесса — иначе `409`.

```bash
# Что лента думает о себе сейчас
curl -s -H "$HDR" "$BASE/nudges/state" | jq

# Показать сообщение на экране, ничего не записывая в состояние
curl -X POST -H "$HDR" -H "Content-Type: application/json" \
  -d '{"id":"test-1","i18n":{"en":{"title":"Hi","message":"Preview"}}}' \
  "$BASE/nudges/preview"

# Прогнать ленту с нуля
curl -X POST -H "$HDR" "$BASE/nudges/reset"
```

---

## Сеть Tailscale — `/tailscale`

То же, что показывает вкладка Network узла Tailscale. Ничего не меняет.

| Endpoint | Method | Что |
|---|---|---|
| `/tailscale?tag=` | GET | `backend_state`, `network`, `magic_dns_suffix`, `health`, `self`, `exit_node`, `devices[]`: `id`, `name`, `dns_name`, `ips`, `os`, `online`, `exit_node_option`, `expired`, `path` (прямой, через устройство, через DERP), `endpoint`, `peer_relay`, `derp_region`, `last_handshake`, `last_seen` |
| `/tailscale/ping?tag=&peer=&seconds=` | POST | проверка устройства (`peer` — id, имя, имя MagicDNS или адрес; 1–20 с, по умолчанию 5) → `answers[]`: `latency_ms`, `direct`, `via_detour` (прямое соединение идёт через detour узла), `endpoint`, `relay` либо `error`; пусто — ответа не было |

VPN выключен или узел не запущен → 409, неизвестный узел или устройство → 404.

## Taildrop — `/taildrop/*`

Taildrop узлов Tailscale без тапов по экрану. Маршруты зовут те
же нативные пути, что вкладка Network узла, «Send file…» и кнопки уведомлений
приёма (уведомления при этом показываются как обычно). Работают и при
свёрнутом приложении.

Имена файлов и устройств, текст буфера и ссылки по умолчанию не отдаются
(правило 030); `?reveal=true` открывает их — как у `GET /state/subs`, маска —
удобство, не граница.

| Endpoint | Метод | Что делает |
|---|---|---|
| `/taildrop` | GET | по каждому узлу `tailscale` конфига: `tag`, `allow` (галка «Allow Taildrop» по хранимому телу; `null` — тело не найдено), `disable_taildrop` (собранный конфиг), `backend_state`, `can_share_files` (ядро), `autosave`, `autosave_supported`, `inbox_files`, `receiving`, `self_id`. VPN выключен — узлы есть, поля ядра `null`. На верхнем уровне — окно «Send clipboard»: `clip_target` (`tag`, `peer_id`; `name` — с `reveal`; `null` — получатель не выбирался) и `clip_feeds[]` (`tag`, `peer_id`, `messages` — число сообщений ленты; текст не отдаётся) |
| `/taildrop/peers?tag=` | GET | устройства узла: `id` (stable), `os`, `online`, `can_receive_files`, `sharee`, `permissions{clipboard,open_url}`; `name` — с `reveal` |
| `/taildrop/inbox?tag=` | GET | `files[]`: `index`, `size`, `sha256` (файл на диске), `age_s`, `sender_id`; `receiving[]`: `index`, `size`, `received_bytes`, `progress`, `sender_id`; `name`/`sender_name` — с `reveal` |
| `/taildrop/send` | POST | `{tag, peer, name, content_base64}` \| `{tag, peer, text}` (заметка `note-…txt`) \| `{tag, peer, commands:[…]}` (служебный файл); ждёт итог до 60 с |
| `/taildrop/inbox/save` | POST | `{tag, index}` или `{tag, name}` — как Save (Downloads, Android 10+); имя записи в Downloads — с `reveal` |
| `/taildrop/inbox/delete` | POST | `{tag, index}` или `{tag, name}` — как Delete |
| `/taildrop/inbox/cancel` | POST | `{tag, index}` — индекс в `receiving`, как Cancel приёма |
| `/taildrop/settings` | PUT | `{tag, autosave?, commands?, allow?}` — хотя бы одно поле; `commands` — приём служебных файлов; `?rebuild=true` |
| `/taildrop/service-files` | GET | счётчики разбора служебных файлов с начала процесса |

```bash
# Узлы и их состояние
curl -s -H "$HDR" "$BASE/taildrop" | jq
# Устройства узла ts-a с именами
curl -s -H "$HDR" "$BASE/taildrop/peers?tag=ts-a&reveal=true" | jq
# Отправить файл с ts-a на устройство (peer = stable ID, имя, MagicDNS-имя или IP)
curl -s -X POST -H "$HDR" -H "Content-Type: application/json" \
  -d "{\"tag\":\"ts-a\",\"peer\":\"lxbox-emu-b\",\"name\":\"t.bin\",\"content_base64\":\"$(base64 < t.bin)\"}" \
  "$BASE/taildrop/send" | jq
# → {"ok":true,"action":"taildrop-send","tag":"ts-a","peer_id":"n…CNTRL","status":"sent","bytes":N,"sha256":"…"}
# Заметка
curl -s -X POST -H "$HDR" -d '{"tag":"ts-a","peer":"lxbox-emu-b","text":"hello"}' "$BASE/taildrop/send"
# Служебный файл: текст в буфер получателя (имя lx-<время>-<метка>.json собирается само)
curl -s -X POST -H "$HDR" \
  -d '{"tag":"ts-a","peer":"lxbox-emu-b","commands":[{"kind":"clipboard","text":"copied"}]}' \
  "$BASE/taildrop/send"
# Входящие ts-b, сохранить первый файл, удалить второй
curl -s -H "$HDR" "$BASE/taildrop/inbox?tag=ts-b" | jq
curl -s -X POST -H "$HDR" -d '{"tag":"ts-b","index":0}' "$BASE/taildrop/inbox/save?reveal=true"
curl -s -X POST -H "$HDR" -d '{"tag":"ts-b","index":0}' "$BASE/taildrop/inbox/delete"
# Отменить приём
curl -s -X POST -H "$HDR" -d '{"tag":"ts-b","index":0}' "$BASE/taildrop/inbox/cancel"
# Автосохранение (сразу, с разбором лежащего) и галка Allow Taildrop (тело узла)
curl -s -X PUT -H "$HDR" -d '{"tag":"ts-b","autosave":true}' "$BASE/taildrop/settings"
curl -s -X PUT -H "$HDR" -d '{"tag":"ts-b","allow":true}' "$BASE/taildrop/settings?rebuild=true"
curl -s -X POST -H "$HDR" "$BASE/action/reload-vpn"
# Разрешить буфер обмена от устройства
curl -s -X PUT -H "$HDR" -d '{"tag":"ts-b","peer":"lxbox-emu-a","kind":"clipboard","enabled":true}' \
  "$BASE/taildrop/permissions"
# Счётчики служебных файлов (текст последней команды — с reveal)
curl -s -H "$HDR" "$BASE/taildrop/service-files?reveal=true" | jq
```

**Отправка.** Ровно одна форма из трёх, иначе 400. `content_base64` ограничен
телом запроса Debug API (1 MiB → файл до ~750 KB). Служебный файл: имя
`<name_prefix><UTC YYYYMMDDTHHMMSSZ>-<метка name_label_length [a-z0-9]><name_suffix>`,
тело `{"lx": <старшая из versions>, "commands": […]}`, константы — реестр
`service_files.json`; собирает натив — тот же сборщик, что окно «Send
clipboard»; команды не проверяются (можно слать битые — проверять
разбор получателя), тело больше `max_bytes` → 400. Передача идёт тем же путём,
что «Send file…» (уведомление с процентом и Cancel); ответ ждёт итог до 60 с
(у маршрута свой предел запроса 65 с вместо общих 30): `200 status:"sent"`,
`202 status:"in_progress"` (не уложилась, идёт дальше), `409` с текстом ядра
(«Taildrop is disabled on this node», отмена у получателя и т.п.). В ответе —
`bytes` и `sha256` отправленного (у заметки — текста), имя — с `reveal`.

**Входящие.** Индексы `files` — по времени приёма, при равенстве по имени:
стабильны, пока входящие не менялись. `sha256` считает натив по файлу в
`taildrop_directory` узла (из последнего собранного конфига); пусто — файла на
диске нет. `sender_id` — stable ID отправителя (ядро lx.30-rc.2+; после
перезапуска ядра пусто). Save ниже Android 10 — 409 (системный «Сохранить
как» маршрут не открывает).

**Настройки.** `autosave` — настройка устройства, действует сразу; включение
забирает и лежащее во входящих (как переключатель на вкладке). `allow` пишет
`disable_taildrop: false` / снимает поле в теле узла тем же путём, что галка
блока Settings (проверка ядром, запись); узел подписки — 409 (тело у
подписки). Применяется после `?rebuild=true` и `POST /action/reload-vpn`.

**Счётчики служебных файлов** (с начала процесса, только в памяти натива):
`received` (файлов признано служебными), `executed.clipboard` (записей в буфер —
одна на пачку, последний `clipboard`), `executed.open_url` (уведомлений «Link
from …»), `skipped_no_permission`, `expired` (файлов старше `ttl_seconds`),
`invalid` (битых команд), `unknown_kind`, `skipped_scheme`, `no_handler` (ссылку
нечем открыть), `last` — последняя выполненная команда `{kind, at, sha256}`,
`value` (текст или ссылка) — с `reveal`.

**Окно «Send clipboard»**. Ленты — только в памяти, пока
работает VPN: остановка VPN их стирает, `clip_feeds` тогда пуст. Отправка
из окна в `executed`/`last` не попадает (это счётчики приёма); команды,
выполненные приёмом, дописываются в ленту устройства-отправителя.

**Отказы** — общий формат: нет узла `tailscale` с таким тегом — 404; VPN
выключен, узел не запущен в ядре, ядро не отдало входящие (Taildrop узла
выключен) — 409; пир не найден — 404 (значение `peer` в тексте не повторяется).

---

## Profiler — `/profiler/*`

Traffic profiler — **system-wide** rolling buffer (вкладка Profiler в Statistics). Источник событий: parser sing-box core logs + connections-push от libbox **CommandClient** (`CcChannel.connections` через фоновый `profilerClient`, `connectProfiler()`). Clash `/connections` polling выпилен (Clash API dropped).

> **Per-app session удалена.** Роуты `/profiler/{start,stop,active,
> sessions,session/<id>,stream,secondary-packages}` сняты вместе с
> session-слоем и вкладкой `Statistics → App`; запрос на любой из них вернёт
> `404`. Живые роуты профайлера — только `/profiler/live*` (ниже). Разбор
> трафика конкретного приложения делается фильтром по приложениям на вкладке
> Profiler. Историческая справка по атрибуции —
> [`../spec/tasks/044F-per-app-traffic-profiler/per-app-trace.md`](../spec/tasks/044F-per-app-traffic-profiler/per-app-trace.md).

**Confidence levels** в каждом event: `verified` (sing-box назвал package владельца) / `unattributed` (нет owner). `inferred` — dormant (больше не присваивается, значение оставлено для десериализации старых JSON). UI показывает легенду; для post-mortem analysis фильтровать по `confidence`.

### System-wide (Profiler tab)

Idempotent toggle для recording. **Idle profiler ничего не делает** — recording on только при явном start.

| Endpoint | Метод | Что |
|---|---|---|
| `/profiler/live/start` | POST | `startGlobalRecording` — attach AppLog listener + subscribe на CommandClient connections-push |
| `/profiler/live/stop` | POST | `stopGlobalRecording` — detach |
| `/profiler/live/state` | GET | `{recording, started_at, buffer_count, unattributed_count, banner_active}` |
| `/profiler/live` | GET | `{window_seconds, count, events}` — global rolling buffer snapshot, `?seconds=60` (default) |
| `/profiler/live/stream` | GET | SSE — все system-wide TrafficEvent'ы live |
| `/profiler/live/unattributed` | GET | `{count, recent_count_30s, banner_active, events}` — unattributed ring (DNS-fail без owner / TCP без process attribution) |

```bash
# Включить system-wide recording
curl -X POST -H "$HDR" "$BASE/profiler/live/start"
# → {ok, recording:true, started_at}

# Снять окно последних 30s (TCP/UDP open/close + DNS)
curl -s -H "$HDR" "$BASE/profiler/live?seconds=30" | jq '.count, .events[0]'

# Live stream (для observing в реальном времени)
curl -N -H "$HDR" "$BASE/profiler/live/stream"

# Что система не смогла attribute'нуть к app'у (banner triggers)
curl -s -H "$HDR" "$BASE/profiler/live/unattributed" | jq '.recent_count_30s, .banner_active'

# Выключить
curl -X POST -H "$HDR" "$BASE/profiler/live/stop"
```

**Когда использовать:** system-wide live — discovery «что вообще происходит на устройстве сейчас»: DNS sniff, leakage detection (трафик мимо ожидаемых rules), unattributed events banner.

---

## Clash API proxy — `/clash/*` (removed)

Удалено: `/clash/*` и `GET /state/clash` → `404 not_found`. Замена — libbox CommandClient: `/action/urltest` / `/action/switch-node` / `/action/set-group` и [Profiler](#profiler--profiler) (`/profiler/live*`).

---

## Assistant — `/assistant/*`

Тот же набор, что у функций ИИ-ассистента Android (AppFunctions), — для агента на компьютере. Спека: [`750`](../spec/tasks/750-ai-assistant-network-control.md). Чтения и проверки выполняет натив по работающему ядру; ответ пробрасывается как есть. Подписи Направлений, подключения и правила приложений Dart собирает в момент запроса и передаёт нативу аргументом — заранее ничего не считается и не хранится. `direction` везде — тег Направления. Имена выходов, подписи Направлений и подключений — текст поставщика подписки или пользователя.

| Endpoint | Метод | Вход | Ответ |
|---|---|---|---|
| `/assistant/overview` | GET | — | `{vpn_status, default_route, directions:[{tag,name,exit_count,current_exit}], connections:[{id,name,type,enabled,state}]}` |
| `/assistant/exits` | GET | `direction=<tag>`, `q=<подстрока>` (необяз.) | `{direction, exits[≤200], total, truncated}` |
| `/assistant/check-url` | POST | `{url, app?}` | `{outcome, failed_stage, error, http_status, elapsed_ms, route:{direction,exit,direct,blocked}, findings, advice}`; ждёт ≤20 с |
| `/assistant/check-exit` | POST | `{direction}` (тег) | `{outcome, country, ip, exit, error}` (GET `1.1.1.1/cdn-cgi/trace` через Направление) |
| `/assistant/apps` | GET | `q=<подстрока>` | `[{package, label}]` (≤10) |
| `/assistant/app-route` | GET | `app=<пакет>` | `{app, target, target_name, rule_name, conditional}` |
| `/assistant/exit` | POST | `{direction, exit}` (`direction` — тег) | `{direction, exit, changed}` — выбор в работающем ядре до перезапуска |
| `/assistant/connection` | POST | `{id, enabled}` | `{status:"applied", summary, changed, reload_pending?, vpn_started?, needs_consent?}` |

- `type` подключения: `wireguard` / `amneziawg` / `openvpn` / `openconnect` / `tailscale`; `id` — тег узла в конфиге ядра (с префиксом подписки).
- `POST /assistant/connection` меняет флаг узла тем же путём, что UI, пересобирает конфиг и перезагружает ядро на месте, если туннель поднят (галка «Auto-restart VPN on settings change» не учитывается). Включение при опущенном туннеле — headless-старт (нужно уже выданное согласие на VPN; иначе `needs_consent:true`). Уже в нужном состоянии — `changed:false` без пересборки.
- Маршрут приложения меняется общим [`/rules`](#rules-crud--rules) (отдельной ручки нет).
- Ошибки (код — первое слово `error.message`): `not_found` → 404; `invalid_argument` → 400; `vpn_off`, `busy`, `locked` (`config_locked_for_debug`), `source_off` (папка/подписка подключения выключена) → 409; прочее → 500.

```bash
curl -s -H "$HDR" "$BASE/assistant/overview" | jq
curl -s -H "$HDR" "$BASE/assistant/exits?direction=vpn-1&q=germany" | jq
curl -s -X POST -H "$HDR" -H "Content-Type: application/json" \
  -d '{"url":"https://example.com","app":"org.example.browser"}' \
  "$BASE/assistant/check-url" | jq
curl -s -X POST -H "$HDR" -H "Content-Type: application/json" \
  -d '{"direction":"vpn-1"}' "$BASE/assistant/check-exit" | jq
curl -s -H "$HDR" "$BASE/assistant/apps?q=chat" | jq
curl -s -H "$HDR" "$BASE/assistant/app-route?app=org.example.chat" | jq
curl -s -X POST -H "$HDR" -H "Content-Type: application/json" \
  -d '{"direction":"vpn-1","exit":"🇩🇪 Frankfurt 1"}' "$BASE/assistant/exit" | jq
curl -s -X POST -H "$HDR" -H "Content-Type: application/json" \
  -d '{"id":"Office","enabled":true}' "$BASE/assistant/connection" | jq
```

**Сценарий 1 — «почему не открывается сайт»:**
```bash
curl -s -X POST -H "$HDR" -H "Content-Type: application/json" \
  -d '{"url":"https://example.com"}' "$BASE/assistant/check-url" \
  | jq '{outcome, failed_stage, error, route, findings, advice}'
# outcome=failed, failed_stage=tls, route.direction=vpn-1 → advice: сменить выход;
# outcome=vpn_off → сначала POST /action/start-vpn-headless
```

**Сценарий 2 — «пусти приложение через Германию»** (правило — общим `/rules`):
```bash
# 1. пакет приложения
curl -s -H "$HDR" "$BASE/assistant/apps?q=chat" | jq
# 2. выходы Направления — страну по именам определяет агент
curl -s -H "$HDR" "$BASE/assistant/exits?direction=vpn-1&q=🇩🇪" | jq '.exits'
# 3. Направление, ограниченное этими выходами (фильтр узлов — регулярка по имени)
curl -s -X POST -H "$HDR" -H "Content-Type: application/json" \
  -d '{"label":"Germany","node_filter":"🇩🇪","auto":{}}' "$BASE/directions" | jq '.tag'
# 4. правило «пакет → Направление» + пересборка, затем перезагрузка ядра
curl -s -X POST -H "$HDR" -H "Content-Type: application/json" \
  -d '{"kind":"inline","name":"Chat","enabled":true,"packages":["org.example.chat"],"outbound":"vpn-2"}' \
  "$BASE/rules?rebuild=true" | jq '{id, rebuilt}'
curl -s -X POST -H "$HDR" "$BASE/action/reload-vpn"
# 5. маршрут и фактическая страна выхода
curl -s -H "$HDR" "$BASE/assistant/app-route?app=org.example.chat" | jq
curl -s -X POST -H "$HDR" -H "Content-Type: application/json" \
  -d '{"direction":"vpn-2"}' "$BASE/assistant/check-exit" | jq '{country, ip, exit}'
```
Правило встаёт в конец пользовательской зоны; если выше стоит другое правило с этим пакетом — переставить через `POST /rules/move`.

**Сценарий 3 — «подключи к рабочей сети»:**
```bash
curl -s -H "$HDR" "$BASE/assistant/overview" | jq '.connections'
# → [{"id":"Office","name":"Office","type":"wireguard","enabled":false,"state":"disabled"}]
curl -s -X POST -H "$HDR" -H "Content-Type: application/json" \
  -d '{"id":"Office","enabled":true}' "$BASE/assistant/connection" | jq
# → {"status":"applied","summary":"Turn on Office","changed":true}
```

---

## Common errors

| Status | Code | Когда |
|---|---|---|
| 400 | `bad_request` | missing/wrong query, malformed JSON, wrong field type, [поле, которое не будет применено](#поля-тела-запроса), unsupported method |
| 401 | `unauthorized` | нет/неверный Bearer token |
| 403 | `invalid_host` | Host header не `127.0.0.1`/`localhost` (rebind guard) |
| 404 | `not_found` | unknown endpoint, id не существует |
| 409 | `conflict` | pre-condition (tunnel down, controller not ready, blocked var) |
| 413 | `payload_too_large` | body > 1 MiB |
| 501 | `not_implemented` | у ядра нет ручки (gRPC Unimplemented; `/impair/*`) |
| 502 | `upstream_error` | native plugin / CommandClient / saveConfig failed |
| 504 | `timeout` | handler не уложился в 30s |
| 500 | `internal` | unhandled — детали в AppLog, не в response |

Shape ошибки:
```json
{"error": {"code": "bad_request", "message": "missing query param: tag"}}
```

Поля `details` в конверте нет. Единственное дополнение — необязательный
верхнеуровневый массив `dropped` рядом с `error` у отказа `POST /subs` (400): причины отбраковки `{code, path, value, title_en}`, см.
[Subscriptions CRUD](#subscriptions-crud--subs).

### Structured tunnel alerts — `state.last_error`

Не error envelope endpoint'а, а semantic-сигнал из VPN-сервиса. После `start-vpn` если sing-box остановился из-за чего-то actionable — `state.last_error` начинается с `Stopped: alert:<type>:<details>`. Текущие типы:

| Prefix | Когда | Detail |
|---|---|---|
| `alert:permission_location:<comma-list>` | config содержит `wifi_ssid`/`wifi_bssid` правила, но не выданы required permissions | Comma-separated Android permission names. На API 30+: `ACCESS_BACKGROUND_LOCATION` (только Settings). На API 33+ в дополнение: `NEARBY_WIFI_DEVICES` (можно runtime prompt'ом). Без NEARBY на targetSdk≥33 `WifiInfo.ssid` = `"<unknown ssid>"`, rules silently не матчатся. |

```bash
curl -s -H "$HDR" "$BASE/state" | jq '.last_error'
# → "Stopped: alert:permission_location:android.permission.ACCESS_BACKGROUND_LOCATION,android.permission.NEARBY_WIFI_DEVICES"

# Quick test grant permissions через adb (вместо UI)
adb shell pm grant com.leadaxe.lxbox android.permission.NEARBY_WIFI_DEVICES
adb shell pm grant com.leadaxe.lxbox android.permission.ACCESS_BACKGROUND_LOCATION

# Re-start
curl -X POST -H "$HDR" "$BASE/action/start-vpn"
```

---

## Tips

### Batch mutation → single rebuild

Каждый write принимает `?rebuild=true`, но если меняешь несколько вещей — эффективнее написать без `rebuild`, потом один раз:

```bash
curl -X PUT  -H "$HDR" -H "Content-Type: application/json" -d '...' "$BASE/settings/route_final"
curl -X PUT  -H "$HDR" -H "Content-Type: application/json" -d '...' "$BASE/settings/dns_options/servers"
curl -X POST -H "$HDR" -H "Content-Type: application/json" -d '...' "$BASE/rules"
# Один rebuild вместо 3
curl -X POST -H "$HDR" "$BASE/action/rebuild-config"
```

### Watch state

```bash
# Poll tunnel + traffic каждые 2s
while :; do
  curl -s -H "$HDR" "$BASE/state" | \
    jq -c '{t:.tunnel, act:.active_in_group, up:.traffic.up_total, dn:.traffic.down_total}'
  sleep 2
done
```

### URL-encode тегов с эмодзи

```bash
enc() { python3 -c "import urllib.parse,sys; print(urllib.parse.quote(sys.argv[1]))" "$1"; }

# Теги нод/групп передаются query-параметром — энкодим значение
TAG="BL: 🇫🇷 France, Paris | [BL]"
curl -X POST -H "$HDR" "$BASE/action/switch-node?tag=$(enc "$TAG")"

# URLTest группы: urltest-двойник Направления `<tag>-auto` (enc безвреден и для ASCII)
GROUP="vpn-1-auto"
curl -X POST -H "$HDR" "$BASE/action/urltest?group=$(enc "$GROUP")"
```

### Snapshot before dangerous write

```bash
# Backup
curl -s -H "$HDR" "$BASE/state/storage" > /tmp/storage.backup.json   # замаскированный дамп; полный — /backup/export?include=storage
curl -s -H "$HDR" "$BASE/state/subs?reveal=true" > /tmp/subs.backup.json
curl -s -H "$HDR" "$BASE/state/rules" > /tmp/rules.backup.json
curl -s -H "$HDR" "$BASE/config" > /tmp/config.backup.json
```

Для полного снапшота storage используй `GET /backup/export?include=storage`, восстановление — `POST /backup/import` (см. [Backup](#backup--backup)); sing-box side — `PUT /config`.

---

## Синхронизация с `/help`

`GET /help` (text и `?format=json`) пишется руками в `handlers/help.dart` —
генератора из роутера или из этого документа нет. `/help` намеренно короче:
карта путей и параметров. Источник примеров и семантики — этот документ; при
расхождении смотреть код (`handlers/*.dart`, `serializers/*.dart`).
Известные расхождения `/help` с кодом и тест паритета «каждый `path` из
`/help?format=json` есть здесь» — в
[спеке паритета](../spec/tasks/592-debug-api-help-parity.md).
