# L×Box v2.26.6

**A stable release on top of [v2.26.5](https://github.com/Leadaxe/LxBox/releases/tag/v2.26.5).**

**A server, a server in a folder and a subscription node can be copied with
Duplicate**, and a taken name gets the next number: `NL` → `NL #2`. **Rules
move to another device as a link** (`lxbox://rules:…`). **When the core
refuses changed settings, the VPN keeps working**: Reload and the automatic
restart switch the refused server off, as Start does. Also: usage statistics,
if you agree to share them; vpn-1 as detour; a rule and a DNS server can go to
a server in a folder; DNS queries on the Conns tab; Path MTU in Diagnostics.
**Core `v1.14.10-lx.59`** on sing-box 1.14.10: WARP answers right after a
return to Wi-Fi, an app that uses IPv6 through a tunnel without IPv6 moves to
IPv4 at once, the balancer keeps a whole site on one server, and turning the
VPN on with many WireGuard or AmneziaWG servers no longer hangs.

**Стабильный релиз поверх [v2.26.5](https://github.com/Leadaxe/LxBox/releases/tag/v2.26.5).**

**Сервер, сервер в папке и узел подписки можно скопировать через
Duplicate**, а занятое имя получает следующий номер: `NL` → `NL #2`.
**Правила переносятся на другое устройство ссылкой** (`lxbox://rules:…`).
**Если ядро не принимает изменённые настройки, VPN продолжает работать**:
Reload и автоперезапуск выключают отвергнутый сервер так же, как Start. А ещё:
статистика использования, если вы согласны ею делиться; vpn-1 как detour;
правило и DNS-сервер можно вести на сервер в папке; DNS-запросы на вкладке
Conns; Path MTU в Diagnostics. **Ядро `v1.14.10-lx.59`** на sing-box 1.14.10:
WARP отвечает сразу после возврата на Wi-Fi, приложение, которое идёт по IPv6
через туннель без IPv6, сразу переходит на IPv4, балансировщик держит весь
сайт на одном сервере, а включение VPN со многими серверами WireGuard или
AmneziaWG больше не зависает.

<details open>
<summary><h2>🇬🇧 English</h2></summary>

## ✨ New

- **Duplicate a server.** Long press on a standalone server on the Servers
  screen, or on a server on the folder screen, gives **Duplicate**. The copy
  appears right below the original, turned off, named `NL #2` (`NL #3` if that
  is taken). On the subscription screen a node's long-press menu has
  **Duplicate to servers**: the copy becomes a standalone server right below
  the subscription, made from the node's link, and later updates of the
  subscription do not change it. Turn a copy on when it is ready: then it joins
  every Direction and group next to the original.

- **Rules move to another device as a link.** Routing → Rules → ⋮ → **Export
  rules...** has **Copy as link** next to the file: the rules you pick and the
  DNS servers they use go into one `lxbox://rules:…` link of up to 4000
  characters, short enough for a chat message. **Import rules...** asks **From
  file** or **From link**; the link field also takes the `https://` address of
  a rules file. A tap on such a link in a browser or a messenger opens L×Box.
  Nothing changes before you confirm: the preview lists the rules with
  checkboxes, what does not come in and why, and what is adjusted. A rule whose
  name you already have comes in as `X #2` instead of being skipped. A rule
  whose target does not exist here goes to `vpn-1` and comes turned off.
  Presets are not transferred. The desktop launcher reads the same files and
  links.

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
  after a random wait of 5–60 minutes, also with the app window closed.
  **See what is sent** shows the exact summary with the ID, and under it the
  time of the last send (`Last sent: 14 Dec, 09:12`) or `Not sent yet`.
  **Delete my data** asks the server to delete everything under the ID; once
  the server accepts, statistics are turned off and the ID is erased on the
  device. Turning sharing off erases the ID too. The ID and the switches are
  not part of a backup, a transfer or a support dump. The privacy policy has
  a new section about it.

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

- **A rule and a DNS server can go to a server in a folder.** The target
  list gets a collapsed branch for every folder that is on, after Servers, as
  in the Detour server list. The rule follows the server when it is renamed or
  moved and when the folder prefix changes; deleting the server or the folder
  asks for another target. A standalone server renamed while it is off no
  longer loses its rules. Subscription servers are still not offered.

- **DNS queries on Statistics → Conns.** Two buttons above the list,
  Connections and DNS, choose what it shows. With DNS on, each query has its
  app, name, answer or failure reason (NXDOMAIN, SERVFAIL and so on) and
  server. DNS is off when the tab opens.

- **Traffic Processing: Fast fail for unsupported traffic and Allow moving
  this rule.** **Fast fail for unsupported traffic** (on) refuses a
  connection at once when the selected tunnel cannot carry it, for example
  IPv6 through a server without IPv6: the app moves to IPv4 in a fraction of
  a second instead of hanging on a dead connection. **Allow moving this rule**
  (off, for advanced users) lets you drag Traffic Processing in the rules
  list; rules placed above it run before sniffing and DNS hijacking. Turned
  off again, the rule returns to the top. The line under a preset in the
  Routing list names its changed settings as its window does: `Allow moving
  this rule: on`, not `move_enabled: true`.

- **A balancer keeps a whole site on one server.** The domain chip of a
  balancer group now goes by the site, so `auth.example.com` and
  `api.example.com` use the same server as `example.com`. The tick
  **+ no domain → by app, no app → by address** under the chips (on by
  default) adds the fallbacks. A new group starts with the app and domain
  chips. A group saved before shows the domain chip without the tick and goes
  by site after its next save.

- **Test enabled only** in the test menu of a subscription and of a folder.
  It tests only the servers that are on; the ones that are off get no result.
  It works without a previous test.

- **A Direction set to another Direction shows what is selected in it.**
  With the VPN on, the main screen reads like `vpn-3 → Direct`. The chain
  editor names a Direction by its title, for example `VPN masque · vpn-5`.

- **Path MTU in Diagnostics.** Menu → Diagnostics has a Path MTU tab with the
  same block as on the `direct` node. The gear in the block header opens
  **Upper limit**: empty — the search goes up to the interface MTU as before;
  a number from 576 to 9000 probes sizes up to that value, above the interface
  MTU too. The setting is not stored. A result that reached the interface MTU
  says so: `The limit is the interface MTU (1500), it is set by the network,
  not by L×Box`.

- **ip.wtf among the ready checks** of a server and of URL check. It shows
  the exit address with its country, city and provider, so the exit can be
  compared with IP info.

- **A subscription row on the Servers screen shows its quota and expiry** on
  a second line, in the same words as the subscription screen: `12.30 GB /
  50.00 GB used`, `18 days left` or `Expired`. With no data from the provider
  there is no line.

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

- **Core sing-box-lx `v1.14.10-lx.59`, on upstream sing-box 1.14.10.**
  WARP over WireGuard answers within a fraction of a second after the phone
  changes its address, for example on a return to Wi-Fi, instead of staying
  silent for 15–20 seconds. Hysteria 2, TUIC and Hysteria keep the order of
  incoming UDP packets. A delay check trusts a root certificate set in the
  config. A site blocked by a `reject` rule on its domain no longer opens when
  the browser repeats the attempt over QUIC. A tunnel without IPv6 can refuse
  an IPv6 connection at once (the Fast fail switch above). The balancer can
  keep a whole site on one server (the domain chip above). Turning the VPN on
  no longer hangs when an auto group checks many WireGuard or AmneziaWG
  servers right after the start: a group of 50 WARP servers could hold the
  start for 4 minutes. A core restart no longer keeps the previous core in
  memory. A server on the way can no longer crash the core with a crafted
  compressed certificate. An OpenVPN server whose inline certificate came from
  a Windows file no longer fails the VPN start. A connection that one side has
  finished and the other keeps open is closed after 2 minutes without a byte
  either way, so the core's memory no longer grows on them. WireGuard comes
  back after a failed restore on a network change. MASQUE in `auto` mode no
  longer gets stuck on HTTP/2, and XHTTP headers from the server settings
  match regardless of letter case.

## 🔄 Changed

- **Every server has its own name, and a taken name gets the next number.**
  Saving a server under a name another of your servers already has, in any
  folder and even when it is off, opens a window that shows who has it and
  offers a free one, such as `NL #2`. A server you add, paste, move or bring
  in from a backup gets a free name by itself, and the rules, links and DNS
  servers that use it follow; so does a server whose name a new folder prefix
  makes taken. The next number is counted on: `NL` becomes `NL #2`, `NL #4`
  becomes `NL #5` (older versions wrote `NL-2`). Repeated names inside one
  subscription get the same numbers on its next update, and the subscription
  screen shows and copies each such node under that name (`QX #2`); a copy
  made later skips it and is `QX #3`. A rule imported under a taken name comes
  in as `X #2` instead of being skipped.

- **Duplicate… of a folder asks for the copy's name and Tag prefix.** Both
  are filled in the same way (`Home` → `Home #2`, `Home #4` → `Home #5`) and
  both can be edited. With its own prefix the copy's servers keep their names.

- **A config the core refuses no longer turns a working VPN off.** Before a
  restart (Reload, Auto-restart VPN on settings change, a subscription set to
  reload after its update, a tap on the button after a change) the core
  checks the new config. If it refuses a server, that server is switched off
  the way Start does it while the VPN keeps working, and then the new config
  is applied; the banner names the servers: `The core rejected it, so it was
  turned off to apply the new settings: …`. A refusal that is not about a
  server leaves the VPN on the settings it runs and shows `Reload failed: …`.
  An automatic update with the app window closed is not covered: there the VPN
  stops with the reason, as before.

- **A rule the core would refuse is fixed by the build.** This core refuses a
  config where a `reject` or `route-options` rule has a key its action does not
  take; before, such a key was ignored. Rules written as Raw JSON can have
  one. The build now removes the key, and the warning names the rule. A rule
  that loses its only condition this way is left out, so it never catches all
  traffic.

- **A server name you set yourself is kept exactly as written.** The default
  emoji (⚡, 🏠, 🚀 and so on) is added only to a name the app makes up: a
  link with no name after `#`, a JSON node with no `tag`, a `vpn://` key with
  no profile name, a WireGuard config with no name. A server added as
  `warp-v6` stays `warp-v6`, so a rule with that target finds it. The SOCKS5,
  HTTP, Tailscale and OpenConnect forms open with the default name and its
  emoji already in the Tag field. Servers added before keep their names.

- **The app no longer forces the IP version.** Enable IPv6 stays off by
  default; turned on, it only gives the tunnel an IPv6 address, so IPv6 traffic
  can go through WARP even when your own network has no IPv6. The DNS strategy and
  the Resolve strategy of Traffic Processing are «Not set» by default: an app
  gets the address type it asked for. «IPv4 only» moved into the presets
  that send traffic direct (Russian domains & IPs, Russia-only services,
  VoWiFi, Google push), on by default. A rule's DNS tab has one «IP version»
  list (IPv4 only, IPv6 only, Prefer IPv4, Prefer IPv6) in place of Force
  IPv4. Strategies the old IPv6 switch set become «Not set» once; a choice
  made by hand stays. A random WARP server address is IPv6 only when your
  network has IPv6. Same as in the desktop launcher.

- **Find & replace in a folder looks and works like subscription Filters.**
  The tab is now a list of rules, each opened in the same editor as a
  subscription rule: several conditions joined by AND / OR, Not and
  Case-sensitive, **Set whole value** or **Substitute part** for Replace.
  Several rules run in one Apply, top to bottom. A rule with no value acts on
  every server of the folder. The rules still run once and are not kept. The
  Path fields of the rule editor, in a folder and in a subscription, suggest
  the paths of the servers.

- **The MTU of an AmneziaWG server is no longer lowered.** A value from a
  link, a `.conf`, a `vpn://` profile or a subscription used to be replaced
  with 1280. Now it is used as written, for saved servers too; above 1360 the
  server gets a warning. A server without an MTU gets 1360 instead of 1280.
  Plain WireGuard and the WARP servers the app creates are not affected.
  **If an AmneziaWG server connects but no data goes through after the
  update, set its MTU to 1360, and if that does not help, to 1280.**

- **FakeIP hands out IPv6 addresses from `2001:2::/48`** instead of
  `fc00::/18`. Chrome and Edge treat `fc00::` addresses as a local network and
  blocked a site's images and scripts when the page came over a fake IPv4
  address and the rest over a fake IPv6 one. A range typed by hand stays; the
  core forgets the old fake addresses once.

- **A backup with a value this version does not know is restored without
  it.** Such a value used to go into the settings and then into the core
  config. Now the current value stays, or the default if there is none, and
  the rest of the backup is applied; the same goes for a desktop transfer
  file. An empty value no longer keeps the VPN from starting. The restore
  summary says `3 settings not applied` instead of `3 unknown keys skipped`.
  The summary after importing a desktop transfer file names what was
  imported, for example `Imported. Servers: 3, folders: 1`, instead of
  `Imported 0 rules and 4 settings`; importing the same file again says that
  nothing has changed. A long summary stays on screen for 10 seconds.

- **Debug API checks requests strictly.** A body field that would not be
  applied, a field of another record kind or of another request, and a value
  outside a fixed list are answered with 400 that names them, and nothing is
  written; before, a typo was lost under a success answer and could erase
  stored groups or order. `PATCH /subs/{id}` takes `raw`, the server's own
  text, saved as on the Source tab. A server used by a rule, the default route
  or a DNS server is not deleted without `?target=` (409 with the
  references). A save under a taken name gets 409 with a `suggested` free
  name. `POST /backup/import` answers again before the restart.
  `POST /action/pathmtu` takes `limit=`.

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

- **Turning the VPN on with several WireGuard or AmneziaWG servers no
  longer hangs.** The workaround from the v2.26.5 notes, Built tunnels limit
  0, is no longer needed.

- **Settings imported with Merge onto a new phone no longer keep the factory
  VPN ① and VPN ②.** The filter of VPN ① from the file was lost, a VPN ②
  removed on the old phone appeared, presets turned off or removed there came
  back. Routing never changed on this phone is now taken from the file whole,
  and the import window says `Not changed on this phone: taken from the file`
  under Routing. A preset that both the phone and the file have keeps its
  state on the phone, on or off, with its settings.

- **The ⚠ marks of a config build do not disappear after an app
  restart.**

- **Warnings on servers that go through a Direction left without
  servers.** Each such server and the Direction itself say what happens to
  the traffic: «blocked too» or «now directly». A Direction whose filter
  selects no servers warns the same way.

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
  there. Deleting a group member still requires deleting the group first.
  Same as in the desktop launcher.

- **Closed connections leave the Conns list after 30 seconds.** Without new
  traffic they used to stay for minutes, and could come back after being
  removed.

- **Profiler keeps recording after Reload.** After Reload with the VPN on,
  the recording looked active but got no new events until it was switched
  off and on; the connection list in Statistics had the same break. The
  Profiler also no longer records one connection twice: its traffic was
  counted twice in the domain and IP lists, and Statistics could show a live
  connection as closed.

- **Path MTU and the MTU it recommends are no longer too high.** The ping
  packets were 8 bytes smaller than the size shown next to them, so the
  result and the recommended WireGuard / AWG and MASQUE MTU were 8 bytes too
  high. The MASQUE recommendation also left out the headers of the outer
  packet: now it is Path MTU − 79 (− 99 for an IPv6 target) instead of − 51.
  A tunnel with such an MTU connects and small requests pass, but HTTPS pages
  can hang. **If you set a server's MTU from this measurement, measure
  again.**

- **XHTTP headers are no longer lost on import.** The `headers` block of an
  XHTTP server from Xray JSON or from a link was dropped, and a server or CDN
  that expects its own header did not answer. Now the headers reach the core
  and stay in the link when you share the server. A Trojan link reads all
  XHTTP settings from `extra`, as VLESS and VMess links do; values in `extra`
  with `+` or `%` are no longer changed.

- **Copy server + detour keeps the chain.** Each copied hop points its
  detour at the next one; before, the pasted servers lost the chain.

- **OpenConnect sign-in form: no false note about a saved password.** The
  form said the password saved in the server settings was probably wrong even
  when no password was saved. Enter in Username now goes to Password.

- **Truthful texts for hop chains and detour.** The chain editor and the
  broken-chain banner no longer claim that a server stands at a chain
  position when it is only part of the Direction or group there: they say
  `position 2 (direction "VPN ①" includes "server")`. The build warning
  about a server left out of a Direction because its detour goes through
  that Direction names the Direction by its title, as in the list, and gives
  one line for the Direction and its auto twin. A Direction without its own
  name is shown once in a chain, not as `⚙ vpn-4 · vpn-4`.

- **The rule editor fits a narrow screen.** The comparison list no longer
  runs out of its box, and the Path field keeps the typed path on Done
  instead of taking the first suggestion.

- **Settings → Automation names the events in full.** Under Lifecycle it
  read `DISCONNECTED · ERROR · REVOKED`, while the broadcasts are
  `VPN_DISCONNECTED`, `VPN_ERROR` and `VPN_REVOKED`; an automation app set
  up by that label never fired. The label now shows the real names.

- **Automation: an auto group's own switch is reported with the window
  closed.** `ACTIVE_NODE_CHANGED` with `reason=urltest` and the Auto
  switches counter work with the window closed and the screen off. A VPN
  start or a core restart no longer sends this event. Tasker gets the auto
  group's server at once when Auto is picked.

- **A rule edit or deletion is saved at once.** Before, it was written only
  when you left the Rules screen, and if the app was closed by the system
  before that, the change was lost.

- **A tap on the right part of the traffic bar opens Statistics again.**
  A tap on the up/down chips still switches volume and speed.

- **The log no longer marks the app's own lines from the VPN service as core
  lines**, such as `[vpn] …`.

- **The "Config changed" banner no longer goes by an old config after a slow
  Reload.** When the core took longer than about six seconds to restart, the
  app kept the previous config as the running one.

## ⚠️ Known issues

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

- **Копия сервера.** Долгое нажатие на одиночный сервер на экране Servers
  или на сервер на экране папки — **Duplicate**. Копия появляется сразу под
  оригиналом, выключенной, с именем `NL #2` (`NL #3`, если оно занято). На
  экране подписки в меню долгого нажатия на узел — **Duplicate to servers**:
  копия становится одиночным сервером сразу под подпиской, собранным из
  ссылки узла, и следующие обновления подписки её не меняют. Включите копию,
  когда она готова: тогда она войдёт во все Направления и группы рядом с
  оригиналом.

- **Правила переносятся на другое устройство ссылкой.** Routing → Rules → ⋮
  → **Export rules...**: рядом с файлом — **Copy as link**, выбранные
  правила и DNS-серверы, которыми они пользуются, укладываются в одну ссылку
  `lxbox://rules:…` до 4000 знаков — её можно отправить в чат. **Import
  rules...** спрашивает **From file** или **From link**; поле ссылки
  принимает и адрес `https://` файла правил. Нажатие на такую ссылку в
  браузере или мессенджере открывает L×Box. До подтверждения ничего не
  меняется: предпросмотр показывает правила с галочками, что не войдёт и
  почему, что будет поправлено. Правило, имя которого у вас уже есть,
  приходит как `X #2`, а не пропускается. Правило, цели которого здесь нет,
  ведёт в `vpn-1` и приходит выключенным. Пресеты не переносятся. Десктопный
  лаунчер читает те же файлы и ссылки.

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
  локальном прокси, после случайной паузы 5–60 минут, в том числе при
  закрытом окне приложения. **See what is sent** показывает сводку целиком,
  с ID, а под ней — время последней отправки (`Last sent: 14 Dec, 09:12`)
  или `Not sent yet`. **Delete my data** просит сервер удалить всё под этим
  ID; когда сервер принял запрос, статистика выключается, а ID на
  устройстве стирается. Выключение статистики тоже стирает ID. ID и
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

- **Правило и DNS-сервер можно направить на сервер в папке.** В списке цели
  после Servers у каждой включённой папки своя свёрнутая ветка, как в выборе
  Detour server. Правило идёт за сервером при переименовании, переносе и
  смене префикса папки; удаление сервера или папки спрашивает другую цель.
  Одиночный сервер, переименованный выключенным, больше не теряет свои
  правила. Серверов подписок в списке по-прежнему нет.

- **DNS-запросы в Statistics → Conns.** Две кнопки над списком,
  Connections и DNS, выбирают, что показывать. С включённой DNS у каждого
  запроса видны приложение, имя, ответ или причина сбоя (NXDOMAIN, SERVFAIL
  и т. п.) и сервер. При открытии вкладки DNS выключена.

- **Traffic Processing: Fast fail for unsupported traffic и Allow moving
  this rule.** **Fast fail for unsupported traffic** (вкл.) сразу отказывает
  соединению, которое выбранный туннель не может провести, например IPv6
  через сервер без IPv6: приложение за доли секунды переходит на IPv4, а не
  висит на мёртвом соединении. **Allow moving this rule** (выкл., для
  опытных пользователей) позволяет перетаскивать Traffic Processing в списке
  правил; правила выше него выполняются до анализа трафика и перехвата DNS.
  Если настройку выключить, правило возвращается наверх. Строка под пресетом
  в списке Routing называет изменённые настройки так же, как его окно:
  `Allow moving this rule: on`, а не `move_enabled: true`.

- **Балансировщик держит весь сайт на одном сервере.** Чип домена у группы
  с балансировкой теперь работает по сайту: `auth.example.com` и
  `api.example.com` идут через тот же сервер, что `example.com`. Галочка
  **+ no domain → by app, no app → by address** под чипами (по умолчанию
  включена) добавляет запасные варианты. Новая группа начинается с чипов
  приложения и домена. Группа, сохранённая раньше, показывает чип домена без
  галочки и переходит на сайт при следующем сохранении.

- **Test enabled only** в меню проверки подписки и папки. Проверяет только
  включённые серверы, у выключенных результата нет. Работает и без прошлой
  проверки.

- **Направление, выбранное в другом Направлении, показывает свой выбор.**
  При включённом VPN главный экран пишет, например, `vpn-3 → Direct`.
  Редактор цепочки называет Направление его названием, например
  `VPN masque · vpn-5`.

- **Path MTU в Diagnostics.** В меню → Diagnostics появилась вкладка Path
  MTU с тем же блоком, что у узла `direct`. Шестерёнка в заголовке блока
  открывает **Upper limit**: пусто — поиск идёт до MTU интерфейса, как
  раньше; число от 576 до 9000 — пробуются размеры до него, в том числе
  выше MTU интерфейса. Настройка не сохраняется. Итог, дошедший до MTU
  интерфейса, говорит об этом: `The limit is the interface MTU (1500), it
  is set by the network, not by L×Box`.

- **ip.wtf среди готовых проверок** сервера и URL check. Показывает адрес
  выхода, страну, город и провайдера — выход можно сверить с IP info.

- **Строка подписки на экране Servers показывает трафик и срок** второй
  строкой, теми же словами, что экран подписки: `12.30 GB / 50.00 GB used`,
  `18 days left` или `Expired`. Если провайдер этих данных не даёт, строки
  нет.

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

- **Ядро sing-box-lx `v1.14.10-lx.59` на апстримном sing-box 1.14.10.**
  WARP через WireGuard отвечает за доли секунды после смены адреса
  телефона, например при возврате на Wi-Fi, а не молчит 15–20 секунд.
  Hysteria 2, TUIC и Hysteria не переставляют входящие UDP-пакеты. Проверка
  задержки доверяет корневому сертификату из конфига. Сайт, запрещённый
  правилом `reject` по домену, больше не открывается, когда браузер
  повторяет попытку по QUIC. Туннель без IPv6 может сразу отказать
  IPv6-соединению (выключатель Fast fail выше). Балансировщик может держать
  весь сайт на одном сервере (чип домена выше). Включение VPN больше не
  зависает, когда авто-группа сразу после старта проверяет много серверов
  WireGuard или AmneziaWG: группа из 50 серверов WARP могла держать старт
  4 минуты. Перезапуск ядра больше не оставляет прежнее ядро в памяти. Узел
  на пути больше не может уронить ядро специально сжатым сертификатом.
  Сервер OpenVPN со встроенным сертификатом из файла Windows больше не
  срывает включение VPN. Соединение, которое одна сторона закончила, а
  другая держит открытым, закрывается через 2 минуты без единого байта в обе
  стороны, и память ядра на таких больше не растёт. WireGuard
  восстанавливается после неудачного подъёма при смене сети. MASQUE в режиме
  `auto` больше не застревает на HTTP/2, а заголовки XHTTP из настроек
  сервера подходят без учёта регистра.

## 🔄 Изменено

- **У каждого сервера своё имя, а занятое получает следующий номер.** Если
  сохранить сервер под именем, которое уже носит другой ваш сервер, в любой
  папке и даже выключенный, откроется окно: кто носит это имя, и свободное,
  например `NL #2`. Добавленный, вставленный, перенесённый или пришедший из
  бэкапа сервер сам получает свободное имя, и правила, ссылки и DNS-серверы
  на него идут за ним; так же — сервер, чьё имя оказалось занято после смены
  префикса папки. Номер считается дальше: `NL` становится `NL #2`, `NL #4` —
  `NL #5` (старые версии писали `NL-2`). Повторы имён внутри одной подписки
  получают такие же номера при её следующем обновлении, и экран подписки
  показывает и копирует такой узел под этим именем (`QX #2`); копия,
  сделанная позже, его обходит и получает `QX #3`. Правило, импортированное
  под занятым именем, приходит как `X #2`, а не пропускается.

- **Duplicate… у папки спрашивает имя копии и Tag prefix.** Оба заполнены
  по одному правилу (`Home` → `Home #2`, `Home #4` → `Home #5`), оба можно
  поправить. Со своим префиксом серверы копии сохраняют имена.

- **Конфиг, который не принимает ядро, больше не выключает работающий VPN.**
  Перед перезапуском (Reload, Auto-restart VPN on settings change, подписка с
  перезапуском после обновления, нажатие кнопки после изменения) ядро
  проверяет новый конфиг. Если оно отвергает сервер, этот сервер
  выключается так же, как при Start, VPN всё это время работает, а потом
  применяется новый конфиг; плашка называет серверы: `The core rejected it,
  so it was turned off to apply the new settings: …`. Отказ не из-за
  сервера оставляет VPN на прежних настройках и показывает `Reload failed:
  …`. Автоматическое обновление при закрытом окне приложения так не
  защищено: там VPN, как и раньше, останавливается с причиной.

- **Правило, которое ядро отвергло бы, сборка поправляет сама.** Это ядро
  не принимает конфиг, где в правиле `reject` или `route-options` есть ключ,
  которого это действие не знает; раньше такой ключ пропускался. Он может
  оказаться в правиле, написанном как Raw JSON. Теперь сборка убирает ключ,
  а предупреждение называет правило. Правило, которое так осталось без
  единственного условия, в конфиг не идёт, чтобы не поймать весь трафик.

- **Имя сервера, которое вы задали сами, сохраняется как написано.** Значок
  по умолчанию (⚡, 🏠, 🚀 и др.) ставится только имени, которое придумывает
  приложение: ссылке без имени после `#`, JSON-узлу без `tag`, ключу
  `vpn://` без имени профиля, WireGuard-конфигу без имени. Сервер,
  добавленный как `warp-v6`, остаётся `warp-v6`, и правило с такой целью его
  находит. Формы SOCKS5, HTTP, Tailscale и OpenConnect открываются с именем
  по умолчанию и значком уже в поле Tag. Уже добавленные серверы сохраняют
  свои имена.

- **Приложение больше не навязывает версию IP.** Enable IPv6 по-прежнему
  выключен по умолчанию; включённый, он только даёт туннелю IPv6-адрес, поэтому
  IPv6-трафик может идти через WARP, даже если у вашей сети IPv6 нет. Стратегия DNS и Resolve
  strategy у Traffic Processing по умолчанию «Not set»: приложение получает
  тот тип адреса, который запросило. «IPv4 only» переехал в пресеты, которые
  ведут трафик напрямую (Russian domains & IPs, Russia-only services,
  VoWiFi, Google push), и включён по умолчанию. На вкладке DNS правила
  вместо Force IPv4 один список «IP version» (IPv4 only, IPv6 only, Prefer
  IPv4, Prefer IPv6). Стратегии, которые ставил старый переключатель IPv6,
  один раз становятся «Not set»; выбранное вручную остаётся. Случайный адрес
  сервера WARP бывает IPv6, только если у вашей сети есть IPv6. Так же, как
  в десктопном лаунчере.

- **Find & replace в папке выглядит и работает как Filters подписки.**
  Вкладка стала списком правил, каждое открывается в том же редакторе, что
  правило подписки: несколько условий через AND / OR, Not и Case-sensitive,
  для Replace — **Set whole value** или **Substitute part**. Несколько правил
  выполняются за один Apply, сверху вниз. Правило без значения действует на
  каждый сервер папки. Правила по-прежнему разовые и не сохраняются. Поля
  Path в редакторе правила, в папке и в подписке, подсказывают пути
  серверов.

- **MTU сервера AmneziaWG больше не урезается.** Раньше значение из ссылки,
  `.conf`, профиля `vpn://` или подписки заменялось на 1280, теперь оно
  остаётся как написано, в том числе у сохранённых серверов; выше 1360
  сервер получает предупреждение. Сервер без MTU получает 1360 вместо 1280.
  Обычный WireGuard и серверы WARP, созданные приложением, не меняются.
  **Если после обновления сервер AmneziaWG подключается, а данные не идут,
  поставьте ему MTU 1360, а если не поможет — 1280.**

- **FakeIP раздаёт IPv6-адреса из `2001:2::/48`** вместо `fc00::/18`.
  Chrome и Edge считают адреса `fc00::` локальной сетью и блокировали
  картинки и скрипты сайта, когда страница пришла по подменному IPv4, а
  остальное — по подменному IPv6. Свой диапазон остаётся; ядро один раз
  забывает старые подменные адреса.

- **Бэкап со значением, которого эта версия не знает, восстанавливается без
  него.** Раньше такое значение попадало в настройки, а оттуда в конфиг
  ядра. Теперь остаётся действующее значение, а если его нет — умолчание,
  остальное из бэкапа применяется; так же читается файл переноса с
  компьютера. Пустое значение больше не мешает VPN запуститься. Итог
  восстановления пишет «Не применено настроек: 3» вместо «3 неизвестных
  ключа пропущено». Итог импорта файла с компьютера называет, что
  импортировано, например «Импортировано. Серверов: 3, папок: 1», вместо
  «Импортировано правил: 0, настроек: 4»; повторный импорт того же файла
  говорит, что ничего не изменилось. Длинный итог держится на экране 10
  секунд.

- **Debug API строже проверяет запросы.** Поле тела, которое не будет
  применено, поле другого вида записи или другого запроса и значение не из
  фиксированного списка получают 400 с их названием, и ничего не
  записывается; раньше опечатка терялась при ответе об успехе и могла стереть
  сохранённые группы или порядок. `PATCH /subs/{id}` принимает `raw` — текст
  самого сервера, запись как на вкладке Source. Сервер, которым пользуется
  правило, маршрут по умолчанию или DNS-сервер, без `?target=` не удаляется
  (409 со списком ссылок). Сохранение под занятым именем получает 409 со
  свободным именем в `suggested`. `POST /backup/import` снова отвечает до
  перезапуска. `POST /action/pathmtu` принимает `limit=`.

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

- **Включение VPN с несколькими серверами WireGuard или AmneziaWG больше
  не зависает.** Обход из заметок к v2.26.5 — Лимит собранных туннелей 0 —
  больше не нужен.

- **Импорт настроек на новый телефон в режиме Merge больше не оставляет
  заводские VPN ① и VPN ②.** Фильтр VPN ① из файла терялся, удалённый на
  старом телефоне VPN ② появлялся, выключенные и удалённые там пресеты
  возвращались. Маршрутизация, которую на этом телефоне не меняли, теперь
  берётся из файла целиком, и окно импорта пишет под Routing `Not changed on
  this phone: taken from the file`. Пресет, который есть и на телефоне, и в
  файле, остаётся включённым или выключенным, как на телефоне, со своими
  настройками.

- **Отметки ⚠ после сборки конфига не пропадают после перезапуска
  приложения.**

- **Предупреждения у серверов, которые ходят через опустевшее
  направление.** У каждого такого сервера и у самого Направления сказано,
  что будет с трафиком: «blocked too» или «now directly». Направление,
  фильтр которого не выбрал ни одного сервера, предупреждает так же.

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
  Удалить участника группы по-прежнему можно только после удаления группы.
  Так же, как в десктопном лаунчере.

- **Закрытые соединения уходят из списка Conns через 30 секунд.** Раньше
  без нового трафика они висели минутами и могли вернуться после удаления.

- **Запись в Profiler продолжается после Reload.** После Reload при
  включённом VPN запись выглядела включённой, но новых событий не получала,
  пока её не выключить и не включить; тот же обрыв был у списка соединений в
  Statistics. И Profiler больше не записывает одно соединение дважды: его
  трафик в списках доменов и IP считался дважды, а Statistics могла
  показать живое соединение закрытым.

- **Path MTU и советы по MTU больше не завышены.** Ping-пакеты были на 8
  байт меньше показанного размера, поэтому итог и рекомендация MTU для
  WireGuard / AWG и MASQUE были завышены на 8 байт. Совет для MASQUE к тому
  же не учитывал заголовки внешнего пакета: теперь это Path MTU − 79 (− 99
  для цели IPv6) вместо − 51. Туннель с таким MTU подключается, мелкие
  запросы проходят, а страницы HTTPS могут зависать. **Если вы ставили MTU
  сервера по этому замеру, измерьте заново.**

- **Заголовки XHTTP больше не теряются при импорте.** Блок `headers` у
  сервера XHTTP из Xray JSON и из ссылки отбрасывался, и сервер или CDN,
  который ждёт свой заголовок, не отвечал. Теперь заголовки доходят до ядра
  и остаются в ссылке, когда вы делитесь сервером. Ссылка Trojan читает все
  настройки XHTTP из `extra`, как ссылки VLESS и VMess; значения в `extra` со
  знаками `+` и `%` больше не меняются.

- **Copy server + detour сохраняет цепочку.** Каждое скопированное звено
  указывает detour на следующее; раньше вставленные серверы теряли цепочку.

- **Форма входа OpenConnect больше не пишет ложного про сохранённый
  пароль.** Она говорила, что сохранённый в настройках сервера пароль,
  вероятно, неверен, даже если пароль не сохраняли. Enter в поле Username
  теперь переводит к паролю.

- **Правдивые тексты у цепочек и detour.** Редактор цепочки и баннер
  сломанной цепочки больше не утверждают, что сервер стоит на позиции
  цепочки, когда он лишь входит в стоящее там Направление или группу: они
  пишут «позиция 2 (Направление «VPN ①» включает «server»)». Предупреждение
  сборки о сервере, вынутом из Направления, потому что его detour идёт
  через это Направление, называет Направление так, как в списке, и даёт
  одну строку на Направление и его авто-двойника. Направление без своего
  названия в цепочке показано один раз, а не `⚙ vpn-4 · vpn-4`.

- **Редактор правила помещается на узком экране.** Список сравнений больше
  не вылезает за рамку, а поле Path по Done оставляет набранный путь, а не
  берёт первую подсказку.

- **Settings → Automation называет события полными именами.** Под
  Lifecycle было написано `DISCONNECTED · ERROR · REVOKED`, а сами события
  называются `VPN_DISCONNECTED`, `VPN_ERROR` и `VPN_REVOKED`; приложение
  автоматизации, настроенное по этой подписи, не срабатывало. Теперь
  подпись показывает настоящие имена.

- **Автоматизация: о смене сервера автогруппой сообщается и при закрытом
  окне.** `ACTIVE_NODE_CHANGED` с `reason=urltest` и счётчик Auto switches
  работают при закрытом окне и выключенном экране. Включение VPN и
  перезапуск ядра это событие больше не шлют. Tasker сразу получает сервер
  автогруппы, когда выбран Auto.

- **Правка и удаление правила сохраняются сразу.** Раньше они записывались
  только при уходе с экрана правил, и если система закрывала приложение
  раньше, изменение терялось.

- **Нажатие на правую часть полосы трафика снова открывает статистику.**
  Нажатие на значки отдачи и загрузки по-прежнему переключает объём и
  скорость.

- **Журнал больше не подписывает строки самого приложения из службы VPN как
  строки ядра**, например `[vpn] …`.

- **Плашка «Config changed» больше не сверяется со старым конфигом после
  долгого Reload.** Если ядро перезапускалось дольше примерно шести секунд,
  приложение принимало прежний конфиг за работающий.

## ⚠️ Известные проблемы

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
adb install -r LxBox-v2.26.6-arm64-v8a.apk
```

Без uninstall! Поверх существующей установки. Настройки и подписки сохранятся.

No uninstall needed — install over the existing one. Settings and subscriptions
are preserved.

---

Previous release / Предыдущий релиз: [v2.26.5](docs/releases/v2.26.5.md).
