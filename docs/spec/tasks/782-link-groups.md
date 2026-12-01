# 782 — группы из ссылок: реализация фичи 033

| | |
|---|---|
| **Статус** | In progress |
| **Дата** | 2026-12-01 |
| **Повод** | Владелец 01.12.2026: «автогруппа — это особый тип папки, в котором папка это группа, а все узлы в ней не настоящие, а ссылки на другие узлы и папки»; то же, что SPEC 201 лаунчера, в мобиле. Спека утверждена ai PM 01.12.2026. |
| **Спека** | [033-LINK_GROUPS](../features/033-LINK_GROUPS/FEATURE.ru.md) и её функции |
| **Контракт** | 1.1.191 (`TASKS_LXBOX.md` §194): корневой `kind: auto`, член `{type, folder_id?, tag?}`, код `group_cycle_through_direction`; 1.1.192 (§195): `direct-out` членом группы в корпусе |
| **Связанные** | 322, 686 (узел автовыбора в папке), 565 (род группы), 761 (цепочки), 773 (режимы lx.40); лаунчер SPEC 201 |

## Проблема

Ручную авто-группу сегодня можно собрать только внутри папки и только из узлов этой папки.
Порядок failover из узлов разных мест («дом → два узла подписки → напрямую») задать нельзя.
Корневой `kind: auto` из бэкапа лаунчера отвергается `backup_source_kind_unsupported`.

## Решения (утверждены)

- Группа — корневая запись `kind: auto` в `sources[]`, рядом с цепочками; образец на всех
  слоях — цепочка (`SourceChain`, `ChainEntry`, `chains.dart`, `chain_edit_flow.dart`).
- Член — `{type: node|direction|folder|subscription, folder_id?, tag?}`, `type` пишется
  всегда; `direct-out` — `type: node`. Чтение без `type`: тег Направления или его `-auto` →
  `direction`, иначе `node`. У `detour`, хопов, `default` поля `type` нет.
- Тег Направления неизменяем; удаление Направления снимает ссылки членов на него и его
  `-auto` и называет группы (detour по-прежнему уходит на `vpn-1`).
- Узел автовыбора в папке не расширяется; только пишет `type: node` у явного состава.
- 006·P12 сохраняется: группа не цель detour.
- Значки режима всех авто-групп: 🎯 fastest, 🚦 balancer, 📌 hold, 🔻 failover (были 🔀, 🔢).
- Выбор члена — дерево по образцу пикера detour, один выбор закрывает дерево.

## План (волны, по одной за раз — файлы пересекаются)

| Волна | Объём | Готово, когда |
|---|---|---|
| W1 контракт и хранение | синк 1.1.191 (`app/tool/sync_contract.sh --to <sha>`, один коммит с волной); модель члена с видом; кодек `type`; корневой `kind: auto` в `sources[]` (запись, чтение, порядок); бэкап: экспорт, импорт, слияние по тегу (`backup_chain_exists`), перепись `folder_id`; фикстуры побайтных кругов с `type: node` | корпус `backup/v10_root_group` зелёный; старые круги обновлены осознанно |
| W2 сборка и жизнь ссылок | резолв по виду; раскрытие контейнера на месте, дедуп; теги цепочек до резолва членов; общий граф колец, исключение группы из Направления с `group_cycle_through_direction`; снятие пустых до фикспойнта; режим тем же правилом, что двойник; реестр ссылок: переименование, перенос, удаление (в т. ч. Направления) с названием групп | юниты из обещаний P3 P4 P6 P7 P8 P9 и P5 |
| W3 интерфейс | «Add auto group…» под «Add hop chain…»; строка в корне экрана серверов; экран «Auto group · <tag>»; дерево выбора члена; строка на главной; значки 🚦 🔻 везде, где режим; подтверждения удаления называют группы | ручной сценарий спеки на эмуляторе |
| W4 проверка | сценарий для qa-emulator (через сессию qa-emulator) | результаты в общей папке заметок |

