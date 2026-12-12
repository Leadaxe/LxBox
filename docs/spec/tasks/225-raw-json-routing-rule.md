# §225 — Raw-JSON тип кастомного правила маршрутизации (GitHub #17)

**Тип:** feature-изменение фичи [030 custom routing rules](../tasks/030F-custom-routing-rules/spec.md)
**Статус:** ✅ Реализовано (unit-тесты зелёные, analyze чист; device-verify pending)
**Приоритет:** Medium (power-user; закрывает #17 одним механизмом)
**Связано:** §030 (custom rules), §033 (preset), #17 (FR: полный набор route actions),
косвенно #18 (Fake-IP через `hijack-dns`)

## Мотивация (issue #17)

Юзер просит вынести в UI полный набор sing-box route-actions: `route`,
`route-options` (override addr/port, TLS fragment), `sniff`, `resolve`,
`hijack-dns`. Разбор показал:

- `route` (в outbound) и `reject` — **уже** есть (OutboundPicker «Action»).
- `resolve` / `sniff` / `hijack-dns` — **уже работают** как глобальные правила
  базового конфига (`wizard_template.json`), просто не как per-rule UI.
- Остальное (`route-options`, per-rule sniff/resolve tuning) — глубоко
  power-user, не оправдывает матрицу переключателей в мобильном UI.

Вместо десятка новых форм-полей вводим **третий тип правила — `json`**: юзер
пишет сырой JSON-объект правила (или массив), билдер кладёт его в `route.rules`
как есть. Один механизм закрывает ЛЮБОЙ будущий action без изменения модели.

## UX

Секция **Source** в редакторе правила становится тремя вариантами:

```
( ) Inline   ( ) SRS   ( ) JSON
```

(лейблы: `Inline` / `Remote (.srs)` / `Raw JSON`.)

При выборе **JSON**:
- Прячем match/port/protocol/wifi/inbound/dns-секции и OutboundPicker «Action»
  (действие — часть самого JSON).
- Показываем один многострочный `TextField` (monospace) для тела правила +
  подсказку с примером и inline-валидацией (parse-ошибка → красный helper,
  Save заблокирован).
- Пример-плейсхолдер:
  ```json
  { "protocol": "dns", "action": "hijack-dns" }
  ```

## Модель

Новый подкласс `CustomRuleJson extends CustomRule` в
[custom_rule.dart](../../app/lib/models/custom_rule.dart):

- Поля: `id`, `name`, `enabled`, `json` (String — сырой текст, хранится как
  ввёл юзер, не переформатируем).
- `kind => CustomRuleKind.json` (добавить в enum: `{ inline, srs, preset, json }`).
- `toJson`/`fromJson` — сохраняем `json`-строку в `lxbox_settings.json`
  (backward-compat: старые записи без `json` не существуют — тип новый).
- `outbound` getter → пустая строка (действие внутри тела; не участвует в
  OutboundPicker). `summary` → первые ~40 симв. одной строки JSON или «Raw JSON».
- Convenience-getters базового класса (domains/ports/…) для `json` → пустые
  (как сейчас для srs/preset — switch `_ => const []`).

## Билдер

В `applyAllCustomRules` ([custom_rules.dart:448](../../app/lib/services/builder/post_steps/custom_rules.dart))
добавить ветку `case CustomRuleJson():`:

1. `if (!cr.enabled) continue;`
2. Распарсить `cr.json` (`jsonDecode`).
3. Форма:
   - **Объект** (`Map`) → `registry.addRule(map)` (один rule).
   - **Массив** (`List`) объектов → `addRule` для каждого (по порядку).
   - Иначе (скаляр / битый JSON / не-Map-элементы) → **skip + warning**
     `Raw-JSON rule "<name>" skipped: <причина>` (как SRS-skip). НЕ роняем
     сборку — правило деградирует, остальной конфиг цел.
4. Порядок сохраняется (позиция в общем цикле = приоритет матчинга).

**Ключевая защита — уже существует:** `validateConfig`
([validator.dart:34](../../app/lib/services/builder/validator.dart)) уже ловит
`rules[].outbound` на dangling-tag (fatal `DanglingOutboundRef`). Значит
raw-JSON правило с битым `outbound` будет поймано ДО старта ядра тем же путём,
что и обычные правила — отдельной валидации не требуется. (Опечатка в имени
поля action-типа sing-box сама по себе не dangling-ref; на такое рассчитываем
на грамотность power-user'а — как и на прямое редактирование JSON конфига.)

## View-таб

`ViewTab` для `json`-правила показывает распарсенный/pretty-printed JSON (или
raw-текст + warning если не парсится). Preview-эмит: тот же путь, что билдер.

## Файлы

| Файл | Изменение |
|---|---|
| `models/custom_rule.dart` | enum + класс `CustomRuleJson` + getters |
| `services/builder/post_steps/custom_rules.dart` | ветка `CustomRuleJson` в `applyAllCustomRules` |
| `screens/custom_rule_edit/edit_controller.dart` | `_kind==json` state, snapshot(), json-controller |
| `screens/custom_rule_edit/tabs/params_tab.dart` | 3-я radio-опция + JSON-секция, скрытие остального |
| `screens/custom_rule_edit/sections/json_section.dart` | новый — TextField + inline-валидация |
| `screens/custom_rule_edit/tabs/view_tab.dart` | ветка json |
| `docs/spec/features/030 .../spec.md` | обновить enum до `{inline, srs, preset, json}` |

## Границы (что НЕ делаем)

- Не добавляем per-action UI-формы (`sniff`/`resolve`/`hijack-dns` тумблеры) —
  всё через JSON. `hijack-dns` per-rule как first-class тумблер — потенциально
  в связке с Fake-IP (#18), отдельная задача.
- Не валидируем семантику action-полей sing-box (только JSON-синтаксис +
  существующий dangling-outbound-чек). Raw = ответственность power-user'а.

## Верификация

- Unit: `applyAllCustomRules` с `CustomRuleJson` (объект / массив / битый JSON /
  не-Map → warning). Round-trip `toJson`/`fromJson`.
- Device: создать JSON-правило `{ "protocol":"dns","action":"hijack-dns" }`,
  включить, стартовать туннель → конфиг валиден, ядро поднялось.

## Правило из нескольких частей (решение владельца 12.12.2026)

**Статус:** ✅ Реализовано (юниты зелёные, контракт 1.1.215; на эмуляторе не проверено). Отменяет норму «одно правило — одно тело» и
решение В2 от 14.09.2026 (редактор массив не сохраняет, хранилище делит его на
«имя», «имя #2»…). Контракт — 1.1.215 (`BACKUP.md` §2 «Правило из нескольких
частей»).

**Проблема.** Пример пользователя — шесть подмен адреса `route-options` и
седьмое правило `route → warp-v6` — по смыслу одно правило: части работают
только вместе. Записать его можно было только семью правилами; правка,
выключение и порядок — по одному.

**Решение.** Тело JSON-правила — объект ИЛИ массив объектов правил ядра.

| Где | Как |
|---|---|
| Запись хранения и бэкапа | одна запись `inline` + `verbatim`, `body` — массив; массив из одного объекта пишется объектом |
| Чтение | массив в `body` → одно JSON-правило; не-объекты отброшены (бэкап — `backup_unknown_field`), пустой массив — запись отброшена; `srs` с массивом — отброшена |
| Раскладка «имя #2» | снята везде: сохранение, миграция хранилища 2.23.2, импорт бэкапа 1.0 и 0.x. Уже разложенные правила не склеиваются |
| Редактор | массив принимается; ошибки под полем — `Enter at least one rule object.`, `Element %d is not a JSON object.`, `Element %d: "refs" works only in a single-rule body.` (N — с единицы); Save неактивен. Форма такое правило не показывает (прежний ответ «The form cannot show this rule.») |
| Строка в списке | `7 rules: route-options ×6, route → warp-v6` — число частей и действия по порядку, одинаковые подряд свёрнуты `×N`, у `route` — `→ outbound`; у правила из одного объекта — начало JSON, как было |
| Сборка | части подряд, в порядке массива, на месте правила, все с одним владельцем |
| Висячая цель | `outbound` хоть одной части не в конфиге → снято ВСЁ правило, одна строка «снято правило» (первая висячая цель) |
| Рукописный `rule_set` | хоть одна часть ссылается на набор, которого нет в итоговом `route.rule_set` → снято всё правило, предупреждение `Rule "<name>" skipped: rule_set … not found in the config.` |
| `refs` в части | правило не выпускается, предупреждение `Raw-JSON rule "<name>" skipped: element N holds "refs", which works only in a single-rule body.` |
| Счётчик срабатываний | одна строка на правило: сумма по частям, завершающим выбор маршрута; если таких нет — максимум по частям (код счётчика не менялся) |
| Debug API | `POST /rules` с `json`-массивом — одно правило; та же проверка, что в редакторе, → 400 с тем же текстом; `GET` отдаёт текст как есть |

Почему всё правило, а не одна часть: без седьмой части шесть подмен остаются
и уводят трафик на IPv6-адрес по общему правилу — хуже, чем без правила.

**Не делаем:** формы для правила из частей, склейки «имя #2», подстановки
направления в части; поведение пресетов с висячей целью не меняется.
Перехват цели узлом подписки JSON-правил не касается (сохранённой цели у них
нет, как и у одного объекта).

**Проверка.** Юниты: кодек (круговой прогон массива), хранилище, бэкап
(экспорт → импорт), миграция 2.23.2, редактор (массив, три ошибки), сборка
(семь частей подряд на месте; висячий `warp-v6` снимает все семь одним
предупреждением; `rule_set` и `refs`), подпись строки, счётчик, Debug API.
Эталон конфига `rich_v0` не меняется — итоговый конфиг тот же.
