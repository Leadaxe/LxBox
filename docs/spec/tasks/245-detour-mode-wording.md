# §245 — «Add detour»: toggle «Replace existing chain» → явные режимы

> СТАТУС: реализовано (05.07.2026) — два режима, только формулировки.
> Доработка 23.12.2026: три режима, см. раздел ниже. Он действующий; остальной
> текст — история первой версии.

## Доработка 23.12.2026: третий режим

Слова владельца: 22.12.2026 «а ну нужно больше пунктов: заменить, добавить,
добавить остуствующие, ничего»; 23.12.2026 на макет: «да но на англ же».

| Режим | У сервера есть промежуточный | Промежуточного нет |
|---|---|---|
| Use subscription detour servers | телефон → промежуточный → сервер | телефон → сервер |
| Add detour · Replace existing (бывший Replace all) | телефон → выбранный → сервер | телефон → выбранный → сервер |
| Add detour · Add to all (бывший Fill missing, умолчание) | телефон → выбранный → промежуточный → сервер | телефон → выбранный → сервер |
| Add detour · **Only where missing** (новый) | телефон → промежуточный → сервер | телефон → выбранный → сервер |

- **Папка:** член с личным Detour server при Add to all и Only where missing
  сохраняет его, при Replace existing — нет.
- **Остальное как в Add to all:** группа провайдера detour не получает;
  выбранный член своей папки не идёт сам через себя (§239); кольцо роняет его
  участников; выбранный сервер выключен или удалён — detour снимается (§739).
- **Галки Register detour …** видны и в новом режиме: промежуточные в пути.
- **Упрощённый вид** (§111, своих цепочек нет) не меняется.

**Модель:** `DetourPolicy.chainMode` (`DetourChainMode` replace / append /
onlyMissing) вместо bool. Решение по узлу одно на всех —
`DetourPolicy.forNode(node)`: его зовут сборка, проверка колец в окне выбора,
граф связей групп и тест серверов. У папки — после
`FolderDetourPlan.policyFor`; личная ссылка члена всегда append.

**Хранение:** в `detour_policy` новый bool `detour_only_missing`, пишется только
`true` и только при `replace_detour_chain: false`. Прежние режимы пишутся
прежней записью; версия без этого поля читает новый режим как Add to all.

**Debug API:** `detour_only_missing` в `PATCH /subs/{id}`; включённый флаг
снимает другой, оба `true` — 400. `detour_policy` ответов несёт оба флага
(раньше режима в ответах не было).

**Подписи:** путь трафика одной короткой строкой, своя для подписки и папки.

**Граф связей групп:** член папки со своим detour через папочный не идёт, и
ребра у него нет в любом режиме; настоящее кольцо через его detour ловится.

**Главное Направление:** переход на Replace existing проходит ту же проверку, что
выбор цели (`mainDirectionDetourCheck`), отказ и текст те же, прежний режим
остаётся. Add to all и Only where missing серверов со своей цепочкой через
Направление не переводят, проверка им не нужна.

**Проверка:** `app/test/subscription/detour_chain_modes_test.dart` (таблица,
хранение, бэкап, читатели), `app/test/screens/detour_chain_modes_screen_test.dart`,
`app/test/services/debug/subs_raw_handler_test.dart`.

## Триггер

Toggle «Replace existing chain» (§073) под «Add detour» был невнятен:
из названия не следовало, что происходит в положении OFF (append —
ноды со своим detour его сохраняют, override получают только «голые»).
Юзеру приходилось угадывать семантику default-состояния.

## Решение (тексты утверждены владельцем)

`SwitchListTile` заменён на `RadioGroup<bool>` с двумя `RadioListTile`
поверх ТОГО ЖЕ поля `entry.replaceDetourChain` (DetourPolicy):

| Режим (title) | `replaceDetourChain` | Subtitle (подписка) |
|---|---|---|
| **Replace all** | `true` | Drop existing detours — every node connects through this outbound |
| **Fill missing** | `false` (default) | Every node connects through this outbound first; existing detours are kept after it |

Для папки (§239-конвенция `folderMode`) «node/nodes» → «member/members»:
«…every **member** connects…». У Fill missing текст папки свой, потому что поведение другое:
«Members with their own Detour server keep it; the others connect through this outbound first».

**Поправка 22.12.2026.** Прежняя подпись Fill missing («Nodes with their own detour keep it; this outbound is set only where none is defined») была неверна для подписки:
исходящий получают все узлы, у узла с родной цепочкой он дописывается ей в хвост
(телефон → исходящий → цепочка → узел). В папке член с личным Detour server
сохраняет его и исходящий папки не получает. Поведение не менялось.

### Было → стало

| Было | Стало |
|---|---|
| SwitchListTile «Replace existing chain», subtitle «Drop the native detour chain, use only this outbound» | Два RadioListTile «Replace all» / «Fill missing» (таблица выше) |
| Subtitle «Add detour» при выбранном outbound: «Replace chain → x» / «Append → x» | «Replace all → x» / «Fill missing → x» (терминология синхронизирована с режимами) |

Не меняется:

- bool `replaceDetourChain` в `DetourPolicy` + JSON-ключ
  `replace_detour_chain` (storage, backup, Debug API `subs.dart`
  сериализатор) — БЕЗ переименования.
- Семантика билдера (`server_list_build.dart`, §073 append/replace +
  §239 FolderDetourPlan: exempt-набор, интра-цепочки).
- Колбэк `onReplaceDetourChainChanged` и persist-обвязка экранов
  (subscription_detail / folder_detail).
- Гейтинг register-тоглов (§096): показываются при Fill missing,
  прячутся при Replace all — как раньше при toggle OFF/ON.
- Subtitle «Append an outbound to the end of the chain» при пустом
  outbound.

## Файлы

- `app/lib/screens/subscription_detail_screen/widgets/subscription_settings_tab.dart`
  — единственный код-файл (таб общий для подписки и папки).

## Docs to update

- `docs/spec/tasks/073-detour-append-vs-replace.md` — update-сноска.
- `docs/spec/tasks/239-folder-detour-symmetry.md` — update-сноска.
- `CHANGELOG.md` — **[deferred: добавить при релизном проходе]**
  (косметика UI, entry под Changed).

## Связанные

§073 (append vs replace — семантика bool), §239 (folder-симметрия,
folderMode-тексты), §096 (register-тоглы), §111 (вырожденное радио без
нативных цепочек — не затронуто, там toggle не показывался).
