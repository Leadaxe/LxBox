# L×Box Automation API

Управление L×Box из **Tasker / MacroDroid / Llama / Automate** ([Public
Intent API](spec/tasks/047F-public-intent-api/spec.md)) — двумя способами:

- **Plugin** (рекомендуется) — L×Box виден в списке плагинов host'а, выбираешь
  команду мышкой (Locale/Tasker-стандарт);
- **Raw broadcast intents** — `am broadcast` / Send Intent с нашей action-строкой
  (для shell / ADB / не-plugin приложений).

Фича **opt-in**: по умолчанию приём команд выключен, события наружу не шлются.
Включается в **App Settings → Automation**.

> English version: [AUTOMATION.md](AUTOMATION.md)

> **Два канала автоматизации — не путать.** Этот документ описывает **Public
> Intent API**: телефон автоматизирует сам себя по событиям (Tasker/MacroDroid,
> Wi-Fi-триггеры) — без ПК, без USB, без токена. Если же нужно управлять L×Box
> **снаружи скриптом** (CI, отладка, adb-forward с компьютера) — это **Debug
> API** (HTTP, Bearer-токен, порт 9269, полный CRUD подписок/правил): см.
> [api/debug-api-reference.md](api/debug-api-reference.md) и живой `GET /help`.
> Общий обзор всех каналов управления — в [индексе документации](README.md).

---

## Быстрый старт

1. **L×Box → App Settings → Automation** → включить «Принимать команды
   автоматизации» (подтвердить explainer). Пока этот toggle OFF, receiver'ы
   `enabled=false` — команды не принимаются вообще. Это и есть барьер приёма
   (отдельного per-app пропуска нет — [почему](spec/tasks/157-automation-drop-require-permission.md)).
2. Включить нужные **Emit**-категории, если хотите получать события L×Box
   наружу (Lifecycle / State / Subscription).
3. В host-приложении выбрать L×Box:
   - **Plugin** (проще): Action / State → **Plugin → L×Box** → выбрать команду;
   - **Raw**: **Send Intent** → Action = одна из команд ниже, Target =
     **Broadcast Receiver**.

---

## Два способа интеграции

L×Box поддерживает **оба** механизма — выбирайте по удобству:

| | Plugin (рекомендуется) | Raw broadcast intents |
|---|---|---|
| Как | Host → **Action / State → Plugin → L×Box** | руками Send Intent + строка action |
| Кому | большинству — кликаешь в списке плагинов | shell `am broadcast`, ADB, не-plugin apps |
| Настройка | выбор из списка + селектор ноды/группы | вписать action и extras вручную |

Оба требуют включённого мастер-toggle в **App Settings → Automation**. Plugin-способ описан сразу ниже; raw-actions — в таблицах далее.

### Хосты

Plugin-стандарт (`twofortyfouram` Locale) понимают:

| Хост | Цена | Plugin-блок |
|---|---|---|
| **MacroDroid** | бесплатно | ✅ доступен (проверено) |
| **Tasker** | ~€3.5 разово | ✅ |
| **Llama** | бесплатно | ✅ |
| **Automate** (LlamaLab) | бесплатно | ⚠️ plugin-блок за premium; raw-actions через «Broadcast send» бесплатны |

Raw-actions (Шаг 1) работают **откуда угодно** — Termux / shell / ADB через `am broadcast`, без host-приложения.

### Plugin — действия (Setting)

В списке плагинов host'а L×Box даёт **4 строки**:

| Строка плагина | Что делает |
|---|---|
| **L×Box: Start VPN** | one-tap — выбрал, готово, без экрана |
| **L×Box: Stop VPN** | one-tap |
| **L×Box: Toggle VPN** | one-tap; без разрешения VPN открывает приложение за согласием (как плитка) |
| **L×Box: Custom…** | открывает экран выбора остальных команд |

