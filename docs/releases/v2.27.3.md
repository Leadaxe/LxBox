# L×Box v2.27.3

**WARP through a jump server works on networks where it connected but sites did not open. The SNI of WARP over MASQUE can be changed on the server screen.**

**WARP через jump-сервер работает там, где он подключался, а сайты не открывались. Имя SNI у WARP по MASQUE можно сменить на экране сервера.**

<details open>
<summary><h2>🇬🇧 English</h2></summary>

## 🐞 Fixed

- **WARP through a jump server** (Handshake detour) works on networks where the tunnel connected but sites did not open. The workaround can be turned off with “Warm up the direct path”.
- **Chains:** a wrong setting in a chain turns off the chain, not a healthy server. The banner names the chain, and a tap on it in the list opens it. Servers turned off this way before do not turn on by themselves: turn them on in the list.
- **WARP+:** a new license key is applied when another one was used before. If Cloudflare does not accept the key, the app says so.
- **New Direction:** starts with auto-selection. One deleted and created again under the same name used to take the server chosen before.
- **AI chat:** finds a server whose name has double spaces.
- **Servers list:** a group or a chain changed by the AI chat appears there at once, not after the screen is opened again.
- **Subscription screen:** says why a subscription did not load, as the server list does. An empty answer is no longer called a dropped entry.
- **AI chat:** says when only a part of a subscription is taken because of the node budget, for example 996 of 1000.
- **Folder screen:** the “Find & replace” tab is seen whole in Russian; the text over a JSON rule is translated.
- **WARP over MASQUE:** fields left empty no longer take the values of the previous server.

## 🔧 Changed

- **Handshake detour takes a Direction with Direct.** Such a WARP server used to be left out of the VPN. If Direct is selected there when WARP opens, WARP exits in your country, and the line under the setting says so. A new choice acts the next time WARP opens. If no server fits the Direction, the line is red and says the WARP server is out of the VPN. A Direction with Block still does not fit.
- **SOCKS version in the server list:** SOCKS5, SOCKS4 or SOCKS4a instead of SOCKS, on the server screen too.
- **AI chat learns at once that a Direction has no servers** and why, for example that they are in a folder shown as one group. Before, it found out when the sites stopped opening.
- **Short screens:** the header of the home screen scrolls away with the server list when fewer than 5 rows fit under it. It used to be fewer than 4.
- **Subscription screen:** everything above the nodes scrolls with them, so a long description from the provider no longer takes the room of the list. The title and the tabs stay.
- **AI chat and Debug API:** a change that would stop the VPN from starting is refused at once, with the reason, and is not saved. The chat sees the reason and can correct the change.
- **About screen:** a long press on the version copies it together with where the app was installed from, for a bug report.
- **WARP over MASQUE:** the name in a new server (SNI) is picked by country, for Russia it is `2gis.com`; in the manual setup you can pick another. Servers already added stay as they are.
- **Get WARP, the Auto tab:** up to 15 tries instead of 10. MASQUE begins with well-known names and two names of your country, the rest are random.
- **Handshake detour:** a new switch under it, “Warm up the direct path”. If WARP is connected but sites do not open, switch it. [What else to try](https://github.com/Leadaxe/LxBox/blob/main/docs/explained/handshake-detour.md#if-it-is-connected-but-sites-do-not-open).
- **WARP over MASQUE, the server screen:** the SNI can be changed there, from a list or by typing.
- **AI chat, your own model:** a custom address works without a key.
- **Debug API:** changes of a Direction answer how many servers fit.

</details>

<details open>
<summary><h2>🇷🇺 Русский</h2></summary>

## 🐞 Исправлено

- **WARP через jump-сервер,** то есть Detour рукопожатия (Handshake detour), работает в сетях, где туннель подключался, а сайты не открывались. Обход можно выключить: «Прогрев прямой линии».
- **Цепочки:** из-за негодной настройки в цепочке выключается цепочка, а не исправный сервер. Плашка называет цепочку, нажатие на неё в списке её открывает. Серверы, выключенные так раньше, сами не включатся: включите их в списке.
- **WARP+:** новый ключ лицензии применяется, если раньше был другой. Если Cloudflare ключ не принял, приложение об этом говорит.
- **Новое направление:** начинает с автовыбора. Удалённое и созданное снова под тем же именем брало выбранный раньше сервер.
- **AI-чат:** находит сервер, в имени которого двойные пробелы.
- **Список серверов:** группа или цепочка, изменённая AI-чатом, видна в нём сразу, а не после повторного входа.
- **Экран подписки:** говорит, почему подписка не загрузилась, как и список серверов. Пустой ответ больше не называется отброшенной записью.
- **AI-чат:** говорит, когда из-за бюджета узлов подписка взята не целиком, например 996 из 1000.
- **Экран папки:** вкладка «Найти и заменить» видна целиком. В редакторе JSON-правила переведены заголовок и пояснение над текстом.
- **WARP по MASQUE:** пустые поля больше не берут значения прошлого сервера.

## 🔧 Изменено

- **Handshake detour принимает направление с Direct.** Раньше такой сервер WARP не попадал в VPN. Если при открытии WARP там выбран Direct, он выходит в вашей стране, и строка под настройкой это говорит. Новый выбор действует со следующего открытия WARP. Если в направлении нет ни одного сервера, строка красная и говорит, что сервер WARP не участвует в VPN. Направление с Block по-прежнему не годится.
- **Версия SOCKS в списке серверов:** SOCKS5, SOCKS4 или SOCKS4a вместо SOCKS, на экране сервера тоже.
- **AI-чат сразу узнаёт, что у направления нет серверов,** и почему, например они в папке, показанной одной группой. Раньше он узнавал об этом, когда сайты переставали открываться.
- **Короткие экраны:** шапка главного экрана уезжает вместе со списком серверов, когда под ней помещается меньше 5 строк. Раньше — меньше 4.
- **Экран подписки:** всё, что стоит над узлами, прокручивается вместе с ними, и длинное описание от провайдера больше не отнимает место у списка. Заголовок и вкладки стоят на месте.
- **AI-чат и Debug API:** правка, с которой VPN не запустится, сразу получает отказ с причиной и не сохраняется. AI-чат видит причину и может исправить правку.
- **Экран «О приложении»:** долгое нажатие на версию копирует её вместе с тем, откуда установлено приложение, — для жалобы.
- **WARP по MASQUE:** имя в новом сервере (SNI) подбирается по стране, для России это `2gis.com`; в ручной настройке можно выбрать своё. Уже добавленные серверы не меняются.
- **Get WARP, вкладка Auto:** до 15 попыток вместо 10. MASQUE начинает с известных имён и двух имён вашей страны, остальные случайные.
- **Handshake detour:** под ним новый переключатель «Прогрев прямой линии». Если WARP подключён, а сайты не открываются, переключите его. [Что ещё попробовать](https://github.com/Leadaxe/LxBox/blob/main/docs/explained/handshake-detour.ru.md#если-подключено-а-сайты-не-открываются).
- **WARP по MASQUE, экран сервера:** имя SNI можно сменить прямо там, из списка или вписать своё.
- **AI-чат, своя модель:** свой адрес работает без ключа.
- **Debug API:** изменение направления отвечает, сколько серверов подошло.

</details>

---

## Install / Установка

```bash
adb install -r LxBox-v2.27.3-arm64-v8a.apk
```

Без uninstall! Поверх существующей установки. Настройки и подписки сохранятся.

No uninstall needed — install over the existing one. Settings and subscriptions
are preserved.

---

Previous release / Предыдущий релиз: [v2.27.2](docs/releases/v2.27.2.md).
