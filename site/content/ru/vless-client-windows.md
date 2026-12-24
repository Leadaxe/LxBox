---
title: VLESS и Hysteria2 на Windows, в том числе Windows 7
desc: Как подключить VLESS REALITY или Hysteria2 по ссылке на Windows 10, 11 и 7, проверить сервер и понять, почему REALITY-узел показывает ошибку.
card: Одно окно для ссылок VLESS, Hysteria2 и других протоколов. Для Windows 7 — отдельная сборка.
route: Windows → Sing-Box Launcher → VLESS / Hysteria2 → интернет
topic: protocols
product: launcher
kind: article
order: 800
date: 2026-12-22
related: sing-box-gui-windows, split-tunneling-desktop, nekoray-alternative
---
# Чем открыть ссылку VLESS REALITY или Hysteria2 на Windows?

[Sing-Box Launcher](https://github.com/Leadaxe/singbox-launcher/blob/main/README.ru.md) — бесплатная
программа с открытым кодом. Она подключает компьютер к вашему серверу или к серверам провайдера.
Вставляете ссылку `vless://` или `hysteria2://`, нажимаете **Start** и видите, какой сервер отвечает.
Для Windows 7 есть отдельная сборка, оба протокола в ней работают.

## Что можно подключить

| Что у вас есть | Как добавить |
|---|---|
| Ссылка `vless://`, `hysteria2://`, `vmess://`, `trojan://`, `ss://`, `tuic://`, `anytls://` | Вставить в **Sources**, нажать **Add** |
| Адрес подписки | Вставить в то же поле |
| Файл `.conf` от WireGuard или AmneziaWG, ссылка Amnezia `vpn://` | Вставить текст или выбрать **⋮ → Add from file** |
| Адрес и ключи без ссылки | **⋮ → Add server** и заполнить форму |
| Конфиг sing-box или Xray в JSON | Вставить JSON в то же поле |

Все протоколы и параметры ссылок собраны
[в справочнике](https://github.com/Leadaxe/singbox-launcher/blob/main/contract/docs/generated/index.md)
(на английском). VLESS, VMess и Trojan работают и через транспорт XHTTP.

## Подключение

Названия кнопок — из английского интерфейса. Русский включается в **Settings → Language**.

1. Установите лаунчер. Какой файл взять, что делать с SmartScreen и как сверить контрольную сумму,
   написано [в статье про установку на Windows](case:sing-box-gui-windows).
2. Нажмите **⚙️ Configurator** и откройте **Sources**.
3. Вставьте ссылку и нажмите **Add**. Если сервер даёт и VLESS, и Hysteria2, добавьте обе ссылки.
   VLESS REALITY работает по TCP, Hysteria2 — по UDP, и сеть может пропускать что-то одно.
4. Нажмите **Save**, вернитесь на вкладку **Local** и нажмите **Start**.
5. Выберите сервер в списке слева.

По умолчанию лаунчер забирает трафик всех программ. На Windows для этого нужны права администратора.
Если их нет, **Start** предложит **Restart as administrator** или **Switch to proxy mode**.

## Что должно быть в ссылке

- **VLESS REALITY.** `pbk` — открытый ключ сервера, `sid` — короткий идентификатор, `sni` — имя сайта,
  под который сервер маскируется, `fp` — отпечаток браузера. Поля самого ядра описаны
  [в документации sing-box](https://sing-box.sagernet.org/configuration/outbound/vless/).
- **Hysteria2.** В ссылке лежат адрес, UDP-порт и пароль. Ещё в ней бывают `sni` и настройки `obfs`.
  Протокол описан [на сайте Hysteria](https://v2.hysteria.network/).

## Windows 7

Скачайте `singbox-launcher-<version>-win7-32.zip` со
[страницы последнего выпуска](https://github.com/Leadaxe/singbox-launcher/releases/latest). Сборка
подходит для 32- и 64-битной Windows 7. XHTTP и AmneziaWG в ней тоже работают.

1. Распакуйте архив в папку, где вам разрешена запись. Настройки хранятся рядом с программой.
2. Запустите программу и подтвердите запрос прав администратора. Эта сборка спрашивает их при каждом
   запуске.
3. На вкладке **Local** нажмите **Download** (это ядро), затем **Download wintun.dll** (сетевой драйвер).
4. Добавьте ссылку, как описано выше.

Установщика, автозапуска вместе с Windows и протокола NaïveProxy в этой сборке нет.

Значок в трее появился, а окно пустое или не открылось? Видеодрайвер даёт только OpenGL 2.0, а окну
нужна версия 2.1. Положите рядом с программой два файла Mesa3D:
[инструкция для Windows 7](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/WIN7_OPENGL.ru.md).

## Как проверить

- В списке на **Local** у ответивших серверов виден пинг.
- **Diagnostics → IP Check Services** открывает сайты, которые показывают ваш адрес. Там должен быть
  адрес сервера.
- **Traffic profiler** под Start/Stop показывает каждое соединение и сервер, через который оно прошло.

## Ограничения и частые ошибки

- **REALITY-узел показывает «Ошибка», в логе `reality verification failed`.** Сервер ответил, но не
  признал клиента своим. Сначала поставьте узлу отпечаток `chrome`. Потом сверьте `pbk` и `sid` с
  сервером и проверьте часы на компьютере. Весь порядок —
  [в «Решении проблем»](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/TROUBLESHOOTING.ru.md#reality-узел-показывает-ошибка-в-логе-ядра-reality-verification-failed).
- **VLESS отвечает, Hysteria2 нет.** Сеть может отбрасывать UDP. Попробуйте раздать интернет с
  телефона. Если там Hysteria2 заработал, в первой сети оставьте VLESS.
- **VPN останавливается сразу после Start.** Откройте **Diagnostics → Log window** и найдите
  [строку с `FATAL`](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/TROUBLESHOOTING.ru.md#ядро-не-запускается-в-логе-fatal).
- **В подписке нет серверов.** Часть панелей считает устройства. Проверьте, что включён
  **Send device ID**.
- **Сервер нужен свой.** Лаунчер — это клиент, доступ он не продаёт. Если сервера нет, на пустой
  вкладке **Sources** есть кнопка **Get free WARP servers**.

Чтобы через сервер шли только выбранные сайты или программы, настройте
[раздельное туннелирование](case:split-tunneling-desktop). Если что-то не работает, напишите
[в issues на GitHub](https://github.com/Leadaxe/singbox-launcher/issues).
