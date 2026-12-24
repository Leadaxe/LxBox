---
title: Конфиг Amnezia в другом клиенте: Windows, macOS, Android
desc: Ключ Amnezia vpn:// или файл AmneziaWG .conf без AmneziaVPN: куда вставить в Sing-Box Launcher и L×Box, что программа прочитает, а что придётся настроить.
card: Вставляете ключ vpn:// или файл AmneziaWG, и сервер встаёт в один список с остальными.
route: ключ vpn:// или .conf → Sing-Box Launcher или L×Box → сервер AmneziaWG → интернет
topic: setup
product: launcher
kind: article
order: 1110
date: 2026-12-23
related: amneziawg-wireguard-obfuscation-android, sing-box-gui-windows, transfer-vpn-settings-new-phone-desktop
---
# Как использовать конфиг Amnezia в другом VPN-клиенте?

Вставьте ключ `vpn://` в
[Sing-Box Launcher](https://github.com/Leadaxe/singbox-launcher/blob/main/README.ru.md) на Windows
и macOS или в L×Box на Android. Оба читают ключ без конвертера и открывают файл AmneziaWG
`.conf`. Из ключа они берут серверы WireGuard и AmneziaWG. Части для OpenVPN, Cloak и XRay
пропускаются.

## Что у вас на руках

Названия кнопок — из английского интерфейса.

| Что есть | Sing-Box Launcher | L×Box |
|---|---|---|
| ключ `vpn://…` текстом | вставить | вставить |
| файл `.vpn`: тот же ключ в файле | **Add from file** | **Import from file…** |
| файл `.conf`, AmneziaWG или WireGuard | **Add from file** или вставить текст | **Import from file…** или вставить текст |
| файл `.backup` из AmneziaVPN | нет | нет |

Если сервер ваш, AmneziaVPN сделает оба вида. На её
[экране «Поделиться»](https://docs.amnezia.org/ru/documentation/instructions/share-connection) формат
для приложения AmneziaVPN даёт ключ `vpn://`, а собственный формат AmneziaWG — файл `.conf`. Там же
сказано, что одно гостевое подключение рассчитано на одно устройство. Для компьютера и для телефона
создайте два.

## Windows и macOS

1. Установите лаунчер. Какой файл скачать, написано на страницах про
   [Windows](case:sing-box-gui-windows) и [macOS](case:sing-box-client-macos).
2. Нажмите **⚙️ Configurator** и откройте вкладку **Sources**.
3. Вставьте в поле ключ `vpn://` или текст из `.conf` и нажмите **Add**. Для файла есть
   **⋮ → Add from file**: подходят `.conf`, `.vpn` и `.txt`.
4. Посмотрите на список. Если в ключе несколько конфигов WireGuard или AmneziaWG, каждый станет
   отдельным сервером.
5. Нажмите **Save**, вернитесь на **Local** и нажмите **Start**.

Как лаунчер распаковывает ключ, описано на его
[странице протоколов](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/Protocols.ru.md). Сам
формат открыт: Amnezia публикует [декодер](https://github.com/amnezia-vpn/config-decoder).

## Android

1. В L×Box откройте **≡ → Subscriptions & proxy**.
2. Скопируйте ключ и нажмите **⋮ → Paste from clipboard**. Для файла `.conf` или `.vpn` выберите
   **⋮ → Import from file…**.
3. Вернитесь на главный экран, выберите сервер и нажмите **Start**.

Поля обфускации и QR-коды разобраны в статье
[про AmneziaWG на Android](case:amneziawg-wireguard-obfuscation-android). Другие способы перенести
серверы есть в
[инструкции по переносу](https://github.com/Leadaxe/LxBox/blob/main/docs/MIGRATION.ru.md).

## Что переносится, а что нет

**Переносятся** ключи, адреса, сервер, `AllowedIPs`, MTU и
[поля AmneziaWG](https://docs.amnezia.org/ru/documentation/amnezia-wg/): `Jc`, `Jmin`, `Jmax`,
`S1`–`S4`, `H1`–`H4`, `I1`–`I5`.

**Строку `DNS` лаунчер не применяет.** Он показывает об этом заметку и узнаёт адреса сайтов через
свою вкладку **DNS**. Если нужен именно тот сервер имён, добавьте его там.

**Списки сайтов и приложений из AmneziaVPN настраиваются заново.** В лаунчере для них есть вкладка
**Rules**, в L×Box — [Routing → Rules](guide:3-rules-задаёт-исключения-и-выход-по-умолчанию).

## Как проверить

- В лаунчере откройте сайт из **Diagnostics → IP Check Services**. В L×Box откройте в браузере
  [cloudflare.com/cdn-cgi/trace](https://www.cloudflare.com/cdn-cgi/trace). Должен быть адрес вашего
  сервера.
- Откройте страницу, где много картинок. Если маленькие страницы грузятся, а эта висит, прочтите
  ниже про MTU.

## Ограничения и частые ошибки

**`vpn:// profile has no WireGuard/AmneziaWG config`.** Ключ сделан для другого протокола, в
сообщении перечислено, что внутри. Создайте подключение заново и выберите протокол AmneziaWG. Шаги
есть в
[руководстве по неполадкам](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/TROUBLESHOOTING.ru.md#conf-wireguard--warp-или-ссылка-amnezia-vpn-ничего-не-добавляет).

**Ключ давно добавлен в AmneziaVPN, а под рукой его нет.** Для сервера, добавленного ключом,
приложение не показывает ни ключ, ни конфиг, а файл `.backup` зашифрован. Найдите сообщение, в
котором ключ пришёл, или попросите у владельца сервера новый.

**Подключилось, но страницы висят или не грузятся.** В конфигах часто стоит `MTU = 1420`. Лаунчер оставляет
это число и предупреждает, если оно больше 1360: AmneziaWG добавляет к пакетам свои байты. Исправьте
строку в `.conf` на 1360, а если не поможет, на 1280, и добавьте файл заново. Если в файле MTU нет, берётся 1360.

**Телефон и компьютер выбивают друг друга.** У них один конфиг. Сервер WireGuard помнит
[последний адрес каждого ключа](https://www.wireguard.com/#built-in-roaming), и два устройства с одним
ключом перехватывают соединение друг у друга. Сделайте каждому свой конфиг.

**AmneziaVPN всё ещё подключена.** Выключите её перед **Start**. На Android работает
[один VPN одновременно](https://developer.android.com/develop/connectivity/vpn). На компьютере обе
программы стали бы менять маршруты.

**Ключ — это пароль.** С ним кто угодно подключится к вашему серверу. Не выкладывайте его в общий
чат, когда просите помощи.
