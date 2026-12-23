# 027 — Auto-обновление подписок

| Поле | Значение |
|------|----------|
| Статус | **Реализовано и в продакшене** (2026-04-18) |
| Дата | 2026-04-18 |
| Зависимости | [`026 parser v2`](../026F-parser-v2/spec.md) (заменил v1 — см. [`../../tasks/057-subscription-parser-v1-superseded/`](../../tasks/057-subscription-parser-v1-superseded/)) |

## Прогресс

| Блок | Статус |
|------|--------|
| Модель: `UpdateStatus`, `lastUpdateAttempt`, `lastUpdateStatus`, `consecutiveFails` | ✅ |
| `SubscriptionController.refreshEntry` + записи статуса + crash-safe init-sweep | ✅ |
| Dedup guard внутри `_fetchEntryByRef` (проверка inProgress) | ✅ |
| `AutoUpdater` (6 триггеров, gating, fail-cap) | ✅ |
| UI: interval/ago/fails в строках подписок + блок "Subscription" в detail | ✅ |
| Wiring: `HomeScreen.initState` создаёт AutoUpdater, зовёт `start()` после `_subController.init()` | ✅ |
| Wiring: `HomeController._handleStatusEvent` дёргает `onVpnConnected`/`onVpnStopped` на tunnel transitions | ✅ |
| Manual refresh ("Update all" на Servers) через `AutoUpdater.maybeUpdateAll(manual, force:true)` | ✅ |
| Per-entry refresh: `SubscriptionController.updateAt` делает `autoUpdater.resetFailCount` + прямой fetch (inProgress guard) | ✅ |
| Ручной «Update all» параллельно: без паузы, 10 загрузок всего, 4 с хоста (2026-12-03, жалоба 4PDA) | ✅ |

---

## Цель и рамки

Sing-box клиент потребляет URL-подписки, список узлов устаревает. Нужен фоновый механизм обновления без ввода пользователя, **не нарушающий главную инвариант подписок: никогда не спамить провайдеру**. Любой fetch должен быть оправданным, любой цикл должен иметь cap, любая гонка должна быть dedup'нута.

**Не в скопе:**
- ETag / If-Modified-Since кэширование на HTTP-уровне (делается на `http_cache.dart` отдельно).
- ~~Background fetch когда app убит~~ — снято 11.12.2026, см. «Фоновый проход при закрытом окне».
- Per-subscription override триггеров (например «этот только manual»).
- Exponential backoff (fail-cap уже достаточно для защиты).

---

## Триггеры (§026-compat)

| # | Имя | Когда | Задержка после события | Force? |
|---|-----|-------|------------------------|--------|
| 1 | `appStart` | `SubscriptionController.init()` завершился | сразу | ❌ |
| 2 | `vpnConnected` | Туннель перешёл в `connected` | **+2 мин** (даём сессии устояться) | ❌ |
| 3 | `periodic` | Таймер | **раз в 1 час** | ❌ |
| 4 | `vpnStopped` | Туннель ушёл из `connected` | сразу | ❌ |
| 5 | `manual` | Юзер нажал ⟳ на Servers / Detail | сразу | ✅ |
| 6 | `resumed` | App вернулся из фона (`AppLifecycleState.resumed`) | сразу | ❌ |

Все триггеры ведут в единый метод `AutoUpdater.maybeUpdateAll(trigger, {force})` — решает **одна функция** `_shouldUpdate`, логика not duplicated.

