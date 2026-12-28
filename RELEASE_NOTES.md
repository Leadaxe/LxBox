# L×Box v2.27.4

**On older Android versions (confirmed on 8 and 10) the VPN could start sending a part of the traffic directly within a minute after it was turned on. Fixed. If you have L×Box 2.27.0–2.27.3, update.**

**На старых версиях Android (подтверждено на 8 и 10) VPN мог через минуту после включения начать пускать часть трафика напрямую. Исправлено. Если у вас L×Box 2.27.0–2.27.3, обновитесь.**

<details open>
<summary><h2>🇬🇧 English</h2></summary>

## ✨ New

- **A folder or a subscription replaced with a group can be the target of a rule and of a DNS server.** Tap its row to pick the group, tap the arrow to see the servers of the folder. Before, only single servers of the folder were offered.
- **The AI chat can do the same:** ask for “an auto node out of this folder”, and it uses the group of the folder instead of making another one.
- **MASQUE servers in the new form of the core** (`"type": "masque-client"`) can be pasted: one server, a whole config or a subscription. Before, the app said “Unknown node type”.
- **WARP over WireGuard: “Official WARP format”** on the server screen. WARP connects the way the Cloudflare app does, and open connections survive a change of the network (Wi-Fi ↔ mobile) and a long silence. Off by default. If WARP does not connect with it, turn it off.

## 🐞 Fixed

- **Older Android versions (confirmed on 8 and 10): traffic past the VPN.** After a while the app stopped seeing which app a connection belongs to. Such connections went by the **Unknown traffic** rule, which can send them directly, and rules by app did not work. Nothing has to be changed in the settings. If you switched **Unknown traffic** to the VPN on our advice, you can set it back after the update.
- **A change on a server screen could land in another server** when the AI chat deleted or moved servers at the same time. Now the screen follows its own server, shows the changes of the chat at once, and closes if the server is deleted.
- **Routing, DNS, Tunnel apps and VPN mode no longer erase what the AI chat changed** while the screen was open. The same goes for rules added from a link. If the chat has deleted what you are editing, the app says so and does not bring it back.
- **AI chat and Debug API:** an empty backup is refused and changes nothing. Before, the chat could say that everything was restored.
- **Pasting a server together with its detour** adds both, linked. If the detour is not in the pasted text, the server is added without it. Before, such a server was refused, and pasting what **Copy server + detour** had copied added only the detour.
- **Why a server was dropped:** the explanation names the missing server. Before, it showed `{target}` instead of the name.
- **Long lists:** drag a rule, a Direction or a DNS server to the edge of the screen and the list scrolls.
- **More than 32 DNS servers** are shown in their order. Before, the DNS tab mixed them up, and a dragged server landed in a wrong place.
- **WireGuard through WireGuard** no longer hangs after a pause or when many tunnels are open.
- **WireGuard and WARP: a server that does not answer** is tried from a new port after 5 seconds. Before, it took 15, and it still does for a server with a detour or a `listen_port` of its own, or while another peer of the same server is connected.

## 🔧 Changed

