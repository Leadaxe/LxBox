# L×Box v2.27.2

**The AI chat can now change what only a screen could: Handshake detour of WARP, auto groups, a folder as one group, condition groups in a rule. Ask it to open WARP through a server or a group.**

**AI-чат теперь меняет то, что раньше менялось только на экране: Detour рукопожатия (Handshake detour) у WARP, группы автовыбора, папку одной группой, группы условий в правиле. Попросите его открыть WARP через сервер или группу.**

<details open>
<summary><h2>🇬🇧 English</h2></summary>

## ✨ Added

- **AI chat opens WARP through a server or a group.** Ask, for example, "open WARP through my European servers": it sets **Handshake detour**. If it cannot work, the chat says why.
- **AI chat reaches more settings:**
  - auto groups: create, choose servers, mode and check settings, delete;
  - a folder or a subscription shown as one group;
  - the switches of a WireGuard or Tailscale server, such as access to the home network;
  - condition groups and "not" in a rule, how often its rule sets are updated;
  - moving a hop chain into a folder;
  - start on boot, the memory limit, the buttons of the VPN notification and the theme.

  Changes go through the same cards and **Undo all** as before.
- **The choice of a server in a manual group** works through the AI chat with the VPN off too.

## 🔧 Changed

- **App settings changed by the AI chat work at once:** screen rotation, system colors, two columns, haptic feedback, the headers sent to subscriptions, the record of Wi-Fi networks and automation. Before, they waited for a restart.
- **AI chat about a new key:** it says that a WireGuard key or a UUID it made stays in the conversation until you delete it.
- **Debug API:** everything above is there too, see the API reference.

</details>

<details open>
<summary><h2>🇷🇺 Русский</h2></summary>

## ✨ Добавлено

- **AI-чат открывает WARP через сервер или группу.** Попросите, например, «открой WARP через мои европейские серверы»: он поставит **Detour рукопожатия**. Если так работать не будет, чат скажет почему.
- **AI-чату доступно больше настроек:**
  - группы автовыбора: создать, выбрать серверы, режим и параметры проверки, удалить;
  - папка или подписка одной группой;
  - переключатели сервера WireGuard и Tailscale, например доступ к домашней сети;
  - группы условий и «не» в правиле, как часто обновлять его наборы;
  - перенос цепочки в папку;
  - автозапуск, лимит памяти, кнопки уведомления VPN и тема.

  Изменения, как и раньше, идут через карточки, и **«Откатить всё»** их возвращает.
- **Выбор сервера в ручной группе** через AI-чат работает и при выключенном VPN.

## 🔧 Изменено

- **Настройки приложения, изменённые AI-чатом, действуют сразу:** поворот экрана, системные цвета, две колонки, виброотклик, заголовки для подписок, запись сетей Wi-Fi и автоматизация. Раньше они ждали перезапуска.
- **AI-чат о новом ключе:** говорит, что созданный им ключ WireGuard или UUID остаётся в разговоре, пока вы его не удалите.
- **Debug API:** всё перечисленное есть и там, см. справочник API.

</details>

---

## Install / Установка

```bash
adb install -r LxBox-v2.27.2-arm64-v8a.apk
```

Без uninstall! Поверх существующей установки. Настройки и подписки сохранятся.

No uninstall needed — install over the existing one. Settings and subscriptions
are preserved.

---

Previous release / Предыдущий релиз: [v2.27.1](docs/releases/v2.27.1.md).
