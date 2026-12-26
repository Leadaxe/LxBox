# L×Box v2.27.1

**Several AI chats at once, an L×Box chat where a person answers, and Address check: which rule and server a site goes through. WARP over MASQUE servers no longer turn off by themselves, and one broken server no longer keeps the VPN from starting. Core 1.15.0-lx.1-rc.13.**

**Несколько AI-чатов сразу, чат «L×Box», где отвечает человек, и «Проверка адреса»: по какому правилу и через какой сервер пойдёт сайт. Серверы WARP по MASQUE больше не выключаются сами, а один негодный сервер не мешает включить VPN. Ядро 1.15.0-lx.1-rc.13.**

<details open>
<summary><h2>🇬🇧 English</h2></summary>

## 🐞 Fixed

- **One broken server no longer keeps the VPN from starting.** A WARP server written as JSON without a key, or an AmneziaWG server whose settings contradict each other, is left out with the reason. An AmneziaWG packet line the core does not know is dropped, and the server works.
- **A saved server the app can no longer read** shows the reason in the list, and its screen opens with the original text to correct or delete. Before, the screen kept loading forever, and the server could lose its name.
- **Large font:** server rows grow with the text instead of cutting it.
- **The connection comes back sooner** when the network returns, with WireGuard, AmneziaWG and WARP.
- **WARP with Handshake detour:** sites over IPv6 no longer hang, and an IPv6 server address works if both the phone and the jump server have IPv6.
- **WARP over MASQUE servers no longer turn off by themselves** with "unknown outbound type: masque". In 2.27.0 it happened when a subscription or a rule set was updated while the app was closed. Servers turned off this way come back on after the update; those you turned off yourself stay off.
- **WARP over MASQUE servers saved as JSON for the previous core** keep their settings, `sni` included. A setting the new core does not have is dropped with a warning, and the server stays. `skip_cert_verify: true` in such JSON works again: it turns the certificate check off.
- **A DNS rule works by domains only.** IP addresses in its list no longer send other sites' queries to its server. A rule with a list of IP addresses alone is left out, with the reason next to it, and no longer keeps the VPN from starting. An `ip_cidr` or `ip_is_private` condition in your own DNS rule no longer applies.
- **A WireGuard or AmneziaWG `.conf` with several `Address` lines is read in full**, repeated `AllowedIPs` and `DNS` too. Before, IPv4 could be lost and sites did not open. There is no need to add the server again.
- **AI chat with your own model** no longer names a wrong server when the connection is lost or in **Check connection**.

## ✨ Added

- **Address check** in Diagnostics: type a site or an IP address with the VPN on and press **Check the site**. You see which rule takes it, because of which rule set, which other sets hold it, through which Direction and server it goes, and whether it opens. At the **Route** depth the site is not opened. You can pick an app too. It replaces the URL check, and the AI chat can use it.
- **Six new tools in Diagnostics**, which is now a list instead of tabs:
  - **Which server opens it:** one site is tried directly and, with the VPN on, through up to 20 servers of a group; the chosen server stays;
  - **Which rule set holds it:** every downloaded rule set with the site or IP address, and the rules that use it;
  - **DNS and WHOIS:** the answers of the phone's network, of the VPN and of a DNS server you choose, side by side, and what the registry says about the owner; the site name goes to all of them, also past the VPN;
  - **Exact time:** how far the phone's clock is off; with 30 seconds or more some servers do not connect;
  - **WireGuard keys** and **UUID:** made on the phone; the screen saves them nowhere. A key made by the AI chat stays in that conversation on the phone, our server gets a label instead of it.
  - The AI chat can use all of them. With the VPN on, the AI chat by default does not contact the site directly or ask the DNS of the phone's network; it turns such a comparison on at your request. **STUN [UDP]** is now **NAT and UDP**, **Path MTU** is now **Packet size**.
- **Chats** in the menu: several conversations with the AI chat side by side. An orange dot shows where something is new. The conversation you had is kept.
- **`/end` and `/compact`** in a conversation: type `/` and pick a command. `/end` closes it, a new message opens it again; a compacted one costs less, and the messages stay on the screen. The same is in **Chats** by a long press.
- **L×Box chat**, first in **Chats**: our news instead of pop-up screens, and a place to write to us. To write, you agree to usage statistics. An AI checks the message and rewrites rude words, a person answers.
- **Messages from the L×Box team** come into your conversations. For this an app where the AI chat or the L×Box chat was used asks our server for new messages at start and then from time to time while it is open.
- **HTTP and HTTPS proxies** load from subscriptions and lists with lines like `https://host:port`. A single link is first tried as a subscription; if it does not load, **Add as HTTPS proxy** appears.
- **Your own model through the L×Box server.** A switch on the **Own model** screen for Google, OpenAI, OpenRouter and DeepSeek, off by default: turn it on if the service does not answer directly. Your key then passes through the server.
- **AI chat, deletion:** the card says how many servers go away with a folder or a subscription.

