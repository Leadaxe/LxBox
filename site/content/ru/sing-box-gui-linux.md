---
title: sing-box с интерфейсом на Linux: сборка из исходников
desc: Как собрать графический клиент sing-box на Ubuntu, Debian, Fedora и openSUSE: пакеты, скрипт или Docker, права для TUN и частые ошибки.
card: Программа собирается одним скриптом или одной командой Docker. Готовых пакетов пока нет.
route: Linux → Sing-Box Launcher → ваш сервер → интернет
topic: availability
product: launcher
kind: article
order: 830
date: 2026-12-22
related: nekoray-alternative, sing-box-gui-windows, manage-sing-box-openwrt-remote
---
# Есть ли для sing-box графический интерфейс на Linux?

Есть, но программу нужно собрать самому.
[Sing-Box Launcher](https://github.com/Leadaxe/singbox-launcher/blob/main/README.ru.md) — бесплатное
окно для sing-box с открытым кодом: добавляете ссылки и подписки, выбираете правила, нажимаете
**Start**. Готового пакета для Linux пока нет. Сборка — это один скрипт или одна команда Docker, на
выходе один файл программы для x86-64.

## Сборка скриптом

1. Поставьте Go 1.26 с [go.dev](https://go.dev/dl/) или из своего дистрибутива. Проверка —
   `go version`.
2. Поставьте системные пакеты. Debian и Ubuntu:

   ```bash
   sudo apt-get update && sudo apt-get install -y \
     build-essential pkg-config libgl1-mesa-dev libxcursor-dev \
     libxrandr-dev libxi-dev libxinerama-dev libxft-dev \
     libxkbcommon-x11-dev libxxf86vm-dev libwayland-dev
   ```

   Fedora:

   ```bash
   sudo dnf install -y \
     mesa-libGL-devel libXcursor-devel libXrandr-devel libXi-devel \
     libXinerama-devel libXft-devel libxkbcommon-x11-devel \
     libXxf86vm-devel wayland-devel
   ```

   Списки для openSUSE, RHEL 9, Rocky и AlmaLinux —
   [в инструкции по сборке](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/BUILD_LINUX.ru.md#требования).
3. Скачайте исходники и запустите скрипт:

   ```bash
   git clone https://github.com/Leadaxe/singbox-launcher.git
   cd singbox-launcher
   ./build/build_linux.sh
   ```

Скрипт проверит пакеты. Если чего-то нет, он напечатает команду установки. Готовый файл
`singbox-launcher` появится в той же папке. Если имя занято, новый файл получит имя
`singbox-launcher-1`.

## Сборка в Docker

Так библиотеки не попадут в вашу систему. Запускайте из корня репозитория:

```bash
docker build -f build/Dockerfile.linux --target export -o type=local,dest=. .
chmod +x singbox-launcher
```

## Первый запуск

Названия кнопок — из английского интерфейса. Русский включается в **Settings → Language**.

1. Запустите `./singbox-launcher`.
2. Если на вкладке **Local** написано, что ядра нет, нажмите там **Download**. Лаунчер берёт свою
   сборку sing-box, с XHTTP и AmneziaWG. Пакет `sing-box` из дистрибутива он проверяет последним,
   порядок поиска описан
   [в README](https://github.com/Leadaxe/singbox-launcher/blob/main/README.ru.md#linux-1).
3. Нажмите **⚙️ Configurator**, откройте **Sources**, вставьте ссылку или адрес подписки, нажмите **Add**.
4. Нажмите **Save**, вернитесь на **Local** и нажмите **Start**.
5. Системному VPN (TUN) нужны два права на файле ядра. Если их нет, окно *Linux capabilities required*
   покажет команду с вашим путём. Для папки по умолчанию она такая:

   ```bash
   sudo setcap 'cap_net_admin,cap_net_bind_service=+ep' \
     ~/.local/share/singbox-launcher/bin/sing-box
   ```

6. Нажмите **Start** ещё раз.

## Как проверить

- В списке на **Local** у ответивших серверов виден пинг.
- **Diagnostics → IP Check Services** открывает сайты, которые показывают ваш адрес. Там должен быть
  адрес сервера.
- **Traffic profiler** показывает, какая программа открыла соединение и через какой сервер.

## Ограничения и частые ошибки

- **`Package gl was not found` или `Xcursor.h: No such file`.** Не хватает системного пакета. Запустите
  скрипт ещё раз и поставьте то, что он напечатает. Другие ошибки сборки разобраны
  [в той же инструкции](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/BUILD_LINUX.ru.md#решение-проблем).
- **Start снова просит права.** Обновление ядра записывает новый файл, и права пропадают. Повторите
  команду. Не помогло — раздел смонтирован с `nosuid`, что делать, написано
  [в «Решении проблем»](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/TROUBLESHOOTING.ru.md#start-снова-и-снова-просит-linux-capabilities).
- **Система спрашивает пароль при старте, остановке или смене сети.** `systemd-resolved` просит
  разрешение на каждое изменение DNS. Рецепт одного из пользователей —
  [в этом обсуждении](https://github.com/Leadaxe/singbox-launcher/issues/126). На других дистрибутивах
  проект его не проверял.
- **VPN включён, но ничего не грузится.** Если в системе работает `firewalld`, проверьте, что в
  **Settings** конфигуратора включён **TUN auto redirect (Linux)**.
- **На машине нет рабочего стола.** Ядро работает и без окна, его пакеты —
  [на сайте sing-box](https://sing-box.sagernet.org/installation/package-manager/).
- **Обновление.** Выполните `git pull` в папке с исходниками и соберите заново.

## Если сборка не прошла

Напишите [в issues на GitHub](https://github.com/Leadaxe/singbox-launcher/issues): назовите
дистрибутив и приложите текст ошибки.

На других компьютерах собирать ничего не нужно: есть статьи про [Windows](case:sing-box-gui-windows) и
[macOS](case:sing-box-client-macos).