## Решение

### W1 — контракт и хранение

- **Синк контракта 1.1.192** (лаунчер `e084ac10`): 1.1.191 плюс корпус `v10_root_group` с
  `direct-out` и группой `Legacy` без `type`.
- **Модель члена — обёртка, а не поле `NodeLink`.** `GroupMember{type, link: NodeLink}`
  (`models/link_group.dart`). Лаунчер держит вид полем ссылки. Здесь вид снаружи: у detour,
  хопов и `default` вида нет по контракту, и тип модели этого не допускает. Сравнения ссылок
  в папке и реестр detour не задеты. Ссылка внутри — тот же `NodeLink`, поэтому переименование
  в W2 перепишет члена той же функцией, что detour (`withLink`). Член «весь контейнер» —
  `NodeLink(folderId: id, tag: '')`.
- **Группа** — `LinkGroup{tag, enabled, members, params}`; новая — priority failover
  (`kLinkGroupDefaultParams`). Кодек — `models/codec/link_group_record.dart`: `type` пишется у
  каждого члена, у контейнера нет `tag`. Чтение без `type`: имя Направления или его `-auto` —
  `direction`, `direct-out` — `node` раньше Направлений, иначе `node`
  (`classifyUntypedMember`). Незнакомый `type` или член без адреса своего вида — отброс с нотой.
- **Узел автовыбора в папке** (`auto_group_record.dart`) пишет `type: node` у явного состава.
  При чтении `type` снимается, член другого вида отбрасывается: в папке это узлы. У detour и
  хопов `type` снимает `nodeLinkFromRecord`, пишет его без `type`.
- **Хранение.** Новый род общего списка `GroupEntry` (`source_entry.dart`, ключ `group:<tag>`).
  Чтение и запись — `sources_rules.dart`: вид члена без `type` решают Направления того же
  документа. Корневой `auto` без `group` остаётся непрозрачной записью. API —
  `settings_storage/link_groups.dart`: `getLinkGroups`, `setLinkGroups`, `addLinkGroup`
  (`group-N`, в конец), `updateLinkGroup`, `renameLinkGroup` (на месте слота; ссылки других
  групп, хопы, detour, правила — как у `renameChain`), `removeLinkGroup` (снимает корневые
  члены-узлы других групп). Тег группы — гейт `directionTagConflict` против цепочек, групп,
  Направлений и корневых серверов (имя записи и итоговые теги разобранных узлов; узлы, ещё не
  разобранные из текста, гейт не видит — их разводит аллокатор сборки, как у цепочек). Теги групп добавлены в гейты цепочки и Направления.
  `renameChain` переписывает корневые члены-узлы групп.
- **LX Backup.** `decode_10.dart`: корневой `auto` с `group` читается, слияние по тегу в общем
  с цепочками пространстве (`backup_chain_exists`); без `group` — по-прежнему
  `backup_source_kind_unsupported`. У членов обход ключей знает `type`. `BackupRecord.group` в
  таблице среза. `merge.dart`: `resolveBackupLinkGroups` — вид члена без `type` по Направлениям
  после слияния; `node` идёт через `linkOf` (как хопы), `folder`/`subscription` — `folder_id` по
  карте контейнеров, `direction` — как есть. План (`lx_backup_import.dart`): группы приёмника в
  `LxImportReceiver.groups`, гейт тега после цепочек, `LxImportPlan.groups`/`appliedGroups`, место
  из файла — в `sourceOrder`, запись — `setLinkGroups`. Экспорт (`export.dart`, `backup_screen.dart`)
  пишет группы на их месте по `sourceKeys`. `lx_backup` остаётся 4.
- **Минимальные ветки для нового рода** (без интерфейса): экран серверов строку группы пока не
  рисует (запись стоит в своём слоте); Debug API `/subs` отдаёт `kind: LinkGroup`.
