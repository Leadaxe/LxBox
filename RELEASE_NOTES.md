# L×Box v2.27.6

## Download

| APK | File |
|---|---|
| **Most phones (arm64-v8a)** | **[Download](https://github.com/Leadaxe/LxBox/releases/download/v2.27.6/LxBox-v2.27.6-arm64-v8a.apk)** |
| Any device | [universal APK](https://github.com/Leadaxe/LxBox/releases/download/v2.27.6/LxBox-v2.27.6-universal.apk) |
| Older 32-bit phones | [armeabi-v7a](https://github.com/Leadaxe/LxBox/releases/download/v2.27.6/LxBox-v2.27.6-armeabi-v7a.apk) |
| x86_64 (emulators) | [x86_64](https://github.com/Leadaxe/LxBox/releases/download/v2.27.6/LxBox-v2.27.6-x86_64.apk) |
| Stores | [Google Play](https://play.google.com/store/apps/details?id=com.leadaxe.lxbox) · [F-Droid](https://f-droid.org/en/packages/com.leadaxe.lxbox/) |

[How to install](https://github.com/Leadaxe/LxBox/blob/v2.27.6/README.md#installation) · [checksums](https://github.com/Leadaxe/LxBox/releases/download/v2.27.6/checksums.txt)

## 🇬🇧 English

**Free WARP servers with another exit country, more servers from Xray panels, and a safety update.**

### New

- **WARP exits in another country, up to five free servers from one button.** Get WARP → Auto adds two servers that connect directly and up to three that change the exit country through a public NAT64 gateway in Amsterdam, London, Helsinki or Chicago. Auto-select picks among the direct ones and the one that goes through the gateway only to connect; the two whose whole traffic goes through it are chosen by hand.
- **Server and Port of a WARP server are chosen in its settings:** from a list, at random or your own. The gateways are in the same list. They need IPv6: if your network has none, the app offers another WARP server to get it from.
- **Servers with their own certificate connect by its fingerprint**, without turning the certificate check off. The fingerprint is read from Xray configs (`pinnedPeerCertSha256`), VLESS, VMess and Trojan links (`pcs`) and Hysteria 2 links (`pinSHA256`). Only the fingerprint of the server certificate itself works, not of the authority that issued it.
- **Servers with HTTP camouflage (`headerType=http`) without TLS work:** VLESS, VMess and Trojan. With TLS or REALITY such servers are left out with the reason, unless they use Vision; before, VMess ones were added but did not connect.
- **On a new install the preset for Russian sites is on only in Russia, and the one for Chinese sites only in China.** The country is taken from Usage region in the settings. Nothing changes for an app already installed.
- **“Warm up the direct path” under Handshake detour has three choices:** Auto tries with and without the warm-up in turn, Always warms up on every connect, Never connects without it. If the tunnel opens and then goes silent, try Always. After the update a switch that was on becomes Auto, one that was off becomes Never.
- Usage statistics now include the region of the app and how much processor time L×Box uses.

### Safety

- **New Tailscale and OpenConnect servers of a subscription arrive turned off,** and so do servers that connect through them. Turn one on with its switch if you trust the provider; your choice stays when the subscription updates.
- **Settings that open this device work only in your own servers,** not in servers of a subscription. Your own servers are not changed.
- **The app asks before it adds a server that opens this device** when you paste it, scan it, open a file or a link.
- **Only you turn the VPN on and off:** in the app, with the tile, the shortcuts and the automation commands, which work as before.
- **The AI assistant asks even with Bypass permissions on** before it sends a key to a new address or adds such a server.
- **A subscription or a rule set larger than 10 MB is not downloaded;** the previous servers stay.
- **A local proxy open to the network without a password is marked** on the VPN mode screen.
- **The Tailscale SSH server is now off until you allow it:** VPN Settings → Mode → “Allow Tailscale SSH server”. The settings of such a server say so and open the switch.

### Fixed

- **Subscriptions of full Xray configs in the current form are read.** Before, such a subscription gave no servers: “empty server address”.
- **VLESS servers with Vision and `headerType=http` are no longer left out.**
- **SOCKS, Shadowsocks and NaiveProxy servers of a subscription keep UDP over TCP** when it is written as `"udp_over_tcp": true`. Before, the app dropped the setting.
- **VMess with TLS works with Xray 26.7.11 and newer. XHTTP works with servers that check the padding.** If a site refuses a large upload, its answer comes whole instead of a break.
- **WARP through WARP no longer stops opening sites** when the upper server also has an IPv6 address.
- **WARP over MASQUE comes back after the phone sleeps** without a VPN restart: the first connection starts a new attempt instead of waiting up to a minute.
- **Handshake detour works with Cloudflare Zero Trust.** Before, the tunnel did not open.
- **Checking servers with the VPN off waits for the tunnel of WARP and MASQUE,** and the wait is not part of the delay.
- **The Tailscale sign-in notification goes away** after the sign-in. Two servers show two notifications, each with its own link.
- **Rule sets that did not download without a network are downloaded when it comes back.**
- **DNS rules explain themselves:** a rule that does not work says why. A rule keeps the full name of a preset server, such as `ru-direct:yandex_doh`; a short one becomes full, and a rule with a name that does not exist is not saved. The example in a new rule works.
- **A copy of the settings from the launcher:** rules that use the DNS servers and rule sets of its Russian preset work.
- **The reason why a server was not read is said in plain words,** with the name of the server.
- **AI chat hides one more key:** a WireGuard key written as `preshared_key` is hidden. The assistant no longer takes servers of disabled subscriptions for lost ones and can download the rule sets of a preset.
- **Android TV focus:** no stripes at the sides of the Direction field in focus.
- **A step you opened in Address check stays open.** It closed by itself when the result came.
- **China is found by the system language on a phone without a SIM card.**
- **A routing rule that only names a rule set shows it** in the list and in the form; before, it looked empty.

### What may change after the update

- A Tailscale server that came from a subscription with its own state folder signs in as a new device, and receiving files is off for it.
- A subscription no longer brings a ready chain of servers.
- A copy of the settings moved to another device does not carry your “turned on” choice for servers of a subscription.
- An old DNS rule with a short server name (`yandex_doh`) did nothing before and may start to work: the app writes the full name once.
- If the Russian preset is on in a copy from the launcher, it comes turned on. Before, it came turned off.

<details>
<summary><b>На русском</b></summary>

## 🇷🇺 Русский

**Бесплатные серверы WARP с другой страной выхода, больше серверов из панелей Xray и обновление безопасности.**

### Новое

- **WARP выходит в другой стране, до пяти бесплатных серверов одной кнопкой.** «Получить WARP» → «Авто» добавляет два сервера, которые подключаются напрямую, и до трёх, которые меняют страну выхода через публичный шлюз NAT64 в Амстердаме, Лондоне, Хельсинки или Чикаго. Автовыбор выбирает из прямых и того, который идёт через шлюз, только чтобы подключиться. Два, у которых через шлюз идёт весь трафик, выбирают вручную.
- **Сервер и порт WARP выбираются в его настройках:** из списка, случайно или свои. Шлюзы в том же списке. Им нужен IPv6: если в вашей сети его нет, приложение предложит другой сервер WARP, который его даст.
- **Серверы со своим сертификатом подключаются по его отпечатку**, проверку сертификата отключать не нужно. Отпечаток читается из конфигов Xray (`pinnedPeerCertSha256`), ссылок VLESS, VMess и Trojan (`pcs`) и ссылок Hysteria 2 (`pinSHA256`). Работает только отпечаток сертификата самого сервера, а не центра, который его выпустил.
- **Серверы с маскировкой под HTTP (`headerType=http`) без TLS работают:** VLESS, VMess и Trojan. С TLS или REALITY такие серверы отбрасываются с причиной, если у них нет Vision; раньше VMess добавлялись, но не подключались.
- **При первой установке набор для российских сайтов включён только в России, а для китайских — только в Китае.** Страна берётся из настройки «Usage region». У тех, у кого приложение уже стоит, ничего не меняется.
- **У «Прогрева прямой линии» под «Detour рукопожатия» три варианта:** «Авто» пробует с прогревом и без него по очереди, «Всегда» прогревает при каждом подключении, «Никогда» подключается без него. Если туннель открывается, а потом замолкает, попробуйте «Всегда». После обновления включённый переключатель станет «Авто», выключенный — «Никогда».
- В статистике использования теперь есть регион приложения и сколько процессорного времени тратит L×Box.

### Безопасность

- **Новые серверы Tailscale и OpenConnect из подписки приезжают выключенными,** и серверы, которые подключаются через них, тоже. Включите нужный переключателем, если доверяете провайдеру; ваш выбор сохранится при обновлении подписки.
- **Настройки, которые открывают это устройство, действуют только в ваших собственных серверах,** а не в серверах подписки. Ваши серверы не меняются.
- **Приложение спрашивает, прежде чем добавить сервер, открывающий это устройство,** при вставке, QR, из файла и по ссылке.
- **VPN включаете и выключаете только вы:** в приложении, плиткой, ярлыками и командами автоматизации, они работают как раньше.
- **AI-помощник спрашивает и при «Не спрашивать разрешений»,** прежде чем отправить ключ на новый адрес или добавить такой сервер.
- **Подписка или набор правил больше 10 МБ не скачиваются;** прежние серверы остаются.
- **Локальный прокси, открытый в сеть без пароля, отмечен** на экране режима VPN.
- **SSH-сервер Tailscale теперь выключен, пока вы его не разрешите:** настройки VPN → «Режим» → «Разрешить SSH-сервер Tailscale». В настройках такого сервера об этом сказано, оттуда же открывается переключатель.

### Исправлено

- **Подписки из полных конфигов Xray в нынешнем виде читаются.** Раньше из такой подписки серверы не добавлялись: «empty server address».
- **Серверы VLESS с Vision и `headerType=http` больше не отбрасываются.**
- **У серверов SOCKS, Shadowsocks и NaiveProxy из подписки сохраняется UDP over TCP,** если он записан как `"udp_over_tcp": true`. Раньше приложение теряло эту настройку.
- **VMess с TLS работает с Xray 26.7.11 и новее. XHTTP работает с серверами, которые проверяют набивку.** Если сайт отказался принять большой файл, его ответ приходит целиком, а не обрывом.
- **WARP через WARP больше не перестаёт открывать сайты,** если у верхнего сервера есть и адрес IPv6.
- **WARP по MASQUE поднимается после сна телефона** без перезапуска VPN: первое же соединение начинает новую попытку, а не ждёт до минуты.
- **Detour рукопожатия работает с Cloudflare Zero Trust.** Раньше туннель не открывался.
- **Проверка серверов при выключенном VPN ждёт туннель WARP и MASQUE,** и ожидание не входит в задержку.
- **Уведомление о входе в Tailscale исчезает** после входа. Два сервера показывают два уведомления, у каждого своя ссылка.
- **Наборы правил, которые не скачались без сети, скачиваются, когда она вернулась.**
- **DNS-правила:** у правила, которое не работает, написано почему. В правиле хранится полное имя сервера пресета, например `ru-direct:yandex_doh`; короткое становится полным, а правило с именем, которого нет, не сохраняется. Пример в новом правиле рабочий.
- **Копия настроек из лаунчера:** правила, которые используют DNS-серверы и наборы его российского пресета, работают.
- **Причина, по которой сервер не прочитан, названа понятно,** с именем сервера.
- **AI-чат скрывает ещё один ключ:** ключ WireGuard, записанный как `preshared_key`, скрывается. Помощница больше не принимает серверы выключенных подписок за пропавшие и умеет скачать наборы пресета.
- **Фокус на Android TV:** у поля «Направление» в фокусе нет полос по бокам.
- **Раскрытый этап в проверке адреса больше не закрывается сам.** Раньше он сворачивался, когда приходил итог.
- **Китай узнаётся по языку системы на телефоне без SIM-карты.**
- **Правило маршрутизации, где вписан только набор, показывает его** в списке и в форме; раньше выглядело пустым.

### Что может измениться после обновления

- Сервер Tailscale, пришедший подпиской со своей папкой состояния, войдёт в сеть новым устройством, приём файлов у него выключен.
- Готовую цепочку серверов подписка больше не приносит.
- Копия настроек, перенесённая на другое устройство, не переносит ваш выбор «включён» для серверов подписки.
- Старое DNS-правило с коротким именем сервера (`yandex_doh`) раньше не действовало и может заработать: приложение один раз впишет полное имя.
- Если в копии из лаунчера включён российский набор, он приедет включённым. Раньше приезжал выключенным.

</details>

Previous release / Предыдущий релиз: [v2.27.5](https://github.com/Leadaxe/LxBox/blob/main/docs/releases/v2.27.5.md)