## 🔧 Changed

- **WireGuard:** two settings that do nothing on the new core, **Datagrams per read** and **MTU-sized send buffers**, are gone.
- **AI chat asks about a link in your message:** send it as it is or cut it out. **Always trust** turns the question off. Links to public sites, such as GitHub and Wikipedia, are visible to the chat whole.
- **AI chat sees every server:** whether it is on, whether it got into the config and why not. It no longer says there are no servers when the VPN is off.
- **AI chat knows the servers of every Direction** with the VPN off too.
- **AI chat can send all your servers whole**, if the chat server asks for them: each goes with its settings, keys are hidden. The link of a list with more than 500 servers goes open, without a password.
- **Names and addresses of Wi-Fi networks** are no longer sent by the AI chat.
- **Your own model works only over `https://`.** An `http://` address, also in the home network, is refused; a model saved with one is turned off.
- **AI chat goes on reading after the app was closed.** Changes are never repeated.
- **Own model:** **Connect** checks the models first and names the one that does not fit.
- **App log:** harmless delays, as after the phone starts, are no longer shown as errors.
- **AI chat:** one tap rates the conversation, without a field for words.
- **WARP with Handshake detour:** the app no longer offers to replace the server address.
- **Support the project:** in the Russian interface SBP and the Telegram bot come first.

</details>

<details open>
<summary><h2>🇷🇺 Русский</h2></summary>

## 🐞 Исправлено

- **Один негодный сервер больше не мешает включить VPN.** Сервер WARP, вписанный как JSON без ключа, и сервер AmneziaWG с противоречивыми настройками остаются в стороне, причина названа. Непонятная ядру строка пакета AmneziaWG убирается, сервер работает.
- **Сохранённый сервер, который приложение больше не может прочитать,** показывает причину в списке, а его экран открывается с исходным текстом: его можно исправить или удалить. Раньше экран загружался без конца, а сервер мог потерять имя.
- **Крупный шрифт:** строки серверов растут вместе с текстом и не обрезают его.
- **Связь быстрее возвращается**, когда снова появляется сеть: WireGuard, AmneziaWG и WARP.
- **WARP с Handshake detour:** сайты по IPv6 больше не зависают, а IPv6-адрес сервера работает, если IPv6 есть и у телефона, и у jump-сервера.
- **Серверы WARP по MASQUE больше не выключаются сами** с ошибкой «unknown outbound type: masque». В 2.27.0 так бывало, когда подписка или набор правил обновлялись при закрытом приложении. Выключенные так серверы после обновления включатся снова, а выключенные вами останутся выключенными.
- **Серверы WARP по MASQUE, сохранённые как JSON для прежнего ядра,** сохраняют настройки, в том числе `sni`. Настройка, которой в новом ядре нет, снимается с предупреждением, а сервер остаётся. `skip_cert_verify: true` в таком JSON снова действует: проверка сертификата отключается.
- **Правило DNS работает только по доменам.** Из-за IP-адресов в его списке запросы других сайтов больше не уходят на его сервер. Правило со списком из одних IP-адресов не применяется, причина написана рядом с ним, и запуску VPN оно больше не мешает. Условия `ip_cidr` и `ip_is_private` в своём правиле DNS больше не действуют.
- **`.conf` WireGuard и AmneziaWG с несколькими строками `Address` читается целиком**, повторы `AllowedIPs` и `DNS` тоже. Раньше мог потеряться IPv4, и сайты не открывались. Добавлять сервер заново не нужно.
- **AI-чат со своей моделью** больше не называет чужой сервер при обрыве связи и в «Проверить связь».

## ✨ Добавлено