- `group_cycle_through_direction` пришёл в реестр. Тесты реестра и текстов зелёные без правок
  кода: эмит — W2.

Файлы: `lib/models/link_group.dart`, `lib/models/codec/link_group_record.dart`,
`lib/models/codec/auto_group_record.dart`, `lib/models/source_entry.dart`,
`lib/services/settings_storage.dart` и `settings_storage/{link_groups,sources_rules,chains,directions}.dart`,
`lib/services/lx_backup.dart`, `lx_backup/{decode_10,export,merge,models}.dart`,
`lib/services/lx_backup_import.dart`, `lib/services/lx_backup_slice.dart`,
`lib/screens/backup_screen.dart`, `lib/screens/subscriptions_screen.dart`,
`lib/services/debug/serializers/subs.dart`, `docs/STORAGE.md`.

**Для W2.** Точки входа сборки:
- `SettingsStorage.getLinkGroups()` / `GroupEntry` в `getSourceEntries()`;
- `GroupMember.type`: `isContainer` — раскрыть контейнер на месте; `direction` — корневое имя;
  `node` — через `node_link_resolve.dart`, как detour;
- `LxImportPlan.groups`.

Сейчас сборка корневые группы не эмитит. Поэтому тег группы не входит в известные цели
импорта (`lxImportKnownTargets`): правило на группу из бэкапа приезжает выключенным. Включить в
W2 вместе с эмитом. Строка результата импорта число групп не показывает — W3.

### W2 — сборка и жизнь ссылок

- **Сборка** — `builder/link_group_build.dart` (`buildLinkGroups`), вызов в `buildConfig` после
  цепочек и до пула Направлений; вход — `BuildSettings.linkGroups` (`readStoredBuildSettings`).
  Теги всех групп резервируются аллокатором, как теги Направлений; теги включённых групп —
  корневые имена словаря ссылок ДО второго прохода detour и до цепочек.
- **Резолв по виду.** `node` — `NodeLinkTargets.resolve` плюс живость (запись после отбраковок,
  цепочка, свёртка, служебный тег шаблона); имя Направления или его `-auto` видом `node` не
  разрешается. `direction` — активные Направления и `-auto` тех, у кого есть автовыбор;
  `direct-out` этим видом не разрешается. `folder`/`subscription` — контейнер своего вида
  (`NodeLinkTargets.containerKind`). Не разрешилось — `group_member_dropped {tag, member}`.
- **Раскрытие контейнера** — `NodeLinkTargets.containerNodes`: узлы, отмеченные
  `ServerList.build` в порядке контейнера (сам узел, без звеньев родной цепочки и без узлов
  автовыбора); выключенные не эмитятся и не отмечаются, выпавшие на сборке отсеиваются.
  Свёрнутая подписка раскрывается так же. Дедуп — первое вхождение.
- **Кольца.** Граф: позиции цепочек, `detour` записей, члены групп. Группы обходятся в порядке
  списка источников, член, ведущий обратно, снимается — кольцо группа ↔ группа рвётся у
  верхней. Через Направление — `dropChainsThroughDirection` получил `candidates` (цепочки и
  группы); при написанных группах граф дополняется составом Направлений (опции, двойник,
  отобранное фильтром; двойник групп не берёт). Без групп граф прежний, конфиги без групп
  собираются как раньше. Группа исключается с кодом `group_cycle_through_direction {group,
  direction}`, адресат — Направление.
- **Пустые группы** — до фикспойнта, `group_empty {tag}`; член-группа снятой группы выпадает с
  `group_member_dropped`.
- **Эмит** — `buildAutoGroup` + `resolveAutoVars` (`@urltest_*`), одна форма с двойником и
  свёрткой. Отдельного понижения формы для ядра старше lx.40 в коде нет и у двойников: группа
  идёт тем же путём. Место в `outbounds` — после свёрток, перед Направлениями. Группа —
  кандидат пула Направлений после цепочек; в `<tag>-auto` не идёт (тип `urltest`).
