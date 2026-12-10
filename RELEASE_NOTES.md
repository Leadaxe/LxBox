# L×Box v2.26.5-rc.1

**A release candidate on top of [v2.26.4](https://github.com/Leadaxe/LxBox/releases/tag/v2.26.4), on the new core line 1.15.**

This is a pre-release on GitHub; in Google Play it goes to Open testing. It is
not offered to users of the stable release. It is a candidate because the core
moved to a new upstream line and was checked on emulators only. The next
stable release still comes on the 1.14 core.

**Core `@@CORE@@`** on upstream sing-box 1.15: every L×Box core change of
`v1.14.8-lx.52` carried over to the new line. The core has its own TCP/IP stack
now; gVisor is gone from it. **Update messages name what changed**: an
automatic update shows "Subscriptions updated" or "Rule sets updated", and a
rule set whose server sends the same file again no longer counts as updated.
**Statistics** has clearer labels and stops polling while the app is in the
background.

**Релиз-кандидат поверх [v2.26.4](https://github.com/Leadaxe/LxBox/releases/tag/v2.26.4), на новой линии ядра 1.15.**

На GitHub это pre-release; в Google Play он уходит в открытое тестирование.
Пользователям стабильной версии не предлагается. Кандидат — потому что ядро
перешло на новую линию апстрима, а проверено это только на эмуляторах.
Следующий стабильный выпуск по-прежнему выйдет на ядре 1.14.

**Ядро `@@CORE@@`** на апстримном sing-box 1.15: все доработки ядра L×Box из
`v1.14.8-lx.52` перенесены на новую линию. У ядра теперь собственный стек
TCP/IP, gVisor из него убран. **Сообщения об обновлении называют, что
обновилось**: автоматическое обновление показывает «Подписки обновлены» или
«Наборы правил обновлены», а набор правил, сервер которого прислал тот же
файл, больше не считается обновлённым. **Статистика** получила понятные
подписи и не опрашивает ядро, пока приложение свёрнуто.

<details open>
<summary><h2>🇬🇧 English</h2></summary>

## ✨ New

- **Core sing-box-lx `@@CORE@@`, on upstream sing-box 1.15.**
  The core moves from the 1.14 line to upstream 1.15 with every L×Box change
  of `v1.14.8-lx.52`: AmneziaWG, XHTTP, chains, idle suspend of WireGuard,
  MASQUE, Tailscale, OpenVPN, OpenConnect, TrustTunnel and the rest. The
  core's TUN, WireGuard, Tailscale, OpenVPN and OpenConnect now run on its own
  TCP/IP stack instead of gVisor.

- **Update messages name what changed.**
  An automatic update that changed subscriptions or rule sets shows a blue
  banner, `Subscriptions updated: N servers` or `Rule sets updated`; a tap or
  ✕ hides it, and starting or reloading the VPN clears it. If the tunnel
  reloaded by itself during the update, a 5-second message with a close
  button appears instead. Messages of a manual update last 5 seconds and have
  a close button.

## 🔧 Changes

- **Settings that work differently on core 1.15.**
  TUN `Stack`: `system` works as before, while `gvisor` and `mixed` both run
  the core's own stack. WireGuard `Datagrams per read` has no effect on this
  core. `MTU-sized send buffers` is now off by default, as the core's own
  default; On writes it to the config. The hints say so.

- **Statistics.** Clearer labels (`Open now`, `by rule`, `All rules`), a
  short Default traffic row, totals translated, rows of All rules on two
  lines. The rule counters stop polling while the app is in the background.

## 🐛 Fixes

- A rule set whose server has no ETag and sends the same file on every check
  no longer shows `Rule sets updated` after each automatic check.
- WireGuard and WARP recover when the server stops answering under constant
  traffic. Before, the tunnel could stay dead until traffic paused; now the
  core switches to a fresh port after a few failed handshakes.

</details>

<details open>
<summary><h2>🇷🇺 Русский</h2></summary>

## ✨ Новое

- **Ядро sing-box-lx `@@CORE@@` на апстримном sing-box 1.15.**
  Ядро переходит с линии 1.14 на апстрим 1.15 со всеми доработками L×Box из
  `v1.14.8-lx.52`: AmneziaWG, XHTTP, цепочки, засыпание WireGuard без
  трафика, MASQUE, Tailscale, OpenVPN, OpenConnect, TrustTunnel и остальное.
  TUN, WireGuard, Tailscale, OpenVPN и OpenConnect теперь работают на
  собственном стеке TCP/IP ядра вместо gVisor.

- **Сообщения об обновлении называют, что обновилось.**
  Автоматическое обновление, которое изменило подписки или наборы правил,
  показывает синий баннер «Подписки обновлены: N серверов» или «Наборы правил
  обновлены»; нажатие или ✕ его скрывает, запуск или перезагрузка VPN
  убирает. Если туннель во время обновления перезагрузился сам, вместо
  баннера появляется сообщение на 5 секунд с кнопкой закрытия. Сообщения
  ручного обновления держатся 5 секунд и тоже закрываются кнопкой.

## 🔧 Изменения

- **Настройки, которые на ядре 1.15 работают иначе.**
  TUN `Stack`: `system` работает как раньше, а `gvisor` и `mixed` оба
  работают на собственном стеке ядра. `Datagrams per read` у WireGuard на
  этом ядре не действует. `MTU-sized send buffers` теперь по умолчанию
  выключен, как и в самом ядре; включённый пишется в конфиг. Подсказки
  говорят об этом.

- **Статистика.** Понятнее подписи (`Open now`, `by rule`, `All rules`),
  короткая строка Default traffic, переведённые итоги, строки All rules в две
  строки. Счётчики правил не опрашиваются, пока приложение свёрнуто.

## 🐛 Исправления

- Набор правил, сервер которого не отдаёт ETag и на каждой проверке
  присылает тот же файл, больше не показывает «Наборы правил обновлены» после
  каждой автоматической проверки.
- WireGuard и WARP восстанавливаются, если сервер перестал отвечать, а
  трафик идёт без пауз. Раньше туннель мог оставаться мёртвым, пока трафик не
  стихнет; теперь после нескольких неудачных рукопожатий ядро переходит на
  новый порт.

</details>

## Install / Установка

```bash
adb install -r LxBox-v2.26.5-rc.1-arm64-v8a.apk
```

Без uninstall! Поверх существующей установки. Настройки и подписки сохранятся.

No uninstall needed — install over the existing one. Settings and subscriptions
are preserved.

---

Previous release / Предыдущий релиз: [v2.26.4](docs/releases/v2.26.4.md).