**§291 — `resumed` vs background-fetch.** `periodic` (#3) тикает только пока процесс жив; при свёрнутом app с выключенным VPN Android со временем замораживает процесс — таймер засыпает, и к вечеру подписки «обновлены 14ч назад». `resumed` закрывает ровно этот случай: возврат из фона — бесплатный по батарее момент (UI уже на переднем плане) досмотреть, не пора ли обновить. Не force — проходит `auto_update_subs` и весь `_shouldUpdate`-гейт (min-retry/interval/fail-cap), нагрузки на провайдера сверх остальных не-manual триггеров нет. Полноценный **background-fetch выгруженного app** (WorkManager) остаётся вне скопа — это отдельная бОльшая задача (см. ниже).

---

## Фоновый проход при закрытом окне (спека 11.12.2026, код — после починки негодного узла)

**Решение владельца, 11.12.2026.** На предложение «раз в час лёгкая проверка
без запуска интерфейса: вышел ли у чего-нибудь срок; само обновление — в
процессе окна без окна на экране и только когда срок вышел; в процесс VPN
ничего не переносим; подписки и наборы правил» — «да, согласен, пиши спеку и
реализуй». Перед этим возражение: «мы же не можем втихаря запустить процесс,
который ui, а тащить эту логику в bg — это есть ресурсы» — снято тем, что
процесс окна Android поднимает без окна, а тяжёлая часть идёт только по сроку.

**Отмена прежних решений.** (1) Строка «Не в скопе: background fetch когда app
убит» выше. (2) [366](../366-rule-set-auto-update.md) §2: «фоновый таймер — нет,
ежечасный будильник стоит батареи» и §3 «только на переднем плане, раз за
сессию». Новый довод: будильник общий с подписками, без истёкшего срока он не
запускает даже движок; набор правил качается по своему сроку (обычно раз в 7
дней) условным GET.

**Запись конфига (решение владельца, 11.12.2026).** Проверки ядром перед
записью нет: «зачем на рабочем конфиге тест. Если оно не поднялось —
остановить и все». Проход пишет конфиг так же, как окно; ядро, не принявшее
его при перезапуске или старте с плитки, останавливает VPN с причиной в
уведомлении и плашкой при открытии окна (12bb53fd8). Выключение негодного
сервера — только по Start (решение 20.09).

### Было → стало

| | Было | Стало |
|---|---|---|
| Окно закрыто, VPN работает сутки | ни подписки, ни наборы правил не обновляются | подписка обновляется по своему Update interval, набор правил — по Check for updates |
| Будильник | нет | раз в час при наличии сети; без истёкшего срока — доли секунды, движок не стартует |
| Во время обновления | — | ничего не видно: без уведомления и звука |
| Применение | — | конфиг пересобран и записан; следующий Start (в том числе плиткой) идёт на нём. Работающий VPN перезагружается только если пользователь выбрал Rebuild and reload core у подписки или Auto-restart VPN on settings change — как сейчас из окна |
| Открытие окна после фонового обновления | — | синяя плашка `Subscriptions updated: N servers` / `Rule sets updated` / обе (тексты 801, новых нет) |
| Переключатель Auto-update subscriptions | работает только при открытом окне | выключен — будильник снят, фоновой работы нет |

### Устройство

1. **Планировщик — `JobScheduler`, без WorkManager.** В манифесте у каждого
   компонента обязателен явный `android:process` (проверка в
   `app/build.gradle.kts`); компоненты WorkManager его не несут, и новая
   зависимость не нужна. `BackgroundUpdateJobService`
   (`android:process=":ui"`, `android.permission.BIND_JOB_SERVICE`,
   `exported=false`), периодическая задача 1 ч с допуском, `NETWORK_TYPE_ANY`,
   `setPersisted(true)` (`RECEIVE_BOOT_COMPLETED` уже объявлен). Ставится при
   каждом открытии окна и при включении переключателя (идемпотентно,
   `schedule` с тем же id), снимается при выключении.
2. **Лёгкая проверка без движка.** Правило «пора ли» живёт только в Dart.
   После каждого прохода (окна и фона), изменения подписок, их интервалов,
   правил с наборами и переключателя Dart пишет одно число — ближайший срок
   `next_due_at_ms` (минимум по включённым к обновлению подпискам: успех +
   интервал, не раньше попытка + 15 мин, без подписок с ≥ 5 неудачами; по
   наборам правил: проверка + Check for updates, после фоновой неудачи — не
   раньше чем через сутки) — в файл `bg_update.properties` (`filesDir`; не
   настройки: запись туда сдвигала бы mtime настроек и попадала в бэкап).
   Ставит окно при каждом уходе в фон и проход в конце. Задача:
   `now < next_due_at_ms` → конец; окно живо (свёрнуто) → окно делает свой
   проход подписок (`periodic`) и наборов правил (фоновый вход, реакция окна);
   конфиг от другой версии приложения (окно после обновления ещё не
   открывали, миграции не прошли) → конец; иначе — проход без окна. Процесс,
   поднятый ради задачи, после неё завершается тем же путём, что после
   закрытия окна; прогрев `:bg` перенесён из старта процесса окна в
   `MainActivity.onCreate`, чтобы будильник не будил процесс с ядром.
3. **Проход — Flutter-движок без Activity** в том же процессе `:ui`, точка
   входа `backgroundUpdateMain` (`@pragma('vm:entry-point')`). Инициализация —
   подмножество `main()` в том же порядке (VersionInfo, реестр контракта,
   секции-мапперы, журнал, `WorkspaceStore.recover` — доведённая загрузка
   слота оставляется окну, `SubscriptionIdentity`). `VpnPlugin` в движок
   прохода **не** ставится: плагин один на процесс и выдал бы себя `:bg` за
   окно. На канале `methods` движка — заглушка с одним `getFilesDir`; для
   записи конфига нужен отдельный тонкий канал к `:bg` (запись, проверка
   ядром, перезагрузка, состояние туннеля) — шаг воронки. Шаги:
   подписки (`UpdateTrigger.background`, все гейты автоматических триггеров)
   → наборы правил (отдельный вход прохода, мимо флагов «на экране» и «раз за
   сессию»; сами флаги окна не трогает) → если что-то изменилось — сборка и
   запись конфига, как у окна; перезапуск — только по выбору пользователя
   (Rebuild and reload core у подписки или Auto-restart VPN; для наборов
   правил — только второе) → отметка для плашки → новый
   `next_due_at_ms` → движок закрыт, `jobFinished`.
4. **Один писатель.** Окно и проход — два изолята со своим кэшем
   `SettingsStorage` над одними файлами. Правила: при живом окне проход не
   стартует; окно, открытое во время прохода, до первого чтения хранилища
   (до `WorkspaceStore.recover` в `main`) просит проход остановиться и ждёт
   его конца через канал `:ui` (флаг в памяти процесса). Проход
   останавливается так же, как при смене Workspaces (`AutoUpdater.halt`,
   ≈ ¼ с между подписками), дописывает начатую запись и выходит.
5. **Лимит времени задачи.** `onStopJob` = тот же `halt`; проход
   рассчитан на 9 минут и дочитывает остаток на следующем запуске (срок
   оставшихся подписок уже истёк). Пауза 10 с ± 2 с между подписками
   сохраняется.
6. **Предел неудач в фоне.** Счётчик в памяти каждого фонового запуска
   начинается с нуля, поэтому в фоне решает сохранённый
   `consecutiveFails`: при ≥ 5 подписка в фоне не запрашивается, пока окно
   не обновит её успешно или пользователь не нажмёт ⟳. Окно ведёт себя как
   раньше.
7. **Плашка.** Отметка в том же файле (подписки: число серверов или нет;
   наборы правил: да/нет). Окно снимает её в `main()` до первого чтения
   хранилища (наборы правил → конфиг грязный, тихо) и показывает синюю
   плашку после бутстрапа главного экрана: первое «подключено» при открытии
   окна на работающем VPN плашку гасит. Start гасит её, как сейчас. Если фон
   перезагрузил VPN — отметки нет, как у окна.

### Состояние на 11.12.2026

Реализовано, будильник включён (`kBackgroundUpdateEnabled`). Запись конфига —
через канал будильника (`saveConfig`, `tunnelUp`, `reloadVpn`): тот же
`ConfigFile.write` + `configSaved`, что у окна; перезапуск — только если
текст конфига изменился, человек выбрал перезапуск и туннель поднят.
Отладочного запуска нет: на эмуляторе — подписка с Update interval 1 h,
закрыть окно, через час `cmd jobscheduler run -f com.leadaxe.lxbox 7801`.

### Не делаем

- Уведомление на время прохода (husi показывает) — нет: итог виден плашкой.
- Перенос разбора или сборки в `:bg`, Kotlin-копия правила «пора ли».
- Открытие окна по расписанию (Android 10+ запрещает старт Activity из фона).

### Границы

Сроки — «обычно в пределах часа после истечения»: Doze переносит задачи в
окна обслуживания, прошивки Xiaomi/Huawei/Oppo могут откладывать или не
запускать их вовсе; тогда обновление пройдёт при открытии окна, как раньше.

### Проверка (эмулятор, через сессию-проверяющего)

`adb shell cmd jobscheduler run -f com.leadaxe.lxbox <id>`; случаи: окно
закрыто + VPN включён / выключен; срок не истёк (движок не стартует — журнал);
подписка с негодным сервером и перезапуском (VPN остановлен, причина в уведомлении и плашкой); выбран reload и не
выбран; окно открыли посреди прохода (данные не потеряны, плашка); выключили
переключатель (задачи нет в `dumpsys jobscheduler`); перезагрузка устройства
(задача на месте).

### Документы

Руководство EN+RU (абзац «When subscriptions and rule sets update» →
новое поведение), README EN+RU, функция
[auto-update](../../features/001-SUBSCRIPTIONS/FUNCTIONS/auto-update.md)
(граница «нет обновления выгруженного приложения», новый триггер), спека 366,
`ARCHITECTURE.md` (задача в `:ui` без окна), `AUTOMATION.md` — команда
«обновить подписки» без окна сейчас пропускается; ей можно отдавать тот же
проход (отдельно, по решению).

---

## Gates (всё, что ограничивает HTTP)

| Gate | Значение | Переживает рестарт? | Что защищает |
|------|----------|---------------------|---------------|
| **`auto_update_subs` global toggle** | `true` default, stored в `SettingsStorage.vars['auto_update_subs']` | ✅ JSON | **Выключает все автоматические триггеры (appStart/vpnConnected/periodic/vpnStopped/resumed).** Manual (⟳) и `force=true` флаг обходят. Тоггл дублируется в двух местах UI: App Settings → Subscriptions и PopupMenu в `SubscriptionsScreen` (три точки справа-сверху). |
| `updateIntervalHours` | 24ч default, override из `profile-update-interval` header или UI | ✅ JSON | Основной «пора ли»: `now - lastUpdated >= interval`. |
| `minRetryInterval` | 15 мин | ✅ JSON (через `lastUpdateAttempt`) | Не дёргать ту же подписку чаще раз в 15 мин. Спасает при fail-шторме на каждом триггере. |
| `maxFailsPerSession` | 5 | ❌ (in-memory) | После 5 фейлов подряд подписка заморожена **до рестарта app**. Спек-решение: не переживать рестарт, чтобы юзер с «поправленной подпиской» не ждал сброса. |
| `perSubscriptionDelay` | 10 сек ± 2 сек jitter | n/a | Между подписками внутри прохода **автотриггера**. Не нагружает провайдеров. Ручной проход (`manual`) паузы не делает — см. ниже. |
| `manualMaxParallel` / `manualMaxPerHost` | 10 / 4 | n/a | Только ручной проход (`manual`): одновременно не больше 10 загрузок всего и не больше 4 с одного хоста (host из URL без порта и пути, в нижнем регистре). Решение владельца 2026-12-03. |
| `_running` flag | — | n/a | `maybeUpdateAll` не запускается параллельно сам в себе. |
| `_inFlight` Set | URL-level | n/a | Внутри одного прохода дедуп по URL (на случай если один URL в двух entries). |
| `lastUpdateStatus == inProgress` guard | per-entry | ✅ JSON | **`_fetchEntryByRef` возвращается сразу, если попытка уже в процессе.** Закрывает: ручная кнопка ⟳ нажата 2 раза подряд; триггер + manual совпали в миллисекунде. |

### Global toggle: UI контракт

- **App Settings → Subscriptions → "Auto-update subscriptions"** (`SwitchListTile`) — primary surface.
- **SubscriptionsScreen → три точки справа-сверху → "Auto-update subscriptions"** (`CheckedPopupMenuItem`) — быстрый доступ с экрана серверов.
- Оба читают/пишут **один ключ** `SettingsStorage.vars['auto_update_subs']`. Рассинхронизация UI после изменения в одном месте — acceptable: второй экран подхватит значение на следующем `initState` / при переоткрытии (тонкая согласованность).
- Manual-обновление (⟳ на Servers / Detail / тап по конкретной подписке) **не зависит** от флага — юзер явно попросил, не наше дело гейтить.
- Семантика "выключил тоггл → ничего не ломается": просто `AutoUpdater.maybeUpdateAll(trigger != manual, force=false)` ранним return'ом скипает проход. `updateIntervalHours` всё равно растёт, на UI можно будет показать "stale" бейдж (отложено).

**Почему `lastUpdateAttempt` надо персистить:** иначе юзер рестартует app 10 раз за час — каждый раз appStart триггер видит "lastUpdated час назад, interval 24h → пора" и дёргает HTTP. С персистом: `now - lastUpdateAttempt < 15min → skip`.

### Запасной путь через собственный прокси (режим Proxy, 23.12.2026)

**Проблема.** В режиме Proxy туннеля нет, запрос приложения идёт мимо VPN. Если
оператор закрыл прямой путь к серверу подписки, она не обновлялась, хотя
подключение работает.

**Решение владельца, 23.12.2026** — «согласен»: сначала напрямую, как раньше;
только при неудаче — одна попытка через свой прокси, и только пока подключение
включено. Названные последствия: провайдер подписки при ней видит адрес
VPN-сервера; неудачное обновление дольше на одну попытку (до 9 с сверх ~31 с).
Не делаем: запасной путь при выключенном подключении, переключатель в
настройках, изменения в режимах с туннелем.

**Как устроено.** Всё внутри `fetchRaw` (`sources.dart`) — общего пути ручного,
фонового (и без окна) обновления, добавления, смены источника, ссылки в папку и
«Re-fetch live».

- Условие — ни одна из трёх прямых попыток не получила ответа HTTP, последняя
  ошибка сетевая: таймаут, соединение, DNS, TLS.
- Адрес, порт, логин и пароль прокси — готовый механизм статистики
  (`resolveUsagePath`): конфиг работающего ядра, затем файл конфига, затем
  настройки. Есть `tun` — запасной попытки нет.
- Прокси только SOCKS — попытки нет: HTTP-клиент Dart его не умеет.
- Заголовки те же, проверка сертификата та же. Поиск пути и запрос вместе — не
  дольше таймаута одной попытки.
- Не удалось и так — наружу уходит прямая ошибка.

Журнал: `Direct fetch failed for <хост>: <ошибка> — trying through the app's own
proxy (<адрес:порт>)`, затем `Fetch through the app's own proxy succeeded for
<хост>` или `Fetch through the app's own proxy failed for <хост>: <ошибка>`.

Проверка: `test/subscription/own_proxy_fallback_test.dart`; на эмуляторе
23.12.2026 — удача, неудача, окно закрыто, режимы с туннелем, сертификат.
Документы: CHANGELOG, `001-SUBSCRIPTIONS` (FEATURE, fetch-cache-offline),
ARCHITECTURE.

### Crash-safe init sweep

Если app убит во время fetch'а, на диске `lastUpdateStatus=inProgress` → guard в `_fetchEntryByRef` залочит подписку навсегда. Решение: `SubscriptionController.init()` проходит по всем подпискам и конвертит `inProgress → failed` (с сохранением `lastUpdateAttempt`, чтобы `minRetryInterval` продолжал работать).

---

## Состояние подписки

Поля на `SubscriptionServers` (persist в server_lists JSON):

```dart
final DateTime? lastUpdated;         // успешный fetch (nodes валидны)
final DateTime? lastUpdateAttempt;   // любая попытка (ok|failed|inProgress)
final UpdateStatus lastUpdateStatus; // { never, ok, failed, inProgress }
final int updateIntervalHours;       // 24 default; override из profile header
final int consecutiveFails;          // подряд фейлов; сбрасывается в 0 на ok
```

**Invariants:**
- `lastUpdated` меняется **только** на успех. Фейл не трогает последний валидный timestamp.
- `lastUpdateAttempt >= lastUpdated` всегда (fail после success двигает только attempt).
- `lastUpdateStatus == ok` ⟹ `lastUpdated != null`.
- `consecutiveFails == 0` после любого успеха, даже первого.
- `nodes` не очищается при fail — держим последний валидный список.

`consecutiveFails` **не используется** для фризинга (это задача `AutoUpdater._failCounts`, memory-only, reset на рестарт). Оно только для UI: показать юзеру «(3 fails)» в строке подписки.

---

## Поток `maybeUpdateAll`

```
maybeUpdateAll(trigger, force):
  if _running: debug-log, return
  _running = true
  try:
    candidates = [e for e in entries if _shouldUpdate(e, force)]
    if empty: debug-log, return
    for i, entry in candidates:
      if _inFlight has url: continue
      _inFlight.add(url)
      try:
        refreshEntry(entry, trigger)
        if result.ok: _failCounts[url] = 0
        else:         _failCounts[url] += 1
      except e:
        _failCounts[url] += 1
      finally:
        _inFlight.remove(url)
      if i < last: sleep(10s ± 2s jitter)
  finally:
    _running = false
```

**Ручной проход (`trigger == manual`) — параллельный** (решение владельца 2026-12-03; жалоба 4PDA: 10 подписок по ~2 с загрузки и 10 с паузы между ними — около двух минут). Касается кнопки «Update all» на Servers, а также путей, которые идут как `manual`: первый проход после восстановления бэкапа (`start(forceFirstPass)`) и Debug API `refresh-subs`. Автотриггеры (appStart, vpnConnected, periodic, vpnStopped, resumed) не меняются: по одной, с паузой 10 с ± 2 с.

- **Загрузки** стартуют сразу, без `perSubscriptionDelay`, через одну очередь с двумя лимитами: не больше 10 одновременно всего и не больше 4 с одного хоста. Освободившийся слот берёт первая в очереди загрузка, чей хост не упёрся в лимит: десяток подписок одного провайдера не держит общие слоты, пока подписки других хостов ждут.
- **Один URL — одна загрузка** (§603): ответ первой записи отдаётся остальным записям того же URL; неудача — остальные записи этого URL пропускаются. Файловые подписки в сеть не ходят, разбирают свой снапшот.
- **Применение — по одной, в порядке подписок**, а не в порядке прихода ответов: префиксы тегов, бюджет узлов и запись источников зависят от соседних записей, итог не должен зависеть от скорости хостов.
- **§515 halt**: загрузки из очереди после halt не стартуют, перед каждой записью проход проверяет флаг и выходит; ни одна запись после halt не применяется, реакция не вызывается. Барьер поколения в `_persist` остаётся второй линией.
- **Реакция** `onUpdateAction` (§323/§331) — один раз в конце прохода, для любого триггера. Внутри прохода `refreshEntry` её не вызывает (раньше ручной проход вызывал её на каждой подписке и ещё раз в конце).
- **Строка подписки** показывает «загрузка» с момента, когда её запрос ушёл в сеть; если запись так и не применилась (halt, ответ не понадобился), прежний статус возвращается.
- `_inFlight`, счётчики неудач (`_failCounts`) и `minRetryInterval` работают как раньше.

Каждый `refreshEntry` внутри:
1. Guard: `lastUpdateStatus == inProgress` → return (dedup).
2. Mark `inProgress` + persist (crash-safe: даже если процесс убит, следующий fetch будет через 15 мин).
3. `parseFromSource` → HTTP + parse + cache.
4. Success: `copyWith(lastUpdated=now, status=ok, consecutiveFails=0, nodes=...)` + persist.
5. Fail: `copyWith(status=failed, consecutiveFails++)` + persist (nodes/lastUpdated не трогаем).

---

## `_shouldUpdate` решение

```dart
bool _shouldUpdate(entry, force):
  if list not SubscriptionServers: false
  if !list.enabled: false
  if !force && _failCounts[url] >= 5: false   // frozen this session
  if force: true
  if list.updateIntervalHours <= 0: false     // §129 — "Don't auto-update"
  if lastUpdateAttempt != null && now - lastUpdateAttempt < 15min: false
  if lastUpdated == null: true                // never succeeded
  return now - lastUpdated >= interval
```

**§129 — три уровня интервала.** `-1` = «Don't auto-update» (никогда, серверный
`profile-update-interval` **игнорируется**); `0` = «Never (respect server)» (сами
не по расписанию, но серверный заголовок **принимаем** → станет реальным числом);
`>0` = раз в N часов. `_shouldUpdate` пропускает `interval ≤ 0` на авто-триггерах
(ручной force — всегда). Fetch-логика: `interval < 0` не берёт серверный заголовок.
Файловые подписки ([[129-file-subscription]]) создаются с `-1`. См. picker в
Subscription detail → Settings.