- **detour на группу** (решение владельца 01.12.2026, паритет с лаунчером): корневая группа —
  цель detour узла, члена папки и политики источника. Кольцо «узел с detour на группу, в
  составе которой он сам» рвёт тот же обход, что кольцо группа ↔ группа (рёбра detour в графе
  колец, как в лаунчере): член снимается с `group_member_dropped`. Если узел — член напрямую
  или через раскрытие контейнера, выпадает сам узел; если через вложенную группу или
  цепочку — выпадает член той группы выше по списку, на которой замкнулось кольцо (у лаунчера
  так же), а не обязательно узел. Выключенная
  группа — не цель, опустевшая — висячий detour снимает граф-санитайзер: оба исхода —
  `detour_unavailable`.
- **Цели правил.** Тег группы — в `lxImportKnownTargets` (план импорта и `parseLxBackup`):
  правило на группу из бэкапа приезжает включённым. `route.final` на живую группу законен;
  правило на выключенную/опустевшую группу уводится тем же `retargetRulesOffDroppedReplaces`
  (текст «group … was not built»), и ещё раз после граф-санитайзера — если тот снял группу.
- **Коды** групп идут в `BuildResult.buildCodes` и строкой `… [code]` в `emitWarnings`;
  адресат кода (`ownerTag`) — группа или Направление, запись ложится и в
  `nodeBuildWarningsByEmittedTag` по этому тегу.
- **Жизнь ссылок** — `node_link_registry.dart`: `relinkNodeLinks(…, groups:,
  removedContainers:)` переписывает и гасит члены вида `node` той же операцией, что detour;
  вид `direction` не трогает. Удаление папки или подписки снимает только член «весь
  контейнер», член-узел удалённого контейнера висит и выпадает на сборке. Роспуск папки с
  сохранением серверов (`removedContainers`, считает `_relink` по `before`/`after`) снимает
  член «вся папка», члены-узлы переписываются на корневые адреса. `NodeLinkChange`:
  `groups`, `touchedLinkGroups`, `linkGroupMembers`, `linkGroupsChanged`; `isEmpty` их
  учитывает. Контроллер (`_relink`) пишет группы `setLinkGroups`.
- **Удаление Направления** — `_dropLinkGroupDirectionRefs`: члены `direction` на тег и его
  `-auto` снимаются, не уходят на `vpn-1`; `DirectionHealResult.groups` — теги задетых групп
  (Debug API `DELETE /directions/{tag}` отдаёт их ключом `link_groups`). Удаление цепочки
  снимает корневые члены-узлы на неё; `removeLinkGroup` возвращает теги задетых групп.
- **Debug API** `/subs`: у группы `mode` и `members` в форме хранения.

Отклонения от спеки:
- **Группа — прямая цель правила и `route.final`.** Спека (FEATURE, «Правила и гарантии»)
  говорит «только через Направление»; по указанию координатора W2 тег группы добавлен в
  известные цели импорта и в цели `route.final` сборки — правило на группу из бэкапа
  лаунчера не выключается. Строку спеки надо либо поправить, либо вернуть ограничение —
  решение владельца.
- Поправка владельца после утверждения — detour на группу (см. выше, спека `2262e74e7`).
- Кольцо detour через вложенную группу снимает член группы, а не узел (см. выше) — спека
  говорит «снимает его», для прямого и контейнерного случая так и есть.

Ограничения:
- Группа, которую сборка написала, а граф-санитайзер потом снял (единственный член —
  двойник `-auto`, который не написан), уходит без `group_empty`: остаётся только строка
  санитайзера. Правила и `route.final` на неё уводятся вторым проходом после санитайзера.
- Удаление группы не чистит позиции цепочек, detour и правила на её тег (у цепочки и
  Направления удаление хранение лечит): на каждой сборке они деградируют как недоступная
  цель — `detour_unavailable`, снятая цепочка, уведённое правило. Лечить ли хранение —
  решение владельца.