- **«Проверка адреса»** в «Диагностике»: введите сайт или IP-адрес при включённом VPN и нажмите «Проверить». Видно, какое правило сработает, из-за какого набора, в каких ещё наборах он есть, через какое направление и сервер пойдёт и открывается ли сайт. На глубине «Маршрут» сайт не открывается. Можно выбрать и приложение. Она заменяет «Проверку URL», и AI-чат умеет ею пользоваться.
- **Шесть новых инструментов в «Диагностике»**, она теперь список, а не вкладки:
  - **«Через какой сервер открывается»:** сайт пробуется напрямую, а при включённом VPN и через серверы группы, до 20; выбранный сервер не меняется;
  - **«В каком наборе правил»:** все скачанные наборы, где есть сайт или IP-адрес, и правила, которые их используют;
  - **«DNS и WHOIS»:** рядом ответы сети телефона, VPN и выбранного вами DNS-сервера, и что о владельце говорит реестр; имя сайта получают они все, в том числе мимо VPN;
  - **«Точное время»:** насколько ошибаются часы телефона; при 30 секундах и больше часть серверов не подключается;
  - **«Ключи WireGuard»** и **UUID:** создаются на телефоне, экран их нигде не сохраняет. Ключ, созданный AI-чатом, остаётся в этом разговоре на телефоне, наш сервер вместо него получает метку.
  - AI-чат умеет пользоваться всеми. При включённом VPN AI-чат по умолчанию не обращается к сайту напрямую и к DNS сети телефона; такое сравнение он включает по вашей просьбе. **STUN [UDP]** теперь называется **«NAT и UDP»**, **Path MTU** — **«Размер пакета»**.
- **«Чаты» в меню:** несколько разговоров с AI-чатом рядом. Оранжевая точка показывает, где новое. Ваш прежний разговор сохранится.
- **Команды `/end` и `/compact`** в разговоре: наберите `/` и выберите. `/end` заканчивает его, новое сообщение откроет снова; сжатый стоит дешевле, а переписка на экране остаётся. То же есть в «Чатах» по долгому нажатию.
- **Чат «L×Box»**, первый в «Чатах»: наши новости вместо всплывающих окон и место, где можно написать нам. Чтобы писать, нужно согласие на статистику использования. ИИ проверяет сообщение и переписывает грубое, отвечает человек.
- **Сообщения от команды L×Box** приходят в ваши разговоры. Для этого приложение, где пользовались AI-чатом или чатом «L×Box», при запуске и потом время от времени, пока открыто, спрашивает наш сервер о новых сообщениях.
- **HTTP- и HTTPS-прокси** загружаются из подписок и списков со строками вида `https://адрес:порт`. Одиночная ссылка сначала проверяется как подписка; если не загрузилась, появляется «Добавить как HTTPS-прокси».
- **Своя модель через сервер L×Box.** Галка на экране «Своя модель» для Google, OpenAI, OpenRouter и DeepSeek, по умолчанию выключена: включите, если сервис не отвечает напрямую. Ключ тогда проходит через сервер.
- **AI-чат, удаление:** карточка говорит, сколько серверов пропадёт вместе с папкой или подпиской.

## 🔧 Изменено

- **WireGuard:** убраны две настройки, которые на новом ядре ничего не делают: «Датаграмм за одно чтение» и «Буферы отправки по MTU».
- **AI-чат спрашивает о ссылке в вашем сообщении:** отправить с ней или вырезать. «Всегда доверять» отключает вопрос. Ссылки на открытые сайты, например GitHub и Википедию, чат видит целиком.
- **AI-чат видит все серверы:** включён ли каждый, попал ли в конфиг и почему нет. При выключенном VPN он больше не говорит, что серверов нет.
- **AI-чат знает серверы каждого направления** и при выключенном VPN.
- **AI-чат может отправить все ваши серверы целиком**, если их запросит сервер чата: каждый уходит со своими настройками, ключи скрыты. Ссылка списка, где больше 500 серверов, уходит открытой, без пароля.
- **Имена и адреса сетей Wi-Fi** AI-чат больше не отправляет.
- **Своя модель работает только по `https://`.** Адрес `http://`, в том числе в домашней сети, не принимается; сохранённая с ним модель выключается.
- **AI-чат продолжает чтение после закрытия приложения.** Изменения сами не повторяются.
- **Своя модель:** «Подключить» сначала проверяет модели и называет неподошедшую.
- **Журнал приложения:** безобидные задержки, например после включения телефона, больше не выглядят ошибками.
- **AI-чат:** оценка разговора отправляется одним нажатием, без поля для слов.
- **WARP с Handshake detour:** приложение больше не предлагает заменить адрес сервера.
- **Поддержать проект:** в русском интерфейсе первыми идут СБП и бот в Telegram.

</details>

---

## Install / Установка

```bash
adb install -r LxBox-v2.27.1-arm64-v8a.apk
```

Без uninstall! Поверх существующей установки. Настройки и подписки сохранятся.

No uninstall needed — install over the existing one. Settings and subscriptions
are preserved.

---

Previous release / Предыдущий релиз: [v2.27.0](docs/releases/v2.27.0.md).