- **One window with search to choose where traffic goes:** the target of a rule, DNS, Default traffic, detour, hop chains, auto groups and Direction on the home screen. It opens in the centre of the screen, at the server chosen now.
- **Replace with a group:** the group joins the Directions its servers were in. If you turn it off or delete the folder while rules use the group, the app asks where to move them and names the servers that lose their detour.
- **DNS tab:** what came from a routing rule (Fixed IP, IPv4 only, IPv6 only, Block HTTPS/SVCB records) is edited in that rule. The ✕ on these rows is gone: it changed the routing rule without asking.
- **Support window:** if Russian is among the languages of the phone, the ways to pay in roubles are shown even when the app is in another language.
- **Messages to the L×Box chat** come with data about your phone, such as the model, the Android version and the network type, and a summary of usage, so that we can help faster. What is sent is described in the [Privacy Policy](https://github.com/Leadaxe/LxBox/blob/main/docs/PRIVACY_POLICY.md#messages-to-lbox).
- **About → VPN core** opens the page of our core, sing-box-lx. Before, it opened the original sing-box.
- **“Warm up the direct path”** under Handshake detour can be left alone: if WARP does not connect with the warm-up, it tries without it by itself.
- **Packet size (Path MTU):** the MTU advised for MASQUE is now 3 lower, with a small reserve.
- **App log:** a line when the app of a connection cannot be found because of an error.

</details>

<details open>
<summary><h2>🇷🇺 Русский</h2></summary>

## ✨ Новое

- **Папку или подписку, заменённую группой, можно выбрать целью правила и DNS-сервера.** Нажмите на её строку, чтобы выбрать группу, или на стрелку, чтобы увидеть серверы папки. Раньше предлагались только отдельные серверы папки.
- **AI-чат умеет то же:** попросите «автоузел из этой папки», и он возьмёт группу папки, а не создаст ещё одну.
- **Серверы MASQUE в новой форме ядра** (`"type": "masque-client"`) можно вставлять: один сервер, целый конфиг или подписку. Раньше приложение отвечало «Незнакомый тип узла».
- **WARP по WireGuard: «Официальный формат WARP»** на экране сервера. WARP соединяется так же, как приложение Cloudflare, и открытые соединения переживают смену сети (Wi-Fi ↔ мобильная) и долгое молчание. По умолчанию выключен. Если с ним WARP не подключается, выключите.

## 🐞 Исправлено

- **Старые версии Android (подтверждено на 8 и 10): трафик мимо VPN.** Через некоторое время L×Box переставал видеть, какому приложению принадлежит соединение. Такие соединения шли по правилу **«Неизвестный трафик»**, а оно может пускать их напрямую, и правила по приложениям не работали. В настройках ничего менять не нужно. Если вы по нашему совету перевели **«Неизвестный трафик»** на VPN, после обновления можно вернуть прежнее значение.
- **Правка на экране сервера могла попасть в другой сервер,** если AI-чат в это время удалял или переставлял серверы. Теперь экран держится за свой сервер, сразу показывает изменения чата и закрывается, если сервер удалён.
- **«Маршрутизация», DNS, «Приложения туннеля» и режим VPN больше не стирают то, что AI-чат изменил** при открытом экране. То же с правилами, добавленными по ссылке. Если чат удалил то, что вы правите, приложение об этом скажет и удалённое не вернёт.
- **AI-чат и Debug API:** пустая копия получает отказ и ничего не меняет. Раньше чат мог сказать, что всё вернул.
- **Вставка сервера вместе с его detour** добавляет оба, со связью. Если detour во вставленном тексте нет, сервер добавляется без него. Раньше такой сервер отбрасывался, а вставка скопированного через **«Копировать сервер + detour»** добавляла только detour.
- **Почему сервер отброшен:** объяснение называет недостающий сервер. Раньше вместо имени стояло `{target}`.
- **Длинные списки:** поднесите правило, направление или DNS-сервер к краю экрана, и список прокрутится сам.
- **Больше 32 DNS-серверов** стоят по порядку. Раньше вкладка DNS их перемешивала, и перетащенный сервер вставал не туда.
- **WireGuard через WireGuard** больше не зависает после паузы и когда открыто много туннелей.
- **WireGuard и WARP: если сервер не отвечает,** через 5 секунд L×Box пробует новый порт. Раньше на это уходило 15, и столько же уходит у сервера с detour или своим `listen_port` и пока подключён другой пир того же сервера.

## 🔧 Изменено

- **Одно окно с поиском, чтобы выбрать, куда идёт трафик:** цель правила, DNS, «Трафик по умолчанию», detour, цепочки, автогруппы и направление на главном экране. Оно открывается в центре экрана, сразу на выбранном сервере.
- **«Заменить группой»:** группа встаёт в те направления, где стояли её серверы. Если выключить её или удалить папку, пока на группу ведут правила, приложение спросит, куда их перевести, и назовёт серверы, которые останутся без detour.
- **Вкладка DNS:** то, что пришло из правила маршрутизации («Фиксированный IP», «Только IPv4», «Только IPv6», «Блокировать записи HTTPS/SVCB»), правится в самом правиле. Крестика у этих строк больше нет: он менял правило маршрутизации без вопроса.
- **Окно поддержки:** оплата рублями видна и тогда, когда приложение на другом языке, но русский есть среди языков телефона.
- **С сообщениями в чат L×Box** приходят данные о телефоне, например модель, версия Android и тип сети, и сводка об использовании: так мы быстрее поможем. Что уходит, описано в [политике конфиденциальности](https://github.com/Leadaxe/LxBox/blob/main/docs/PRIVACY_POLICY.ru.md#сообщения-в-lbox).
- **«О приложении» → «Ядро VPN»** открывает страницу нашего ядра, sing-box-lx. Раньше открывался исходный sing-box.
- **«Прогрев прямой линии»** под «Detour рукопожатия» можно не трогать: если с прогревом WARP не соединился, он сам пробует без него.
- **Размер пакета (Path MTU):** советуемый MTU для MASQUE стал на 3 меньше, с небольшим запасом.
- **Журнал приложения:** строка, когда приложение соединения не удаётся узнать из-за ошибки.

</details>

---

## Install / Установка

```bash
adb install -r LxBox-v2.27.4-arm64-v8a.apk
```

Без uninstall! Поверх существующей установки. Настройки и подписки сохранятся.

No uninstall needed — install over the existing one. Settings and subscriptions
are preserved.

---

Previous release / Предыдущий релиз: [v2.27.3](docs/releases/v2.27.3.md).