**Для W3.**
- ⚠ члена: `BuildResult.buildCodes` с `code == group_member_dropped` и `params.tag == <группа>`;
  `params.member` строит `linkGroupMemberName(member, containerName:)` — экран зовёт ту же
  функцию. ⚠ группы — `group_empty` с `ownerTag == <группа>`; у Направления —
  `group_cycle_through_direction` с `ownerTag == <Направление>`.
- Подтверждение удаления — до удаления: `linkGroupsReferencing(groups, (m) => …)`
  (`link_group_build.dart`). После: `NodeLinkNotice.change.touchedLinkGroups`,
  `DirectionHealResult.groups`, результат `removeLinkGroup`. Снекбар экрана серверов
  (`_notifyLinksCleared`) группы пока не называет — строка и перевод в W3.
- Пикер detour: `computeNodeLinkPool(…, linkGroupTags:)` — корневые цели-группы.
- Переименование группы переписывает detour в хранении (`renameLinkGroup`), но зеркало
  контроллера — нет: экран должен звать ресинк detour, как переименование цепочки
  (`syncDetourRefsRetargeted`), иначе следующий `_persist` вернёт старый detour. Флага
  «группы переписаны реестром» (как `takeChainsRelinked`) нет — экран групп перечитывает
  хранение сам.

### W3 — интерфейс

- **Создание** — экран серверов, ⋮ → «Add auto group…» сразу под «Add hop chain…»; диалог имени
  (`link_group/new_link_group_dialog.dart`) как у цепочки: `group-N`, гейт `directionTagConflict`
  против серверов, цепочек, групп и Направлений; после создания — экран группы.
- **Строка** в корне списка (`subscriptions_screen/widgets/link_group_tile.dart`) — дословно строка
  цепочки: тумблер, имя, «Auto group · <значок> <режим> · N members», выключенная приглушена.
  Перестановка пишет ключи `group:<tag>`; смена взаимного порядка цепочек и групп пересобирает
  конфиг (кольцо групп рвётся у верхней).
- **Экран** «Auto group · <tag>» (`link_group_edit_screen.dart`, поток —
  `link_group/link_group_edit_flow.dart` по образцу `chain_edit_flow.dart`): Name, Enabled, общая
  сетка `ModeGrid` и параметры автовыбора как у двойника Направления (Tolerance только в fastest,
  поля пула только в balancer; снимок клэмпит как хранение), Members с подписью порядка,
  строка-ссылка (значок вида, имя, место: Folder · / Subscription · / Direction / Hop chain /
  Auto group / Built-in / Server), перетаскивание, ✕, «Add member». ⚠ строки: «Not found» —
  ссылка не разрешается сейчас; «Leads back to this group» — цель ведёт обратно (граф); «Left out
  of the last build» — член назван в `group_member_dropped` последней сборки (сопоставление —
  `linkGroupMemberName` и финальные теги цели, у кольца сборка называет финальный тег).
  `group_empty` — плашкой над режимом. ⋮ → «Delete auto group»: подтверждение называет
  Направления (по составу собранного конфига), цепочки и группы. Уход с правками —
  Save/Keep/Discard. Переименование — `renameLinkGroup` + `syncDetourRefsRetargeted`. Перед
  открытием снимок сборки обновляется (`refreshChainEditorSnapshot`). Тег группы в
  `openTagOwner` открывает этот экран.
- **Граф «ведёт обратно»** — `services/link_groups/link_group_graph.dart`, как `groupLoopTargets`
  лаунчера: рёбра хранения — члены групп (контейнер раскрыт по пулу), позиции цепочек, detour
  узлов и политик; обход — `chainPassesThrough`, как у сборки. Состав Направлений в граф не
  входит: Направление «все узлы» берёт каждую собранную группу и читалось бы «ведёт обратно»;
  кольцо через Направление рвёт сборка у Направления. Экран и переключатель строки берут группу
  свежей из хранения (реестр ссылок мог переписать члены).
