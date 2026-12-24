# L×Box v2.27.0-rc.6

**The sixth release candidate on core 1.15, on top of [v2.26.6](https://github.com/Leadaxe/LxBox/releases/tag/v2.26.6).**

What is new since [v2.27.0-rc.5](https://github.com/Leadaxe/LxBox/releases/tag/v2.27.0-rc.5):

- **AI chat**: menu → **AI chat**. Describe the problem in your own words, and
  the assistant reads the settings and logs, finds the cause and changes the
  settings. It works with your own Google Gemini key — BYOK, Bring Your Own
  Key — and needs no promo code. Every action is on a card, deletions are
  always asked about, **Undo all** returns the settings to how they were before
  its first change.
- **WARP over MASQUE: Handshake detour.** The tunnel opens through another
  server, then the traffic goes directly; the exit country is that server's.
- **WARP over MASQUE: the tunnel state on the server screen**, with the reason
  when there is no connection. It also starts more reliably on a poor network.
- **OpenVPN from an `.ovpn` profile**: a file, pasted text or a subscription.
- **`lxbox://` links** add a subscription or a server with a tap, after you
  confirm.
- **A server the core refuses no longer stops the VPN** started from the tile,
  at boot or by automation, or updated with the app closed.
- **Add detour → Only where missing**, **Open direction** for a nested
  Direction, Directions first in the list on Home.
- **Core sing-box-lx `v1.15.0-lx.1-rc.10`** (rc.5 had rc.8): WARP over
  WireGuard no longer hangs after a network change until the app is restarted,
  and through OpenVPN a site opened right after the VPN starts waits for the
  tunnel instead of failing.

The lists below cover everything since v2.26.6. What came in v2.26.5 and
v2.26.6 is in their notes:
[v2.26.5](https://github.com/Leadaxe/LxBox/releases/tag/v2.26.5),
[v2.26.6](https://github.com/Leadaxe/LxBox/releases/tag/v2.26.6).

This is a pre-release on GitHub; in Google Play it goes to Open testing. It is
not offered to users of the stable release. The 1.15 core is itself a
pre-release.

The build got a short check on an emulator, only of what is new: AI chat with
an own key, WARP over MASQUE with Handshake detour, an update over the previous
build. The full check continues after the release.

**Шестой релиз-кандидат на ядре 1.15 поверх [v2.26.6](https://github.com/Leadaxe/LxBox/releases/tag/v2.26.6).**

Что нового после [v2.27.0-rc.5](https://github.com/Leadaxe/LxBox/releases/tag/v2.27.0-rc.5):

- **AI-чат**: меню → **AI chat**. Опишите проблему своими словами — помощница
  прочитает настройки и журналы, найдёт причину и поменяет настройки. Работает
  со своим ключом Google Gemini — это BYOK, Bring Your Own Key, «свой ключ», —
  промокод не нужен. Каждое действие видно карточкой, об удалении она всегда
  спрашивает, **Undo all** возвращает настройки к состоянию до её первого
  изменения.
- **WARP по MASQUE: Handshake detour.** Туннель открывается через другой
  сервер, потом трафик идёт напрямую; страна выхода — того сервера.
- **WARP по MASQUE: состояние туннеля на экране сервера**, с причиной, если
  подключения нет. И в плохой сети он запускается надёжнее.
- **OpenVPN из профиля `.ovpn`**: файлом, вставкой текста или подпиской.
- **Ссылки `lxbox://`** добавляют подписку или сервер по нажатию, после вашего
  подтверждения.
- **Сервер, который не принимает ядро, больше не срывает VPN** при запуске с
  плитки, при загрузке телефона, из автоматизации и при обновлении подписки с
  закрытым приложением.
- **Add detour → Only where missing**, **Open direction** у вложенного
  Направления, Направления первыми в списке на главном.
- **Ядро sing-box-lx `v1.15.0-lx.1-rc.10`** (в rc.5 было rc.8): WARP через
  WireGuard больше не зависает после смены сети до перезапуска приложения, а
  через OpenVPN сайт, открытый сразу после включения VPN, ждёт туннель, а не
  выдаёт ошибку.

Списки ниже — всё после v2.26.6. Что вошло в v2.26.5 и v2.26.6, написано в их
заметках: [v2.26.5](https://github.com/Leadaxe/LxBox/releases/tag/v2.26.5),
[v2.26.6](https://github.com/Leadaxe/LxBox/releases/tag/v2.26.6).

Это пре-релиз на GitHub; в Google Play он идёт в открытое тестирование и не
предлагается пользователям стабильной версии. Ядро 1.15 само пока пре-релиз.

Сборку коротко проверили на эмуляторе, только новое: AI-чат со своим ключом,
WARP по MASQUE с Handshake detour, обновление поверх прежней сборки. Полная
проверка продолжается после выпуска.

<details open>
<summary><h2>🇬🇧 English</h2></summary>

## ✨ New

- **AI chat: an assistant that sets up the app and finds problems.** Menu →
  **AI chat** → **Connect your own model**: paste a Google Gemini API key.
  This is BYOK, Bring Your Own Key; no promo code is needed, though the chat
  can be connected with one too. **Intelligence** has two levels for your own
  key, Low and Medium. Limits and payment are those of your Google account.
  - Every action is shown on a card: what was called and what came of it. With
    your own key the assistant asks before every change until you allow
    otherwise in the chat settings. It always asks before deleting data.
  - **Undo these** takes back the last card only, **Undo all** returns the
    settings to how they were before its first change, and the assistant is told
    at once; the card says in advance if something cannot be brought back. The
    **Stop** button lets the action in progress finish and starts no more.
  - The requests are prepared by the L×Box chat server, so the conversation
    goes through it. The key stays on the phone and is sent only to Google.
    Keys, passwords and the secret part of subscription links are cut out of
    the settings before sending; logs go as they are.
  - Usage statistics are on while the chat is active.
  - AI makes mistakes: check what matters. The flag under an answer reports a
    wrong one. What is sent and how long it is kept is in the
    [AI Policy](https://github.com/Leadaxe/LxBox/blob/main/docs/AI_POLICY.md).

- **WARP over MASQUE: Handshake detour.** A new line in the settings of a WARP
  server over MASQUE. The tunnel opens through the server you pick, then the
  traffic goes directly, not through it, and websites see that server's
  country. The picked server is needed at every opening: at the start, after a
  break and after a network change. If it is not available, WARP does not
  connect; it never goes out with its own country instead. It works over
  HTTP/3 with an IPv4 server address, and not together with a detour on the
  same server. See Known issues for networks with heavy packet loss.

- **WARP over MASQUE: the Tunnel section on the server screen.** It says
  whether the tunnel is open, over HTTP/3 or HTTP/2, since when, through which
  server it was opened, and the last error with its time. The debug report has
  the same.

- **OpenVPN servers from an `.ovpn` profile.** Pick the file, paste the text
  or add a subscription that returns a profile. Add server has an OpenVPN tab
  with a form, **Load .ovpn file…** fills it in, and an added server has the
  same form. A profile without its login and password is added with a warning.
  One that cannot work is refused with the reason: TAP, certificates in
  separate files, a key with a passphrase, a one-time code.

- **A tap on a link adds a subscription or a server.** `lxbox://sub/…` and
  `lxbox://node/…` open L×Box and show the full subscription address or the
  list of servers. Nothing is added or downloaded before you tap Add. The same
  links work from the clipboard, the input field and a QR code.

- **Open direction.** A long press on a Direction inside another one on Home,
  or a double tap while the VPN is on, switches the list at the top to it.

- **Proxy mode: one more way to download a subscription.** If its server
  cannot be reached directly while the local proxy is running, the app tries
  once through that proxy. The provider then sees the address of the VPN
  server. It does not work if the proxy is set to SOCKS only.

- **Debug API**: snapshots of the whole app state, a VPN start that answers
  after the connection (`wait=`), testing servers with one call.

- **Core sing-box-lx `v1.15.0-lx.1-rc.10`, on upstream sing-box 1.15.** The
  new upstream line (sing-box `1.15.0-beta.4`) with the L×Box core changes of
  the stable line. TUN, WireGuard, Tailscale, OpenVPN and OpenConnect run on
  the core's own TCP/IP stack; gVisor is gone. A VPN stop and start no longer
  leaves the previous core in memory. New in `rc.9` and `rc.10`:
  - WARP over WireGuard no longer hangs after a network change until the app
    is restarted.
  - OpenVPN, OpenConnect, IKEv2 and SSTP: a connection made while the tunnel is
    coming up waits for it, up to 15 seconds, instead of being refused at once.
    An auto group checks such a server again in 5, 15 and 30 seconds if it was
    not ready, instead of leaving it without a result until the next check.
  - WARP over MASQUE: if HTTP/3 has not answered in 3 seconds, HTTP/2 starts
    next to it and the first to answer is used; before, HTTP/3 was given up.
    Pages over IPv6 no longer hang where large packets do not pass.
  - A WireGuard or AmneziaWG server that does not answer goes silent when
    there is no traffic and no longer drains the battery.
  - Hysteria 2 through another tunnel no longer stays silent when its packets
    do not fit into that tunnel.
  - TrustTunnel: one slow or broken connection no longer closes the others.

## 🔄 Changed

- **A server the core refuses no longer stops the VPN, however it was
  started.** From the Quick Settings tile, at boot and from automation such a
  server is now turned off with the core's reason and the VPN starts on the
  rest, as with the Start button. A subscription update with the app closed
  does the same before it restarts the VPN. The "N disabled" banner lists what
  was turned off. If the core refuses the update for another reason, the VPN
  stays on the previous config. A tap on the tile while the VPN is starting
  cancels the start.

- **Add detour has three modes.** In the settings of a subscription or a
  folder: **Replace existing** (was Replace all), **Add to all** (was Fill
  missing) and the new **Only where missing**, which sends through the chosen
  outbound only the servers without a detour. The line under each mode shows
  the path. Your saved choice stays.

- **The list at the top of Home shows Directions first**, in the order of the
  Directions tab, then folders, subscriptions and other groups.

- **WARP over MASQUE on core 1.15.** Saved servers, links and backups stay as
  they were; the app writes the form the new core needs. The idle timeout is
  now one for all MASQUE servers: VPN Settings → Core → QUIC. New servers get
  MTU 1300 instead of 1280: at 1280 QUIC over IPv6 did not come up.

- **Rule links are written as `lxbox://rules/…`.** Chrome did not open the
  previous form, `lxbox://rules:…`. Old links are still read.

- **Auto-ping after connect checks slow starters twice.** WARP over MASQUE,
  OpenVPN, OpenConnect, IKEv2 and SSTP servers that did not answer are checked
  once more in 10 seconds. Auto-ping no longer stops a ping you started
  yourself.

- **An XHTTP server whose session id settings the core rejects** is left out
  with a warning; before, the whole VPN did not start.

- **Bypass the tunnel shows which entries are not applied**, with the reason,
  as you type.

- **Import rules: Create the field if the node has none.** Turned off, the
  rule only replaces a field the server already has. On by default, as before.

- **Get WARP: the Auto tab has the same header as Manual.**

- **Usage statistics: Don't send while roaming**, on by default.

- **The snapshot of a hung stop in the debug report is dated** and names the
  app and core versions that wrote it.

- **Settings that work differently on core 1.15.** TUN `Stack`: `go` (default)
  and `system`. A saved `gvisor` or `mixed` shows as `go`, a saved `system`
  stays; who never changed Stack moves from `system` to `go`. WireGuard
  `Datagrams per read` has no effect on this core. `MTU-sized send buffers` is
  off by default.

## 🐛 Fixed

- **"Block everything else" brought by a backup stays a block.** Default
  traffic set to `reject` or `drop` in the launcher went through the VPN after
  the import. Now it is blocked, and `direct` goes directly.

- **No needless "Config changed — restart VPN to apply"** after two restarts
  of the VPN within a few seconds.

- **Replace existing no longer leaves the main Direction without servers**:
  the app refuses such a choice and the previous one stays.

- **A server in a folder with its own Detour server** no longer gets a false
  "leads back here".

- **The app picker always shows the ticked apps**, system ones too.

- **Server names with flags and Cyrillic** are read correctly when the
  subscription server does not name the encoding.

- **Speed Test** shows Failed instead of 0.0 Mbps when nothing was downloaded,
  and goes on to the next server when the chosen one refuses.

- **"Errors (N)" on Home** no longer opens an empty log, and the notification
  says Auto, as Home does.

## ⚠️ Known issues

- **Handshake detour on a network with heavy packet loss.** The connection
  sometimes comes up without traffic: in a test with 20% loss, 3 starts out of
  30. The core opens the tunnel again in about 30 seconds. Handshake detour
  was checked with the server address `162.159.198.2:443`.
- **Handshake detour does not work through every server.** Through two servers
  out of three tried WARP did not connect: another server answered instead of
  it. WARP then stays off with the reason shown; pick another server.
- With Handshake detour the tunnel opens in about 1 second instead of 0.3, and
  in about 3 seconds, at worst 10, where large packets do not pass, for
  example under another VPN.
- L×Box 2.26.6 and launcher 2.4.12 do not read `lxbox://rules/…` links:
  update them.
- An older version of L×Box reads the mode Only where missing as Add to all.
- A connection that one side has finished and the other keeps open without
  a single byte for 2 minutes is closed by the core. A request that waits for
  its answer longer than that after closing its own side breaks.
- Older versions of L×Box and the launcher don't know rules of several
  parts: importing a rules exchange file skips such a rule, and restoring a
  backup splits it into "name", "name #2"…
- A config mixin aimed at the common resolve rule by its strategy
  (`route.rules[action=resolve,strategy=prefer_ipv4]`) no longer finds its
  target: the common resolve has no strategy by default. Such a mixin needs to
  be edited by hand.
- A backup with **Use as detour** on vpn-1, opened in an older version of
  L×Box, loses the checkbox: the servers that went through vpn-1 then go
  direct, with a warning.

</details>

<details open>
<summary><h2>🇷🇺 Русский</h2></summary>

## ✨ Новое

- **AI-чат: помощница настраивает приложение и ищет неполадки.** Меню → **AI
  chat** → **Connect your own model**: вставьте ключ Google Gemini API. Это
  BYOK, Bring Your Own Key, «свой ключ»; промокод не нужен, хотя подключить чат
  можно и им. У **Intelligence** со своим ключом два уровня, Low и Medium.
  Лимиты и оплата — вашего аккаунта Google.
  - Каждое действие видно карточкой: что вызвано и что получилось. Со своим
    ключом помощница спрашивает перед каждым изменением, пока вы не разрешите
    иное в настройках чата. Перед удалением данных спрашивает всегда.
  - **Undo these** отменяет только последнюю карточку, **Undo all** возвращает
    настройки к состоянию до её первого изменения; помощница сразу узнаёт об
    откате; если
    что-то вернуть нельзя, карточка говорит об этом заранее. Кнопка **Stop**
    даёт закончиться начатому действию, новые не начинаются.
  - Запросы готовит сервер чата L×Box, поэтому разговор идёт через него. Ключ
    остаётся на телефоне и уходит только в Google. Ключи, пароли и секретная
    часть ссылок подписок вырезаются из настроек перед отправкой; журналы
    уходят как есть.
  - Пока чат активен, включена статистика использования.
  - ИИ ошибается: важное проверяйте. Флажок под ответом — жалоба на неверный.
    Что отправляется и сколько хранится — в
    [политике работы с ИИ](https://github.com/Leadaxe/LxBox/blob/main/docs/AI_POLICY.ru.md).

- **WARP по MASQUE: Handshake detour.** Новая строка в настройках сервера WARP
  по MASQUE. Туннель открывается через выбранный сервер, потом трафик идёт
  напрямую, мимо него, а сайты видят страну этого сервера. Выбранный сервер
  нужен при каждом открытии: при старте, после обрыва и после смены сети. Если
  он недоступен, WARP не подключается, а не выходит со своей страной. Работает
  по HTTP/3 с адресом сервера IPv4 и не вместе с detour у того же сервера. О
  сетях с большими потерями пакетов — в известных проблемах.

- **WARP по MASQUE: секция «Туннель» (Tunnel) на экране сервера.** Видно,
  открыт ли туннель, по HTTP/3 или HTTP/2, с какого времени, через какой сервер
  открыт и какой была последняя ошибка и когда. То же есть в отладочном отчёте.

- **Серверы OpenVPN из профиля `.ovpn`.** Выберите файл, вставьте текст или
  добавьте подписку, которая отдаёт профиль. В Add server есть вкладка OpenVPN
  с формой, **Load .ovpn file…** заполняет её, такая же форма — у добавленного
  сервера. Профиль без логина и пароля добавляется с предупреждением. Профиль,
  который работать не может, отклоняется с причиной: TAP, сертификаты
  отдельными файлами, ключ под паролем, одноразовый код.

- **Нажатие на ссылку добавляет подписку или сервер.** `lxbox://sub/…` и
  `lxbox://node/…` открывают L×Box и показывают полный адрес подписки или
  список серверов. До кнопки Add ничего не добавляется и не скачивается. Те же
  ссылки работают из буфера, поля ввода и QR-кода.

- **Open direction.** Долгое нажатие на Направление внутри другого на главном,
  или двойное при включённом VPN, переключает на него список сверху.

- **Режим Proxy: ещё один способ скачать подписку.** Если её сервер недоступен
  напрямую, а локальный прокси работает, приложение один раз пробует скачать
  через него. Провайдер при этом видит адрес VPN-сервера. Не работает, если
  прокси настроен только на SOCKS.

- **Debug API**: снапшоты всего состояния приложения, старт VPN с ответом
  после подключения (`wait=`), замер серверов одним вызовом.

- **Ядро sing-box-lx `v1.15.0-lx.1-rc.10` на апстримном sing-box 1.15.** Новая
  линия апстрима (sing-box `1.15.0-beta.4`) с изменениями ядра L×Box стабильной
  линии. TUN, WireGuard, Tailscale, OpenVPN и OpenConnect работают на
  собственном стеке TCP/IP ядра; gVisor убран. Остановка и запуск VPN больше не
  оставляют прежнее ядро в памяти. Новое в `rc.9` и `rc.10`:
  - WARP через WireGuard больше не зависает после смены сети до перезапуска
    приложения.
  - OpenVPN, OpenConnect, IKEv2 и SSTP: соединение, открытое, пока туннель
    поднимается, ждёт его до 15 секунд, а не получает сразу отказ. Автогруппа
    перепроверяет такой сервер через 5, 15 и 30 секунд, если он был не готов, а
    не оставляет его без результата до следующей проверки.
  - WARP по MASQUE: если HTTP/3 не ответил за 3 секунды, рядом запускается
    HTTP/2, и работает тот, кто ответил первым; раньше HTTP/3 на этом бросали.
    Страницы по IPv6 больше не виснут там, где не проходят большие пакеты.
  - Сервер WireGuard или AmneziaWG, который не отвечает, замолкает, когда
    трафика нет, и больше не расходует батарею.
  - Hysteria 2 через другой туннель больше не молчит, когда её пакеты в этот
    туннель не помещаются.
  - TrustTunnel: одно медленное или оборванное соединение больше не закрывает
    остальные.

## 🔄 Изменено

- **Сервер, который не принимает ядро, больше не срывает VPN, как бы его ни
  запустили.** С плитки в шторке, при загрузке телефона и из автоматизации
  такой сервер теперь выключается с причиной ядра, а VPN поднимается на
  остальных, как от кнопки Start. То же делает обновление подписки при закрытом
  приложении, прежде чем перезапустить VPN. Плашка «N disabled» перечисляет
  выключенное. Если ядро отвергло обновление по другой причине, VPN остаётся на
  прежнем конфиге. Нажатие на плитку, пока VPN запускается, отменяет запуск.

- **У Add detour три режима.** В настройках подписки или папки: **Replace
  existing** (раньше Replace all), **Add to all** (раньше Fill missing) и новый
  **Only where missing** — через выбранный исходящий идут только серверы без
  detour. Строка под каждым режимом показывает путь. Сохранённый выбор остаётся.

- **Список сверху на главном начинается с Направлений**, в порядке вкладки
  Directions, за ними — папки, подписки и остальные группы.

- **WARP по MASQUE на ядре 1.15.** Сохранённые серверы, ссылки и бэкапы не
  меняются: форму, нужную новому ядру, пишет приложение. Срок простоя теперь
  один на все серверы MASQUE: VPN Settings → Core → QUIC. Новые серверы получают
  MTU 1300 вместо 1280: при 1280 QUIC по IPv6 не поднимался.

- **Ссылка на правила пишется как `lxbox://rules/…`.** Прежнюю запись,
  `lxbox://rules:…`, Chrome не открывал. Старые ссылки читаются.

- **Автопинг после подключения проверяет не успевшие серверы второй раз.**
  Серверы WARP по MASQUE, OpenVPN, OpenConnect, IKEv2 и SSTP, которые не
  ответили, проверяются ещё раз через 10 секунд. Автопинг больше не
  останавливает пинг, который вы запустили сами.

- **XHTTP-сервер с настройками идентификатора сессии, которые ядро отвергает,**
  отбрасывается с предупреждением; раньше не запускался весь VPN.

- **Bypass the tunnel показывает, какие строки не применяются**, с причиной,
  сразу при вводе.

- **Правила импорта: Create the field if the node has none.** Если галку снять,
  правило только заменяет поле, которое у сервера уже есть. По умолчанию
  включена, как и работало раньше.

- **Get WARP: на вкладке Auto такая же шапка, как на Manual.**

- **Статистика использования: Don't send while roaming**, по умолчанию
  включено.

- **Снимок зависшей остановки в отладочном отчёте получил дату** и версии
  приложения и ядра, которые его записали.

- **Настройки, которые на ядре 1.15 работают иначе.** TUN `Stack`: `go` (по
  умолчанию) и `system`. Сохранённые `gvisor` и `mixed` показываются как `go`,
  сохранённый `system` остаётся; кто Stack не менял, переходит с `system` на
  `go`. WireGuard `Datagrams per read` на этом ядре ни на что не влияет.
  `MTU-sized send buffers` по умолчанию выключен.

## 🐛 Исправлено

- **«Блокировать всё остальное» из бэкапа остаётся блокировкой.** Default
  traffic со значением `reject` или `drop` из лаунчера после импорта уходил в
  VPN. Теперь он блокируется, а `direct` идёт напрямую.

- **Лишней подсказки «Config changed — restart VPN to apply» больше нет** после
  двух перезапусков VPN с разницей в несколько секунд.

- **Replace existing больше не оставляет главное Направление без серверов**:
  приложение отказывает в таком выборе, прежний остаётся.

- **Сервер папки со своим Detour server** больше не получает ложное «leads back
  here».

- **Выбор приложений всегда показывает отмеченные**, и системные тоже.

- **Имена серверов с флагами и кириллицей** читаются верно, если сервер
  подписки не назвал кодировку.

- **Speed Test** показывает Failed вместо 0.0 Mbps, если ничего не скачалось, и
  переходит к следующему серверу, если выбранный отказал.

- **«Errors (N)» на главном** больше не ведёт в пустой журнал, а уведомление
  пишет Auto, как главный экран.

## ⚠️ Известные проблемы

- **Handshake detour в сети с большими потерями пакетов.** Подключение иногда
  поднимается без трафика: в проверке при потере 20 % — 3 старта из 30. Ядро
  открывает туннель заново примерно через 30 секунд. Handshake detour проверен
  с адресом сервера `162.159.198.2:443`.
- **Handshake detour работает не через каждый сервер.** Через два сервера из
  трёх WARP не подключился: вместо него ответил посторонний сервер. WARP тогда
  остаётся выключенным, причина показана; выберите другой сервер.
- С Handshake detour туннель открывается около 1 секунды вместо 0,3, а там, где
  не проходят большие пакеты, например под другим VPN, — около 3 секунд, в
  худшем случае 10.
- L×Box 2.26.6 и лаунчер 2.4.12 не читают ссылки `lxbox://rules/…`: обновите
  их.
- Старая версия L×Box читает режим Only where missing как Add to all.
- Соединение, которое одна сторона закончила, а другая держит открытым
  без единого байта 2 минуты, ядро закрывает. Запрос, который после закрытия
  своей стороны ждёт ответ дольше, обрывается.
- Старые версии L×Box и лаунчера не знают правил из нескольких частей:
  при импорте файла обмена правилами такое правило пропускается, а при
  восстановлении бэкапа делится на «имя», «имя #2»…
- Миксин конфига, нацеленный на общее правило resolve по стратегии
  (`route.rules[action=resolve,strategy=prefer_ipv4]`), больше не находит цель:
  у общего resolve по умолчанию нет стратегии. Такой миксин нужно поправить
  вручную.
- Бэкап с галочкой **Use as detour** на vpn-1, открытый в старой версии
  L×Box, галочку теряет: серверы, шедшие через vpn-1, идут напрямую, с
  предупреждением.

</details>

---

## Install / Установка

```bash
adb install -r LxBox-v2.27.0-rc.6-arm64-v8a.apk
```

Без uninstall! Поверх существующей установки. Настройки и подписки сохранятся.

No uninstall needed — install over the existing one. Settings and subscriptions
are preserved.

---

Previous release / Предыдущий релиз: [v2.27.0-rc.5](docs/releases/v2.27.0-rc.5.md).
