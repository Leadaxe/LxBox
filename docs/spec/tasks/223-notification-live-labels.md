# §223 — Live-обновление лейблов уведомления при смене ноды (GitHub #20)

**Тип:** bug-fix (native / notification)
**Статус:** ✅ Реализовано
**Приоритет:** Medium (заметно каждому, кто переключает ноды при живом туннеле)
**Связано:** §123 (подтекст = тег активной ноды), §182 (кнопки Stop/Reconnect,
broadcast-паттерн), GitHub issue #20 (репорт с видео), частично #23

## Симптом (issue #20)

Подтекст foreground-уведомления («vpn-1: 🇫🇮 …») замораживается на ноде,
выбранной в момент старта туннеля. Переключение ноды без Stop/Start (selector
или URLTest-автовыбор) шторку не обновляет — она врёт до полного рестарта.

## Корень

Путь «Dart → native» для лейблов был написан наполовину:

- Dart честно шлёт свежие лейблы: `home_controller.applyGroup()` →
  `_pushNotificationLabels()` → `setNotificationTitle/Text` (§123) — на каждый
  groups-push, включая смену ноды.
- Native (`VpnPlugin` → `ConfigManager.setNotificationText`) строку **только
  кэшировал**. Единственный рендер с лейблами — `notification.show(...)` в
  `BoxService.startSingbox()` на connect. Re-render-пути не существовало.

## Решение (broadcast-паттерн, как §182)

1. **`BoxVpnService`**: новый `ACTION_UPDATE_NOTIFICATION` + companion-метод
   `updateNotification(context)` — шлёт package-scoped broadcast (как
   `stop()`/`reload()`).
2. **`VpnPlugin`** (`setNotificationTitle`/`setNotificationText`): после
   кэширования, **только если значение изменилось**, дёргает
   `BoxVpnService.updateNotification(context)`. Дедуп против лишних рендеров:
   `_pushNotificationLabels` шлёт оба лейбла на каждый groups-push, а меняется
   обычно один.
3. **`BoxService.receiver`**: обработчик `ACTION_UPDATE_NOTIFICATION` — рендер
   `notification.show(title, text.ifEmpty { "Connected" })` **строго при
   `status == Started`**. Тот же `show()`-путь, что и connect-рендер: builder
   в `ServiceNotification` переиспользуется, кнопки §182 навешаны один раз в
   `init` → не стекаются.

## Почему guard на Started обязателен

- **Starting**: держим «Starting…» — connect-рендер в `startSingbox()` сам
  подхватит закэшированные лейблы (Dart шлёт их ДО `startVPN()`).
- **Stopping/Stopped**: `show()` = `startForeground()` — после
  `notification.stop()` он воскресил бы шторку убитого туннеля. Вне жизни
  сервиса receiver вообще не зарегистрирован → broadcast — no-op.

## Что НЕ решает (границы)

- **URLTest-автопереключение без UI**: подтекст показывает НАЧАЛЬНУЮ ноду
  (снапшот на старте, см. Часть B). Если ядро потом само переключит ноду через
  URLTest, пока приложение не открыто, — подтекст не обновится (нет подписчика в
  фоне по энергомодели). Это осознанно вне скоупа задачи.
