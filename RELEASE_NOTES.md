# L×Box v2.27.7

## Download

| APK | File |
|---|---|
| **Most phones (arm64-v8a)** | **[Download](https://github.com/Leadaxe/LxBox/releases/download/v2.27.7/LxBox-v2.27.7-arm64-v8a.apk)** |
| Any device | [universal APK](https://github.com/Leadaxe/LxBox/releases/download/v2.27.7/LxBox-v2.27.7-universal.apk) |
| Older 32-bit phones | [armeabi-v7a](https://github.com/Leadaxe/LxBox/releases/download/v2.27.7/LxBox-v2.27.7-armeabi-v7a.apk) |
| x86_64 (emulators) | [x86_64](https://github.com/Leadaxe/LxBox/releases/download/v2.27.7/LxBox-v2.27.7-x86_64.apk) |
| Stores | [Google Play](https://play.google.com/store/apps/details?id=com.leadaxe.lxbox) · [F-Droid](https://f-droid.org/en/packages/com.leadaxe.lxbox/) |

[How to install](https://github.com/Leadaxe/LxBox/blob/v2.27.7/README.md#installation) · [checksums](https://github.com/Leadaxe/LxBox/releases/download/v2.27.7/checksums.txt)

## 🇬🇧 English

## 🇬🇧 English

**More WARP addresses that work, WARP through a jump server over UDP, and a newer VPN core.**

### New

- **More WARP addresses and ports, each with a note.** The list shows which HTTP versions a MASQUE address takes and which ports are the most reliable, and the dice picks only reliable ones. WireGuard and MASQUE got whole networks: pick one, and the app takes a random address of it. There are IPv6 addresses too. The lists follow [our check of WARP servers](https://github.com/Leadaxe/sing-box-lx/blob/lx/docs-lx/warp-servers-2027-01.md).
- **Handshake detour opens WARP over UDP.** Before, WARP was always opened through a temporary HTTP/2 tunnel; now that is the fallback. With a jump server that carries UDP, the WARP addresses with HTTP/3 only work too. While the tunnel opens, the app shows the step, and if it does not open, why and what to do. The new setting Mode under Handshake detour is Auto, UDP only or Over HTTP/2.
- **Settings of a WARP server: type right into the field or pick from the list.** This is how the address, the port, the site name (SNI) and the masquerade domain work now, both when you create a server and in its settings.
- **The HTTP version of a WARP MASQUE server is chosen in its settings:** Auto, HTTP/3 or HTTP/2. Before, only when the server was created.
- **Tailscale: direct connections can go through the detour server too.** Before, the detour carried only the sign-in and the relay, while devices connected to each other directly and saw your real address. The switch “Direct connections via detour” is under the detour server and is off by default. The detour server must carry UDP, and the connection becomes slower.
- **A rule for BitTorrent catches the search for peers (DHT) too.** Before, that traffic went by the default route.
- The app warns when your network has no IPv6 and the chosen WARP address needs it.

### Fixed

- **WARP over MASQUE answers a few seconds after the phone wakes up.** Before, the first connections could wait for up to half a minute.
- **WARP with a handshake detour no longer goes silent for almost a minute on mobile networks.** If the connection breaks while it moves to the direct line, the tunnel is opened in another way at once.
- **A change of the network can no longer hang the VPN core.**
- **XHTTP servers with a session id length such as `4-8` are added.** Before, the app left them out.
- **Tailscale: a detour server that is gone, written in the JSON of a server, no longer keeps the VPN from starting.** Devices also find each other through a peer relay.
- **OpenVPN connects faster on a network that loses packets.**
- **Pinging one server right after a ping of the whole list no longer shows “Canceled”,** and “PING…” stays until the answer.
- **Get WARP → Manual keeps the address and the port you typed.** Before, an address could be replaced by a similar one from the list, and a change of Transport cleared both.
- **View details follows the server** after a change of its address or HTTP version and a restart of the VPN.
- **Windows that slide up from the bottom take the whole width of the screen.**
- An error of a WARP MASQUE server names its address and the step that got no answer.

### What may change after the update

- A certificate fingerprint is removed from a NaïveProxy server, and from any server that has the certificate itself next to it: the new core refuses the whole config with it. The server keeps a note about it.
- The first connection through a handshake detour can take about 11 seconds if the jump server is far away: the app tries UDP first and then the temporary tunnel. After that it remembers the way that worked for an hour or until the network changes. To skip the attempt over UDP, set Mode to Over HTTP/2.

<details>
<summary><b>На русском</b></summary>

## 🇷🇺 Русский

**Больше рабочих адресов WARP, WARP через jump-сервер по UDP и новое ядро VPN.**

### Новое

- **Больше адресов и портов WARP, у каждого есть пояснение.** В списке видно, какие версии HTTP принимает адрес MASQUE и какие порты самые надёжные, а кубик берёт только надёжные. Для WireGuard и MASQUE появились целые сети: выберите сеть, и приложение возьмёт из неё случайный адрес. Есть и адреса IPv6. Списки составлены по [нашей проверке серверов WARP](https://github.com/Leadaxe/sing-box-lx/blob/lx/docs-lx/warp-servers-2027-01.ru.md).
- **Detour рукопожатия открывает WARP по UDP.** Раньше WARP всегда открывался через временный туннель HTTP/2, теперь это запасной путь. Если jump-сервер пропускает UDP, работают и адреса WARP, где есть только HTTP/3. Пока туннель открывается, приложение показывает шаг, а если не открылся — почему и что делать. Новая настройка «Режим» под «Detour рукопожатия»: «Авто», «Только UDP» или «Через HTTP/2».
- **Настройки сервера WARP: печатайте прямо в поле или выбирайте из списка.** Так теперь устроены адрес, порт, имя сайта (SNI) и домен маскировки, и при создании сервера, и в его настройках.
- **Версия HTTP у сервера WARP MASQUE выбирается в его настройках:** «Авто», HTTP/3 или HTTP/2. Раньше — только при создании.
- **Tailscale: прямые соединения тоже можно пустить через detour-сервер.** Раньше через него шли только вход и ретранслятор, а устройства соединялись друг с другом напрямую и видели ваш настоящий адрес. Переключатель «Прямые соединения через detour» стоит под detour-сервером, по умолчанию выключен. Detour-сервер должен пропускать UDP, и соединение станет медленнее.
- **Правило для BitTorrent ловит и поиск участников раздачи (DHT).** Раньше этот трафик шёл по маршруту по умолчанию.
- Приложение предупреждает, если в вашей сети нет IPv6, а выбранному адресу WARP он нужен.

### Исправлено

- **WARP по MASQUE отвечает через несколько секунд после пробуждения телефона.** Раньше первые соединения могли ждать до полуминуты.
- **WARP с Detour рукопожатия больше не молчит почти минуту в мобильной сети.** Если соединение обрывается при переходе на прямую линию, туннель сразу открывается другим способом.
- **Смена сети больше не может подвесить ядро VPN.**
- **Серверы XHTTP с длиной идентификатора сессии вроде `4-8` добавляются.** Раньше приложение их отбрасывало.
- **Tailscale: detour-сервер, который вписан в JSON узла и которого больше нет, не мешает VPN запуститься.** И устройства находят друг друга через peer relay.
- **OpenVPN быстрее подключается в сети с потерями пакетов.**
- **Пинг одного сервера сразу после пинга всего списка больше не показывает «Canceled»,** а «PING…» держится до ответа.
- **«Получить WARP» → «Вручную» сохраняет адрес и порт, которые вы вписали.** Раньше адрес мог замениться похожим из списка, а смена транспорта стирала и адрес, и порт.
- **«Подробности» узла обновляются** после смены адреса или версии HTTP и перезапуска VPN.
- **Окна, которые выезжают снизу, занимают всю ширину экрана.**
- Ошибка сервера WARP MASQUE называет его адрес и шаг, на котором не было ответа.

### Что может измениться после обновления

- Отпечаток сертификата убирается у сервера NaïveProxy и у любого сервера, где рядом записан сам сертификат: с ним новое ядро отвергает весь конфиг. У сервера остаётся заметка об этом.
- Первое подключение через Detour рукопожатия может занять около 11 секунд, если jump-сервер далеко: приложение сначала пробует UDP, потом временный туннель. Сработавший путь оно помнит час или до смены сети. Чтобы не пробовать UDP, поставьте режим «Через HTTP/2».

</details>

Previous release / Предыдущий релиз: [v2.27.6](https://github.com/Leadaxe/LxBox/blob/main/docs/releases/v2.27.6.md)
