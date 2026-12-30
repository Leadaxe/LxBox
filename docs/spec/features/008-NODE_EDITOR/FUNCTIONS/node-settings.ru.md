[English](node-settings.md) · [Русский](node-settings.ru.md)

# Настройки узла — тег, detour и пресеты своего узла

Экран узла показывает протокол и адрес своего сервера и позволяет сменить
тег, detour-сервер, участие в пресетах и источник.

| Поле | Значение |
|------|----------|
| Фича | [008-NODE_EDITOR](../FEATURE.ru.md) |
| Обещания | P3 P4 |
| Состояние | ✅ написана по коду, 2026-09-28 |

## Что делает

Экран своего узла — одиночного сервера или члена папки. Показывает, что это
за узел, даёт переименовать его, выбрать detour, отключить пресеты и
править источник. Открывается тапом по своему серверу в списке источников,
по члену папки, из списка выключенных ядром узлов (сразу на Diagnostics).
Заголовок экрана — текущий Tag, меняется при наборе.

## Параметры

| Вкладка | Содержимое |
|---|---|
| Settings | Protocol, Server (только чтение); Tag с палитрой эмодзи; Detour server с превью пути; TLS (узловое переопределение ручек TLS Fragmentation, пишется сразу); Skip Tailscale presets; Incoming connections from this tunnel |
| Source | текст источника, редактируемый; подпись о виде источника |
| JSON | тело, которое получит ядро, только чтение, подсветка; Copy JSON; Edit JSON |
| INI | только у узла WireGuard / AmneziaWG — узел в виде `.conf`, только чтение, подсветка; Copy, Share .conf (имя файла от тега); Edit INI; «Not in INI: …» под текстом, если в теле есть ключи, которых `.conf` не несёт |
| Network | только у узла Tailscale — устройства tailnet, выбор Exit node |

**Auto-узел папки** (член `kind: auto`): на Settings вместо Protocol/Server/Tag,
Masquerade, Detour и TLS — форма группы: Name, Servers in the pool (All /
Rule / Pick) с превью состава, Mode, Selected server, Sticky session,
Advanced. Это та же форма, что у «Add auto node…». Форма правит текст
Source, Save пишет Source. Source не JSON-объект — форма отключена подписью
«The form is off: Source is not a valid JSON object.» Так при любом входе
на экран.
| Diagnostics | диагностика и уведомления узла ([009-NODE_HEALTH](../../009-NODE_HEALTH/FEATURE.ru.md)); метка на ярлыке при предупреждениях |

- **Protocol**: протокол узла; у AmneziaWG — «AmneziaWG (wireguard)».
- **Server**: `host:port`; у Tailscale — «No address (Tailscale)», у безадресного
  узла — «No address». У сервера Cloudflare WARP вместо этого — Server, Port и
  кубик, их можно менять ([015-WARP](../../015-WARP/FUNCTIONS/nat64-gateways.ru.md)).
- **Палитра эмодзи** (14): 🏠 ⚡ 🚀 🔁 ⚙ ⭐ 🌍 🔒 ☁️ 🎭 ⛈️ 🌀 🛡️ ❤️ —
  вставка в позицию курсора с пробелом после.
- **Detour server**: «None (direct)» или цель; подпись «Traffic goes directly to
  this server.» либо «Phone → … → <тег> → Internet» — полный путь по цепочке
  detour. Выбор, запреты и политика — [006](../../006-DETOUR_AND_BALANCE/FEATURE.ru.md).
- **Skip Tailscale presets**: «Presets will not add routing or DNS rules for
  this node.» Виден только у узла `tailscale` и только если в шаблоне есть
  пресет с обходом узлов, чей `#filter` его принимает; у узла подписки не
  бывает. Поле записи `skip_tailscale_presets` (до 1.1.126 — `skip_presets`).
- **Incoming connections from this tunnel** (§656): заголовок с пояснением
  «Peers on the other side of this tunnel can open connections to this device.
  Without the switches below they are rejected.» и три переключателя —
  **Allow access to this device** (`allow_local`), **Expose local network**
  (`allow_lan`), **Allow as gateway** (`allow_gateway`); их читает пресет
  Tunnel ingress. Виден только у своего сервера и члена папки с типом
  `wireguard` (и AWG), `openvpn-client`, `openconnect`; у узла подписки и у
  Tailscale не бывает.

## Входы / Выходы

**Вход:** запись своего сервера или член папки; выбор пользователя.
**Выход:** изменённая запись; для Tag/Source — через Save
([source-editing.md](source-editing.ru.md)), сообщение «Saved».

## Правила и инварианты

- Detour, Skip Tailscale presets и переключатели входящих записываются сразу
  при выборе; Tag и Source — только
  кнопкой Save в заголовке.
