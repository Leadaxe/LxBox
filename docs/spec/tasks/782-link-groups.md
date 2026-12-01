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

## Не решено / follow-up

- `006/FUNCTIONS/balancing(.ru).md` отстал от задачи 773 (режимы lx.40) — правится вместе с
  картой обновления документации по итогам этой задачи.