«Custom…» — список команд (Switch node · Set group · URL-test group · Refresh
subscriptions · Rebuild config · Reset network). Для **Switch node** показывается
**выпадающий список реальных нод** активной группы; для **Set group** /
**URL-test group** — список реальных групп (подтягиваются из приложения — нужно
один раз открыть L×Box после установки/смены подписки, чтобы список закешировался;
иначе — ручной ввод тега).

Пример (MacroDroid): Action → **Плагин Tasker/Locale** → **L×Box: Custom…** →
выбрать «Switch node» → в Value выбрать ноду из списка → **Save**.

### Plugin — условия (State)

Host → State / Condition → Plugin → **L×Box** → выбрать проверку:

| Условие | Значение |
|---|---|
| **VPN is up** | — |
| **Active node =** | ввести тег ноды точно как в приложении (текстовое поле, списка нет) |
| **Active group =** | ввести тег группы |

Profile активируется, пока условие истинно. Host опрашивает периодически.

> **Как узнать текущую активную ноду.** Событий-«ответов» ждать не обязательно:
> условие **Active node =** — это pull-проверка активной ноды прямо сейчас
> (читает кеш, который L×Box обновляет при каждой смене). Ставите его в State
> сценария и сравниваете с нужным тегом — истинно, пока эта нода активна. То же
> для **Active group =**. Событие `ACTIVE_NODE_CHANGED` (ниже) — это push «нода
> сменилась», а condition — pull «какая нода сейчас»; выбирайте по задаче.
> Когда в Направлении выбран **Auto**, активная нода — сервер, выбранный его
> автогруппой; она следует за автосменой и при закрытом окне приложения.

> Под капотом plugin использует стандарт
> `com.twofortyfouram.locale.intent.action.FIRE_SETTING` / `QUERY_CONDITION` и
> те же команды, что raw-actions ниже. Подписи и экраны плагина — на языке
> приложения; строки команд и проверок, которые хранит host, остаются английскими.

---

## Incoming actions (команды → L×Box)

Все — broadcast intents. Префикс `com.leadaxe.lxbox.`.

| Action | Extra | Эффект |
|---|---|---|
| `START_VPN` | — | Запустить VPN (идемпотентно: noop если уже up) |
| `STOP_VPN` | — | Остановить VPN |
| `TOGGLE_VPN` | — | Toggle относительно текущего статуса |
| `SWITCH_NODE` | `tag` (String) | Переключить активную ноду в текущей группе |
| `SET_GROUP` | `group` (String) | Сменить активную группу |
| `REBUILD_CONFIG` | — | Пересобрать config из подписок (учитывает Lock config) |
| `REFRESH_SUBS` | `force` (Bool) | Обновить подписки |
| `RESET_NETWORK` | — | closeAll + DNS flush + dialer rebind (нужен tunnel up) |
| `URLTEST_GROUP` | `group` (String) | Форсировать URLTest группы (нужен tunnel up) |
| `URLTEST_ALL` | — | Форсировать URLTest auto-группы каждого Направления по очереди; ядро в каждой переселектит на живой узел (нужен tunnel up; extras игнорируются) |

> **`START_VPN` первый раз** требует системного VPN-consent — его можно дать
> только из UI. Нажмите Connect в приложении один раз; дальше automation
> работает без диалога.

> **Без загруженного приложения работают только `START_VPN`, `STOP_VPN` и
> `TOGGLE_VPN`.** Остальным командам и всем исходящим событиям нужен процесс
> приложения с поднятым UI-движком (приложение открывали после загрузки
> устройства и его не убили). Без него такая команда пропускается молча, без
> `VPN_ERROR`.

---

## Outgoing events (L×Box → наружу)

Префикс `com.leadaxe.lxbox.event.`. Эмитятся только если включена
соответствующая категория в Emit-настройках.