- Masquerade записывается через источник: пока в Tag или Source есть
  несохранённая правка, её строки не открываются («Source has unsaved
  changes.», задача 788).
- **Выход с несохранёнными правками.** Правка — поле Tag или текст Source,
  отличные от сохранённого; вернул как было — правки нет. Back (системный,
  жест, стрелка AppBar) с правкой показывает общий диалог «Unsaved changes»:
  Save — то же, что кнопка Save (запись отклонена — пустой Source, узел не
  принят ядром — экран остаётся открытым с сообщением); Discard — выйти без
  сохранения; Keep или закрытие диалога — остаться. Правок нет или идёт
  загрузка — выход без диалога.
- Тег из поля Tag пишется полем записи и главнее имени в тексте; текст Source
  при этом не меняется. Имя, изменённое в самом тексте (поле Tag не трогали),
  переходит в тег записи.
- Эмодзи в тег при правке не подставляется автоматически; его ставят
  палитрой. Отдельной «пометки detour-сервера» (⚙-переключателя) нет: ⚙ —
  обычный эмодзи палитры.
- У узла автовыбора (группы в папке) блока Detour нет вовсе.
- Член папки и auto-узел правятся только здесь: в меню долгого тапа члена
  пункта «Edit…» нет (у битого члена он остаётся).
- Член папки: detour личный, политика папки поверх него; отказ (сам на себя,
  цикл) откатывает выбор с сообщением.
- Вкладка JSON показывает тело без префикса тегов, detour и шагов сборки.

## Границы

- Узел подписки открывает не этот экран, а осмотр только для чтения —
  [subscription-node.md](subscription-node.ru.md).
- Экран «View details» узла в собранном конфиге (цепочка, зависимые) —
  [007-NODE_LIST](../../007-NODE_LIST/FEATURE.ru.md)/[006-DETOUR_AND_BALANCE](../../006-DETOUR_AND_BALANCE/FEATURE.ru.md).
- Вкладка Diagnostics — [009-NODE_HEALTH](../../009-NODE_HEALTH/FEATURE.ru.md).
- Переименование, удаление, перенос в папку записи —
  [007-NODE_LIST](../../007-NODE_LIST/FEATURE.ru.md) и
  [delete-and-duplicate.md](delete-and-duplicate.ru.md).

## Ревизии

| # | Ревизия | Статус | Суть |
|---|---|---|---|
| 1 | [017F](../../../tasks/017F-custom-nodes-and-node-settings/spec.md) | Спека | Экран настроек своего сервера: Info, Tag, Detour |
| 2 | [094](../../../tasks/094-emoji-tags-node-settings-tabs.md) | DONE | Вкладки, палитра эмодзи; ⚙-переключатель убран |
| 3 | [130](../../../tasks/130-awg-detour-exclude-wireguard.md) | SUPERSEDED | Подпись «AmneziaWG (wireguard)» осталась, запрет AWG-over-WG снят |
| 4 | [237](../../../tasks/237-folder-member-node-settings.md) | Реализовано | Тот же экран для члена папки, личный detour |
| 5 | [252](../../../tasks/252-physical-packet-route-line.md) | Реализовано | Превью полного пути пакета |
| 6 | [392F](../../../tasks/392F-node-diagnostics/spec.md) | DEVICE-PENDING | Вкладка Diagnostics |
| 7 | [455](../../../tasks/455-node-editor-source-json-tabs.md) | Выпущено v2.24.3 | Вкладки Source и JSON |
| 8 | [501](../../../tasks/501-diagnostics-notifications-merge.md) | Released в v2.25.0 | Уведомления внутри Diagnostics |
| 9 | [578](../../../tasks/578-tailscale-preset-template-for-each.md) | Spec, реализация запущена | Переключатель Skip presets |
| 10 | [581](../../../tasks/581-tailscale-network-tab.md) | Implemented | Вкладка Network узла Tailscale |
| 11 | [626](../../../tasks/626-unsaved-changes-everywhere.md) | Implemented | Диалог «Unsaved changes» при выходе с правкой Tag или Source |
| 12 | [636](../../../tasks/636-tls-settings-per-node-folder-subscription.md) | Implemented | Секция TLS между Detour и Skip presets |
| 13 | [656](../../../tasks/656-contract-1130-tunnel-ingress.md) | В работе | Skip Tailscale presets только у Tailscale; блок Incoming connections from this tunnel |
| 14 | [686](../../../tasks/686-folder-auto-node-source-tab.md) | В работе | Auto-узел папки: форма группы на Settings поверх текста Source; вкладка INI узла WireGuard / AmneziaWG |