Отметить: `force=true` пропускает fail-cap и min-retry, но **не** пропускает `enabled` и type-check.

---

## Manual refresh

Два разных пути, по назначению:

**Per-entry ⟳** (на строке подписки / на detail-экране) → `SubscriptionController.updateAt(index)`:
1. `autoUpdater.resetFailCount(url)` — "размораживаем" подписку если она была в session-cap'е.
2. `_fetchEntry(index, trigger: UpdateTrigger.manual)` — прямой fetch через `_fetchEntryByRef`.
3. `inProgress` guard защищает от двойных кликов.

Не роутим через `maybeUpdateAll(manual)` потому что per-entry ⟳ по смыслу — "обнови ЭТУ подписку", не всю пачку. Паузы здесь нет.

**Global "Update all"** (кнопка на Servers screen) → `_updateAll`:
1. `autoUpdater.resetAllFailCounts()` — снимаем session-cap со всех.
2. `autoUpdater.maybeUpdateAll(UpdateTrigger.manual, force: true)` — батч-fetch с `_running` dedup; загрузки параллельно (10 всего, 4 с хоста, без паузы), применение по одной — см. «Поток `maybeUpdateAll`».
3. `subController.generateConfig()` — локальная сборка.
4. `homeController.saveParsedConfig(config)` — запись в tunnel (триггерит `configStaleSinceStart` warning если tunnelUp).

