---
title: sing-box на macOS: Apple Silicon и старые Intel
desc: VLESS-клиент для Mac с окном вместо JSON: какая сборка нужна на Apple Silicon, Intel и macOS 10.13–11, как установить, добавить ссылку и проверить маршрут.
card: Один лаунчер для Apple Silicon и для Intel начиная с macOS 10.13. Какую сборку взять и как подключить первый сервер.
route: Mac → Sing-Box Launcher → ваш сервер → интернет
topic: setup
product: launcher
kind: article
order: 500
date: 2026-12-22
related: sing-box-gui-windows, manage-sing-box-openwrt-remote, sing-box-iphone
---
# Какой VLESS-клиент поставить на Mac, если он ещё и старый?

[Sing-Box Launcher](https://github.com/Leadaxe/singbox-launcher/blob/main/README.ru.md) — бесплатная
программа с открытым кодом, которая управляет ядром sing-box через обычное окно. Она принимает
подписку, ссылку `vless://` или файл WireGuard, JSON писать не нужно. Для Mac есть две сборки:
универсальная и отдельная для Intel с macOS от 10.13 до 11.

## Какую сборку скачать

| Mac | macOS | Файл в выпуске |
|---|---|---|
| Apple Silicon | 13 Ventura и новее | `…-macos.zip` |
| Intel | 12 Monterey и новее | `…-macos.zip` |
| Intel | от 10.13 High Sierra до 11 Big Sur | `…-macos-catalina.zip` |

Оба файла лежат на [странице последнего выпуска](https://github.com/Leadaxe/singbox-launcher/releases/latest).
Образа `.dmg` нет, программа приходит в ZIP. Процессор и версию системы показывает меню Apple →
«Об этом Mac».

На Intel с macOS старше 13 работает отдельная сборка ядра. В ней нет протокола `naive`: такие
серверы не попадут в конфиг, программа об этом предупредит. VLESS остаётся.

## Установка

**Скриптом.** Он сам выбирает сборку по версии macOS, кладёт программу в `/Applications`, снимает
карантин и сразу скачивает ядро.
[Текст скрипта](https://github.com/Leadaxe/singbox-launcher/blob/main/scripts/install-macos.sh)
открыт, его можно прочитать до запуска.

```bash
curl -fsSL https://raw.githubusercontent.com/Leadaxe/singbox-launcher/main/scripts/install-macos.sh | bash
```

В конце скрипт предложит создать защищённую копию ядра для системного VPN и один раз спросит пароль
администратора. Если отказаться, пароль спросит сам лаунчер при первом запуске.

**Через Homebrew.** Пакет лежит в [Leadaxe/homebrew-tap](https://github.com/Leadaxe/homebrew-tap).
Ядро скачается при первом открытии.

```bash
brew install --cask leadaxe/tap/singbox-launcher
```

**Вручную.** Распакуйте ZIP и выполните в папке с программой:

```bash
xattr -cr "singbox-launcher.app" && chmod +x "singbox-launcher.app/Contents/MacOS/singbox-launcher"
```

Если macOS всё равно не открывает программу, зайдите в **System Settings → Privacy & Security** и
нажмите **Open Anyway**. Эта кнопка описана [в справке Apple](https://support.apple.com/en-us/102445).

## Первый сервер

Названия кнопок — из английского интерфейса. Русский включается в **Settings → Language**.

1. Откройте вкладку **Local**. Если ядра ещё нет, нажмите **Download**.
2. Нажмите **⚙️ Configurator** и перейдите на вкладку **Sources**.
3. Вставьте адрес подписки, ссылку на сервер или текст WireGuard `.conf` и нажмите **Add**.
4. Просмотрите **Rules** и **DNS**. Готовые наборы правил разобраны
   [в описании программы](https://github.com/Leadaxe/singbox-launcher/blob/main/README.ru.md#декларативная-маршрутизация-через-preset-bundles).
5. Нажмите **Save**, вернитесь на **Local** и нажмите **Start**.

Своего сервера нет? На пустой вкладке **Sources** есть кнопка **Get free WARP servers**: лаунчер
зарегистрирует учётную запись Cloudflare WARP и добавит её серверы.

Если на телефоне уже настроен L×Box, набирать всё заново не придётся. В приложении есть
[Transfer to desktop](guide:transfer-to-desktop-переносит-общую-часть-настроек-в-десктопный-лаунчер),
а лаунчер читает этот файл в **Configurator → Final → Backup**.

## Как проверить

- В левой колонке **Local** видны серверы и их пинг.
- На вкладке **Diagnostics** есть ссылки **IP Check Services**. Открытая страница должна показать
  адрес вашего сервера.
- Кнопка **Traffic profiler** под Start/Stop показывает соединения: какая программа их открыла, куда
  и через какой сервер.

## Ограничения и частые ошибки

- **Программа не подписана сертификатом разработчика Apple.** Поэтому macOS переспрашивает при первом
  открытии, и поэтому нужен шаг с карантином.
- **Apple Silicon и macOS 12.** Окно откроется, но ядру нужна macOS 13.
- **`curl: (60) … certificate is not yet valid`.** На Mac отстают часы. Включите автоматическую дату и
  время и повторите команду.
- **DNS идёт мимо туннеля.** macOS отправляет системные DNS-запросы через физический интерфейс, и
  правила DNS на них могут не действовать. Причина и обходной приём —
  [в «Решении проблем»](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/TROUBLESHOOTING.ru.md#tun-поднят-но-dns-запросы-идут-мимо-туннеля).
- **Ядро не стартует.** Откройте **Diagnostics → Log window** и найдите строку с `FATAL`: в ней
  названо место ошибки в конфиге.
- **Нужен только sing-box и свой JSON.** У проекта sing-box есть
  [собственный клиент для Apple](https://sing-box.sagernet.org/en/docs/clients/apple/), ему нужна
  macOS 13 или новее.

Тот же лаунчер работает [на Windows](case:sing-box-gui-windows) и управляет
[sing-box на роутере](case:manage-sing-box-openwrt-remote).