- **Выбор члена** (`widgets/link_group_member_picker.dart`) — ветки Directions (и «<подпись> ·
  auto»), по ветке на папку и подписку («All nodes of this …», узлы по сырым тегам
  `containerRawTags`, в т. ч. узлы автовыбора папки), Nodes (одиночные серверы, цепочки, другие
  группы); `direct-out` — строкой на уровне веток, пишется `type: node`. Выбранное — галка,
  ведущее обратно — приглушено, не выбирается; `block` не предлагается; выключенное (нет в пуле) —
  приглушено, выбирается.
- **Пикер detour** — секция Auto groups: включённые корневые группы; группа, в составе которой
  носитель уже есть (сам узел; у политики папки/подписки — все её узлы), приглушена с «leads back
  here» и не выбирается (`detourGroupLoops`). Сохранённый detour узла на такую группу (кольцо
  возникло позже) — «<цель> ⚠ leads back here» в карточке узла. Узел автовыбора папки по-прежнему
  не цель.
- **Значки режима** — `urltestModeEmoji` (`models/direction.dart`): 🎯 🚦 📌 🔻 у
  `autoGroupLabel` главной (строка группы на главной — та же метка авто-группы, данные из конфига),
  строки группы и пикера detour.
- **Удаление** — подтверждения узла (одиночного и члена папки), подписки, папки, цепочки,
  Направления называют группы, теряющие член (`services/link_groups/link_group_refs.dart`,
  `linkGroupsReferencing`); уведомления после — тоже (`_notifyLinksCleared`,
  `healMessageParts`, снек удаления цепочки и группы).
- **Удаление группы лечит хранение** (`_removeLinkGroup`, итог `LinkGroupDeleteResult`): члены
  других групп и позиции цепочек снимаются, detour — в None тем же ядром, что у Направления
  (`clearDetourDirectionRefs`; контроллер — `syncDetourDirectionRefsCleared`), правила,
  `route_final` и DNS — на `vpn-1` (`_healDirectionRefs`). Ограничение W2 закрыто.
- **Узел автовыбора в папке** — пункт «Add auto node…» и экран создания (`AutoGroupEditScreen`)
  убраны; правка существующих — в карточке узла (`AutoGroupForm`). Тесты экрана перенесены на форму.
  Разовая миграция (`storage_migration/folder_all_auto_nodes.dart`, маркер
  `folder_all_auto_nodes_removed`, вызов в `main()` до первой сборки): члены `kind: auto` записей
  папок без `members[]` с пустыми `include`/`exclude` (в `group` или на уровне узла) удаляются,
  строка журнала на каждый. Восстановление бэкапа и импорт Debug API ставят маркер без миграции.
- **Цели правил** — пикер правил и `route.final` строит список из Направлений
  (`RoutingScreenHelpers.outboundOptions`), групп не предлагает; кода не меняли.
- **Импорт LX Backup** — превью «Auto groups: N», снек «; auto groups: N»
  (`LxImportResult.appliedGroups`).

Отклонения:
- Удаление пользовательской папки «все узлы» не различает род: ручной (`selector`) узел «все
  узлы» тоже удаляется — спека называет только `kind: auto` и пустое правило.
- Удаление группы переводит правила и `route_final` на её тег на `vpn-1`, как удаление
  Направления (цепочка правила не лечит: у неё целью правила быть нельзя).
- Строки detour политики папки и подписки ⚠ кольца не показывают — только пикер и карточка узла.
- Пикер позиции цепочки строит пул без тегов групп: позиция-группа показывается тегом как есть.
- Слот Workspaces без маркера мигрирует на следующем старте (это состояние, не импорт).
- Массовое «Delete unreachable» в папке группы не называет.

### W3 — правки после приёмки

