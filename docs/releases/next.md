# L×Box, the next release (draft)

**On Android 8 the VPN could start sending a part of the traffic directly within a minute after it was turned on. Fixed. If you have Android 8 and L×Box 2.27.0–2.27.3, update.**

**На Android 8 VPN мог через минуту после включения начать пускать часть трафика напрямую. Исправлено. Если у вас Android 8 и L×Box 2.27.0–2.27.3, обновитесь.**

<details open>
<summary><h2>🇬🇧 English</h2></summary>

## ✨ New

- **MASQUE servers in the new form of the core** (`"type": "masque-client"`) can be pasted: one server, a whole config or a subscription. Before, the app said “Unknown node type”.

## 🐞 Fixed

- **Android 8: traffic past the VPN.** After a while the app stopped seeing which app a connection belongs to. Such connections went by the **Unknown traffic** rule, which can send them directly, and rules by app did not work. Nothing has to be changed in the settings.
- **A change on a server screen could land in another server** when the AI chat deleted or moved servers at the same time. Now the screen follows its own server, shows the changes of the chat at once, and closes if the server is deleted.
- **Routing, DNS, Tunnel apps and VPN mode no longer erase what the AI chat changed** while the screen was open. The same goes for rules added from a link. If the chat has deleted what you are editing, the app says so and does not bring it back.
- **AI chat and Debug API:** an empty backup is refused and changes nothing. Before, the chat could say that everything was restored.
- **Pasting a server together with its detour** adds both, linked. If the detour is not in the pasted text, the server is added without it. Before, such a server was refused, and pasting what **Copy server + detour** had copied added only the detour.
- **Why a server was dropped:** the explanation names the missing server. Before, it showed `{target}` instead of the name.
- **Long lists:** drag a rule, a Direction or a DNS server to the edge of the screen and the list scrolls.

## 🔧 Changed

- **Support window:** if Russian is among the languages of the phone, the ways to pay in roubles are shown even when the app is in another language.
- **Messages to the L×Box chat** come with your phone model and a summary of usage, so that we can help faster. What is sent is described in the [Privacy Policy](https://github.com/Leadaxe/LxBox/blob/main/docs/PRIVACY_POLICY.md#messages-to-lbox).
- **About → VPN core** opens the page of our core, sing-box-lx. Before, it opened the original sing-box.
- **Packet size (Path MTU):** the MTU advised for MASQUE is 3 lower and never above 1408, the largest packet that HTTP/3 carries.
- **App log:** a line when the app of a connection cannot be found because of an error.

</details>

<details open>
<summary><h2>🇷🇺 Русский</h2></summary>

## ✨ Новое

- **Серверы MASQUE в новой форме ядра** (`"type": "masque-client"`) можно вставлять: один сервер, целый конфиг или подписку. Раньше приложение отвечало «Unknown node type».

## 🐞 Исправлено

- **Android 8: трафик мимо VPN.** Через некоторое время L×Box переставал видеть, какому приложению принадлежит соединение. Такие соединения шли по правилу **«Неизвестный трафик»**, а оно может пускать их напрямую, и правила по приложениям не работали. В настройках ничего менять не нужно.
- **Правка на экране сервера могла попасть в другой сервер,** если AI-чат в это время удалял или переставлял серверы. Теперь экран держится за свой сервер, сразу показывает изменения чата и закрывается, если сервер удалён.
- **Routing, DNS, Tunnel apps и VPN mode больше не стирают то, что AI-чат изменил** при открытом экране. То же с правилами, добавленными по ссылке. Если чат удалил то, что вы правите, приложение об этом скажет и удалённое не вернёт.
- **AI-чат и Debug API:** пустая копия получает отказ и ничего не меняет. Раньше чат мог сказать, что всё вернул.
- **Вставка сервера вместе с его detour** добавляет оба, со связью. Если detour во вставленном тексте нет, сервер добавляется без него. Раньше такой сервер отбрасывался, а вставка скопированного через **Copy server + detour** добавляла только detour.
- **Почему сервер отброшен:** объяснение называет недостающий сервер. Раньше вместо имени стояло `{target}`.
- **Длинные списки:** поднесите правило, Направление или DNS-сервер к краю экрана, и список прокрутится сам.

## 🔧 Изменено

- **Окно поддержки:** оплата рублями видна и тогда, когда приложение на другом языке, но русский есть среди языков телефона.
- **С сообщениями в чат L×Box** приходят модель телефона и сводка об использовании: так мы быстрее поможем. Что уходит, описано в [политике конфиденциальности](https://github.com/Leadaxe/LxBox/blob/main/docs/PRIVACY_POLICY.ru.md).
- **«О приложении» → «Ядро VPN»** открывает страницу нашего ядра, sing-box-lx. Раньше открывался исходный sing-box.
- **Размер пакета (Path MTU):** советуемый MTU для MASQUE стал на 3 меньше и не бывает больше 1408: крупнее пакет по HTTP/3 не проходит.
- **Журнал приложения:** строка, когда приложение соединения не удаётся узнать из-за ошибки.

</details>
