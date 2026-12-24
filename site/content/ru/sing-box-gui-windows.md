---
title: sing-box с графическим интерфейсом на Windows
desc: Клиент sing-box для Windows 10, 11 и 7 с обычным окном: какой файл скачать, что делать с SmartScreen, как добавить VLESS-ссылку и проверить маршрут.
card: Установщик с ядром внутри, окно для ссылок и подписок, выбор между системным VPN и прокси без прав администратора.
route: Windows → Sing-Box Launcher → ваш сервер → интернет
topic: setup
product: launcher
kind: article
order: 510
date: 2026-12-22
related: sing-box-client-macos, manage-sing-box-openwrt-remote, free-vpn-android-without-server
---
# Как запустить sing-box на Windows через окно, а не через командную строку?

Поставьте [Sing-Box Launcher](https://github.com/Leadaxe/singbox-launcher/blob/main/README.ru.md).
Это бесплатный клиент sing-box для Windows с открытым кодом. Ядро и сетевой драйвер уже лежат в
установщике. Вставляете ссылку или подписку, нажимаете **Save**, затем **Start**.

## Какой файл скачать

Все файлы — на [странице последнего выпуска](https://github.com/Leadaxe/singbox-launcher/releases/latest).

| Windows | Файл | Что внутри |
|---|---|---|
| 10 / 11 x64 | `…-win64-setup.exe` | Установщик, всё включено |
| 10 / 11 x64 | `…-win64-full.zip` | Переносная копия, всё включено |
| 10 / 11 x64 | `…-win64.zip` | Переносная копия, ядро скачивается из окна |
| 7, x86 и x64 | `…-win7-32.zip` | Отдельная сборка, всегда с правами администратора |

Установщик один раз спросит права администратора. Программа встанет в `C:\Program Files`, настройки
лягут в `%LOCALAPPDATA%\singbox-launcher`. Переносную копию распакуйте туда, где вам разрешена
запись: её настройки хранятся рядом с программой.

## Установка

1. Запустите установщик. Цифровой подписи у него пока нет, поэтому Windows может показать окно
   «Система Windows защитила ваш компьютер».
2. Сначала сверьте файл с `checksums.txt` из того же выпуска. Команда для PowerShell:

   ```powershell
   Get-FileHash .\singbox-launcher-<version>-win64-setup.exe
   ```

3. Сумма совпала — нажмите **«Подробнее» → «Выполнить в любом случае»**.
4. Откройте лаунчер. Если взяли `…-win64.zip`, нажмите на вкладке **Local** кнопку **Download**, потом
   **Download wintun.dll**. [Wintun](https://www.wintun.net/) — драйвер, который создаёт сетевой
   адаптер для VPN.

## Первый сервер

Названия кнопок — из английского интерфейса. Русский включается в **Settings → Language**.

1. Нажмите **⚙️ Configurator** и откройте вкладку **Sources**.
2. Вставьте адрес подписки, ссылку на сервер (`vless://`, `trojan://`, `hysteria2://`, `ss://`) или
   текст WireGuard `.conf` и нажмите **Add**.
3. Если ссылки нет, а есть адрес и ключи, заполните форму: **⋮ → Add server**.
4. Просмотрите **Rules** и **DNS**. Что делает каждый готовый набор правил, написано
   [в описании программы](https://github.com/Leadaxe/singbox-launcher/blob/main/README.ru.md#декларативная-маршрутизация-через-preset-bundles).
5. Нажмите **Save**, вернитесь на **Local** и нажмите **Start**.

Сервера ещё нет? Нажмите **Get free WARP servers** на пустой вкладке **Sources**. Лаунчер
зарегистрирует учётную запись Cloudflare WARP и добавит её серверы.

## Системный VPN или прокси

По умолчанию включён TUN: сетевой адаптер, который забирает трафик всех программ. Создать его
Windows разрешает только администратору. Если прав нет, после **Start** откроется окно с выбором:

- **Restart as administrator** оставляет TUN. Windows попросит подтверждение, лаунчер перезапустится
  с теми же настройками.
- **Switch to proxy mode** прав не требует. Через VPN пойдут браузеры и программы, которые слушаются
  системного прокси Windows. Остальные выйдут напрямую.

Автозапуск включается в **Settings → Connection**: **Start with Windows** и
**Connect VPN at sign-in**.

## Как проверить

- В левой колонке **Local** видны серверы и пинг.
- Откройте сайт из **Diagnostics → IP Check Services**. Он должен показать адрес вашего сервера.
- Нажмите **Traffic profiler** под Start/Stop. Там видно, какой процесс открыл соединение, куда и
  через какой сервер. Если в режиме прокси программы в списке нет, системный прокси она не учитывает.

## Ограничения и частые ошибки

- **Антивирус удалил `sing-box.exe`.** Верните файл из карантина и добавьте в исключения папки
  программы и данных. Порядок действий —
  [в «Решении проблем»](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/TROUBLESHOOTING.ru.md#антивирус-удаляет-или-блокирует-лаунчер-или-sing-boxexe).
- **Start спрашивает про права администратора.** Это окно TUN из раздела выше, подробнее —
  [там же](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/TROUBLESHOOTING.ru.md#start-показывает-для-tun-нужны-права-администратора).
- **`set ipv6 address: Element not found`.** В Windows отключён IPv6. Лаунчер предложит
  **Start without IPv6**.
- **Ядро сразу останавливается.** Откройте **Diagnostics → Log window** и найдите
  [строку с `FATAL`](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/TROUBLESHOOTING.ru.md#ядро-не-запускается-в-логе-fatal).
- **Подписка пустая.** Провайдер может считать устройства. Проверьте **Send device ID** в
  настройках лаунчера.
- **Windows 7.** Установщика и автозапуска в этой сборке нет.

Лаунчер работает и [на Mac](case:sing-box-client-macos), а ещё управляет
[sing-box на роутере OpenWrt](case:manage-sing-box-openwrt-remote). Об ошибках пишите
[в issues на GitHub](https://github.com/Leadaxe/singbox-launcher/issues).
