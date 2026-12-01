# L×Box v2.26.1

**A stable release on top of [v2.26.0](https://github.com/Leadaxe/LxBox/releases/tag/v2.26.0).**

**Auto-select gets four modes**: fastest node, load balance pool, hold until
failure and the new **priority failover** — the first working server in list
order, back to a higher one once it recovers. **Large subscriptions build
without the 5-second wait and the window no longer freezes.** **STUN test**
in node diagnostics and in Diagnostics, by the routing rules with route
stages. **A subscription cut by the node budget says so.** **WARP quick start**
from one button on an empty screen. Core `v1.14.6-lx.43` on sing-box 1.14.6
with the OpenConnect DTLS security fix.

**Стабильный релиз поверх [v2.26.0](https://github.com/Leadaxe/LxBox/releases/tag/v2.26.0).**

**У автовыбора четыре режима**: fastest node, load balance pool, hold until
failure и новый **priority failover** — первый рабочий сервер по порядку
списка, с возвратом на сервер выше, когда тот оживёт. **Большие подписки
собираются без 5-секундной паузы, окно больше не замирает.** **STUN-проверка**
в диагностике узла и в разделе Diagnostics — по правилам маршрутизации, с
этапами маршрута. **Подписка, урезанная бюджетом узлов, говорит об этом.**
**Быстрый старт WARP** одной кнопкой на пустом экране. Ядро `v1.14.6-lx.43` на
sing-box 1.14.6 с исправлением безопасности DTLS у OpenConnect.

<details open>
<summary><h2>🇬🇧 English</h2></summary>

## ⚠️ Changed

- **Auto-select modes: fastest node, load balance pool, hold until failure and the new priority failover.**
  The mode picker of a Direction, a folded source and a folder auto group offers
  four modes with a short note on how the chosen one works, and the Direction's
  Auto row shows the mode badge (🎯 📌 🔀 🔢). Priority failover uses the first
  working server in list order and returns to a higher one once it recovers; the
  last server is the reserve. Hold until failure behaves as before. Tolerance is
  shown only for fastest node, the only mode that uses it. Saved Directions,
  groups and backups are converted on the first start, and older backups keep
  Hold when imported. Backups made by this version open only in versions that
  know priority failover.

- **Core sing-box-lx `v1.14.6-lx.43` on upstream sing-box 1.14.6.**
  DNS over TCP and TLS no longer hangs on a connection the server dropped
  silently, and naive no longer stalls after a network change. The OpenConnect
  DTLS handshake gets the pion/dtls security fix (GHSA-7c2r-jhm9-43vf). The NAT
  type detection through a node whose connection is not up yet takes about 10 s
  instead of running past 30 s. The core also brings the auto-select modes above and the STUN test by the routing
  rules.

## ✨ New

- **WARP quick start: free working servers from one button on an empty screen.**
  The empty home screen and the empty Servers screen now show a WARP button next
  to adding your own servers. One tap registers the device with Cloudflare WARP,
  tests up to 10 candidates per transport and keeps one working AmneziaWG node
  and one working MASQUE node in a new `WARP` folder with auto-select. If
  registration fails, the window names the step and the address instead of
  failing silently, and a failed plain registration is retried with the first
  TLS message split into records. The Get WARP wizard now has `Auto` (default)
  and `Manual` tabs; both show the line "By using WARP you agree to the
  Cloudflare terms." with a link.

- **A subscription cut by the node budget says so.**
  When the app-wide node budget leaves part of a subscription out, the
  subscription list shows "N of M nodes" with ⚠ (a tap explains why), and the
  subscription screen shows a red line that opens App settings → General. If
  manual servers take the whole budget, it says "No nodes shown".

- **STUN test: external address, latency and NAT type.**
  Node diagnostics has a STUN block, and Diagnostics has a STUN [UDP] tab. The
  tab checks either through a chosen node or, with `Core: routing rules`, by the
  routing rules, and then shows the route stages (route, group, dial) like URL
  Check. The ready-made STUN servers and URL checks come from one file shared
  with the desktop launcher; two of the servers can tell the NAT type. A test
  that does not finish in 30 s keeps what it got (address, latency, mapping)
  and says what is missing instead of a bare "timeout". URL Check has a
  collapsible `Headers (N)` field: a ready-made entry fills in its own
  headers, and the field is sent with any address.

- **URL Check shows what the server answered.**
  At the Full depth the tab shows the status, response headers and body of the
  reply the core connection test itself got, under the stage tree; there is no
  second request, so the reply takes the same route as the test, as the chosen
  app, in any VPN mode. Redirects are shown, not followed. The URL field is a
  combo box: ▾ lists ready checks and recent addresses. Node diagnostics now
  shows all response headers and the redirect chain the request followed, and a
  binary body is no longer drawn as text. Core `v1.14.4-lx.39`.

- **Statistics count every rule since the VPN started.**
  The "By routing rule" card on the Stats tab now takes the counters from the
  core: each rule that matched since the VPN started, with its number of hits,
  DNS queries and traffic, stays in the card after its connections close. The
  "Never matched" filter lists the rules that never fired — dead rules or rules
  shadowed by one above. If the rules changed and the VPN was not restarted, the
  card asks to reconnect instead of showing wrong numbers. A tap on the numbers
  switches them to percent and back. Core `v1.14.4-lx.39`.

- **OpenConnect: the certificate fingerprint is taken from the server.**
  Under Pinned fingerprint, Fetch from server connects to the server, shows the
  certificate (issued to, issued by, valid until, fingerprint) and on Use writes
  the `pin-sha256:` fingerprint of its public key into the node.

- **OpenConnect server: Network tab.**
  While the VPN is on, the tab shows the connection to the gateway: state and
  since when, gateway and flavor, transport (DTLS or TLS), the address and DNS
  servers the gateway gave, MTU. A failed connection shows the core's error. Tap
  a row to copy its value.

- **URL Check keeps a history of checks.**
  History at the bottom of the tab lists the last 20 checks with time and
  result. Tap one to see its full saved result (steps and findings) without a
  new request; Run checks it again. The ▾ at the end of the URL field puts a
  recent address into the field. The history is kept in memory only and is empty
  after the app restarts.

- **Delete in the text editor's selection menu.**
  The bin icon before Cut erases the selected text without putting it on the
  clipboard, so long fields such as `i1` of an AmneziaWG node go away while the
  clipboard keeps what you copied. Undo brings the text back.

- **Text editor: Undo and Redo, Go to line, text size and more.**
  Undo and Redo buttons sit above an editable field. The ⋮ menu adds Go to line,
  Replace with clipboard (one edit, Undo brings the old text back), Line numbers
  on or off, Text size − / + (kept for all editors) and Lock editing, which
  makes the field read-only until you turn it off.

## 🔄 Other changes

- **The author's message feed is called `nudges` in the code.**
  Nothing changes on screen. The feed state moves from `support_state.json` to
  `nudges_state.json` on the first start of the new version, so read messages
  stay read. Debug API routes are now `/nudges/state`, `/nudges/reset` and
  `/nudges/preview`; the test build define is `LXBOX_NUDGES_URL`. Installed
  versions keep reading the feed from the old address.

- **`vpn://` links take a name after `#`, like `awg://`.**
  `vpn://<base64>#name` used to give no node at all. A node added from a
  `vpn://` link now also gets the default emoji, kept next to the link.

## 🩹 Fixed

- **Debug API `/state` shows the current node of an auto group while the app is in the background.**

- **Large subscriptions: rebuilding with the VPN on no longer waits 5 seconds, and the window stops freezing.**
  With the VPN on, a config rebuild on a big subscription waited for a 5-second
  timeout and ended with an "unknown" verdict on whether a restart is needed. On
  1,000 nodes it now takes 0.4–1 s and the verdict comes back. The window no
  longer stutters during mass ping: the worst pause dropped from 472 ms to 229
  ms. On 6,000 nodes the home screen no longer freezes for about 3.5 s after
  each rebuild; a rebuild takes 0.6–0.8 s with the VPN on or off. Saving the
  config and parsing big subscriptions are faster too.

- **The "Config changed — restart VPN to apply" banner survives the app being closed.**
  If the system closed only the app's interface while the VPN kept running on
  the old config, the banner was gone when the app was opened again. The app now
  asks the core what config it runs each time it reconnects to it, so the banner
  comes back when a restart is still needed.

- **A chain that replaces a server's own detour is now visible.**
  A server at position 2 or further of a hop chain goes through the previous
  position on every route, and its own detour stops working. The chain editor
  now warns about each such server, and the server's View details → Overview
  shows the warning above Route; saving is not blocked. With the VPN on, Route
  shows the path the core actually runs instead of the server's own detour, and
  the hop at a chain position is labelled with the chain and the position. A
  server there without a detour of its own shows a note on its Overview that the
  chain sets one. The chain editor's grey note that a position's own detour does
  not apply inside a chain is gone.

- **No more false "Config changed — restart VPN to apply".**
  With the VPN on, every config rebuild (a subscription update, saving settings
  without changes) showed the banner, and with Auto-restart it restarted the
  tunnel. The core now reports the saved config in the same form as the running
  one, so the banner shows only after a real change. Core `v1.14.4-lx.38`.

- **The VPN notification comes back after the system removes it.**
  On HyperOS the notification could disappear from the shade while the VPN kept
  running, and stayed gone until the app was opened. While the VPN is connected,
  the notification is now shown again each time the screen turns on, and within
  a minute if it is missing. The look of the notification does not change. A
  debug dump now records when and why it was shown again.

- **The debug dump tells a normal process exit from a kill.**
  Closing the window or a VPN process exiting on its own showed up in the dump
  as `SIGNALED 9`, the same as a kill by the system, without the process name.
  Normal exits are now marked, each record names its process, and kills of the
  VPN process are kept in a separate list so window closes no longer push them
  out.

- **The first start after updating the app no longer fails.**
  After an update from 2.25.x the config saved by the old version was used as
  is, and the new core rejected it: the first Start failed, and auto-start after
  a reboot did not bring the VPN up at all. The app now rebuilds a config
  written by another version before starting. A background start (auto-start,
  tile) with such a config shows a notification instead; opening the app
  rebuilds the config and starts the VPN.

- **Switching workspaces no longer lets one workspace overwrite another.**
  Changes made by the previous workspace during a switch could land in the new
  one, and an app killed in the middle of a switch could copy the new workspace
  over the old one on the next start. Workspaces already overwritten are not
  restored.

- **A `vmess://` link with `#` in the server name gives a node again.**
  With a name such as `node #1` inside the base64 part, the server was missing
  from the list.

- **Tailscale switches on the node view screen keep their value.**
  On "View details", Allow Taildrop and Advertise this device as exit node
  showed what the running core had, so a switch turned on looked off again when
  the screen was reopened. They now show the saved value, like the node screen,
  with "Applies after VPN restart." until the VPN is restarted.

- **A node added from a `vpn://` link can be saved and renamed.**
  Save in the node editor answered "Could not parse server config", because the
  name was appended to the packed link. The name of your own server or folder
  node is now kept next to the source and wins over any name inside it, for
  links, JSON and `.conf` alike. Renaming leaves the source text unchanged.

</details>

<details open>
<summary><h2>🇷🇺 Русский</h2></summary>

## ⚠️ Изменено

- **Режимы автовыбора: fastest node, load balance pool, hold until failure и новый priority failover.**
  В выборе режима Направления, свёрнутого источника и авто-группы папки четыре
  режима с короткой подсказкой, как работает выбранный; строка Auto у
  Направления показывает значок режима (🎯 📌 🔀 🔢). Priority failover берёт первый
  рабочий сервер по порядку списка и возвращается на сервер выше, когда тот
  оживёт; последний сервер — резерв. Hold until failure работает как раньше.
  Tolerance показывается только у fastest node — единственного режима, который
  его использует. Сохранённые Направления, группы и бэкапы переводятся при
  первом запуске, старые бэкапы при импорте сохраняют Hold. Бэкап этой версии
  открывается только версиями, знающими priority failover.

- **Ядро sing-box-lx `v1.14.6-lx.43` на базе sing-box 1.14.6.**
  DNS через TCP и TLS больше не зависает на соединении, которое сервер молча
  закрыл, naive не зависает после смены сети. В рукопожатии DTLS у OpenConnect —
  исправление безопасности pion/dtls (GHSA-7c2r-jhm9-43vf). Определение типа NAT
  через узел, соединение которого ещё не поднято, занимает около 10 с, а не
  больше 30. Ядро же даёт режимы
  автовыбора выше и STUN-проверку по правилам маршрутизации.

## ✨ Новое

- **Быстрый старт WARP: рабочие бесплатные серверы одной кнопкой на пустом экране.**
  На пустом главном экране и пустом экране Servers рядом с добавлением своих
  серверов появилась кнопка WARP. Одно нажатие регистрирует устройство в
  Cloudflare WARP, проверяет до 10 кандидатов на транспорт и оставляет по одному
  рабочему узлу AmneziaWG и MASQUE в новой папке `WARP` с автовыбором. Если
  регистрация не прошла, окно называет шаг и адрес, а после неудачи обычной
  регистрации попытка повторяется с разбиением первого TLS-сообщения на записи.
  Мастер Get WARP получил вкладки `Auto` (по умолчанию) и `Manual`; на обеих —
  строка «By using WARP you agree to the Cloudflare terms.» со ссылкой.

- **Подписка, урезанная бюджетом узлов, говорит об этом.**
  Когда общий бюджет узлов оставляет часть подписки за бортом, в списке
  подписок видно «N of M nodes» с ⚠ (тап объясняет причину), а на экране
  подписки — красная строка, открывающая App settings → General. Если весь
  бюджет заняли ручные серверы, подписка пишет «No nodes shown».

- **STUN-проверка: внешний адрес, задержка и тип NAT.**
  В диагностике узла появился блок STUN, в разделе Diagnostics — вкладка STUN [UDP]. Вкладка проверяет через выбранный
  узел или, с `Core: routing rules`, по правилам маршрутизации и тогда
  показывает этапы маршрута (route, group, dial), как URL Check. Готовые
  STUN-серверы и проверки URL берутся из одного файла с десктопным лаунчером;
  два сервера умеют определять тип NAT. Проверка, не уложившаяся в 30 с,
  оставляет полученное (адрес, задержку, mapping) и называет, чего не хватило,
  вместо голого «timeout». У URL Check появилось сворачиваемое поле
  `Headers (N)`: готовая запись подставляет свои заголовки, поле уходит с любым
  адресом.

- **URL Check показывает, что ответил сервер.**
  На глубине Full вкладка показывает под деревом стадий статус, заголовки ответа
  и тело того ответа, что получил сам тест соединения ядра; второго запроса нет,
  поэтому ответ идёт тем же маршрутом, что и тест, от имени выбранного
  приложения, в любом режиме VPN. Редиректы показываются, а не выполняются. Поле
  адреса — комбобокс: ▾ даёт готовые проверки и недавние адреса. Диагностика
  узла показывает все заголовки ответа и цепочку пройденных редиректов, бинарное
  тело больше не рисуется текстом. Ядро `v1.14.4-lx.39`.

- **Статистика считает каждое правило с запуска VPN.**
  Карточка «By routing rule» на вкладке Stats берёт счётчики из ядра — каждое
  сработавшее правило с числом срабатываний, DNS-запросов и трафиком остаётся в
  карточке и после закрытия его соединений. Фильтр «Never matched» показывает
  правила, которые не сработали ни разу, — мёртвые или перекрытые правилом выше.
  Если правила поменялись, а VPN не перезапущен, карточка просит
  переподключиться, а не показывает чужие числа. Тап по числам переключает их на
  проценты и обратно. Ядро `v1.14.4-lx.39`.

- **OpenConnect: отпечаток сертификата берётся с сервера.**
  Под Pinned fingerprint кнопка Fetch from server подключается к серверу,
  показывает сертификат (кому выдан, кем выдан, срок действия, отпечаток) и по
  Use записывает в узел отпечаток `pin-sha256:` его открытого ключа.

- **Сервер OpenConnect: вкладка Network.**
  Вкладка Network у сервера OpenConnect — при включённом VPN видно подключение к
  шлюзу: состояние и время, шлюз и вид протокола, транспорт, адрес и DNS-серверы
  от шлюза, MTU; при неудаче — текст ошибки ядра. Тап по строке копирует
  значение.

- **URL Check хранит историю проверок.**
  У URL Check есть история — блок History внизу вкладки показывает 20 последних
  проверок с временем и итогом; нажатие открывает сохранённый результат целиком,
  без нового запроса, Run проверяет заново. ▾ в конце поля URL подставляет
  недавний адрес. История только в памяти, после перезапуска приложения пуста.

- **Delete в меню выделения редактора текста.**
  В меню выделения редактора текста есть Delete — значок корзины перед Cut
  стирает выделенное, не кладя его в буфер обмена; отмена правки возвращает
  текст.

- **Редактор текста: Undo и Redo, Go to line, размер текста и другое.**
  Редактор текста — кнопки Undo и Redo над полем; в меню ⋮ Go to line, Replace
  with clipboard (одна правка, Undo возвращает прежний текст), номера строк
  вкл/выкл, размер текста − / + (общий для всех редакторов) и Lock editing —
  поле только для чтения, пока галочку не снимут.

## 🔄 Другие изменения

- **Лента сообщений автора в коде называется `nudges`.**
  На экране ничего не меняется. Состояние ленты переезжает из
  `support_state.json` в `nudges_state.json` при первом запуске новой версии,
  прочитанные сообщения остаются прочитанными. Маршруты Debug API — `/nudges/*`,
  define тестовой сборки — `LXBOX_NUDGES_URL`. Установленные версии читают ленту
  по старому адресу.

- **Ссылки `vpn://` принимают имя после `#`, как `awg://`.**
  Раньше такая ссылка не давала узла вовсе. Узел из `vpn://` получает эмодзи по
  умолчанию, ссылка не меняется.

## 🩹 Исправлено

- **Debug API `/state` показывает текущий узел авто-группы при свёрнутом приложении.**

- **Большие подписки: пересборка при включённом VPN без 5-секундной паузы, окно не замирает.**
  Раньше пересборка конфига на большой подписке при включённом VPN упиралась в
  таймаут 5 секунд и заканчивалась вердиктом «неизвестно» о том, нужен ли
  перезапуск. На 1000 узлах она теперь занимает 0,4–1 с, вердикт приходит. Во
  время массового пинга окно не подтормаживает: самая долгая пауза — 229 мс
  вместо 472. На 6000 узлах главный экран больше не замирает примерно на 3,5 с
  после каждой пересборки; пересборка занимает 0,6–0,8 с с VPN и без. Сохранение
  конфига и разбор больших подписок тоже стали быстрее.

- **Плашка «Config changed — restart VPN to apply» переживает закрытие приложения.**
  Плашка «Config changed — restart VPN to apply» больше не пропадает, если
  система закрыла только интерфейс приложения, а VPN работает на старом конфиге:
  при каждом подключении к ядру приложение сверяет с ним сохранённый конфиг, и
  плашка возвращается, пока перезапуск нужен.

- **Цепочка, заменившая собственный detour сервера, теперь видна.**
  Сервер на позиции 2 и дальше идёт через предыдущую позицию на любом маршруте,
  и его собственный detour перестаёт действовать. Редактор цепочки предупреждает
  о каждом таком сервере, а View details → Overview сервера показывает
  предупреждение над Route; сохранение не запрещено. При включённом VPN Route
  показывает путь, который выполняет ядро, а хоп на позиции цепочки подписан
  цепочкой и позицией. Сервер там без собственного detour показывает на Overview
  справку, что detour ему задаёт цепочка. Серая справка редактора о том, что
  собственный detour позиции внутри цепочки не действует, убрана.

- **Больше нет ложной плашки «Config changed — restart VPN to apply».**
  При включённом VPN каждая пересборка конфига (обновление подписки, сохранение
  настроек без правок) показывала плашку, а с Auto-restart перезапускала
  туннель. Теперь ядро отдаёт сохранённый конфиг в той же форме, что работающий,
  и плашка появляется только после настоящего изменения. Ядро `v1.14.4-lx.38`.

- **Уведомление VPN возвращается, если система его убрала.**
  На HyperOS оно пропадало из шторки при работающем VPN и не возвращалось, пока
  не откроешь приложение. Теперь, пока VPN подключён, уведомление показывается
  заново при каждом включении экрана и не позже чем через минуту, если его нет.
  Вид уведомления не меняется. Дамп записывает, когда и почему уведомление
  показано заново.

- **Дамп отличает штатный выход процесса от убийства.**
  Закрытие окна и штатный выход VPN-процесса выглядели в дампе как `SIGNALED 9`,
  то есть как убийство системой, и без имени процесса. Теперь штатные выходы
  помечены, у каждой записи есть имя процесса, а убийства VPN-процесса хранятся
  отдельным списком, и закрытия окна их больше не вытесняют.

- **Первый старт после обновления больше не падает.**
  Раньше после обновления с 2.25.x использовался конфиг, собранный старой
  версией, и новое ядро его отвергало: первый Start падал, а автозапуск после
  перезагрузки не поднимал VPN вовсе. Теперь конфиг, собранный другой версией,
  пересобирается до старта. Фоновый старт (автозапуск, плитка) с таким конфигом
  показывает уведомление; открытие приложения пересобирает конфиг и поднимает
  VPN.

- **Смена рабочего пространства больше не даёт одному затереть другое.**
  При смене рабочего пространства одно больше не затирает другое. Раньше запись
  прежнего пространства во время смены могла попасть в новое, а приложение,
  убитое посреди смены, на следующем старте копировало новое пространство поверх
  прежнего. Уже затёртые пространства не восстанавливаются.

- **Ссылка `vmess://` с `#` в имени сервера снова даёт узел.**
  Ссылка `vmess://` с `#` в имени сервера внутри base64, например `node #1`, не
  давала узла — сервер пропадал из списка.

- **Переключатели Tailscale на экране узла сохраняют значение.**
  На экране «View details» переключатели Allow Taildrop и Advertise показывали
  значение работающего ядра и после повторного открытия выглядели сброшенными.
  Теперь показывают записанное, как экран узла, с подписью «Applies after VPN
  restart.» до перезапуска VPN.

- **Узел из ссылки `vpn://` сохраняется и переименовывается.**
  Узел из ссылки `vpn://` снова сохраняется и переименовывается; Save отвечал
  «Could not parse server config», потому что имя дописывалось в упакованную
  ссылку. Имя своего сервера и узла папки хранится рядом с источником и главнее
  имени внутри него — у ссылок, JSON и `.conf`. Переименование текст источника
  не меняет.

</details>

---

## Install / Установка

```bash
adb install -r LxBox-v2.26.1-arm64-v8a.apk
```

Без uninstall! Поверх существующей установки. Настройки и подписки сохранятся.

No uninstall needed — install over the existing one. Settings and subscriptions
are preserved.

---

Previous release / Предыдущий релиз: [v2.26.0](docs/releases/v2.26.0.md).
