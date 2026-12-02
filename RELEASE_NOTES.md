# L×Box v2.26.2

**A stable release on top of [v2.26.1](https://github.com/Leadaxe/LxBox/releases/tag/v2.26.1).**

**Your own auto groups**: nodes from anywhere, whole folders, subscriptions and
Directions in one group, in your order — priority failover over your own list
of fallback routes. **Deleting a Direction or a group asks where its rules
go**, and **a rule whose target is gone no longer stops the build**.
**Network Quality** in Diagnostics: speed, responsiveness and idle latency,
by the routing rules or through a node. **Node diagnostics for groups** names
the node the check went through. Core `v1.14.7-lx.45` on sing-box 1.14.7.

**Стабильный релиз поверх [v2.26.1](https://github.com/Leadaxe/LxBox/releases/tag/v2.26.1).**

**Свои авто-группы**: узлы откуда угодно, целые папки, подписки и Направления
в одной группе, в вашем порядке — priority failover по своему списку
запасных маршрутов. **Удаление Направления или группы спрашивает, куда
перевести его правила**, а **правило с пропавшей целью больше не
останавливает сборку**. **Network Quality** в Diagnostics: скорость,
отзывчивость и задержка в покое — по правилам маршрутизации или через узел.
**Диагностика узла у групп** называет узел, через который прошла проверка.
Ядро `v1.14.7-lx.45` на sing-box 1.14.7.

<details open>
<summary><h2>🇬🇧 English</h2></summary>

## ⚠️ Changed

- **Your own auto groups: Add auto group… on the Servers screen.**
  The ⋮ menu of the Servers screen has **Add auto group…** right under
  **Add hop chain…**. A group is a row next to your servers; its members are
  links to nodes anywhere, whole folders, subscriptions or Directions, top to
  bottom. A new group starts in priority failover: the first live member is
  used, `direct-out` as the last row is the reserve. Tap the row to set the
  name, the mode and the members (drag to reorder, ✕ to remove, **Add member**
  opens a tree of targets); a member that is gone or leads back into the group
  is marked ⚠ and left out of the config while the group keeps working. Groups
  can be picked as a detour and as a hop chain position, and every auto group
  shows its mode badge. Deleting a group fixes up the chains, detours, rules and
  default route that used it. Groups travel in LX Backup in the same form as in
  the desktop launcher.

- **Folder auto nodes: "All" nodes removed once, no new ones in folders.**
  An auto node that took every server of its folder ("All") is removed on the
  first start; rules, the default route and DNS servers that pointed at it move
  to `vpn-1`, and one notice lists what moved. "Rule" and "Pick" auto nodes keep
  working and are edited in their card. Folders no longer offer
  **Add auto node…** — an auto group replaces it.

- **Deleting a Direction or an auto group asks for one replacement.**
  The confirmation lists the rules, the default route and the DNS servers that
  use it and asks where to send them, `vpn-1` by default. Before, a Direction's
  references moved to `vpn-1` silently, and a deleted group left them pointing
  at nothing. Deleting a Direction from its editor opened on Home now works the
  same way.

- **A rule whose target is not in the config no longer stops the build.**
  A rule pointing at a Direction or group that no longer exists (an imported
  rule, a preset, a leftover) used to fail the whole build with "Config
  invalid", and no new setting applied until the rule was fixed. Now the rule is
  left out of the config (it stays in your settings), and the notice on Home
  names the rule and the missing target; Show opens the warnings. A DNS server
  dropped for a missing detour is named the same way. The notice shows only the
  latest build.

- **Core sing-box-lx `v1.14.7-lx.45` on upstream sing-box 1.14.7.**
  A speed test without a node follows the routing rules like ordinary traffic.
  A connection test through a manual group names the selected node. TCP through
  the tunnel recovers after the process runs out of file descriptors. A REALITY
  node whose server check fails answers with an error at once. A SOCKS or HTTP
  node whose proxy accepts the connection and goes silent still fails after
  15 s. DNS to foreign resolvers keeps going to the DNS engine through the
  template's DNS rule.

## ✨ New

- **Network Quality tab in Diagnostics.**
  The core's network quality test: download and upload speed, responsiveness
  under load (RPM) and idle latency, with a `low accuracy` mark where the core
  gives one. Through defaults to `Core: routing rules` — the test goes the way
  your traffic goes; pick a node or group to test through it. Config offers the
  Apple and Cloudflare test servers or your own address. The test runs up to
  20 s and can be stopped. RPM by the routing rules is lower than through a
  node and is not comparable with it. The result shows speed and RPM even when
  the core measured 0, as the desktop launcher does.

- **History of checks in the STUN and Network Quality tabs.**
  Like URL Check: the last 20 checks with time and result; tap one to see its
  saved result and parameters without a new run. Kept in memory until the app
  restarts.

- **Node diagnostics for auto and manual groups.**
  Check of a group runs the core's connection test through the group and says
  which node the request went through: `Went through <node>`, after a failover
  retry `Went through <node> after <node> failed`, for a nested group
  `<group> → <node>`. STUN of a group shows the group's selection at start.

## 🔄 Other changes

- **The home screen header scrolls with the node list when fewer than 4 rows would fit under it.**
  In landscape on a phone, with a large font or in split screen the title,
  Start/Stop, Direction, traffic and the Nodes line scroll together with the
  nodes. Otherwise the header stays pinned as before.

- **Large subscriptions are parsed faster.**
  A subscription of 2,000 links or more is parsed in parts on several cores: on
  6,000 links 0.9–1.6 s instead of 1.5–1.9 s, with the same node list.

- **The app log keeps the last 1,000 lines instead of 300** and records how long
  each subscription refresh and the app start took.

## 🩹 Fixed

- **Restoring a backup with Replace rebuilds the config** ([#237](https://github.com/Leadaxe/LxBox/issues/237)).
  The home screen and the generated config could keep the servers of the
  previous setup until a server was switched off and on. Every restore path —
  the Backup screen, quick restore from the empty home screen, receive from
  phone and the Debug API — now rebuilds the config after the import.

- **Reopening the app right after Back no longer cuts the window off the tunnel.**
  If the app was closed with Back and opened again at once, the new window
  could show `NETWORKS` instead of the Direction, Network Quality said "not
  connected", the Debug API did not answer, and in some cases the VPN stopped
  by itself about 15 s later with "Connection lost — VPN tunnel is not responding". The closing
  window, which Android finishes after the new one is up, cut the connection
  the new window had just made to the VPN service. Same on 2.26.1.

- **Node and group Check and the STUN test are no longer cut off by the automatic ping.**
  About 5 s after the app opens it pings the nodes; when that ping finished,
  it also cancelled a check running at the same moment, which then ended with
  a timeout. Checks now run apart from the ping.

- **Picking a Masquerade value no longer loses an unsaved edit on the server screen.**
  With an unsaved Tag edit, a Masquerade choice saved that Tag and replaced
  an unsaved Source edit. While Tag or Source has an unsaved edit, Masquerade
  now stays closed with "Source has unsaved changes.".

- **Clear DNS cache no longer resets the node chosen in a Direction.**
  The button deleted the core's cache file and restarted the core, which also
  dropped the nodes picked by hand. With the VPN on it now asks the running
  core to drop its cached DNS answers; the connection stays up. With the VPN
  off it only says that the VPN must be running.

- **With Packet sniffing off, DNS queries to other resolvers go through the DNS engine again.**
  An app asking its own resolver (for example 8.8.8.8) went past the DNS rules
  and FakeIP when sniffing was off. Hijack DNS now also catches any query to
  port 53.

- **Debug API `/assistant/check-url`: a failure inside the DNS stage names the DNS server** instead of blaming the exit.

</details>

<details open>
<summary><h2>🇷🇺 Русский</h2></summary>

## ⚠️ Изменено

- **Свои авто-группы: Add auto group… на экране серверов.**
  В меню ⋮ экрана серверов есть **Add auto group…** сразу под
  **Add hop chain…**. Группа — строка рядом с вашими серверами; её члены —
  ссылки на узлы откуда угодно, целые папки, подписки или Направления, сверху
  вниз. Новая группа начинает в priority failover: работает первый живой член,
  `direct-out` последней строкой — запасной. Нажатие на строку открывает имя,
  режим и состав (перетаскивание меняет порядок, ✕ убирает, **Add member**
  открывает дерево целей); член, которого нет или который ведёт обратно в
  группу, помечен ⚠ и не идёт в конфиг, а группа работает. Группу можно
  выбрать как detour и как позицию цепочки хопов, у каждой авто-группы виден
  значок режима. Удаление группы чинит цепочки, detour, правила и маршрут по
  умолчанию, которые на неё ссылались. Группы переносятся в LX Backup в той же
  форме, что у десктопного лаунчера.

- **Авто-узлы в папках: узлы «All» удалены один раз, новых в папках нет.**
  Авто-узел, бравший все серверы своей папки («All»), удаляется при первом
  запуске; правила, маршрут по умолчанию и DNS-серверы, которые на него
  указывали, переходят на `vpn-1`, одно уведомление перечисляет, что
  перенесено. Авто-узлы «Rule» и «Pick» работают и правятся в своей карточке.
  В папках больше нет **Add auto node…** — её заменяет авто-группа.

- **Удаление Направления или авто-группы спрашивает одну замену.**
  Подтверждение перечисляет правила, маршрут по умолчанию и DNS-серверы, которые
  его используют, и спрашивает, куда их перевести, по умолчанию `vpn-1`. Раньше
  ссылки на Направление молча уходили на `vpn-1`, а удалённая группа оставляла
  их висеть в пустоте. Удаление Направления из редактора, открытого с главной,
  работает так же.

- **Правило, чьей цели нет в конфиге, больше не останавливает сборку.**
  Правило на Направление или группу, которых больше нет (импортированное, из
  пресета, оставшееся), раньше роняло всю сборку с «Config invalid», и новые
  настройки не применялись, пока правило не исправят. Теперь правило не идёт в
  конфиг (в настройках оно остаётся), а уведомление на главной называет правило
  и пропавшую цель; Show открывает предупреждения. DNS-сервер, отброшенный
  из-за несуществующего detour, назван так же. Уведомление показывает только
  последнюю сборку.

- **Ядро sing-box-lx `v1.14.7-lx.45` на апстримном sing-box 1.14.7.**
  Тест скорости без узла идёт по правилам маршрутизации, как обычный трафик.
  Тест соединения через ручную группу называет выбранный узел. TCP через туннель
  восстанавливается после исчерпания файловых дескрипторов. REALITY-узел при
  провале проверки сервера отвечает ошибкой сразу. SOCKS- или HTTP-узел, чей
  прокси принял соединение и замолчал, по-прежнему отдаёт ошибку через 15 с.
  DNS на чужие резолверы по-прежнему уходит в DNS-движок через DNS-правило
  шаблона.

## ✨ Новое

- **Вкладка Network Quality в Diagnostics.**
  Тест качества сети ядра: скорость вниз и вверх, отзывчивость под нагрузкой
  (RPM) и задержка в покое, с пометкой `low accuracy`, где её даёт ядро. Through
  по умолчанию — `Core: routing rules`: тест идёт тем же путём, что ваш трафик;
  выберите узел или группу, чтобы проверить через них. Config предлагает
  тестовые серверы Apple и Cloudflare или свой адрес. Тест идёт до 20 с, его
  можно остановить. RPM по правилам ниже, чем через узел, и с ним не
  сравнивается. Итог показывает скорость и RPM, даже если ядро намерило 0, как
  десктопный лаунчер.

- **История проверок во вкладках STUN и Network Quality.**
  Как в URL Check: последние 20 проверок со временем и итогом; нажатие
  показывает сохранённый результат и параметры без нового прогона. Хранится в
  памяти до перезапуска приложения.

- **Диагностика узла у авто- и ручных групп.**
  Check у группы запускает тест соединения ядра через группу и говорит, через
  какой узел прошёл запрос: `Went through <узел>`, после повтора failover —
  `Went through <узел> after <узел> failed`, у вложенной группы —
  `<группа> → <узел>`. STUN у группы показывает выбор группы на старте.

## 🔄 Прочее

- **Шапка главной уезжает вместе со списком узлов, если под ней поместилось бы меньше 4 строк.**
  В альбомной на телефоне, при крупном шрифте или в split-screen заголовок,
  Start/Stop, Direction, трафик и строка Nodes прокручиваются вместе с узлами. В
  остальных случаях шапка закреплена, как раньше.

- **Большие подписки разбираются быстрее.**
  Подписка от 2000 ссылок разбирается по частям на нескольких ядрах: на 6000
  ссылок — 0,9–1,6 с вместо 1,5–1,9 с, список узлов тот же.

- **Журнал приложения хранит последние 1000 строк вместо 300** и записывает,
  сколько заняли каждое обновление подписки и запуск приложения.

## 🩹 Исправлено

- **Восстановление бэкапа в режиме Replace пересобирает конфиг** ([#237](https://github.com/Leadaxe/LxBox/issues/237)).
  Главная и сгенерированный конфиг могли оставаться со серверами прежней
  настройки, пока сервер не выключали и не включали. Все пути восстановления —
  экран Backup, быстрое восстановление с пустой главной, приём с телефона и
  Debug API — теперь пересобирают конфиг после импорта.

- **Повторное открытие сразу после «Назад» больше не отрезает окно от туннеля.**
  Если закрыть приложение кнопкой «Назад» и сразу открыть, новое окно могло
  показывать `NETWORKS` вместо Направления, Network Quality писал «not
  connected», Debug API не отвечал, а иногда примерно через 15 с VPN
  останавливался сам с «Connection lost — VPN tunnel is not responding». Закрывающееся окно,
  которое Android завершает уже после старта нового, обрывало новому окну
  только что установленную связь со службой VPN. Так же было в 2.26.1.

- **Check узла и группы и STUN-проверка больше не обрываются автоматическим пингом.**
  Примерно через 5 с после открытия приложение пингует узлы; по окончании
  этот пинг отменял и проверку, шедшую в тот же момент, и она кончалась
  таймаутом. Теперь проверки идут отдельно от пинга.

- **Выбор в Masquerade больше не теряет несохранённую правку на экране сервера.**
  При несохранённом Tag выбор маскировки сохранял этот Tag и затирал
  несохранённый текст Source. Пока в Tag или Source есть несохранённая
  правка, Masquerade закрыт с подсказкой «Source has unsaved changes.».

- **Clear DNS cache больше не сбрасывает выбранный в Направлении узел.**
  Кнопка удаляла файл кэша ядра и перезапускала ядро, а с ним терялся и
  выбранный вручную узел. Теперь при включённом VPN она просит работающее ядро
  сбросить кэшированные ответы DNS, соединение не прерывается. При выключенном
  VPN кнопка только сообщает, что нужен включённый VPN.

- **При выключенном Packet sniffing DNS-запросы к чужим резолверам снова идут через DNS-движок.**
  Приложение со своим резолвером (например, 8.8.8.8) при выключенном
  сниффинге обходило DNS-правила и FakeIP. Hijack DNS теперь ловит и любой
  запрос на порт 53.

- **Debug API `/assistant/check-url`: сбой внутри стадии DNS называет DNS-сервер**, а не выход.

</details>

---

## Install / Установка

```bash
adb install -r LxBox-v2.26.2-arm64-v8a.apk
```

Без uninstall! Поверх существующей установки. Настройки и подписки сохранятся.

No uninstall needed — install over the existing one. Settings and subscriptions
are preserved.

---

Previous release / Предыдущий релиз: [v2.26.1](docs/releases/v2.26.1.md).