- Трафик-статистика в шторке (#22) — вне скоупа.

---

# Часть B — native-fallback лейбла при старте без UI (#23, частично)

## Проблема

Часть A перерисовывает шторку, но строку по-прежнему поставляет ТОЛЬКО Dart
(`_pushNotificationLabels`). При старте с **QS-плитки / launcher-shortcut**
сервис может подняться в свежем процессе БЕЗ Flutter-движка — лейблы прислать
некому, `ConfigManager.notificationText` пуст → шторка показывает `Connected`.

## Решение: один unary-pull через ~3 с после Started

«Потребитель, а не подписчик»: native сам ОДИН раз читает выбранную ноду через
уже существующий `BoxCommandClient.getGroups()` — это unary RPC поверх
`ensurePingClient()` (lifecycle-независимый клиент §209, без подписки). Новой
резидентной подписки НЕ появляется, энергомодель не трогаем.

Точка: `BoxService.startSingbox()`, сразу после создания `commandClient`
(тот же метод, где идёт connect-рендер). На `serviceScope` (отменяется в
onDestroy/stop → нет утечки и рендера мёртвой шторки):

```
serviceScope.launch {
    delay(NOTIFICATION_SNAPSHOT_DELAY_MS)   // ~3с — дать ядру устаканить selected
    if (status != Started) return           // stop/reload успел
    if (ConfigManager.notificationText.isNotEmpty()) return  // Dart уже прислал — UI есть
    val label = commandClient?.selectedNodeLabel(ConfigManager.load()) ?: return
    ConfigManager.setNotificationText(label)
    notification.show(notificationTitle, label)   // тот же show()-путь
}
```

### `BoxCommandClient.selectedNodeLabel(configRaw): String?`

Новый публичный хелпер. Повторяет логику выбора «главной» группы из
`home_controller.dart:807` (Dart `selectedGroup`):

1. `getGroups()` → список групп (selector'ы; unary через ensurePingClient).
2. Исключить `GLOBAL`.
3. Выбрать группу: `route.final` (если есть среди групп и валиден), иначе
   первую. `route.final` парсим из `configRaw` через `org.json` (как Dart
   `RouteConfig.finalTag`: `root.route.final`).
4. Нода = `group.selected`. Формат подтекста — как в Dart
   `_pushNotificationLabels`: `«<группа>: <нода>»`, при пустой ноде — только
   группа. `null` если групп нет / RPC не удался (оставляем `Connected`).

## Почему guard'ы обязательны

- **`status != Started`** — за 3 с юзер мог нажать Stop/переоткрыть; рисовать
  шторку остановленного туннеля нельзя (см. Часть A про воскрешение).
- **`notificationText.isNotEmpty()`** — если Dart УЖЕ прислал лейбл (UI был
  открыт), native-fallback молчит: Dart-источник авторитетнее (знает
  `selectedGroup` из своего state, покроет и последующие смены).

## Файлы (Часть B)

- `BoxCommandClient.kt` — публичный `selectedNodeLabel(configRaw)` + приватный
  разбор `route.final`.
- `BoxService.kt` — const `NOTIFICATION_SNAPSHOT_DELAY_MS` + snapshot-корутина
  в `startSingbox` после создания `commandClient`.

## Верификация (Часть B)

- Kotlin компилируется.
- Device: НЕ открывая приложение, старт с QS-плитки → через ~3 с подтекст
  показывает `vpn-1: <нода>` вместо `Connected`. Открытие приложения после —
  Dart-лейблы работают как в Части A (native молчит: text уже не пуст).

## Файлы

- `BoxVpnService.kt` — const + companion `updateNotification`
- `BoxService.kt` — IntentFilter + receiver-обработчик
- `VpnPlugin.kt` — changed-check + триггер в двух хендлерах

## Верификация

- Компиляция Kotlin — локально.
- Device-сценарий (#20): connect → смена ноды в selector → шторка обновилась
  без Stop/Start; кнопки Stop/Reconnect не дублируются; Stop → уведомление
  исчезло и не воскресает.

---

# Часть C — смахнутое уведомление возвращается (Telegram, Poco X6 Pro, 25.11.2026)

## Проблема

На Android 14+ пользователь может смахнуть уведомление foreground-сервиса,
несмотря на `setOngoing(true)`; HyperOS 3 (Android 16) убирает его и при
очистке шторки. Туннель работает, ключ VPN в статус-баре на месте, а
уведомления нет до переподключения или смены узла: `show()` зовётся только на
connect и при смене подписи. У SFA и Clash Meta то же самое незаметно — они
раз в секунду перерисовывают уведомление скоростью.

## Решение

`buildNotification` ставит `setDeleteIntent` на тот же
`ACTION_UPDATE_NOTIFICATION` (requestCode 4). Ресивер Части A перерисовывает
уведомление только в `Started`. Снятие уведомления самим приложением
(`stopForeground` при Stop) deleteIntent не шлёт, поэтому после Stop оно не
воскресает. Убрать уведомление насовсем при работающем VPN нельзя — так и
задумано.

## Файлы (Часть C)

- `ServiceNotification.kt` — `setDeleteIntent` в `buildNotification`
- `BoxService.kt` — комментарий у обработчика (третий источник)

## Верификация (Часть C)

APK с CI, эмулятор API 34+ (общий — спросить соседей): connect → смахнуть
уведомление → вернулось; «очистить всё» → вернулось; Stop → уведомление
исчезло и не воскресает.

---

# Часть D — уведомление, убранное системой, возвращается (Telegram, HyperOS, 28.11.2026)

## Проблема

На HyperOS уведомление VPN пропадает из шторки и не возвращается, пока не
откроешь приложение. Это не смахивание: `deleteIntent` Части C на этом пути не
приходит. Как именно HyperOS убирает уведомление, неизвестно: снимает его в
системе или только прячет в своей шторке. Перерисовка уведомления у нас
бывает только на connect, при смене подписи, смене кнопок или языка и по
`deleteIntent`, поэтому убранное уведомление остаётся убранным. Разбор с
кодом других клиентов и AOSP — `research/ai-pm-plan/notification/REPORT.md`
(вне репозитория).

## Решение (утверждено владельцем 28.11.2026)

Пока туннель в `Started`, уведомление выставляется заново по трём поводам.
Все три идут через один метод `BoxService.reshowNotification(reason)`:

| Повод | Когда | Условие показа |
|---|---|---|
| `screen_on` | приёмник `ACTION_SCREEN_ON` в `BoxService` (уже есть) | безусловно: если HyperOS только прячет уведомление, а в системе оно числится активным, проверка его не заметит |
| `tick` | минутный тикер сторожа `VpnWatchdog.startTicker` (уже крутится в `:bg`) | только если нашего уведомления нет среди `getActiveNotifications()`, уведомления приложения разрешены и канал не выключен; иначе ничего не делать, чтобы не было холостых попыток раз в минуту |
| `delete` | `deleteIntent` (Часть C), теперь с extra `reason=delete`; action и requestCode те же | как раньше, безусловно |

Прочие поводы перерисовки (подпись, кнопки, язык, Taildrop) идут прежним путём
без записи.

- Новых пробуждений и таймеров нет: оба повода — уже работающие приёмник и
  тикер.
- Показ всегда на main-потоке и с повторной проверкой `status == Started` уже
  там: тикер крутится на `Dispatchers.IO`, а `notification.stop()` — на main;
  без перепроверки уведомление воскресло бы после остановки.
- Builder собирается заново на каждый показ (§182: `addAction` не
  идемпотентен), кнопки не множатся.
- Вид не меняется. Добавлен только `setOnlyAlertOnce(true)` (на канале LOW и
  так беззвучно). Время в уведомлении при повторном показе не обновляется:
  повторный показ берёт `when` от последнего обычного показа, иначе время
  прыгало бы на каждое включение экрана.
- Snooze и выключенный пользователем канал не лечатся: система не покажет
  уведомление, пока срок не выйдет или канал не включат.

**Следы в дамп.** `:bg` на каждый повторный показ пишет в
`files/notification_trace.json`: время, повод, было ли уведомление среди
активных перед показом, разрешены ли уведомления приложения, включён ли
канал и его importance; плюс счётчики по поводам и сколько раз уведомления не
было на месте. Тик, не нашедший уведомления при выключенном канале, тоже
пишется (без показа). Дамп (`notification_state`) кладёт этот файл и снимок
на момент дампа: разрешены ли уведомления, importance канала, есть ли
уведомление среди активных. По следующей жалобе с HyperOS будет видно, снимает
система уведомление или только прячет: если при `screen_on` `was_present`
всегда `true`, а пользователь его не видел — прячет шторка.

## Файлы (Часть D)

- `ServiceNotification.kt` — `setOnlyAlertOnce`, стабильный `when` при
  повторном показе, extra у `deleteIntent`, `isPresent`, `channelState`
- `NotificationTrace.kt` — файл следов и снимок для дампа
- `BoxService.kt` — `reshowNotification`, вызовы из `SCREEN_ON`, тикера и
  ресивера
- `VpnWatchdog.kt` — `startTicker` принимает действие на тик
- `VpnPlugin.kt` — `getNotificationState` для дампа
- `lib/services/dump_builder.dart`, `lib/services/exit_info_reader.dart` —
  поле `notification_state`

## Проверка (Часть D)

Эмулятор LxBox_regr (Android 36.1, `-read-only`), CI build-fast
2.26.0-dev.50 (`5f06f69d`, содержит правку), 29.11.2026:

| Сценарий | Результат |
|---|---|
| Экран выкл/вкл при живом уведомлении | `screen_on wasPresent=true shown=true`; `when` не изменился, кнопок 2 |
| Канал VPN выключен в настройках: система сняла уведомление при живых `:ui`/`:bg` и поднятом туннеле, `deleteIntent` не пришёл | тик: `tick wasPresent=false shown=false`, importance 0 записан, показа нет |
| Канал включён обратно | следующий тик: `tick wasPresent=false shown=true`, уведомление вернулось, кнопок 2 |
| Канал выкл/вкл, затем сразу экран выкл/вкл (до тика) | `screen_on wasPresent=false shown=true`, уведомление вернулось |
| Смахивание в шторке | `delete wasPresent=false shown=true`, вернулось, кнопок 2 |
| Stop, затем экран выкл/вкл и минута ожидания | уведомления нет, повторных показов нет |
| Дамп | `notification_state`: снимок (есть ли, разрешены ли, importance) и `trace` с последним показом и счётчиками |

Отзыв `POST_NOTIFICATIONS` (`pm revoke`) для проверки не годится: система
убивает оба процесса. Время в уведомлении при повторных показах не
сдвигается (в шторке «3m» после нескольких показов).

Не проверено: HyperOS и Xiaomi (устройства нет), то есть главный сценарий
жалобы. Как HyperOS убирает уведомление, по-прежнему неизвестно; по полям
`was_present` в дампе следующей жалобы это станет видно.
