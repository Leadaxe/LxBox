# 094 — Эмодзи-теги серверов + node_settings вкладки (§090 G2b)

| Поле | Значение |
|------|----------|
| Статус | **DONE** — P1 node_emoji + P2 node_settings-tabs/picker + P3 авто-вставка + пикер в wizard + reword. analyze + тесты green. |
| Тип | feature / logic-rewrite (§090 G2b, продолжение §091/G2a) |
| Решения | согласованы с юзером (эта сессия) |

## Контекст

§091 + G2a сделали detour-статус структурным (`ConfigNode.isDetour`). Ручная
⚙-пометка больше не нужна для фильтра. Юзер: «⚙ — только визуал при парсинге
подписок; в настройках одиночного сервера убрать ⚙-toggle, добавить
эмодзи-теги».

## Согласованный дизайн

### 1. Detour (готово / без изменений)
- Фильтр «Show detour» по `isDetour` — ✅ G2a (commit `0fb2f69`).
- Билдер подписок: вычисляет detour + красит ⚙ (после префикса) — **без изменений**.

### 2. subscription_detail
- Тоглы `registerDetourServers` / `registerDetourInAuto` — **остаются** (под
  «Use subscription detour servers»). Работают по detour-факту (как и сейчас).
- Reword subtitle: «Add ⚙ servers…» → «detour servers…» (⚙ теперь чисто визуал).

### 3. node_settings (одиночный UserServer) → ВКЛАДКИ
- **Tab «Settings»:** Protocol/Server info · поле **Tag** · кнопка эмодзи-пикер.
- **Tab «JSON»:** редактор JSON, **редактируемый** (вынесен из инлайна).
- ❌ **Убрать:** «Mark as detour server» ⚙-toggle (`_isMarkedDetour`/
  `_toggleDetourMark`) + дубль `registerDetour*`-тоглов (они есть в
  subscription_detail).

### 4. Эмодзи-пикер (виджет, переиспользуемый)
- Кнопка → палитра (Wrap из эмодзи-кнопок) → тап вставляет эмодзи в начало Tag.
- **Места:** node_settings (Settings tab) + **форма создания** (wizard/SOCKS).
- **Палитра:** `🏠 ⚡ 🚀 🔁 ⚙ ⭐ 🌍 🔒`.

### 5. Авто-вставка дефолтного эмодзи при СОЗДАНИИ UserServer
- Точки: `addFromInput` (paste), `addUserServer` (SOCKS-форма), wizard.
- Если в теге **нет** эмодзи → префикс по приоритету:
  1. `server == 127.0.0.1` / `localhost` → 🔁
  2. WireGuard (`WireguardSpec`) → 🏠
  3. UDP/QUIC (`Hysteria2Spec` / `TuicSpec`) → 🚀
  4. остальное (TCP: vless/vmess/trojan/ss/naive/ssh/socks/http) → ⚡
- **Персист:** эмодзи в `rawBody` (UserServer ре-деривит nodes из rawBody на
  load — in-memory `node.tag` не сохранится). Хелпер модифицирует name-часть
  rawBody: фрагмент URI (`...#name`) или `tag` в JSON-outbound.

### 6. Значок — только имени, которое придумывает приложение (12.12.2026)

Решение владельца: «если мы задаем имя явно например через api то ничего
добавлять нельзя»; «только там где мы генерируем имя мы добавляем значки».
Повод: сервер, добавленный с тегом `warp-v6`, становился «⚡ warp-v6», и
правило с целью `warp-v6` снималось как «target not found».

Пункт 5 действует только для имени, которое придумывает приложение. Явное
имя сохраняется буква в букву, значок к нему не дописывается.

| Как добавлен сервер | Явное имя (без значка) | Имя придумывает приложение (со значком) |
|---|---|---|
| Ссылка, одна или списком | непустое имя после `#` | нет `#` или пустой `#` → `⚡` и т. п.; в списке — по строке |
| JSON-узел (одиночный, массив) | непустой `tag` | нет `tag` → значок вместо имени |
| JSON-документ (`outbounds[]`/`endpoints[]`) | `tag` узла записан в документе | имя от разбора (`vless-host-443`) → «⚡ vless-host-443» |
| Узел Tailscale из смешанной вставки | `tag` во вставке | без `tag` → «🕸️ tailscale» |
| `vpn://` | `#имя`; имя профиля (`description`); комментарий-имя под `[Peer]` в конфиге ключа | в ключе только адрес сервера (`hostName`) или имени нет вовсе (`WireGuard`) |
| WireGuard/AWG-конфиг | имя файла при импорте; комментарий-имя под `[Peer]` | вставка без имени → «🏠 WireGuard» |
| Формы мастера SOCKS5 / HTTP / Tailscale / OpenConnect | сохраняется ровно текст поля Tag | поле заранее заполнено именем со значком: «🔁 local-socks5-out», «🔁 local-http-out», «🕸️ tailscale», «⚡ openconnect». Стёр значок — его нет. Пустое поле — то же имя со значком |
| WARP / MASQUE / быстрый старт | — | имя со значком ставит мастер, как прежде |
| Debug API (добавление текстом) | тот же путь, что вставка | тот же путь, что вставка |

- **SOCKS5 и HTTP:** значок в заранее заполненном поле зависит от адреса:
  🔁 для своего компьютера, ⚡ для внешнего сервера. Пока человек не правил
  поле Tag, значок в нём меняется вслед за полем Host. Правленое поле не
  трогается.
- **Не меняется:**
  - подписки по адресу и файловые подписки: имена от провайдера, значок по
    умолчанию не ставился и не ставится;
  - добавление в папку;
  - поиск цели правила по тегу: тег сравнивается целиком, без снятия эмодзи;
  - уже добавленные серверы с дописанным значком не переименовываются, иначе
    поменялись бы теги в правилах и detour.
- **Лаунчер** к именам, которые задал человек, значков не дописывает
  (проверено чтением 12.12.2026).
- **Тесты:**
  - `test/subscription/explicit_name_no_default_emoji_test.dart` — каждая
    строка таблицы;
  - `test/screens/add_server_wizard_test.dart` — заранее заполненное поле,
    стёртый значок, значок вслед за адресом;
  - `test/services/node_emoji_test.dart` — `rawBodyHasOwnName`.

## Файлы

- `lib/services/node_emoji.dart` (NEW) — `kEmojiPalette`, `hasEmoji(s)`,
  `defaultEmojiFor(NodeSpec)`, `prependEmojiToRawBody(rawBody, emoji)`.
- `lib/widgets/emoji_picker_button.dart` (NEW) — кнопка + палитра.
- `lib/screens/node_settings_screen.dart` — TabBar [Settings, JSON]; убрать
  ⚙-toggle + register-дубль; эмодзи-пикер на Settings.
- `lib/controllers/subscription_controller.dart` — авто-вставка в creation-путях.
- creation-форма (wizard) — эмодзи-пикер + авто-вставка.
- `lib/screens/subscription_detail_screen/widgets/subscription_settings_tab.dart`
  — reword subtitle.
- Тесты: `node_emoji` (default-маппинг, hasEmoji, rawBody-prepend).

## Фазы (commit-flow)
1. **node_emoji** хелпер + тесты.
2. node_settings → вкладки + убрать ⚙/register + эмодзи-пикер виджет.
3. Авто-вставка при создании + пикер в форме создания.
4. subscription_detail reword.
5. Build + install.

## Не в скопе
- Билдер detour/⚙-логика (без изменений).
- Эмодзи у нод подписки (только UserServer; подписочные ⚙ — авто от билдера).