| Event | Extras | Категория | Когда |
|---|---|---|---|
| `VPN_CONNECTED` | — | Lifecycle | Туннель поднят |
| `VPN_DISCONNECTED` | `reason` (`user`/`error`/`revoked`) | Lifecycle | Туннель упал |
| `VPN_ERROR` | `code`, `message` | Lifecycle | Любой error path / провал automation-команды. `code` = `tunnel_error` (аварийный обрыв туннеля) либо `conflict`/`bad_request`/`not_found`/`switch_failed`/… (провал команды; `switch_failed` — ядро отвергло принятый `SWITCH_NODE`) |
| `VPN_REVOKED` | — | Lifecycle | Другая VPN-app перехватила туннель |
| `UPDATE_AVAILABLE` | `version`, `url` | Lifecycle | Найдена новая версия |
| `ACTIVE_NODE_CHANGED` | `old_tag`, `new_tag`, `group`, `reason` (`user`/`urltest`) | State | Сменилась активная нода. `user` — узел выбран вручную или командой `SWITCH_NODE`. `urltest` — автогруппа Направления сама перешла на другой узел (только пока в Направлении выбран Auto; не при старте и перезапуске VPN, когда группа делает первый выбор); `group` — тег автогруппы (`<направление>-auto`), `old_tag`/`new_tag` — узлы внутри неё |
| `NODE_ALREADY_ACTIVE` | `tag`, `group` | State | `SWITCH_NODE` пришёл на уже активную ноду — нода **не** менялась (подтверждение вместо смены) |
| `ACTIVE_GROUP_CHANGED` | `old_group`, `new_group`, `reason` | State | Сменилась активная группа |
| `SUB_REFRESHED` | `sub_id`, `nodes_count`, `delta_count` | Subscription | Подписка обновилась |
| `SUB_REFRESH_FAILED` | `sub_id`, `error` | Subscription | Подписка не обновилась (throttle 1/min на sub_id) |

### Зарезервированные (namespace есть, источника пока нет)

- `HEARTBEAT_FAILED` · `LATENCY_DEGRADED` · `UNATTRIBUTED_BURST` (категория
  **Health**) — имена зарезервированы, источника нет (health watchdog не
  планируется), тумблера в UI нет.
- `PERMISSION_NEEDED` (`permission`, категория **Lifecycle**) — зарезервировано
  под runtime-permission промпты; источника эмиссии пока нет.

---

## Symmetric request-response

Главная сила outgoing-событий — Tasker может **wait'ать** на ответ:

```
Task "Switch to Russia with confirmation":
  1. Send Intent: SWITCH_NODE extra tag="🇷🇺Россия"
  2. Wait Event: ACTIVE_NODE_CHANGED (new_tag ~ "🇷🇺.*")
       OR  NODE_ALREADY_ACTIVE (tag ~ "🇷🇺.*")
       OR  VPN_ERROR                                        (timeout 10s)
  3. If ACTIVE_NODE_CHANGED  → Vibrate + Notify "✅ переключено"
     If NODE_ALREADY_ACTIVE  → Notify "✅ уже на этой ноде"
     If VPN_ERROR            → Notify "❌ %code: %message"
     If timeout              → Notify "⚠️ нет ответа"
```

При провале команды (нет группы, tunnel down, несуществующая нода/группа, ядро
отвергло ноду и т.п.) L×Box эмитит `VPN_ERROR` с `code` (`conflict` /
`bad_request` / `not_found` / `switch_failed` / …)
и `message` — ждущий Tasker узнаёт о провале вместо тихого fire-and-forget.

> **Важно: для request-response включите обе категории — `Lifecycle` и
> `State`.** Успех переключения приходит в категории **State**
> (`ACTIVE_NODE_CHANGED` / `NODE_ALREADY_ACTIVE`), а провал — как `VPN_ERROR` в
> категории **Lifecycle**. Если включить только State, ждущий сценарий не
> получит `VPN_ERROR` на ошибке и уйдёт в timeout вместо ветки ошибки.
> (App Settings → Automation → Outbound events.)

**`SWITCH_NODE` на уже активную ноду** не рвёт соединения и не делает re-select
(это была бы лишняя нагрузка), но всё равно шлёт `NODE_ALREADY_ACTIVE` —
поэтому wait-сценарий получает детерминированный ответ, а не уходит в timeout.
Если ждать только `ACTIVE_NODE_CHANGED`, повторная команда той же ноды повиснет
до таймаута — добавляйте `NODE_ALREADY_ACTIVE` в Wait Event.