- **Удаление группы — как удаление цепочки, как в лаунчере** (решение владельца 02.12): гаснут
  только ссылки-NodeLink — члены других групп, позиции цепочек, detour (в None). Одиночные цели по
  имени — цель правила, `route_final`, detour DNS-сервера — не переписываются и остаются висеть
  на теге. Вызов `_healDirectionRefs` из `_removeLinkGroup` убран, из `LinkGroupDeleteResult` ушли
  `rules`/`dnsServers`. Отклонение «удаление группы переводит правила на `vpn-1`» снято.
- **Подтверждение удаления группы называет всё задетое**: Направления, цепочки, группы (как было),
  плюс носители detour, правила (по имени, безымянное — `#N`), `route_final` и DNS-серверы с
  висячей целью. Предпросмотр — `SettingsStorage.linkGroupDeleteImpact` (тот же предикат, что у
  лечения), экран получает его колбэком `deleteImpact`. `_sourceName` реестра ссылок стал
  `nodeLinkSourceName`.
- **Множественное число вместо «(s)»** в новых строках W3: «Removed from 1 auto group» /
  «Removed from %d auto groups»; снек удаления группы — «1 chain position removed» /
  «%d chain positions removed», «1 detour reset to None» / «%d detours reset to None».
- **Спека 033** — P5 (удаление группы), раздел «Known limitations» (три отклонения W3 ниже),
  миграция «все узлы» удаляет оба рода (`urltest` и `selector`), как лаунчер и контракт 1.1.193.
- Тесты: `link_group_edit_screen_test` (+1) — подтверждение называет detour, правила,
  `route_final`, DNS; `link_groups_storage_test` — `route_final` после удаления остаётся на теге
  группы, предпросмотр его называет.

## Проверка

### W1

Локально, по одному файлу:
- `backup_corpus_test` — 46/46, `v10_root_group` зелёный, в `_pendingCases` не положен. Раннер
  сверяет корневые группы и `type` члена, если ключ есть в ожидании.
- Новые: `test/models/link_group_record_test.dart` (18) — круг корневой группы со всеми видами
  и порядком, побайтно; чтение без `type` (Направление, `-auto`, `direct-out`, обычный узел, пара);
  `type` снимается у detour и хопов; `type: node` у папки.
- Новые: `test/services/link_groups_storage_test.dart` (6) — место среди цепочек, чтение без
  `type`, непрозрачный `auto` без `group`, add/rename/remove.
- `lx_backup_roundtrip_test` (14): группа добавлена в состояние круга, проверены схема, круг и
  `backup_chain_exists` на повторе; правило на группу приезжает выключенным и на повторном
  импорте (группа уже в хранении — тег группы приёмника тоже не цель). В тестовом валидаторе схемы (`json_schema_lite.dart`)
  добавлено `else`, его использует `$defs/groupMember`.
- Ещё 50 затронутых файлов зелёные (в т. ч. golden-тесты хранения и бэкапа, обработчики Debug
  API цепочек и Направлений, `registry_invariant`, `direction_corpus`) (`registry_sync`, `docs_mirror`, `warning_text_render`,
  `lx_backup_*`, `source_entries`, миграции и т. д.).
- У detour и хопов `type` снимает кодек, но обход ключей бэкапа по-прежнему называет его
  `backup_unknown_field` (писатель лаунчера его туда не пишет).
- Три ожидания побайтной записи обновлены осознанно — `type: node` у членов группы в папке:
  `test/builder/auto_group_folder_test.dart`, `test/models/auto_group_record_test.dart`,
  `test/storage_migration/migrate_node_links_test.dart`.
- `flutter analyze` по затронутым файлам — 0 замечаний. Полный прогон — CI.

### W2

