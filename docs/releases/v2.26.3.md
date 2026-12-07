# L×Box v2.26.3

**A stable release on top of [v2.26.2](https://github.com/Leadaxe/LxBox/releases/tag/v2.26.2).**

**Core `v1.14.7-lx.49`**: a fastest auto group leaves a dead node in seconds,
and AmneziaWG decoys go out exactly as written. **A Tailscale node used as a
detour keeps its login.**
**A downloaded rule set can be looked into** (`.srs` and `.json`).
**Servers as the target** of rules and DNS servers. **Xray WARP configs work in a
folder**, and their noise becomes AmneziaWG fields. **A manual node choice in a
group now survives rebuild and restart.** Home filters are remembered,
subscriptions refresh in parallel, and an auto group's folder or subscription
member can be filtered by node name.

**Стабильный релиз поверх [v2.26.2](https://github.com/Leadaxe/LxBox/releases/tag/v2.26.2).**

**Ядро `v1.14.7-lx.49`**: авто-группа fastest уходит с мёртвого узла за
секунды, а приманки AmneziaWG уходят ровно как записаны. **Узел Tailscale в
роли detour не теряет вход.**
**Скачанный набор правил можно посмотреть** (`.srs` и `.json`). **Серверы как
цель** правил и DNS-серверов. **Xray-конфиги WARP работают в папке**, а их шум
переводится в поля AmneziaWG. **Ручной выбор узла в группе переживает
пересборку и перезапуск.** Фильтры главной запоминаются, подписки обновляются
параллельно, у участника «папка/подписка» авто-группы есть фильтр по имени узла.

<details open>
<summary><h2>🇬🇧 English</h2></summary>

## ✨ New

- **Core sing-box-lx `v1.14.7-lx.49`.**
  A fastest auto group leaves a dead node within seconds instead of waiting
  for the end of the whole check, also in a group of hundreds of nodes and
  right after the VPN is switched on. Before, a large group could stay on a
  dead node for minutes. A failed connection no longer marks a node dead: it
  is retried once through another node, and a node through which connections
  keep failing gets penalties and drops below the others for a while.

  AmneziaWG decoys (`i1`…`i5`) and junk packets (`jc`) are sent exactly as
  written; `reserved` is set only on WireGuard packets. Before, on a node with
  both `reserved` and AmneziaWG fields (such as a WARP node) the core
  overwrote bytes 1–3 of each decoy with `reserved`, so a QUIC-like decoy lost
  its version bytes.

- **A downloaded rule set can be looked into.**
  The eye next to the cloud in the Rule sets block of a rule (and of a preset
  rule) opens the set as the core reads it: the number of rules and entries of
  each kind, whether the set is a flat list (any entry matches) or has rules
  that need several conditions at once, and the set as JSON with every long
  list cut to 100 entries and `… N more`. Works for `.srs` and source `.json`
  sets; with several sets in a rule, pick one by name first.

- **Search in the node pickers.**
  Every window that picks a node from a long list has a magnifier in its
  header: a chain position, the detour of a node, a folder or a subscription,
  an auto group member, the target of a rule or of a DNS server (the
  magnifier on the Servers row of its menu), and `Through` in the STUN and
  Network quality diagnostics. The list is filtered by the name and the line
  under it (protocol, address, kind, source), ignoring case; sections without
  a match are hidden, and `No matches` says when nothing is found.

- **A rule or a DNS server can go straight to a server.**
  The target of your own rule, a preset rule's outbound and the detour of a DNS
  server can now be a single root server, a Tailscale node, an auto group or a
  root hop chain. The picker has three groups: System, Directions and Servers;
  Servers stays collapsed until tapped, and a server row shows its protocol or
  kind on the right. Subscription and folder nodes are not offered, because
  their tags change on refresh. A rule whose target is missing from the build
  is left out with a warning.

- **The noise of an Xray WireGuard config becomes the node's AmneziaWG fields.**
  A WireGuard entry that dials through a `freedom` with `settings.noises` (the
  Xray config of the WARP generator) now sends that noise: fixed `hex` packets
  become `i1`…`i5`, random packets become `jc`/`jmin`/`jmax`. Delays and text
  noise have no AmneziaWG counterpart; the node says so with a note, and values
  outside the AmneziaWG limits are left out with a warning. Root servers already
  stored from such a config pick this up by themselves.

- **Filter by node name for a folder or subscription member of an auto group.**
  "Nodes of this folder/subscription…" opens a window with a regex, an invert
  switch, a full-screen node picker and a live count of matches. Only matching
  nodes join the group; a filter that matches nothing or is invalid drops the
  member instead of taking all nodes. Changing the source prefix rewrites the
  prefix inside such filters. The auto group screen now has two tabs: Settings
  and Members · N. Disabled nodes are shown dimmed in the filter windows and
  still do not join the group.

- **Home filters are remembered.**
  The node filters on Home (regex, protocols, transports, sources, ping) and the
  detour and non-matching toggles are stored for each Direction and no longer
  reset on launch. A dot on the collapsed filter panel shows that a filter is
  on.

- **Updating subscriptions by hand (⟳) runs in parallel.**
  Up to 10 subscriptions at a time and up to 4 from one host, with no pause
  between them; the config is rebuilt once at the end. Automatic updates still
  go one by one with a pause.

## 🩹 Fixed

- **A manual node choice in a group now survives rebuild and restart.**
  Picking a member of a manual group, on Home or on the group's outbound screen,
  is stored with the group (a folder's group or a subscription's `selector`).
  Before, the choice lived only in the running core.

- **Groups of a subscription can be switched off.**
  The toggle of a group from the subscription body (`urltest`, `selector`)
  now switches it off like an ordinary node, and the group stays off after a
  subscription refresh and an app restart. Before, the toggle did nothing.

- **A Tailscale node that another server dials through keeps its login.**
  When a Tailscale endpoint and a server with `detour` to it came in one JSON
  config, a rebuild with the VPN off deleted the endpoint's state, and a
  one-time key could not log it in again. The state now stays while the server
  is kept and goes when the server is deleted. A login made on 2.26.2 that is
  still on the device is kept after the update. A directory set by the node's
  own `state_directory` is never deleted, even after the node is.

- **Xray WARP and other servers that dial through another entry of their JSON config work in a folder.**
  Pasting, importing by URL or moving such a server into a folder keeps the
  entries it dials through (Xray `dialerProxy`, sing-box `detour`), for example
  the WARP generator's WireGuard with a `freedom` noise entry. Entries that
  already turned into "Unreadable entry" in a folder stay broken: delete them
  and add the server again.

- **Deleting one copy of a preset rule no longer deletes the rule-set files the other copy uses.**
  The files go when no rule uses them; the Debug API deletes them the same way.

- **URL Check follows the real route of a domain rule.**
  The test enters the core through the mode's inbound (tun-in or mixed-in), so
  rules by domain match as they do for real traffic. "Any app" no longer falls
  into the Unknown traffic preset and no longer shows a path past the VPN. On
  Connect a line under the result says that domain rules are not matched,
  because Connect sends no data.

- **When Start fails after a server was switched off for a core error, the screen shows the error the start stopped on**,
  not only the first one about the server already switched off. If the config
  can't be rebuilt after that, the screen says so.

- **Folder members show their notes correctly.**
  A server in a folder with an info-level note has the dimmed ⓘ in its protocol
  line, as in a subscription's node list. When a folder member and a root
  server share a name, each shows its own notes on the node screen, in its row
  and on Home.

- **Auto group screens read correctly at a large font.**
  Mode labels and paired fields wrap or stack instead of being cut at font
  scale 1.5; the auto-select modes and their hints are translated into Russian
  and Chinese. A group without members no longer shows the "none of its members
  is live" banner.

</details>

<details open>
<summary><h2>🇷🇺 Русский</h2></summary>

## ✨ Новое

- **Ядро sing-box-lx `v1.14.7-lx.49`.**
  Авто-группа fastest уходит с мёртвого узла за секунды, не дожидаясь конца
  всей проверки, — и в группе из сотен узлов, и сразу после включения VPN.
  Раньше большая группа могла минутами держаться на мёртвом узле. Ошибка
  соединения больше не объявляет узел мёртвым: соединение один раз
  повторяется через другой узел, а узел, через который соединения раз за
  разом не открываются, получает штрафы и на время опускается ниже остальных.

  Приманки AmneziaWG (`i1`…`i5`) и мусорные пакеты (`jc`) уходят ровно как
  записаны; `reserved` ставится только на пакеты WireGuard. Раньше у узла, где
  есть и `reserved`, и поля AmneziaWG (например, узла WARP), ядро затирало
  байты 1–3 каждой приманки значением `reserved`, и QUIC-подобная приманка
  теряла байты версии.

- **Скачанный набор правил можно посмотреть.**
  Глаз рядом с облаком в блоке Rule sets правила (и правила из пресета)
  открывает набор так, как его прочитало ядро: число правил и записей по
  видам, плоский это список (срабатывает любая запись) или в нём есть правила
  с несколькими условиями сразу, и сам набор JSON-ом, где длинные списки
  обрезаны до 100 записей с `… N more`. Работает для `.srs` и исходных `.json`;
  если наборов в правиле несколько, сначала выбирается нужный по имени.

- **Поиск в окнах выбора узла.**
  У каждого окна, где узел выбирают из длинного списка, в заголовке есть
  лупа: позиция цепочки, detour узла, папки или подписки, участник
  авто-группы, цель правила или DNS-сервера (лупа в строке Servers её меню)
  и `Through` в диагностике STUN и Network quality. Список фильтруется по
  имени и строке под ним (протокол, адрес, вид, источник) без учёта
  регистра; разделы без совпадений скрываются, а если ничего не нашлось,
  окно пишет `No matches`.

- **Правило или DNS-сервер можно направить прямо на сервер.**
  Целью собственного правила, переменной outbound правила из пресета и detour
  DNS-сервера теперь может быть одиночный корневой сервер, узел Tailscale,
  авто-группа или корневая цепочка. В пикере три группы: System, Directions и
  Servers; Servers свёрнута, пока её не раскрыть, у строки сервера справа
  протокол или вид. Узлы подписок и папок не предлагаются: их теги меняются
  при обновлении. Правило, чья цель отсутствует в сборке, пропускается с
  предупреждением.

- **Шум Xray-конфига WireGuard переводится в поля AmneziaWG узла.**
  Запись WireGuard, которая звонит через `freedom` с `settings.noises`
  (Xray-конфиг генератора WARP), теперь отправляет этот шум: фиксированные
  `hex`-пакеты становятся `i1`…`i5`, случайные — `jc`/`jmin`/`jmax`. Задержкам
  и текстовому шуму в AmneziaWG соответствия нет — узел сообщает об этом
  заметкой, а значения вне границ AmneziaWG снимаются с предупреждением.
  Корневые серверы, уже сохранённые из такого конфига, подхватывают это сами.

- **Фильтр по имени узла у участника «папка/подписка» авто-группы.**
  «Nodes of this folder/subscription…» открывает окно с регуляркой,
  переключателем invert, полноэкранным выбором узлов и живым счётчиком
  совпадений. В группу попадают только подходящие узлы; фильтр без совпадений
  или с ошибкой убирает участника, а не берёт все узлы. Смена префикса
  источника переписывает префикс внутри таких фильтров. Экран авто-группы
  теперь разделён на две вкладки: Settings и Members · N. Выключенные узлы
  показаны в окнах фильтра серыми и в группу по-прежнему не входят.

- **Фильтры главной запоминаются.**
  Фильтры узлов на главной (регулярка, протоколы, транспорт, источники, пинг)
  и переключатели detour и non-matching хранятся для каждого Направления и не
  сбрасываются при запуске. Точка на свёрнутой панели фильтров показывает, что
  фильтр включён.

- **Ручное обновление подписок (⟳) идёт параллельно.**
  До 10 подписок одновременно и до 4 с одного хоста, без пауз между ними;
  конфиг пересобирается один раз в конце. Автообновление по-прежнему идёт по
  одной подписке с паузой.

## 🩹 Исправлено

- **Ручной выбор узла в группе переживает пересборку и перезапуск.**
  Выбор участника ручной группы на главной или на экране исходящего группы
  хранится у группы (у группы папки или у `selector` подписки). Раньше выбор
  жил только в запущенном ядре.

- **Группы подписки выключаются тоглом.**
  Тогл группы из тела подписки (`urltest`, `selector`) теперь выключает её,
  как обычный узел, и группа остаётся выключенной после обновления подписки и
  перезапуска приложения. Раньше тогл ничего не делал.

- **Узел Tailscale, через который звонит другой сервер, не теряет вход.**
  Если endpoint Tailscale и сервер с `detour` на него пришли одним
  JSON-конфигом, пересборка при выключенном VPN удаляла состояние endpoint'а,
  а одноразовым ключом войти заново было нельзя. Теперь состояние живёт, пока
  есть сервер, и удаляется вместе с ним. Вход, сделанный на 2.26.2 и ещё не
  удалённый, после обновления сохраняется. Каталог, заданный узлу своим
  `state_directory`, не удаляется никогда, даже после удаления узла.

- **Xray WARP и другие серверы, которые звонят через другую запись своего JSON-конфига, работают в папке.**
  Вставка, импорт по ссылке и перенос такого сервера в папку сохраняют записи,
  через которые он звонит (Xray `dialerProxy`, sing-box `detour`), например
  WireGuard генератора WARP с записью шума `freedom`. Записи, которые в папке
  уже стали «Unreadable entry», так и останутся сломанными: удалите их и
  добавьте сервер заново.

- **Удаление одной копии правила из пресета больше не стирает файлы наборов, которыми пользуется другая копия.**
  Файлы удаляются, когда ими не пользуется ни одно правило; Debug API удаляет
  их так же.

- **URL Check идёт настоящим маршрутом правила по домену.**
  Проверка входит в ядро через inbound режима (tun-in или mixed-in), поэтому
  правила по домену срабатывают как для настоящего трафика. «Any app» больше
  не попадает в пресет Unknown traffic и не показывает путь мимо VPN. На
  Connect под результатом есть строка: правила по домену не проверяются,
  потому что Connect не передаёт данных.

- **Когда старт не удался после выключения сервера из-за ошибки ядра, экран показывает ошибку, на которой старт остановился**,
  а не только первую — про уже выключенный сервер. Если после этого конфиг не
  пересобрался, экран так и говорит.

- **Члены папки правильно показывают свои пометки.**
  У сервера в папке со сведениями уровня info есть приглушённый ⓘ в строке
  протокола, как в списке узлов подписки. Если у члена папки и сервера в корне
  одно имя, каждый показывает свои пометки — на экране узла, в своей строке и
  на главной.

- **Экраны авто-группы читаются при крупном шрифте.**
  Подписи режимов и парные поля переносятся или встают столбцом, а не
  обрезаются при масштабе шрифта 1.5; режимы авто-выбора и подсказки к ним
  переведены на русский и китайский. У группы без участников больше нет плашки
  «none of its members is live».

</details>

---

## Install / Установка

```bash
adb install -r LxBox-v2.26.3-arm64-v8a.apk
```

Без uninstall! Поверх существующей установки. Настройки и подписки сохранятся.

No uninstall needed — install over the existing one. Settings and subscriptions
are preserved.

---

Previous release / Предыдущий релиз: [v2.26.2](docs/releases/v2.26.2.md).