---

## Интеграция

### `HomeScreen.initState`

```dart
_subController = SubscriptionController();
_autoUpdater = AutoUpdater(_subController);
_subController.bindAutoUpdater(_autoUpdater);  // для per-entry resetFailCount
_controller = HomeController(autoUpdater: _autoUpdater);

// порядок критичен: AutoUpdater итерирует entries, сначала грузим с диска
unawaited(_initSubsAndAutoUpdate());  // = await sub.init() → autoUpdater.start()
```

`AutoUpdater.start()` делает сразу два дела: взводит periodic-таймер на 1 час и сразу запускает `maybeUpdateAll(appStart)` — триггер #1.

### `HomeController._handleStatusEvent`

```dart
if (tunnel == TunnelStatus.connected) {
  ...
  _autoUpdater?.onVpnConnected();               // триггер #2, +2 мин
} else if (disconnected || revoked) {
  ...
  if (prevTunnel == TunnelStatus.connected) {
    _autoUpdater?.onVpnStopped();               // триггер #4, сразу
  }
}
```

Проверка `prevTunnel == connected` нужна чтобы двойные события (revoked → disconnected) не приводили к двум `onVpnStopped`. `onVpnStopped` сам работает как no-op если туннель и не был up, но лог не стоит мусорить.

### `HomeScreen` rebuild

