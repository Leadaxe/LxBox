# L×Box v2.27.0-rc.4

**The fourth release candidate on core 1.15, on top of [v2.26.5](https://github.com/Leadaxe/LxBox/releases/tag/v2.26.5).**

What is new since [v2.27.0-rc.3](https://github.com/Leadaxe/LxBox/releases/tag/v2.27.0-rc.3):

- **A server picked in a group while the VPN is off is used when the VPN
  starts.** In a group with manual choice the core itself remembers the
  last server. A pick made with the VPN off (on the group screen, in the
  group editor, or as a Direction's default server) reached only the app
  settings: the screen showed the new server, and the VPN came up through
  the old one. Now the app keeps the pick and hands it to the core right
  after the start. The VPN service does it, so a start from the tile, on
  boot or by an automation app works too, and so does a start after a
  Workspaces slot switch or a backup restore.
- **A server picked in a manual group is remembered after an app
  restart.** Before, with the VPN off the pick was refused with «Could not
  select this server», and with the VPN on it was not saved. With the VPN
  off the group screen shows the server picked in settings, not the old
  one.
- **A start from the tile after a Workspaces slot switch no longer brings
  the VPN up on the old settings.** The same for a start on boot or by an
  automation app, and after a backup restore. The VPN does not start, and
  a notification says «Settings were replaced. Open the app once — the VPN
  starts then». Opening the app rebuilds the config and starts the VPN.
- **The ⚠ marks of a config build do not disappear after an app
  restart.**
- **Usage statistics are checked and sent without the app window.** The
  summary goes the way the tunnel really runs, not the way saved in
  settings. A new install introduces itself to the server at once, without
  waiting for the first whole day.
- **Warnings on servers that go through a Direction left without
  servers.** Each such server and the Direction itself say what happens to
  the traffic: «blocked too» or «now directly». A Direction whose filter
  selects no servers warns the same way.
- **A tap on the right part of the traffic bar opens Statistics again.**
  A tap on the up/down chips still switches volume and speed.
- **Automation: an auto group's own switch is reported with the window
  closed.** `ACTIVE_NODE_CHANGED` with `reason=urltest` and the Auto
  switches counter work with the window closed and the screen off. A VPN
  start or a core restart no longer sends this event. Tasker gets the auto
  group's server at once when Auto is picked.
- **Core sing-box-lx `v1.15.0-lx.1-rc.5`.** Tailscale between two devices
  on the beta, and with the official Tailscale client 1.106 and newer,
  brings the tunnel up again: clipboard, files, SSH and exit through a
  peer failed after 25 seconds with «context deadline exceeded». Core
  memory no longer grows on connections that one side has finished and the
  other keeps open: such a connection is closed after 2 minutes without a
  byte either way. An OpenVPN server whose inline certificate came from a
  Windows file no longer fails the VPN start.

The lists below cover everything since v2.26.4, the stable v2.26.5 included.

This is a pre-release on GitHub; in Google Play it goes to Open testing. It is
not offered to users of the stable release. It carries everything from
v2.26.5 and moves the app to **core `v1.15.0-lx.1-rc.5`** on upstream
sing-box 1.15: every L×Box core change up to `v1.14.9-lx.54` is carried over,
the core has its own TCP/IP stack (gVisor is gone from it), and a VPN stop and
start no longer leaves the previous core in memory. The 1.15 core is itself a
pre-release. This beta was not run on an emulator or a phone before the
release; see Known issues.

**Subscriptions and rule sets now update with the app window closed.**
**When the core refuses a restart, the VPN stops and the main screen says
why**, instead of staying on with no traffic. Folders get **Find & replace**,
can be duplicated and can hold hop chains, an **AdGuard VPN diagnostics
report** pasted whole becomes a server, a detour can go through a server of
any folder, and an auto group is checked when the screen comes on.

**Четвёртый релиз-кандидат на ядре 1.15 поверх [v2.26.5](https://github.com/Leadaxe/LxBox/releases/tag/v2.26.5).**

Что нового после [v2.27.0-rc.3](https://github.com/Leadaxe/LxBox/releases/tag/v2.27.0-rc.3):

- **Сервер, выбранный в группе при выключенном VPN, применяется при
  запуске.** У группы с ручным выбором последний сервер помнит само ядро.
  Выбор при выключенном VPN (на экране группы, в редакторе группы или как
  сервер по умолчанию у Направления) попадал только в настройки
  приложения: экран показывал новый сервер, а VPN включался через старый.
  Теперь приложение запоминает выбор и передаёт его ядру сразу после
  запуска. Передаёт служба VPN, поэтому это работает и при запуске
  плиткой, при загрузке телефона и из приложения автоматизации, а также
  после смены набора настроек Workspaces или восстановления копии.
- **Сервер, выбранный в ручной группе, запоминается после перезапуска
  приложения.** Раньше при выключенном VPN выбор отклонялся с «Could not
  select this server», а при включённом не сохранялся. При выключенном
  VPN экран группы показывает сервер, выбранный в настройках, а не старый.
- **Запуск плиткой после смены набора настроек больше не поднимает VPN на
  старых настройках.** То же при запуске при загрузке телефона и из
  приложения автоматизации, и после восстановления копии. VPN не
  включается, уведомление говорит «Настройки заменены. Откройте приложение
  один раз — после этого VPN запустится». При открытии приложение
  пересобирает конфиг и включает VPN.
- **Отметки ⚠ после сборки конфига не пропадают после перезапуска
  приложения.**
- **Статистика проверяется и отправляется без открытого окна.** Сводка
  уходит тем путём, которым на деле работает туннель, а не тем, что
  сохранён в настройках. Новая установка представляется серверу сразу, не
  дожидаясь первого полного дня.
- **Предупреждения у серверов, которые ходят через опустевшее
  направление.** У каждого такого сервера и у самого Направления сказано,
  что будет с трафиком: «blocked too» или «now directly». Направление,
  фильтр которого не выбрал ни одного сервера, предупреждает так же.
- **Нажатие на правую часть полосы трафика снова открывает статистику.**
  Нажатие на значки отдачи и загрузки по-прежнему переключает объём и
  скорость.
- **Автоматизация: о смене сервера автогруппой сообщается и при закрытом
  окне.** `ACTIVE_NODE_CHANGED` с `reason=urltest` и счётчик Auto switches
  работают при закрытом окне и выключенном экране. Включение VPN и
  перезапуск ядра это событие больше не шлют. Tasker сразу получает сервер
  автогруппы, когда выбран Auto.
- **Ядро sing-box-lx `v1.15.0-lx.1-rc.5`.** Tailscale между двумя
  устройствами на бете и с официальным клиентом Tailscale 1.106 и новее
  снова поднимает туннель: буфер обмена, файлы, SSH и выход через соседа
  обрывались через 25 секунд с «context deadline exceeded». Память ядра
  больше не растёт на соединениях, которые одна сторона закончила, а
  другая держит открытыми: такое соединение закрывается через 2 минуты
  без единого байта в обе стороны. Сервер OpenVPN со встроенным
  сертификатом из файла Windows больше не срывает включение VPN.

Списки ниже охватывают всё после v2.26.4, включая стабильную v2.26.5.

На GitHub это pre-release; в Google Play он уходит в открытое тестирование.
Пользователям стабильной версии не предлагается. В нём всё из v2.26.5
и переход на **ядро `v1.15.0-lx.1-rc.5`** на апстримном sing-box
1.15: все доработки ядра L×Box по `v1.14.9-lx.54` перенесены, у ядра
собственный стек TCP/IP (gVisor из него убран), а остановка и запуск VPN
больше не оставляют прошлое ядро в памяти. Ядро 1.15 само пока
пре-релиз. Эта бета перед выпуском не проходила проверку на эмуляторе и
телефоне; см. «Известные проблемы».

**Подписки и наборы правил теперь обновляются и при закрытом окне
приложения.** **Если ядро отказало при перезапуске, VPN останавливается, а
главный экран говорит почему**, вместо того чтобы оставаться включённым без
трафика. У папок появились **Find & replace**, копия и цепочки внутри, **отчёт
диагностики AdGuard VPN**, вставленный целиком, становится сервером, detour
можно вести через сервер любой папки, а авто-группа проверяется при включении
экрана.

<details open>
<summary><h2>🇬🇧 English</h2></summary>

## ✨ New

- **Usage statistics, if you agree to share them.** App Settings → General
  → Usage statistics has **Share usage statistics** and **Send only through
  the VPN or proxy** (on). On the first launch of this version the app asks
  once, after the update-check question, in the window «Help improve L×Box»
  with one box. In the Google Play and GitHub versions the box is ticked and
  the window has **OK**; in the F-Droid version it is unticked. While the box
  is unticked a red note with a link to the full list is shown, and the
  buttons are **No, thanks** and **OK, send**. Back leaves statistics off.
  With sharing on, at most once a day, or less often if the statistics
  server asks, the app sends one summary of the whole days since the last
  send: the app and Android versions, the app language, the language and
  region set in the phone settings (not your location), the install day
  during the first 30 days and only the month after that, which features are
  on and what failed, as numbers only, with a random ID that is not linked
  to you. By default it leaves only while the VPN or the local proxy runs,
  after a random wait of 5–60 minutes. **See what is sent** shows the exact
  summary with the ID. **Delete my data** asks the server to delete
  everything under the ID; once the server accepts, statistics are turned
  off and the ID is erased on the device. Turning sharing off erases the ID
  too. The ID and the switches are not part of a backup, a transfer or a
  support dump. The privacy policy has a new section about it.

- **vpn-1 can be used as detour.** The main Direction now has the **Use as
  detour** checkbox in its editor, like every other Direction. With it on,
  the title gets the ⚙ mark and vpn-1 is offered in the detour picker of a
  server, a folder, a subscription and a chain position. Its role as the
  default target of rules, DNS and the default route does not change. A save
  that would leave vpn-1 without servers, because every server in it would
  go through it, is refused and the previous value stays: `This would leave
  %s without servers: every server in it would go through it. Keep at least
  one server in %s that does not use it as detour.`, where `%s` is the title
  of the main Direction, for example `VPN ①`. Before, the only way was a
  second Direction holding vpn-1.

- **New preset «Tg => ipv6» for Telegram through WARP.** Through WARP
  Telegram answers over IPv6 and not over IPv4. The preset sends Telegram to
  the IPv6 addresses of its servers and its websites (web.telegram.org,
  telegram.org, t.me) through the Direction you pick, for example WARP. IPv6
  on your own connection is not needed. Off by default.

- **A rule of several parts can take its Direction from the list.** In a Raw
  JSON rule written as an array, a part with `"outbound": "@outbound"` goes
  to the Direction chosen for the rule, with the usual picker in the rule's
  row and window. The choice is kept in backups and survives a renamed
  Direction. With no Direction chosen the rule is left out of the config
  with a warning. Same as in the desktop launcher.

- **Tailscale: an Accept routes switch on the server's Network tab.**
  Before, it could be set only when adding the server.

- **Subscriptions and rule sets update with the app window closed.**
  Android wakes the app about once an hour when a network is available. A
  subscription or rule set whose update interval has passed is downloaded
  without opening the window and without a notification, and the config is
  rebuilt: the next VPN start, including from the quick settings tile, uses
  it. A running VPN restarts on it only if the subscription's On update is
  Rebuild and reload core or Auto-restart VPN on settings change is on (for
  rule sets, only the latter). When you open the app, a blue banner says what
  was updated. With Auto-update subscriptions off the app is not woken.
  Battery saving and the firmware of some phones (Xiaomi, Huawei, Oppo and
  similar) may delay the wake-up; then the update runs when you open the app.
  Before, nothing downloaded while the window was closed.

- **Find & replace in a folder.**
  A folder gets a **Find & replace** tab between Servers and Settings: pick
  servers by a field and value (contains / equals / matches, with Not), then
  Enable, Disable or Replace. The preview lists every server it hits and what
  changes, and the button says how many will change. Replace edits the
  servers in place, like a hand edit: a link stays a link, a `.conf` stays a
  `.conf`, and detours, hop chains and groups keep pointing at the server,
  also after a rename. A change a server's form can't keep stays out, with
  the reason in the preview.

- **A server from an AdGuard VPN diagnostics report.**
  Paste the whole report from AdGuard VPN (Settings → General → Advanced →
  Diagnostic data) into Add server, a folder or the clipboard button, and it
  becomes a TrustTunnel server named by the flag and city. No line has to be
  picked out by hand. Several reports in one paste give one record with a
  node per report. The e-mail and application id from the report are not
  kept; a report with no current connection is refused with the reason.

- **Duplicate a folder.**
  **Duplicate…** in a folder's long-press menu on the Servers screen copies
  the folder with its servers, auto nodes and settings right below the
  original, under a name you give. The copy starts turned off, so its servers
  join no direction or group until you turn it on. A detour or auto node that
  points at a server of the folder points at the same server of the copy.
  Replace with a group and hop chains in the folder are not copied; a
  Tailscale server of the copy signs in as a new machine.

- **A hop chain can go into a folder and back.**
  Long press on a chain on Servers gives **Move to folder…**; inside a folder
  the chain is listed after the servers, and its long press has **Move out of
  folder**. A turned-off folder turns its chains off too; deleting a folder
  moves its chains to the top level, and the delete dialog says so. A folder
  holding only chains shows their count instead of "Empty folder". A launcher
  backup with a chain inside a folder now brings that chain in instead of
  dropping it.

- **Detour through a server in any folder.**
  The **Detour server** picker lists, after Standalone servers, a collapsed
  branch for every other enabled folder. The choice follows the server when
  it is renamed or moved; if the server is deleted the detour is cleared with
  a notice. A server whose path would come back to the one being set up is
  muted with "leads back here".

- **A spinner while an auto group checks its servers.**
  On the auto group screen a small spinner turns next to **Checking…** in the
  **Next check** row while the check runs.

- **Core sing-box-lx `v1.15.0-lx.1-rc.5`, on upstream sing-box 1.15.**
  The new upstream line (sing-box `1.15.0-beta.1`) with every L×Box core
  change up to `v1.14.9-lx.54`. The core's TUN, WireGuard, Tailscale,
  OpenVPN and OpenConnect run on its own TCP/IP stack; gVisor is gone. A VPN
  stop and start no longer leaves the previous core in memory: on an
  emulator five Stop → Start cycles added 13 MB, almost all on the first
  (v2.26.5: 36 MB, growing on every cycle). Config checks with an
  OpenConnect node no longer pile up memory either: after the first round
  the VPN process stays flat. Carried over from `lx.54`:
  A MASQUE node whose server never answers CONNECT-IP fails after 15 s
  instead of hanging, so its group can switch. A DNS query over UDP is no
  longer lost when a neighbour query resets the shared connection — most
  often the first A + AAAA pair on a fresh transport. The v2ray HTTP/2 and
  gRPC lite transports no longer leak on a failed dial.
  Closing a Tailscale node on VPN stop or reload can no longer hang inside
  the core (it was seen on routers, with many open connections on the node).
  A WireGuard or AWG node whose path died while traffic kept going through it
  reconnects from a new port in about 15 seconds; before, it could stay dead
  until the traffic stopped. UDP sessions that come in from the tailnet close
  after 5 minutes of silence (or the node's `udp_timeout`) instead of living
  until the VPN stops.
  New in `rc.5`:
  Tailscale between two devices
  on the beta, and with the official Tailscale client 1.106 and newer,
  brings the tunnel up again: clipboard, files, SSH and exit through a
  peer failed after 25 seconds with «context deadline exceeded». Core
  memory no longer grows on connections that one side has finished and the
  other keeps open: such a connection is closed after 2 minutes without a
  byte either way. An OpenVPN server whose inline certificate came from a
  Windows file no longer fails the VPN start.

- **A REALITY node with an ML-DSA-65 key says the extra check is not done.**
  A share link with `pqv` or an Xray config with `mldsa65Verify` now gives the
  node the warning `REALITY: ML-DSA-65 signature not checked`. The node
  connects as before, with the regular REALITY check. Before, the key was
  dropped silently or as an unknown link parameter.

- **A REALITY node can set the client version it declares to the server.**
  A sing-box JSON node with `tls.reality.client_version` (for example
  `0.0.1`) keeps it on import and edit, and the server sees that version.
  Before, the client always declared `26.3.27`, and a server that wants
  another version sent the node to its camouflage site (`reality
  verification failed`). A value that is not three numbers 0–255 is removed
  with a note.

## 🔄 Changed

- **A server name you set yourself is kept exactly as written.** The default
  emoji (⚡, 🏠, 🚀 and so on) is added only to a name the app makes up: a
  link with no name after `#`, a JSON node with no `tag`, a `vpn://` key with
  no profile name, a WireGuard config with no name. A server added as
  `warp-v6` stays `warp-v6`, so a rule with that target finds it. The SOCKS5,
  HTTP, Tailscale and OpenConnect forms open with the default name and its
  emoji already in the Tag field. Servers added before keep their names.

- **The app no longer forces the IP version.** Enable IPv6 is on by
  default and only gives the tunnel an IPv6 address, so IPv6 traffic can go
  through WARP even when your own network has no IPv6. The DNS strategy and
  the Resolve strategy of Traffic Processing are «Not set» by default: an app
  gets the address type it asked for. «IPv4 only» moved into the presets
  that send traffic direct (Russian domains & IPs, Russia-only services, VoWiFi, Google push),
  on by default. A rule's DNS tab has one «IP version» list (IPv4 only, IPv6
  only, Prefer IPv4, Prefer IPv6) in place of Force IPv4. Strategies the old
  IPv6 switch set become «Not set» once; a choice made by hand stays. A
  random WARP server address is IPv6 only when your network has IPv6. Same
  as in the desktop launcher.

- **A Raw JSON rule can hold several core rules.**
  Paste an array of rule objects into one rule: the parts go into the config
  in a row at the rule's place, under one name, one switch and one hit
  counter; the list row reads like `7 rules: route-options ×6, route →
  warp-v6`. When one part cannot work (its target or rule set is missing),
  the whole rule is skipped with one warning. Rules split earlier into
  "name", "name #2"… stay separate; to merge them, paste the array into one
  rule and delete the old ones.

- **Settings that work differently on core 1.15.**
  TUN `Stack`: `system` works as before, while `gvisor` and `mixed` both run
  the core's own stack. WireGuard `Datagrams per read` has no effect on this
  core. `MTU-sized send buffers` is now off by default, as the core's own
  default; On writes it to the config. The hints say so.

- **An automatic update says what it changed.**
  When an automatic update changes subscriptions or rule sets, the home
  screen shows a blue banner: `Subscriptions updated: N servers`, `Rule sets
  updated`, or `Subscriptions and rule sets updated: N servers`. A tap or the
  close button hides it; starting or reloading the VPN clears it. If the VPN
  reloaded by itself during the update, a 5-second message `Subscriptions
  updated, VPN reloaded` (or `Rule sets updated, VPN reloaded`) comes
  instead. Messages of a manual update stay for 5 seconds, have a close
  button and no longer end with "applies on next VPN start".

- **Clearer labels on the Statistics screen.**
  `Traffic by Rule` is now `Open now, by rule`; the card with the core's rule
  counters is `All rules`, its subtitle reads `⚡ connections · since …`. A
  rule row in All rules takes two lines, so long names are no longer cut to a
  few letters. Until the first counters come, the card says `No rule data`.
  Upload, Download and Connections of the top card are translated.

- **Subscription Filters: Replace writes into a list item.**
  A rule whose target path goes through a list index, such as
  `peers.0.address` of a WireGuard server, used to be skipped without a word;
  now it changes that value. An existing rule of this kind applies the next
  time the subscription's servers are loaded.

## 🐛 Fixed

- **A server picked in a group while the VPN is off is used when the VPN
  starts.** In a group with manual choice the core itself remembers the
  last server. A pick made with the VPN off (on the group screen, in the
  group editor, or as a Direction's default server) reached only the app
  settings: the screen showed the new server, and the VPN came up through
  the old one. Now the app keeps the pick and hands it to the core right
  after the start. The VPN service does it, so a start from the tile, on
  boot or by an automation app works too, and so does a start after a
  Workspaces slot switch or a backup restore.

- **A server picked in a manual group is remembered after an app
  restart.** Before, with the VPN off the pick was refused with «Could not
  select this server», and with the VPN on it was not saved. With the VPN
  off the group screen shows the server picked in settings, not the old
  one.

- **A start from the tile after a Workspaces slot switch no longer brings
  the VPN up on the old settings.** The same for a start on boot or by an
  automation app, and after a backup restore. The VPN does not start, and
  a notification says «Settings were replaced. Open the app once — the VPN
  starts then». Opening the app rebuilds the config and starts the VPN.

- **The ⚠ marks of a config build do not disappear after an app
  restart.**

- **Usage statistics are checked and sent without the app window.** The
  summary goes the way the tunnel really runs, not the way saved in
  settings. A new install introduces itself to the server at once, without
  waiting for the first whole day.

- **Warnings on servers that go through a Direction left without
  servers.** Each such server and the Direction itself say what happens to
  the traffic: «blocked too» or «now directly». A Direction whose filter
  selects no servers warns the same way.

- **A tap on the right part of the traffic bar opens Statistics again.**
  A tap on the up/down chips still switches volume and speed.

- **Automation: an auto group's own switch is reported with the window
  closed.** `ACTIVE_NODE_CHANGED` with `reason=urltest` and the Auto
  switches counter work with the window closed and the screen off. A VPN
  start or a core restart no longer sends this event. Tasker gets the auto
  group's server at once when Auto is picked.

- **Turning the VPN on with several WireGuard or AmneziaWG servers no
  longer hangs.** With tunnels built on first use and a limit on built
  tunnels, the core could get stuck while starting. The workaround of
  setting the limit to 0 is no longer needed.

- **A DNS server that belongs to a DNS group can be turned off.** Before,
  its switch sprang back with `Locked: used by Shield DNS. Remove the
  reference first.`, even when the group itself was off. The group skips
  servers that are off. A group with no enabled servers left is not written
  to the config, and its row shows ⚠ `No enabled servers in this group: it
  is not written to the config.` Before, such a group stopped the config
  from being built. DNS Final and Default Domain Resolver chosen on it use
  the first suitable server of your own DNS list meanwhile (servers that
  presets bring are skipped); the choice itself is kept. A server whose own
  `domain_resolver` points at a DNS server that is off, removed or an
  emptied group uses the Default Domain Resolver in the config instead; the
  server itself is not changed. Whenever DNS Final or Default Domain
  Resolver points at a server that is not in the config, the replacement now
  comes only from your own DNS list; before, with the Ru internet segment
  preset on, it could be the preset's Yandex servers, and all app DNS went
  there. Deleting a group member still
  requires deleting the group first. Same as in the desktop launcher.

- **Truthful texts for hop chains and detour.** The chain editor and the
  broken-chain banner no longer claim that a server stands at a chain
  position when it is only part of the Direction or group there: they say
  `position 2 (direction "VPN ①" includes "server")`. The build warning
  about a server left out of a Direction because its detour goes through
  that Direction names the Direction by its title, as in the list, and gives
  one line for the Direction and its auto twin, not two lines with tags.

- **Settings → Automation names the events in full.** Under Lifecycle it
  read `DISCONNECTED · ERROR · REVOKED`, while the broadcasts are
  `VPN_DISCONNECTED`, `VPN_ERROR` and `VPN_REVOKED`; an automation app set
  up by that label never fired. The label now shows the real names.

- **A rule edit or deletion is saved at once.** Before, it was written only
  when you left the Rules screen, and if the app was closed by the system
  before that, the change was lost.

- **The VPN no longer stays on with no traffic when the core refuses a restart.**
  When the app restarted the VPN with a new config (for example after a
  subscription updated itself and brought a server the core does not
  accept), the core dropped the working config, failed on the new one and was
  left with none: nothing worked, not even direct, and nothing said why. Now
  the VPN turns off, as when a start fails, and the notification gives the
  core's reply. The reason is also shown at the top of the main screen,
  including when the app is opened later; it goes away with ×, a new start or
  the VPN coming up.

- **Stop pressed while the VPN restarts after a settings change no longer leaves the system VPN on.**
  If Stop came in the same moment as the automatic restart, the app showed
  Stopped, but Android kept the VPN up and no traffic passed until the next
  Start and Stop. Now a tunnel opened after Stop is closed at once.

- **An auto group (Fastest) no longer goes unchecked while the screen keeps turning on and off.**
  With the screen off the core pauses, and with short screen-on spans the
  scheduled check never came. Now a Fastest group whose check came due is
  checked a few seconds after the screen comes on (background mode Always;
  Lazy — after deep sleep); groups without traffic or off the route in use,
  Hold and balancer groups are left alone. **Next check** no longer makes up
  a time: more than 30 s late it reads `Overdue`.

- **A VPN start refused over a rule's DNS options names the rule.**
  When the DNS options of a rule point at a rule set of IP addresses only,
  the core refuses to start. Instead of the core's raw line the popup now
  reads `Rule “…” stops the VPN from starting: its DNS options use a rule-set
  of IP addresses only. Turn off DNS options in this rule.` The hint under
  the DNS options of such a rule says the same: `Works only with rule-sets
  that contain domains. An IP-only rule-set here stops the VPN from
  starting.`

- **An OpenConnect node shows why it is not connected.**
  The node screen opened from Home has a `Status` line on Overview:
  Connected, Connecting…, Waiting for sign-in or Error. On an error the
  core's text is shown under it; when the gateway's certificate is not
  trusted, also `The server's certificate is not trusted. Pin it on the
  OpenConnect tab of the node.` Before, the reason was only in the log.

- **Get WARP (Auto) says when another VPN holds the phone's network.**
  If the L×Box VPN is off but the phone's traffic still goes through a VPN,
  the test stops at once with `Not ready: another VPN is using this phone's
  network. Turn it off, then try again.` instead of ending with "no working
  WARP server". The screen also stays on while the candidates are tested:
  with the screen off the phone put the app to sleep and the test stalled.

- **An Amnezia `vpn://` key without a `#name` keeps the server's name**
  from the key itself (its description, else its host) instead of being
  called `WireGuard`. Servers added before keep their name.

- **Import from file says when the file is a zip archive.**
  Instead of `No valid outbounds in JSON`: `This is a zip archive. Extract
  the .conf files from it first, then import them.` — for example, for
  WireGuard's "Export tunnels to zip file". The guide
  [Moving to L×Box from WireGuard and AmneziaVPN](https://github.com/Leadaxe/LxBox/blob/main/docs/MIGRATION.md) shows
  the steps.

- **A hop chain and an auto group on the Servers screen have a long-press menu with Delete,**
  like the other rows. The confirmation of a hop chain says that chains and
  groups using it are rebuilt without it.

- **The server / group details screen is fully translated.** Parameters,
  Type, Server, Mode, Pool, Route and the other labels no longer stay in
  English in Russian and Chinese.

- **English counts at one read "1 node", "1 server",** not "1 nodes" — in
  the subscription node count, Find & replace and the summary after
  restoring a backup.

- **Restoring your own backup no longer reports "unknown keys skipped"** for
  the hidden hop chain notice and the support-methods cache, and a hidden
  hop chain notice stays hidden.

- **The Private IPs rule from a launcher file arrives turned on,** with the
  same outbound. Before, after Transfer to desktop → Import it came turned
  off, and local network traffic went through the proxy.

- **A rule set whose server sends the same file again no longer counts as updated**
  and no longer shows `Rule sets updated`.

- **The Statistics screen no longer polls the rule counters while the app is in the background.**

- **Several links pasted at once into Add server all become servers** — one
  record with a node per link, for any scheme. Two `tt://` links were refused
  as one broken link. Each subscription address (http/https) in the paste
  becomes a subscription of its own; several of them went as one address and
  got a 404.

- **Every node of a pasted list of links gets the default emoji,** not only
  the first; nodes with a flag keep it.

- **An IPv6 address copied from a connection works in a rule.** Pasted
  into **IP addresses / CIDR** as `[2a00:…]` or `[2a00:…]:443`, it was saved
  with the brackets and the VPN did not start. Brackets and port are now
  dropped; a value the core can't read is marked under the field and can't
  be saved. A rule saved before with brackets works after the update as is.

- **A core start or restart that hangs no longer leaves the VPN "on" with
  no traffic.** A restart after a settings change or a background update,
  and a start from the tile, autostart or automation, now have a time limit
  (the start's own allowance plus 20 s for a restart, at most 4 min
  20 s). Past it the VPN stops, and the main screen and the notification
  say `Stopped: Core restart did not finish in N s` (or `Core start …`). After
  a stuck core is abandoned, the VPN process exits, so the next start runs in
  a clean process.

- **A server moved out of a folder stays next to it after a restart.** Move
  out of folder and Keep servers on folder delete put the servers at the
  folder's place, but after a restart they were at the bottom of the list.

## ⚠️ Known issues

- This beta was not run on an emulator or a phone before the release; the
  core `v1.15.0-lx.1-rc.5` was checked by tests and on a router stand.
  Tailscale between devices is left to the beta testers.
- A connection whose app does not read the data already sent to it for
  longer than about 77 seconds (a paused download, a sleeping device, a
  Wi-Fi change) can be dropped or lose the rest of the data. This is a
  limit of the core's TCP stack on the 1.15 line.
- A connection that one side has finished and the other keeps open without
  a single byte for 2 minutes is now closed by the core. A request that
  waits for its answer longer than that after closing its own side breaks.
- Older versions of L×Box and the launcher don't know rules of several
  parts: importing a rules exchange file skips such a rule, and restoring a
  backup splits it into "name", "name #2"…
- A config mixin aimed at the common resolve rule by its strategy
  (`route.rules[action=resolve,strategy=prefer_ipv4]`, as in the older
  docs) no longer finds its target: the common resolve has no strategy by
  default now. Such a mixin needs to be edited by hand.
- A backup with **Use as detour** on vpn-1, opened in an older version of
  L×Box, loses the checkbox: the servers that went through vpn-1 then go
  direct, with a warning.
- The desktop launcher cannot use its main group as detour yet; this is in
  progress.

</details>

<details open>
<summary><h2>🇷🇺 Русский</h2></summary>

## ✨ Новое

- **Статистика использования, если вы согласны ею делиться.** App Settings
  → General → Usage statistics: **Share usage statistics** и **Send only
  through the VPN or proxy** (вкл.). При первом запуске этой версии
  приложение один раз, после вопроса о проверке обновлений, спрашивает об
  этом в окне «Help improve L×Box» с одной галочкой. В версиях для Google
  Play и GitHub галочка стоит, и в окне кнопка **OK**; в версии для F-Droid
  она снята. Пока галочка снята, виден красный блок со ссылкой на полный
  список и кнопки **No, thanks** и **OK, send**. «Назад» оставляет
  статистику выключенной. Со включённой статистикой приложение не чаще раза
  в сутки (или реже, если так просит сервер статистики) отправляет одну
  сводку за полные дни после прошлой отправки: версии приложения и Android,
  язык приложения, язык и регион из настроек телефона (это не
  местоположение), день установки в первые 30 дней, дальше только месяц,
  какие функции включены и что сбоило — только числами, со случайным ID, не
  связанным с вами. По умолчанию сводка уходит только при работающем VPN или
  локальном прокси, после случайной паузы 5–60 минут. **See what is sent**
  показывает сводку целиком, с ID. **Delete my data** просит сервер удалить
  всё под этим ID; когда сервер принял запрос, статистика выключается, а ID
  на устройстве стирается. Выключение статистики тоже стирает ID. ID и
  переключатели не входят в бэкап, перенос и дамп для поддержки. В политике
  конфиденциальности — новый раздел.

- **vpn-1 можно использовать как detour.** В редакторе главного Направления
  появилась галочка **Use as detour**, как у остальных Направлений. С ней к
  названию добавляется ⚙, и vpn-1 предлагается в выборе detour у сервера,
  папки, подписки и позиции цепочки. Его роль цели по умолчанию для правил,
  DNS и маршрута по умолчанию не меняется. Сохранение, после которого в
  vpn-1 не осталось бы серверов, потому что каждый шёл бы через него самого,
  отклоняется, прежнее значение остаётся: `This would leave %s without
  servers: every server in it would go through it. Keep at least one server
  in %s that does not use it as detour.`, где `%s` — название главного
  Направления, например `VPN ①`. Раньше для этого приходилось заводить
  второе Направление, в котором лежит vpn-1.

- **Новый пресет «Tg => ipv6» для Telegram через WARP.** Через WARP
  Telegram отвечает по IPv6 и не отвечает по IPv4. Пресет ведёт Telegram на
  IPv6-адреса его серверов и сайтов (web.telegram.org, telegram.org, t.me)
  через выбранное Направление, например WARP. IPv6 у вашего подключения не
  нужен. По умолчанию выключен.

- **Правило из нескольких частей может брать Направление из списка.** В
  правиле Raw JSON, записанном массивом, часть с `"outbound": "@outbound"`
  ведёт в Направление, выбранное у правила, — обычный выбор в строке и в
  окне правила. Выбор сохраняется в бэкапе и переживает переименование
  Направления. Без выбора правило не попадает в конфиг, с предупреждением.
  Так же, как в десктопном лаунчере.

- **Tailscale: переключатель Accept routes на вкладке Network сервера.**
  Раньше его можно было задать только при добавлении сервера.

- **Подписки и наборы правил обновляются и при закрытом окне приложения.**
  Android будит приложение примерно раз в час, когда есть сеть. Подписка или
  набор правил, у которых прошёл срок обновления, скачиваются без открытия
  окна и без уведомления, конфиг пересобирается, и следующий старт VPN, в том
  числе из плитки быстрых настроек, идёт на нём. Работающий VPN
  перезапускается, только если у подписки On update — Rebuild and reload core
  или включён Auto-restart VPN on settings change (для наборов правил —
  только второе). При открытии приложения синяя плашка говорит, что
  обновилось. При выключенном Auto-update subscriptions приложение не
  будится. Экономия батареи и прошивки части телефонов (Xiaomi, Huawei, Oppo
  и подобные) могут откладывать пробуждение — тогда обновление пройдёт при
  открытии приложения. Раньше при закрытом окне ничего не скачивалось.

- **Find & replace в папке.**
  У папки между Servers и Settings появилась вкладка **Find & replace**:
  выбрать серверы по полю и значению (contains / equals / matches, с Not) и
  включить, выключить или заменить значение. Предпросмотр показывает каждый
  задетый сервер и что в нём изменится, кнопка — сколько серверов
  изменится. Замена правит серверы на месте, как правка руками: ссылка
  остаётся ссылкой, `.conf` — `.conf`, detour, цепочки и группы продолжают
  указывать на сервер и после переименования. Правка, которую вид сервера не
  может сохранить, не применяется, причина видна в предпросмотре.

- **Сервер из отчёта диагностики AdGuard VPN.**
  Отчёт из AdGuard VPN (Настройки → Основное → Расширенные → Диагностические
  данные), вставленный целиком в Add server, папку или кнопкой буфера обмена,
  становится сервером TrustTunnel с флагом и городом в имени. Выбирать
  строки руками не нужно. Несколько отчётов в одной вставке дают одну запись
  с узлом на каждый. Почта и идентификатор приложения из отчёта не
  сохраняются; отчёт без текущего подключения отклоняется с причиной.

- **Копия папки.**
  **Duplicate…** в меню долгого нажатия на папку на экране Servers копирует
  папку с серверами, авто-узлами и настройками сразу под оригиналом, под
  заданным именем. Копия создаётся выключенной, и её серверы не попадают в
  направления и группы, пока её не включить. Detour или авто-узел,
  указывающие на сервер папки, в копии указывают на тот же сервер копии.
  Свёртка в группу и цепочки в папке не копируются; сервер Tailscale в копии
  входит как новая машина.

- **Цепочку можно перенести в папку и обратно.**
  Долгое нажатие на цепочку на экране Servers — **Move to folder…**; в папке
  цепочка стоит после серверов, у неё есть **Move out of folder**.
  Выключенная папка выключает и свои цепочки; при удалении папки цепочки
  уходят на верхний уровень, и диалог удаления это говорит. Папка, где только
  цепочки, показывает их число вместо «Empty folder». Бэкап лаунчера с
  цепочкой в папке теперь восстанавливает эту цепочку, а не теряет её.

- **Detour через сервер любой папки.**
  В пикере **Detour server** после Standalone servers — свёрнутая ветка на
  каждую другую включённую папку. Выбор идёт за сервером при переименовании и
  переносе; удаление сервера снимает detour с уведомлением. Сервер, путь
  которого вернулся бы к настраиваемому, приглушён с пометкой «leads back
  here».

- **Кружок, пока авто-группа проверяет серверы.**
  На экране авто-группы рядом с **Checking…** в строке **Next check**
  крутится маленький кружок, пока идёт проверка.

- **Ядро sing-box-lx `v1.15.0-lx.1-rc.5` на апстримном sing-box 1.15.**
  Новая линия апстрима (sing-box `1.15.0-beta.1`) со всеми доработками
  ядра L×Box по `v1.14.9-lx.54`. TUN, WireGuard, Tailscale, OpenVPN и
  OpenConnect в ядре работают на его собственном стеке TCP/IP, gVisor убран.
  Остановка и запуск VPN больше не оставляют прошлое ядро в памяти: на
  эмуляторе пять циклов Stop → Start добавили 13 МБ, почти всё на первом
  (v2.26.5: 36 МБ, рост на каждом цикле). Проверки конфига с узлом
  OpenConnect тоже больше не копят память: после первой серии процесс VPN
  держится ровно. Перенесено из `lx.54`:
  Узел MASQUE, чей сервер не отвечает на CONNECT-IP, через 15 с выдаёт
  ошибку, а не виснет, и группа может переключиться. DNS-запрос по UDP
  больше не теряется, когда соседний запрос сбрасывает общее соединение, —
  чаще всего первая пара A + AAAA на свежем транспорте. Транспорты v2ray
  HTTP/2 и gRPC lite больше не текут при неудачном соединении.
  Закрытие узла Tailscale при остановке и перезапуске VPN больше не может
  зависнуть в ядре (это видели на роутерах, при многих открытых соединениях
  на узле). Узел WireGuard или AWG, у которого умер путь, пока через него шёл
  трафик, переподключается с нового порта примерно за 15 секунд; раньше мог
  оставаться мёртвым, пока трафик не прекратится. UDP-сессии, пришедшие из
  tailnet, закрываются после 5 минут тишины (или `udp_timeout` узла), а не
  живут до остановки VPN.
  Новое в `rc.5`:
  Tailscale между двумя
  устройствами на бете и с официальным клиентом Tailscale 1.106 и новее
  снова поднимает туннель: буфер обмена, файлы, SSH и выход через соседа
  обрывались через 25 секунд с «context deadline exceeded». Память ядра
  больше не растёт на соединениях, которые одна сторона закончила, а
  другая держит открытыми: такое соединение закрывается через 2 минуты
  без единого байта в обе стороны. Сервер OpenVPN со встроенным
  сертификатом из файла Windows больше не срывает включение VPN.

- **Узел REALITY с ключом ML-DSA-65 предупреждает, что дополнительная проверка не идёт.**
  У ссылки с `pqv` и у Xray-конфига с `mldsa65Verify` появляется
  предупреждение `REALITY: ML-DSA-65 signature not checked`. Узел подключается
  как раньше, с обычной проверкой REALITY. Раньше ключ терялся молча или как
  неизвестный параметр ссылки.

- **Узел REALITY может задать версию клиента, которую объявляет серверу.**
  Узел sing-box JSON с `tls.reality.client_version` (например, `0.0.1`)
  сохраняет поле при импорте и правке, и сервер видит эту версию. Раньше
  клиент всегда объявлял `26.3.27`, и сервер, которому нужна другая версия,
  уводил узел на камуфляжный сайт (`reality verification failed`).
  Значение не из трёх чисел 0–255 снимается с пометкой.

## 🔄 Изменено

- **Имя сервера, которое вы задали сами, сохраняется как написано.** Значок
  по умолчанию (⚡, 🏠, 🚀 и др.) ставится только имени, которое придумывает
  приложение: ссылке без имени после `#`, JSON-узлу без `tag`, ключу
  `vpn://` без имени профиля, WireGuard-конфигу без имени. Сервер,
  добавленный как `warp-v6`, остаётся `warp-v6`, и правило с такой целью его
  находит. Формы SOCKS5, HTTP, Tailscale и OpenConnect открываются с именем
  по умолчанию и значком уже в поле Tag. Уже добавленные серверы сохраняют
  свои имена.

- **Приложение больше не навязывает версию IP.** Enable IPv6 включён по
  умолчанию и только даёт туннелю IPv6-адрес, поэтому IPv6-трафик может идти
  через WARP, даже если у вашей сети IPv6 нет. Стратегия DNS и Resolve
  strategy у Traffic Processing по умолчанию «Not set»: приложение получает
  тот тип адреса, который запросило. «IPv4 only» переехал в пресеты, которые
  ведут трафик напрямую (Russian domains & IPs, Russia-only services, VoWiFi, Google push),
  и включён по умолчанию. На вкладке DNS правила вместо Force IPv4 один
  список «IP version» (IPv4 only, IPv6 only, Prefer IPv4, Prefer IPv6).
  Стратегии, которые ставил старый переключатель IPv6, один раз становятся
  «Not set»; выбранное вручную остаётся. Случайный адрес сервера WARP
  бывает IPv6, только если у вашей сети есть IPv6. Так же, как в
  десктопном лаунчере.

- **JSON-правило может держать несколько правил ядра.**
  Массив объектов правил, вставленный в одно правило, идёт в конфиг подряд
  на месте правила, с одним именем, выключателем и счётчиком; строка списка
  выглядит как `7 rules: route-options ×6, route → warp-v6`. Если одна часть
  не может работать (нет её цели или набора правил), снимается всё правило с
  одним предупреждением. Разложенные раньше «имя», «имя #2»… остаются
  отдельными; чтобы склеить, вставьте массив в одно правило и удалите
  старые.

- **Настройки, которые на ядре 1.15 работают иначе.**
  TUN `Stack`: `system` работает как раньше, а `gvisor` и `mixed` оба
  работают на собственном стеке ядра. `Datagrams per read` у WireGuard на
  этом ядре не действует. `MTU-sized send buffers` теперь по умолчанию
  выключен, как и в самом ядре; включённый пишется в конфиг. Подсказки
  говорят об этом.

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
  с …». Строка правила в «Все правила» занимает две строки, поэтому длинные
  имена больше не обрезаются до нескольких букв. Пока счётчиков нет,
  карточка пишет «Данных по правилам нет». Подписи «Отдача», «Загрузка» и
  «Соединения» верхней карточки теперь переводятся.

- **Фильтры подписки: Replace пишет в элемент списка.**
  Правило с путём через индекс списка, например `peers.0.address` у
  WireGuard, раньше молча пропускалось, теперь меняет значение. Уже
  заведённое такое правило начнёт действовать при следующей загрузке
  серверов подписки.

## 🐛 Исправлено

- **Сервер, выбранный в группе при выключенном VPN, применяется при
  запуске.** У группы с ручным выбором последний сервер помнит само ядро.
  Выбор при выключенном VPN (на экране группы, в редакторе группы или как
  сервер по умолчанию у Направления) попадал только в настройки
  приложения: экран показывал новый сервер, а VPN включался через старый.
  Теперь приложение запоминает выбор и передаёт его ядру сразу после
  запуска. Передаёт служба VPN, поэтому это работает и при запуске
  плиткой, при загрузке телефона и из приложения автоматизации, а также
  после смены набора настроек Workspaces или восстановления копии.

- **Сервер, выбранный в ручной группе, запоминается после перезапуска
  приложения.** Раньше при выключенном VPN выбор отклонялся с «Could not
  select this server», а при включённом не сохранялся. При выключенном
  VPN экран группы показывает сервер, выбранный в настройках, а не старый.

- **Запуск плиткой после смены набора настроек больше не поднимает VPN на
  старых настройках.** То же при запуске при загрузке телефона и из
  приложения автоматизации, и после восстановления копии. VPN не
  включается, уведомление говорит «Настройки заменены. Откройте приложение
  один раз — после этого VPN запустится». При открытии приложение
  пересобирает конфиг и включает VPN.

- **Отметки ⚠ после сборки конфига не пропадают после перезапуска
  приложения.**

- **Статистика проверяется и отправляется без открытого окна.** Сводка
  уходит тем путём, которым на деле работает туннель, а не тем, что
  сохранён в настройках. Новая установка представляется серверу сразу, не
  дожидаясь первого полного дня.

- **Предупреждения у серверов, которые ходят через опустевшее
  направление.** У каждого такого сервера и у самого Направления сказано,
  что будет с трафиком: «blocked too» или «now directly». Направление,
  фильтр которого не выбрал ни одного сервера, предупреждает так же.

- **Нажатие на правую часть полосы трафика снова открывает статистику.**
  Нажатие на значки отдачи и загрузки по-прежнему переключает объём и
  скорость.

- **Автоматизация: о смене сервера автогруппой сообщается и при закрытом
  окне.** `ACTIVE_NODE_CHANGED` с `reason=urltest` и счётчик Auto switches
  работают при закрытом окне и выключенном экране. Включение VPN и
  перезапуск ядра это событие больше не шлют. Tasker сразу получает сервер
  автогруппы, когда выбран Auto.

- **Включение VPN с несколькими серверами WireGuard или AmneziaWG больше
  не зависает.** Когда туннели собираются при первом использовании и число
  собранных туннелей ограничено, ядро могло застрять на старте. Обход с
  лимитом 0 больше не нужен.

- **Сервер, входящий в DNS-группу, можно выключить.** Раньше выключатель
  возвращался с подсказкой `Locked: used by Shield DNS. Remove the reference
  first.`, даже когда сама группа выключена. Группа выключенные серверы
  пропускает. Группа, в которой не осталось включённых серверов, в конфиг
  не пишется, а в её строке ⚠ `No enabled servers in this group: it is not
  written to the config.` Раньше такая группа не давала собрать конфиг. DNS
  Final и Default Domain Resolver, выбранные на неё, на это время берут
  первый подходящий сервер вашего списка DNS (серверы пресетов
  пропускаются); сам выбор сохраняется. Сервер, у которого свой
  `domain_resolver` указывает на выключенный или удалённый DNS-сервер либо
  на опустевшую группу, в конфиге берёт Default Domain Resolver; сам сервер
  не меняется. Когда DNS Final или Default Domain Resolver указывает на
  сервер, которого нет в конфиге, замена теперь берётся только из вашего
  списка DNS; раньше при включённом пресете Ru internet segment это могли
  быть серверы Яндекса из пресета, и туда уходил весь DNS приложения.
  Удалить участника группы по-прежнему можно
  только после удаления группы. Так же, как в десктопном лаунчере.

- **Правдивые тексты у цепочек и detour.** Редактор цепочки и баннер
  сломанной цепочки больше не утверждают, что сервер стоит на позиции
  цепочки, когда он лишь входит в стоящее там Направление или группу: они
  пишут «позиция 2 (Направление «VPN ①» включает «server»)». Предупреждение
  сборки о сервере, вынутом из Направления, потому что его detour идёт
  через это Направление, называет Направление так, как в списке, и даёт
  одну строку на Направление и его авто-двойника, а не две строки с тегами.

- **Settings → Automation называет события полными именами.** Под
  Lifecycle было написано `DISCONNECTED · ERROR · REVOKED`, а сами события
  называются `VPN_DISCONNECTED`, `VPN_ERROR` и `VPN_REVOKED`; приложение
  автоматизации, настроенное по этой подписи, не срабатывало. Теперь
  подпись показывает настоящие имена.

- **Правка и удаление правила сохраняются сразу.** Раньше они записывались
  только при уходе с экрана правил, и если система закрывала приложение
  раньше, изменение терялось.

- **VPN больше не остаётся включённым без трафика, когда ядро отказало при перезапуске.**
  Перезапуск с новым конфигом — например, после автообновления подписки с
  сервером, который ядро не принимает, — гасил рабочий конфиг, падал на
  новом, и ядро оставалось без конфига: не работало ничего, даже direct, и
  без объяснений. Теперь VPN выключается, как при неудачном старте, в
  уведомлении — ответ ядра. Причина видна и сверху главного экрана, в том
  числе при открытии приложения позже; гаснет крестиком, новым стартом или
  подъёмом VPN.

- **Stop во время автоперезапуска после смены настроек больше не оставляет системный VPN включённым.**
  Если Stop совпадал с автоматическим перезапуском, приложение показывало
  Stopped, а Android держал VPN, и трафик не шёл до следующих Start и Stop.
  Теперь туннель, открытый после Stop, сразу закрывается.

- **Авто-группа Fastest больше не остаётся без проверки, когда экран то включают, то выключают.**
  При выключенном экране ядро на паузе, и при коротких включениях плановая
  проверка не приходила. Теперь группу Fastest, у которой срок проверки
  прошёл, приложение проверяет через несколько секунд после включения экрана
  (фоновый режим Always; Lazy — после глубокого сна); группы без трафика или
  не на используемом маршруте, Hold и балансер не трогаются. **Next check**
  больше не выдумывает срок: при опоздании больше 30 с пишет `Overdue`.

- **Отказ старта VPN из-за DNS-опций правила называет правило.**
  Если DNS-опции правила ссылаются на набор из одних IP-адресов, ядро не
  запускается. Вместо сырой строки ядра всплывашка теперь пишет: «Правило
  «…» не даёт VPN запуститься: его DNS-опции ссылаются на набор из одних
  IP-адресов. Выключите DNS-опции в этом правиле.» Подсказка под DNS-опциями
  такого правила говорит то же самое.

- **Узел OpenConnect показывает, почему не подключился.**
  На экране узла, открытом с главного экрана, во вкладке Overview есть
  строка `Status`: Connected, Connecting…, Waiting for sign-in или Error. При
  ошибке под ней текст ядра, а если сертификату шлюза нет доверия — ещё и
  подсказка закрепить его на вкладке OpenConnect узла. Раньше причина была
  только в журнале.

- **Get WARP (Auto) говорит, что сеть телефона занята другим VPN.**
  Если VPN L×Box выключен, а трафик телефона всё равно идёт через VPN,
  проверка сразу останавливается с текстом «Не готово: сеть телефона занята
  другим VPN. Выключите его и попробуйте снова.», а не идёт вслепую до «нет
  рабочего сервера WARP». Пока идёт проверка кандидатов, экран не гаснет: с
  погасшим экраном телефон усыплял приложение, и проверка вставала.

- **Ключ Amnezia `vpn://` без `#имя` сохраняет имя сервера** из самого ключа
  (описание, иначе адрес), а не «WireGuard». Уже добавленные серверы имя не
  меняют.

- **Импорт из файла говорит, что файл — zip-архив.**
  Вместо ложного «No valid outbounds in JSON» — что это архив и из него
  сначала нужно извлечь файлы .conf; например, для выгрузки туннелей
  WireGuard в zip. Как перенести туннели, описано в
  [Переезд на L×Box из WireGuard и AmneziaVPN](https://github.com/Leadaxe/LxBox/blob/main/docs/MIGRATION.ru.md).

- **У цепочки и авто-группы на экране Servers появилось меню долгого нажатия с Delete,**
  как у соседних строк. Подтверждение у цепочки говорит, что цепочки и
  группы, где она используется, пересобираются без неё.

- **Экран сведений о сервере и группе переведён целиком:** Parameters, Type,
  Server, Mode, Pool, Route и другие подписи больше не остаются
  по-английски в русском и китайском.

- **В английском интерфейсе счётчики на единице пишутся «1 node», «1
  server»,** а не «1 nodes» — у числа узлов подписки, в Find & replace и в
  итоге восстановления бэкапа.

- **Восстановление своего бэкапа больше не пишет «unknown keys skipped»**
  про скрытую плашку цепочки и кэш способов поддержки; скрытая плашка
  цепочки не возвращается.

- **Правило Private IPs из файла лаунчера приходит включённым,** с тем же
  выходом. Раньше после Transfer to desktop → Import оно приходило
  выключенным, и трафик локальной сети шёл в прокси.

- **Набор правил, сервер которого присылает тот же файл, больше не считается обновлённым**
  и не показывает «Наборы правил обновлены».

- **Экран статистики больше не опрашивает счётчики правил, пока приложение в фоне.**

- **Несколько ссылок, вставленных разом в Add server, становятся серверами** —
  одна запись с узлом на каждую ссылку, для любой схемы. Две ссылки `tt://`
  отвергались как одна битая. Каждый адрес подписки (http/https) во вставке
  становится своей подпиской; несколько таких уходили одним адресом и
  получали 404.

- **Эмодзи по умолчанию получает каждый узел вставленного списка ссылок,** а
  не только первый; узлы с флагом его сохраняют.

- **IPv6-адрес, скопированный с экрана соединения, работает в правиле.**
  Вставленный в **IP addresses / CIDR** как `[2a00:…]` или `[2a00:…]:443`,
  он сохранялся со скобками, и VPN не стартовал. Теперь скобки и порт
  снимаются; значение, которое ядро не прочтёт, помечается под полем и не
  сохраняется. Правило, сохранённое раньше со скобками, после обновления
  работает как есть.

- **Зависший старт или перезапуск ядра больше не оставляет VPN «включённым»
  без трафика.** У перезапуска после смены настроек или фонового обновления
  и у старта из плитки, автозапуска или автоматизации теперь есть предел
  времени (запас старта плюс 20 с на перезапуск, не больше 4 мин
  20 с). После него VPN останавливается, а главный экран и уведомление
  пишут `Stopped: Core restart did not finish in N s` (или `Core start …`).
  Брошенное зависшее ядро завершает процесс VPN, и следующий старт идёт в
  чистом процессе.

- **Сервер, вынесенный из папки, остаётся рядом с ней и после перезапуска.**
  Move out of folder и Keep servers при удалении папки ставили серверы на
  место папки, но после перезапуска они оказывались внизу списка.

## ⚠️ Известные проблемы

- Эта бета перед выпуском не проходила проверку на эмуляторе и телефоне;
  ядро `v1.15.0-lx.1-rc.5` проверено тестами и на стенде с роутером.
  Tailscale между устройствами проверяют тестеры беты.
- Соединение, по которому приложение дольше примерно 77 секунд не читает
  уже отправленные ему данные (загрузка на паузе, устройство уснуло,
  сменился Wi-Fi), может оборваться или не отдать остаток. Это предел
  стека TCP ядра на линии 1.15.
- Соединение, которое одна сторона закончила, а другая держит открытым
  без единого байта 2 минуты, ядро теперь закрывает. Запрос, который
  после закрытия своей стороны ждёт ответ дольше, обрывается.
- Старые версии L×Box и лаунчера не знают правил из нескольких частей:
  при импорте файла обмена правилами такое правило пропускается, а при
  восстановлении бэкапа делится на «имя», «имя #2»…
- Миксин конфига, нацеленный на общее правило resolve по стратегии
  (`route.rules[action=resolve,strategy=prefer_ipv4]`, как в прежней
  документации), больше не находит цель: у общего resolve теперь по
  умолчанию нет стратегии. Такой миксин нужно поправить вручную.
- Бэкап с галочкой **Use as detour** на vpn-1, открытый в старой версии
  L×Box, галочку теряет: серверы, шедшие через vpn-1, идут напрямую, с
  предупреждением.
- В десктопном лаунчере главную группу пока нельзя использовать как
  detour; это в работе.

</details>

---

## Install / Установка

```bash
adb install -r LxBox-v2.27.0-rc.4-arm64-v8a.apk
```

Без uninstall! Поверх существующей установки. Настройки и подписки сохранятся.

No uninstall needed — install over the existing one. Settings and subscriptions
are preserved.

---

Previous release / Предыдущий релиз: [v2.26.5](docs/releases/v2.26.5.md).