---

## Безопасность

- **Default OFF.** Без мастер-toggle receiver disabled — никакая app не может
  слать команды. **Это единственный барьер приёма.** Когда toggle ON, команды
  принимаются от любого приложения на устройстве.
- **Per-app пропуска нет** ([спека](spec/tasks/157-automation-drop-require-permission.md)). Прежняя галка «Требовать пропуск» удалена:
  `checkCallingPermission` в broadcast-`onReceive` недетерминирован (broadcast
  не несёт caller-identity), поэтому никакой реальной защиты не давал. Если
  нужна модель «только доверенным приложениям» — это отдельная задача
  (shared-secret токен / UID-allowlist на Android 14+).
- **События не содержат секретов** подписок / config — только лейблы (теги,
  имена групп, статус); outgoing-broadcast открыт всем подписчикам.
- **Логи.** В App Settings → Diagnostics → log filter `automation` видны строки
  `[automation] action <name> → ok / ERROR …` (обработанные команды) и
  `[automation] emit <event> …` (исходящие события). Сам факт приёма broadcast'а
  (включая прямые `START_VPN` / `STOP_VPN` / `TOGGLE_VPN`, которые вообще не доходят
  до Dart) пишется только в logcat под тегом `LxBoxIntent`:
  `adb logcat -s LxBoxIntent`.

---

## Рецепты Tasker

### 1. Auto-disable VPN на домашнем Wi-Fi
- Profile: Wi-Fi connected = `MyHomeWiFi`
- Task: Send Intent `com.leadaxe.lxbox.STOP_VPN` (Broadcast)

### 2. Auto-enable на любом другом Wi-Fi
- Profile: Wi-Fi connected = NOT `MyHomeWiFi`
- Task: Send Intent `com.leadaxe.lxbox.START_VPN`

### 3. Switch на Russia-node при запуске банка (с подтверждением)
- Profile: App launched = `ru.bank.app`
- Task:
  1. Send Intent `SWITCH_NODE` extra `tag=🇷🇺Россия`
  2. Wait Event `ACTIVE_NODE_CHANGED` (new_tag ~ `🇷🇺.*`) OR `VPN_ERROR`, timeout 10s
  3. If matched → Vibrate(50); else → Notify error

### 4. Уведомление при падении подписки
- Profile: Event Received `com.leadaxe.lxbox.event.SUB_REFRESH_FAILED`
- Task: Notify «📡 Sub %sub_id failed: %error»

### 5. Periodic mass-ping каждые 30 минут
- Profile: Time = every 30 min
- Task: Send Intent `URLTEST_GROUP` extra `group=vpn-1`

### 6. Auto reset-network при высоком ping
- Profile: Variable `%CURR_PING > 1000` (set externally)
- Task: Send Intent `RESET_NETWORK`

### 6a. Встряхивание — перепроверить все Направления (MacroDroid)
- Trigger: Shake Device; Action: Send Intent `URLTEST_ALL`

### 7. Notification на часы при падении VPN
- Profile: Event Received `com.leadaxe.lxbox.event.VPN_ERROR`
- Task: Notify Wear «❌ VPN: %code — %message»

---

## ИИ-ассистенты (AppFunctions)

