---
title: Замена NekoRay на компьютере: Windows, macOS и Linux
desc: Репозиторий NekoRay в архиве. Как перенести ссылки, подписки и JSON в Sing-Box Launcher на Windows, macOS и Linux и что придётся настроить заново.
card: Репозиторий NekoRay закрыт для изменений. Что переносится в другой клиент sing-box, а что настраивается заново.
route: Ссылки и подписки из NekoRay → Sing-Box Launcher → интернет
topic: availability
product: launcher
kind: article
order: 820
date: 2026-12-22
related: vless-client-windows, split-tunneling-desktop, sing-box-gui-linux
---
# Чем заменить NekoRay и как перенести серверы?

[Sing-Box Launcher](https://github.com/Leadaxe/singbox-launcher/blob/main/README.ru.md) — бесплатный
клиент с открытым кодом для Windows и macOS, а на Linux его собирают из исходников. Он работает на
том же ядре, что и NekoRay, — sing-box. Ссылки и подписки переносятся копированием. Правила
маршрутизации нужно задать заново.

## Что случилось с NekoRay

17 марта 2025 года владелец перевёл [репозиторий NekoRay](https://github.com/MatsuriDayo/nekoray) в
архив, теперь он доступен только для чтения. В описании по-китайски сказано, что проект больше не
поддерживается, и предложено искать замену. Второе название программы — NekoBox For PC. Установленные
копии архив не отключает, но новых исправлений в этом репозитории нет.

## Что переносится

| В NekoRay | В Sing-Box Launcher |
|---|---|
| Адрес подписки | Вставить в **Sources**, нажать **Add** |
| Ссылки на серверы SOCKS, HTTP, Shadowsocks, VMess, VLESS, Trojan, TUIC, Hysteria2, NaïveProxy | Вставить в то же поле, можно сразу несколько, по одной на строке |
| Сервер, который есть у вас в JSON sing-box | Вставить JSON в то же поле |
| Файл WireGuard `.conf` | Вставить текст или выбрать **⋮ → Add from file** |
| Правила маршрутизации | Задать заново в **Rules** |
| Настройки программы и база профилей | Не импортируются |

Все протоколы и форматы перечислены
[в справочнике](https://github.com/Leadaxe/singbox-launcher/blob/main/contract/docs/generated/index.md)
(на английском).

## Перенос серверов

Названия кнопок — из английского интерфейса. Русский включается в **Settings → Language**.

1. Соберите адреса подписок и ссылки на серверы. Возьмите их из профилей NekoRay или на странице
   провайдера.
2. Установите лаунчер: [Windows 10, 11 и 7](case:sing-box-gui-windows),
   [macOS](case:sing-box-client-macos), [Linux — из исходников](case:sing-box-gui-linux).
3. Закройте NekoRay, чтобы системным прокси и маршрутами управляла одна программа.
4. В лаунчере нажмите **⚙️ Configurator**, откройте **Sources**, вставьте адреса и ссылки, нажмите
   **Add**.
5. Нажмите **Save**, вернитесь на вкладку **Local** и нажмите **Start**.
6. Папку NekoRay не удаляйте, пока все нужные серверы не ответят в лаунчере.

## Правила — заново

Откройте **⚙️ Configurator → Rules**.

- **📚 Add from library** — готовые правила для домашней сети, рекламы, BitTorrent, мессенджеров и игр.
  Список —
  [в описании программы](https://github.com/Leadaxe/singbox-launcher/blob/main/README.ru.md#декларативная-маршрутизация-через-preset-bundles).
- **➕ Add Rule** — своё правило по домену, адресу, порту или программе.
- **Default direction:** — куда идёт остальной трафик: `proxy-out` ведёт в VPN, `direct-out` —
  напрямую.

Пошагово с примерами — в статье
[про раздельное туннелирование](case:split-tunneling-desktop).

Трафик шёл через два сервера подряд? Соберите такой путь на вкладке **Sources**:
**⋮ → Add hop chain**. Чтобы лаунчер сам выбирал из нескольких серверов, создайте группу:
**⋮ → Add auto group**.

## Как проверить

- В списке на **Local** у ответивших серверов виден пинг.
- **Diagnostics → IP Check Services** открывает сайты, которые показывают ваш адрес. Там должен быть
  адрес сервера.
- **Traffic profiler** показывает для каждого соединения программу, правило и сервер. Пройдитесь по
  сайтам, для которых у вас были правила.

## Ограничения и частые ошибки

- **Провайдер даёт только файл Clash.** Лаунчер читает списки ссылок, JSON sing-box и Xray, `.conf`
  WireGuard и ссылки Amnezia. YAML от Clash в этот список не входит. Попросите у провайдера ссылку в
  формате v2rayN или sing-box.
- **Подписка пустая.** Часть панелей считает устройства. Проверьте, что включён **Send device ID**.
- **Нет сервера NaïveProxy.** Этому протоколу нужна библиотека рядом с ядром. Нажмите
  **Local → Download**, ядро переустановится вместе с ней. Подробнее —
  [в «Решении проблем»](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/TROUBLESHOOTING.ru.md#узлов-naive-нет-в-конфиге).
  В ядрах для Windows 7 и для Mac на Intel с macOS старше 13 этого протокола нет.
- **На Windows Start спрашивает про права администратора.** Они нужны системному VPN. Выберите
  **Restart as administrator** или работайте без прав: **Switch to proxy mode**.
- **Готового пакета для Linux нет.** Сегодня программу собирают сами.

Чего-то из вашей настройки NekoRay здесь не хватает? Опишите это
[в issues на GitHub](https://github.com/Leadaxe/singbox-launcher/issues).