**Важно (решение §026-followup):** `_rebuildConfig()` зовёт `SubscriptionController.generateConfig()`, НЕ `updateAllAndGenerate()`. Пересборка config **никогда** не триггерит HTTP. За fetch отвечает только AutoUpdater + manual refresh.

---

## UI surface

### Строка подписки (Servers list)

```
[switch] My Provider                                    [⚙ 3]
         124 nodes · 🔄 24h · 🕐 3h ago · (2 fails)
```

Где:
- `🔄 24h` — `updateIntervalHours`, иконка `Icons.sync`.
- `🕐 3h ago` — `formatAgo(lastUpdated)`, иконка `Icons.schedule`. Если `lastUpdated==null` и status=`never` — показываем `never`.
- `(N fails)` — только если `consecutiveFails > 0`, красным.

### Detail screen — Settings tab

Внизу отдельный блок `Subscription`:
- **URL** — read-only, tap = copy to clipboard.
- **Update interval** — tap = picker `[1, 3, 6, 12, 24, 48, 72, 168]h`, persist через `entry.updateIntervalHours`.
- **Status row** — icon + label (`OK` / `Failed (N in a row)` / `Refreshing…` / `Never updated`), subtitle = `Last success: 3h ago · Last attempt: 5m ago · 124 nodes`.
- **Refresh now** кнопка — сейчас `updateAt(index)`, целевой — `autoUpdater.maybeUpdateAll(manual, force:true)`.

