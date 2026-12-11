# L×Box v2.26.5

**A stable release on top of [v2.26.4](https://github.com/Leadaxe/LxBox/releases/tag/v2.26.4).**

**Core `v1.14.8-lx.53`** on upstream sing-box 1.14.8: closing a Tailscale
node can no longer hang inside the core, and a WireGuard or AWG node whose
path died under traffic reconnects in about 15 seconds. **Stop pressed while
the VPN restarts after a settings change no longer leaves the system VPN
on.** An OpenConnect node shows why it is not connected, Get WARP (Auto) says
when another VPN holds the phone's network, hop chains and auto groups get a
long-press Delete, and an automatic update says what it changed.

**Стабильный релиз поверх [v2.26.4](https://github.com/Leadaxe/LxBox/releases/tag/v2.26.4).**

**Ядро `v1.14.8-lx.53`** на апстримном sing-box 1.14.8: закрытие узла
Tailscale больше не может зависнуть в ядре, а узел WireGuard или AWG, у
которого умер путь под трафиком, переподключается примерно за 15 секунд.
**Stop во время автоперезапуска после смены настроек больше не оставляет
системный VPN включённым.** Узел OpenConnect показывает, почему не
подключился, Get WARP (Auto) говорит, что сеть телефона занята другим VPN, у
цепочек и авто-групп появилось удаление долгим нажатием, а автоматическое
обновление говорит, что изменилось.

<details open>
<summary><h2>🇬🇧 English</h2></summary>

## ✨ New

- **Core sing-box-lx `v1.14.8-lx.53`, on upstream sing-box 1.14.8.**
  Closing a Tailscale node on VPN stop or reload can no longer hang inside
  the core (it was seen on routers, with many open connections on the
  node).

  A WireGuard or AWG node whose path died while traffic kept going through
  it reconnects from a new port in about 15 seconds; before, it could stay
  dead until the traffic stopped.

  UDP sessions that come in from the tailnet close after 5 minutes of
  silence (or the node's `udp_timeout`) instead of living until the VPN
  stops. The rest of the core release is about the router daemon and does
  not change the app.

- **A REALITY node with an ML-DSA-65 key says the extra check is not done.**
  A share link with `pqv` or an Xray config with `mldsa65Verify` now gives
  the node the warning `REALITY: ML-DSA-65 signature not checked`. The node
  is imported and connects as before, with the regular REALITY check; the
  core of this app has no ML-DSA-65 check, and it is not planned. Before,
  the key was dropped silently or as an unknown link parameter.

## 🔄 Changed

- **An automatic update says what it changed.**
  When an automatic update changes subscriptions or rule sets, the home
  screen shows a blue banner: `Subscriptions updated: N servers`, `Rule
  sets updated`, or `Subscriptions and rule sets updated: N servers`. A tap
  or the close button hides it; starting or reloading the VPN clears it. If
  the VPN reloaded by itself during the update, a 5-second message
  `Subscriptions updated, VPN reloaded` (or `Rule sets updated, VPN
  reloaded`) comes instead. Messages of a manual update stay for 5 seconds,
  have a close button and no longer end with "applies on next VPN start".

- **Clearer labels on the Statistics screen.**
  `Traffic by Rule` is now `Open now, by rule`; the card with the core's
  rule counters is `All rules`, and its subtitle reads `⚡ connections ·
  since …` instead of `Hits since …`. A rule row in All rules takes two
  lines: the name across the card, the ⚡ count and DNS below it, so long
  names are no longer cut to a few letters. Until the first counters come,
  the card says `No rule data`. The Upload, Download and Connections labels
  of the top card are translated, and one open connection reads `1
  connection`.

## 🐛 Fixed

- **Stop pressed while the VPN restarts after a settings change no longer leaves the system VPN on.**
  If Stop came in the same moment as the automatic restart, the app showed
  Stopped, but Android kept the VPN up and no traffic passed until the next
  Start and Stop. Now a tunnel opened after Stop is closed at once.

- **An OpenConnect node shows why it is not connected.**
  The node screen opened from Home now has a `Status` line on Overview:
  Connected, Connecting…, Waiting for sign-in or Error. On an error the
  core's text is shown under it; when the gateway's certificate is not
  trusted, also `The server's certificate is not trusted. Pin it on the
  OpenConnect tab of the node.` Before, the reason was only in the log.

- **Get WARP (Auto) says when another VPN holds the phone's network.**
  If the L×Box VPN is off but the phone's traffic still goes through a VPN
  (another app's, or one left behind), the test no longer runs blind and
  ends with "no working WARP server": it stops at once with `Not ready:
  another VPN is using this phone's network. Turn it off, then try again.`
  The screen also stays on while the candidates are tested, and is released
  when the test ends: with the screen off the phone put the app to sleep and
  the test stalled.

- **A hop chain and an auto group on the Servers screen have a long-press menu with Delete,**
  like the other rows of the list. Before, a long press did nothing, and
  they could be deleted only from their own screens. The same confirmation
  as there; the confirmation of a hop chain now says that chains and groups
  using it are rebuilt without it.

- **The Private IPs rule from a launcher file arrives turned on.**
  The launcher names this rule differently, so after Transfer to desktop →
  Import it came turned off, and local network traffic went through the
  proxy. Now it arrives on, with the same outbound. A backup made by L×Box
  reads as before.

- **The DNS options hint of a rule-set rule tells the truth.**
  It said an IP-only rule-set never matches DNS queries; in fact such a
  rule-set under DNS options stops the VPN from starting. The hint now
  reads: `Works only with rule-sets that contain domains. An IP-only
  rule-set here stops the VPN from starting.`

- **A rule set whose server sends the same file again no longer counts as updated.**
  A server without ETag answers every check with the full file; the
  automatic check reported it as an update and showed `Rule sets updated`.
  Now identical content counts as not modified. A manual download works as
  before.

- **The Statistics screen no longer polls the rule counters while the app is in the background.**
  Before, with the screen left open, the poll every 5 seconds went on after
  the app was minimized; now it stops and resumes when the app comes back.

</details>

<details open>
<summary><h2>🇷🇺 Русский</h2></summary>

## ✨ Новое

- **Ядро sing-box-lx `v1.14.8-lx.53` на апстримном sing-box 1.14.8.**
  Закрытие узла Tailscale при остановке и перезапуске VPN больше не может
  зависнуть в ядре (это видели на роутерах, при многих открытых соединениях
  на узле).

  Узел WireGuard или AWG, у которого умер путь, пока через него шёл трафик,
  переподключается с нового порта примерно за 15 секунд; раньше мог
  оставаться мёртвым, пока трафик не прекратится.

  UDP-сессии, пришедшие из tailnet, закрываются после 5 минут тишины (или
  `udp_timeout` узла), а не живут до остановки VPN. Остальное в выпуске ядра
  — про демон для роутеров, приложение не меняется.

- **Узел REALITY с ключом ML-DSA-65 предупреждает, что дополнительная проверка не идёт.**
  У ссылки с `pqv` и у Xray-конфига с `mldsa65Verify` появляется
  предупреждение `REALITY: ML-DSA-65 signature not checked`. Узел
  импортируется и подключается как раньше, с обычной проверкой REALITY; в
  ядре приложения проверки ML-DSA-65 нет, и она не планируется. Раньше ключ
  терялся молча или как неизвестный параметр ссылки.

## 🔄 Изменено

- **Автоматическое обновление говорит, что изменилось.**
  Когда автоматическое обновление меняет подписки или наборы правил, на
  главном экране появляется синяя плашка: «Подписки обновлены: N серверов»,
  «Наборы правил обновлены» или «Подписки и наборы правил обновлены: N
  серверов». Тап или крестик скрывают её, старт или перезапуск VPN убирают.
  Если VPN перезапустился сам во время обновления, вместо плашки — сообщение
  на 5 секунд «Подписки обновлены, VPN перезапущен» (или «Наборы правил
  обновлены, VPN перезапущен»). Сообщения ручного обновления держатся 5
  секунд, с крестиком и без хвоста «применится при следующем запуске VPN».

- **Понятнее подписи на экране статистики.**
  «Трафик по правилам» стал «Открытые сейчас, по правилам»; карточка со
  счётчиками правил ядра — «Все правила», её подзаголовок — «⚡ соединения ·
  с …» вместо «Срабатывания с …». Строка правила в «Все правила» занимает две
  строки: имя на всю ширину карточки, под ним ⚡ и DNS, поэтому длинные имена
  больше не обрезаются до нескольких букв. Пока счётчиков нет, карточка
  пишет «Данных по правилам нет». Подписи «Отдача», «Загрузка» и
  «Соединения» верхней карточки теперь переводятся, а одно открытое
  соединение — «1 соединение».

## 🐛 Исправлено

- **Stop во время автоперезапуска после смены настроек больше не оставляет системный VPN включённым.**
  Если Stop совпадал с автоматическим перезапуском, приложение показывало
  Stopped, а Android держал VPN, и трафик не шёл до следующих Start и Stop.
  Теперь туннель, открытый после Stop, сразу закрывается.

- **Узел OpenConnect показывает, почему не подключился.**
  На экране узла, открытом с главного экрана, во вкладке Overview появилась
  строка `Status`: Connected, Connecting…, Waiting for sign-in или Error. При
  ошибке под ней текст ядра, а если сертификату шлюза нет доверия — ещё и
  подсказка закрепить его на вкладке OpenConnect узла. Раньше причина была
  только в журнале.

- **Get WARP (Auto) говорит, что сеть телефона занята другим VPN.**
  Если VPN L×Box выключен, а трафик телефона всё равно идёт через VPN
  (другого приложения или оставшийся), проверка больше не идёт вслепую до
  «нет рабочего сервера WARP», а сразу останавливается с текстом «Не готово:
  сеть телефона занята другим VPN. Выключите его и попробуйте снова.»
  Пока идёт проверка кандидатов, экран не гаснет и отпускается в конце: с
  погасшим экраном телефон усыплял приложение, и проверка вставала.

- **У цепочки и авто-группы на экране Servers появилось меню долгого нажатия с Delete,**
  как у соседних строк. Раньше долгое нажатие ничего не делало, удалить их
  можно было только с их собственных экранов. Подтверждение то же; у
  цепочки оно теперь говорит, что цепочки и группы, где она используется,
  пересобираются без неё.

- **Правило Private IPs из файла лаунчера приходит включённым.**
  В лаунчере оно называется иначе, поэтому после Transfer to desktop →
  Import приходило выключенным, и трафик локальной сети шёл в прокси. Теперь
  приходит включённым, с тем же выходом. Бэкап L×Box читается как раньше.

- **Подсказка DNS-опций у правила с rule-set говорит правду.**
  Раньше она говорила, что набор из одних IP просто не совпадает с
  DNS-запросами; на деле такой набор под DNS-опциями не даёт VPN
  запуститься. Теперь подсказка так и говорит.

- **Набор правил, сервер которого присылает тот же файл, больше не считается обновлённым.**
  Сервер без ETag на каждую проверку отдаёт файл целиком, и автоматическая
  проверка считала это обновлением и показывала «Наборы правил обновлены».
  Теперь одинаковое содержимое — «не изменилось». Ручная загрузка как
  раньше.

- **Экран статистики больше не опрашивает счётчики правил, пока приложение в фоне.**
  Раньше, если экран оставался открытым, опрос раз в 5 секунд продолжался
  после сворачивания приложения; теперь он останавливается и возобновляется
  при возврате.

</details>

---

## Install / Установка

```bash
adb install -r LxBox-v2.26.5-arm64-v8a.apk
```

Без uninstall! Поверх существующей установки. Настройки и подписки сохранятся.

No uninstall needed — install over the existing one. Settings and subscriptions
are preserved.

---

Previous release / Предыдущий релиз: [v2.26.4](docs/releases/v2.26.4.md).