Локально, по одному файлу:
- Новый `test/builder/link_group_build_test.dart` (34): порядок = порядок outbounds, папка и
  подписка (и свёрнутая) раскрыты на месте; строгость вида (direction на тег узла, node на
  тег Направления, folder с id подписки, `direct-out` node/direction, член-Направление и
  `-auto`); узел пропал — член выпал, ссылка цела; выключенный узел не в раскрытии; группа
  со ссылкой на Направление исключена из его состава + код; группа в пуле, не в двойнике;
  `-auto` кольца не даёт; кольцо g1 ↔ g2 рвётся у верхней; член-цепочка; фикспойнт пустых +
  `route.final` уведён; выключенная группа и правило на неё; живая группа — `route.final`;
  режимы failover/hold/balancer/fastest; detour на группу, узел с detour в свою группу
  выпадает из состава (напрямую и через раскрытие папки), кольцо через вложенную группу,
  выключенная и опустевшая группа — `detour_unavailable`; группа снята санитайзером —
  правило и `route.final` уведены, конфиг валиден; реестр:
  переименование, удаление узла, удаление и роспуск папки, снятие члена-Направления.
- `test/services/link_groups_storage_test.dart` (8, +2): удаление Направления снимает член и
  `-auto`, называет группу; удаление цепочки снимает член.
- `lx_backup_roundtrip_test` (14): ожидание осознанно перевёрнуто — правило на группу
  приезжает включённым.
- Ещё 45 затронутых файлов зелёные (Sonnet-прогон по одному): сборка (`build_config`,
  `chain_emit`, `direction_groups`, `sanitize_outbound_graph`, `source_replace_build`,
  `auto_group_folder`, detour-тесты), корпуса `direction_corpus` и `backup_corpus`, все
  `lx_backup_*`, `node_link_registry`, хранение цепочек и Направлений, Debug API Направлений,
  цепочек и `/subs`, `registry_sync`, `registry_invariant`, `docs_mirror`,
  `warning_text_render`.
- Контроллер (`_relink`): `folder_test`, `chain_hop_heal_test`, `detour_direction_resync_test`
  и ещё 12 файлов `test/subscription`, `test/controllers` — зелёные.
- `flutter analyze lib` — 0 замечаний. Полный прогон — CI. На эмуляторе не проверено (W4).

### W3

Локально, по одному файлу:
- Новые: `test/screens/link_group_edit_screen_test.dart` (4) — место и ⚠ строк (Not found,
  выпавший на сборке), Add member в конец, смена режима и Tolerance, Save, занятое имя, удаление
  называет группу; `test/widgets/link_group_member_picker_test.dart` (3) — ветки, `direct-out`
  строкой на уровне веток, галка и «ведёт обратно»;
  `test/widgets/detour_target_picker_link_groups_test.dart` (4) — группа видна, своя (напрямую
  и через папку) не выбирается, выключенная скрыта; `test/storage_migration/
  folder_all_auto_nodes_test.dart` (3) — удаляются только «все узлы», второй старт и маркер после
  восстановления не мигрируют.
- `link_groups_storage_test` (9, +1): удаление группы лечит позиции, detour и `route_final`.
- `auto_group_ui_split_test` (+1): значки 🚦 и 🔻. Тесты 🔀/🔢 не было.
- Перенесены на `AutoGroupForm`: `test/widgets/auto_group_form_manual_test.dart`,
  `auto_group_form_idle_raise_hint_test.dart`.
- `lx_import_summary_test` (+1), `backup_service_test` (шаг маркера в «все категории»),
  `owner_navigation_chain_test` (группы переданы списком: файл хранения в `testWidgets` не читается).
- Ещё 38 затронутых файлов (экраны серверов, папки, подписки, карточки узла, цепочки, Направления,
  бэкап, миграции, хранение) — зелёные.
- `flutter analyze` — 0; `ui_check --strict`, `hardcoded_check --strict` — 0/0. Полный прогон — CI.
  На эмуляторе не проверено (W4).

## Не решено / follow-up

- `006/FUNCTIONS/balancing(.ru).md` отстал от задачи 773 (режимы lx.40) — правится вместе с
  картой обновления документации по итогам этой задачи.