---

## Acceptance criteria

- [x] Подписка с `lastUpdated=6h ago`, `interval=24h` не fetch'ится на триггере periodic.
- [x] Подписка с `lastUpdated=null` fetch'ится на appStart.
- [x] Две подписки во время прохода автотриггера — между ними ≥ 8 сек (10 ± 2).
- [x] Ручной «Update all»: загрузки без паузы, одновременно ≤ 10 всего и ≤ 4 с хоста; halt посреди прохода — загрузки из очереди не стартуют, записей нет; реакция одна на проход (`test/subscription/auto_updater_pass_test.dart`).
- [x] Одновременный клик по ⟳ и срабатывание триггера не запускают 2 параллельных HTTP (guard inProgress).
- [x] 5 фейлов подряд → следующий автоматический триггер skip'ается, manual force=true проходит.
- [x] Рестарт app с подпиской `status=inProgress` на диске → статус сбрасывается в `failed`, fetch возможен через 15 мин.
- [x] Rebuild config (⟳ на home) не триггерит HTTP.
- [x] VPN connected → через 2 мин автотриггер fetch.
- [x] Periodic через 1 час работает (таймер взводится в `AutoUpdater.start`).
- [x] Per-entry manual ⟳ размораживает подписку из session-cap (`resetFailCount`).