На Android 16+ L×Box объявляет десять
[AppFunctions](https://developer.android.com/ai/appfunctions), которые
системный ассистент (например, Gemini) может вызывать от имени пользователя.
Зачем они, примеры фраз и ограничения — в пользовательском гайде
[ИИ-ассистент и ваша сеть](AI_ASSISTANT.ru.md); этот раздел — техническая
справка.

| Функция | Параметры | Результат |
|---------|-----------|-----------|
| `startVpn` | — | `VpnState`; ждёт до 15 с, пока туннель установится |
| `stopVpn` | — | `VpnState`; ждёт до 15 с |
| `getVpnStatus` | — | `VpnState` |
| `listExits` | `direction`, `query?` | `ExitList`: имена выходов Направления (до 200), `total`, `truncated` |
| `checkUrl` | `url`, `appPackage?` | `UrlCheckReport`: `outcome`, `failedStage`, `error`, `httpStatus`, `elapsedMs`, `route`, `findings`, `advice`; ждёт до 20 с |
| `checkExit` | `direction` | `ExitCheck`: `outcome`, `country`, `ip`, `exit`, `error` |
| `findApps` | `query` | до 10 `AppMatch`: `packageName`, `label` |
| `selectExit` | `direction`, `exit` | `ExitSelection`: `direction`, `exit`, `changed` |
| `getApiHelp` | — | `ApiResponse`: маршруты, доступные через `callApi` |
| `callApi` | `method`, `path`, `body?` | `ApiResponse`: `status`, `body` (JSON строкой) |

У `VpnState` одно поле, `status`: `stopped`, `starting`, `started` или
`stopping`. `direction` — тег Направления (`vpn-1`). Имена выходов отдаются
так, как их написал поставщик подписки.

Первые восемь функций исполняет нативный код, окно приложения им не нужно.
`getApiHelp` и `callApi` — шлюз к обработчикам
[Debug API](api/debug-api-reference.md), без HTTP-сервера и его токена; им
нужна Dart-часть приложения. Если её нет в памяти, L×Box пробует открыть своё
окно и ждёт до 10 с; при неудаче вызов возвращает «L×Box is not open. Open
the app and repeat.», и показывается уведомление.

**Белый список шлюза.** `callApi` пропускает только эти маршруты; остальные
отвечают `403`:

| Группа | Маршруты |
|--------|----------|
| Чтения | `GET` для `/state`, `/rules`, `/directions`, `/subs`, `/folders`, `/pool`, `/assistant/*`, части `/settings` |
| Проверки | `/assistant/check-url`, `/assistant/check-exit`, `/action/check-config`, `/action/urltest*`, пробы цепочек и папок |
| VPN и выбор | `/action/start-vpn-headless`, `stop-vpn`, `reconnect`, `reload-vpn`, `reset-network`, `switch-node`, `set-group`, `/assistant/exit` |
| Изменения | запись в `/rules`, `/directions`; `PATCH /subs/{id}`, обновление подписок, пересборка конфига, часть `PUT /settings`, `/assistant/connection` |

Закрыто: `/config`, `/backup`, `/files`, `/logs`, `/diag`, `/nodes`,
`/mixins`, `/settings/vars`, `/settings/vpn_mode`, настройки DNS, чтение
цепочек, создание и удаление источников, смена URL подписки, любой запрос с
`reveal` или `warnings`. Адреса серверов в текстах ошибок маскируются. Точный список возвращает `getApiHelp`.

**Как включить.** App Settings → Automation → AI assistants, раздел виден
только на Android 16+:

- **AI assistant control** — все функции. По умолчанию выключен. Пока он
  выключен, функции помечены для системы как отключённые, а каждый вызов
  завершается `AppFunctionDisabledException`.
- **Let assistants change settings** — группа «Изменения» шлюза. По
  умолчанию выключен; действует, только пока включён первый тумблер. Пока он
  выключен, изменение отвечает `403` с текстом, где назван тумблер.

Обе настройки хранятся вместе с остальными настройками автоматизации и едут
в LX Backup.

**Ошибки.** `startVpn` приложение не открывает:

- разрешение на VPN ещё не выдано (режим TUN) —
  `AppFunctionPermissionRequiredException` «VPN permission is not granted.
  Open L×Box and connect once.»;
- конфигурация не сохранена — `AppFunctionElementNotFoundException`
  «No configuration. Open L×Box and add a server.»

При выключенном VPN `checkUrl` и `checkExit` возвращают `outcome = vpn_off`,
а `selectExit` завершается `AppFunctionNotSupportedException`.

**Проверка через adb** (в системе должна быть shell-команда —
`adb shell cmd app_function help` печатает список; в образе эмулятора
Android 16 она есть с API 36.1, в образе 36.0 сервис есть, а команды нет):

```sh
adb shell cmd app_function list-app-functions --package com.leadaxe.lxbox
adb shell cmd app_function execute-app-function --package com.leadaxe.lxbox \
  --function 'com.leadaxe.lxbox.appfunctions.LxBoxAppFunctions#getVpnStatus' \
  --parameters '{}'
```

Остальные функции вызываются так же. Идентификатор функции берите из вывода
`list-app-functions`, если он отличается.

---

## Troubleshooting

| Симптом | Причина | Решение |
|---|---|---|
| Команда не доходит | Мастер-toggle OFF | Включить в App Settings → Automation |
| Тоже, но toggle ON | Неверный action / target не Broadcast Receiver / опечатка в `com.leadaxe.lxbox.…` | Сверить со списком команд; факт приёма — в logcat `adb logcat -s LxBoxIntent` (строка `received <action>`); результат команд — log filter `automation` |
| **Событие не приходит** (напр. `ACTIVE_NODE_CHANGED` не ловится) | **Категория события OFF** — проверять первым | Включить нужную категорию (для `ACTIVE_NODE_CHANGED` / `NODE_ALREADY_ACTIVE` — **State**) в App Settings → Automation → Outbound events. Пока категория выключена, событие не эмитится вовсе |
| Событие приходит, но переменные (`%new_tag` и пр.) пустые | Экстры не объявлены в Tasker | В `Event → System → Intent Received` вручную добавить имена переменных-экстр (см. ниже) — Tasker не подхватывает их автоматически |
| `SWITCH_NODE` не выбирает ноду | tag не существует / typo | Проверить log filter `automation` |
| В плагине «Custom…» вместо списка нод/групп — поле ввода | Кеш пуст (L×Box не открывался после установки/смены подписки) | Открыть L×Box, зайти в группу (список закешируется), переоткрыть плагин |
| L×Box не виден в списке плагинов host'а | Host без plugin-блока (напр. бесплатный Automate) | Использовать MacroDroid (бесплатно) или raw `am broadcast` |
| `START_VPN` не работает первый раз | VPN consent не давали | Один раз нажать Connect в app |
| На MIUI / ColorOS receiver мёртв | OEM auto-start restriction | Добавить L×Box в «Автозапуск» системных настроек |

> **Объявление экстр в Tasker.** Событие несёт данные в intent-экстрах, но
> Tasker не создаёт из них переменные сам — имена нужно прописать вручную в
> `Event → System → Intent Received` (фильтр action — полное имя события, напр.
> `com.leadaxe.lxbox.event.ACTIVE_NODE_CHANGED`), после чего они доступны как
> `%new_tag` и т.д. Ключи по событиям:
> - `ACTIVE_NODE_CHANGED` — `old_tag`, `new_tag`, `group`, `reason`;
> - `NODE_ALREADY_ACTIVE` — `tag`, `group`;
> - `ACTIVE_GROUP_CHANGED` — `old_group`, `new_group`, `reason`.
>
> `old_tag` пуст на **первом** переключении после старта приложения (предыдущей
> ноды ещё нет — экстра не кладётся); `new_tag` / `group` / `reason` заполнены
> всегда. Это норма, не баг. При `reason=urltest` `old_tag` заполнен всегда.
>
> **Ждёте подтверждения команды `SWITCH_NODE`?** Фильтруйте ещё и по
> `reason=user`: событие с `reason=urltest` приходит и без команды, когда
> автогруппа сама переходит на другой узел.

---

## Ссылки

- [Спека Public Intent API](spec/tasks/047F-public-intent-api/spec.md)
- [Android BroadcastReceiver guide](https://developer.android.com/develop/background-work/background-tasks/broadcasts)
- [Tasker — Send Intent](https://tasker.joaoapps.com/userguide/en/help/ah_send_intent.html)
- [Locale plugin API (twofortyfouram)](https://github.com/twofortyfouram/android-plugin-api-for-locale) — стандарт plugin-способа (FIRE_SETTING / QUERY_CONDITION)