---

## Open decisions (закрыты)

1. **Exponential backoff?** — Нет. Fail-cap=5 уже режет runaway; дополнительная сложность не окупается.
2. **Persist fail-count?** — Нет для cap (осознанный сброс на рестарт), да для UI (`consecutiveFails` отдельное поле).
3. **Period** — раз в час. Компромисс между актуальностью и тишиной.
4. **Two-minute delay after VPN connected** — оставляем; без неё fetch через только что поднятый туннель ломается (DNS cold, BPF правила не разлиты).
5. **Manual routing через AutoUpdater** — да (pending wiring), но текущий прямой путь работает и не спамит благодаря inProgress guard.

---

## Риски / не-цели

- **Background fetch при убитом app** — вне скопа; Android WorkManager потянет другой уровень сложности (permissions, battery optimizations). Если нужно — отдельная спека.
- **Дубликаты URL в разных entries** — обслуживаются через `_inFlight` per-URL внутри одного прохода; между проходами persist'ит уникально через entry.id, fail-count per-URL.
- **Race: `_failCounts[url]++` и `_failCounts[url]=0` в параллельных проходах** — невозможно, `_running` flag сериализует.

---

## Файлы

```
lib/services/subscription/auto_updater.dart       # новый, ~170 LOC
lib/controllers/subscription_controller.dart      # +refreshEntry, init sweep, inProgress guard, bindAutoUpdater, updateAt→resetFailCount
lib/models/server_list.dart                       # +UpdateStatus, lastUpdateAttempt, lastUpdateStatus, consecutiveFails
lib/screens/subscriptions_screen.dart             # subtitle с 🔄/🕐/(N fails), _updateAll через maybeUpdateAll(manual,force)
lib/screens/subscription_detail_screen.dart       # блок "Subscription" в Settings tab
lib/screens/home_screen.dart                      # construct AutoUpdater, start() после init, pass to SubscriptionsScreen
lib/controllers/home_controller.dart              # optional autoUpdater param, onVpnConnected/onVpnStopped на transitions
```
