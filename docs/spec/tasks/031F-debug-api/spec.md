# 031 — Debug API

> ⚠ **Этот spec замещён.** Содержание перенесено в [§043 Diagnostics platform — Раздел A](../043F-applog-per-source-quotas/spec.md#раздел-a--debug-api-was-031).

| Поле | Значение |
|------|----------|
| Статус | ✅ Done — содержание мигрировало в §043 |
| Дата исходная | 2026-04-20 |
| Дата консолидации | 2026-05-06 |
| Заменён на | [`§043 Diagnostics platform`](../043F-applog-per-source-quotas/spec.md) |

## Что было здесь

- Локальный HTTP-сервер на `127.0.0.1:9269` с Bearer-auth
- Полная HTTP-API для introspection (`/state`, `/device`, `/config`, `/logs`)
- CRUD на доменные ресурсы (`/rules`, `/subs`, `/settings`)
- Proxy к Clash API (`/clash/*`) с инжекцией auth'а
- Triggers контроллеров (`/action/*`)
- Diagnostics dump endpoints (`/diag/*`)
- Backup export/import (`/backup/*`)
- Anti-DNS-rebinding host check, scoped storage writes, port toggle в App Settings

## Где смотреть сейчас

| Раздел | Где в §043 |
|---|---|
| Цель / Архитектура | [A.1–A.2](../043F-applog-per-source-quotas/spec.md#a1-цель) |
| Контракт ответа / DebugError | [A.3](../043F-applog-per-source-quotas/spec.md#a3-контракт-ответа) |
| `/ping`, `/help` | [A.4](../043F-applog-per-source-quotas/spec.md#a4-эндпоинты--health) |
| `/state/*` | [A.5](../043F-applog-per-source-quotas/spec.md#a5-эндпоинты--state-чтение-состояния-контроллеров) |
| `/device` | [A.6](../043F-applog-per-source-quotas/spec.md#a6-эндпоинты--device) |
| `/config`, `PUT /config` | [A.7](../043F-applog-per-source-quotas/spec.md#a7-эндпоинты--config) |
| `/logs/*`, `/logs/app`, `/logs/core` | [A.8](../043F-applog-per-source-quotas/spec.md#a8-эндпоинты--logs) |
| `/clash/*` proxy | [A.9](../043F-applog-per-source-quotas/spec.md#a9-эндпоинты--clash-api-proxy-auth-injected) |
| `/action/*` (включая `reset-network`) | [A.10](../043F-applog-per-source-quotas/spec.md#a10-эндпоинты--actions-триггеры-контроллеров) |
| CRUD `/rules`, `/subs`, `/settings` | [A.11](../043F-applog-per-source-quotas/spec.md#a11-crud-endpoints--доменные-мутации) |
| `/files/*` | [A.12](../043F-applog-per-source-quotas/spec.md#a12-files--read-only-file-access) |
| `/diag/*` | [A.13](../043F-applog-per-source-quotas/spec.md#a13-diagnostics--diag) |
| `/backup/*` | [A.14](../043F-applog-per-source-quotas/spec.md#a14-backup--backup) |
| App Settings UI | [A.17](../043F-applog-per-source-quotas/spec.md#a17-ui--app-settings--developer) |
| Storage keys | [A.18](../043F-applog-per-source-quotas/spec.md#a18-storage-keys) |
| Безопасность | [A.19](../043F-applog-per-source-quotas/spec.md#a19-безопасность) |
| Acceptance | [A.20](../043F-applog-per-source-quotas/spec.md#a20-acceptance-раздел-a) |

## `raw` одиночного сервера — `PATCH /subs/{id}`

Добавлено 2026-12-19. Раньше тело одиночного сервера (запись основного списка
вне папки и подписки) через API не менялось: `PATCH /subs/{id}` правил только
метаданные, `PATCH /nodes/{tag}` — только detour. Оставалось удалить и создать
узел заново, а правила на него при удалении переезжают на другой выход.

`raw` — строка с текстом узла: ссылка, WireGuard `.conf`, JSON sing-box или
Xray (outbound, endpoint или документ с `outbounds`/`endpoints`).

- **Запись** — тот же метод, что Save вкладки Source экрана узла
  (`SubscriptionController.updateConnectionAt`), второй логики сохранения нет.
- **Сохраняются** id, место в списке, `enabled`, `override_detour`, `tls`,
  ссылки на узел. Новый тег в тексте переименовывает узел, и ссылки (правила,
  DNS, цепочки, detour) идут за ним по правилам экрана. Изменённое тело снимает
  вердикт `core_reject` и включает узел обратно; явный `enabled` в том же
  запросе сильнее.
- **Проверка до записи.** Всё тело запроса проверяется до первой правки:
  негодное поле — 400, ничего не применено. Это относится ко всем полям
  `PATCH /subs/{id}`, а не только к `raw`.
- **400, прежний узел цел:** пустой текст, неразобранный текст, несколько узлов
  (и когда годен только один из них), отказ ядра (`checkConfig`, только JSON —
  как на экране; ядро не ответило — сохранение не блокируется). Звено цепочки
  внутри документа (`detour`) — часть своего узла. Запись, в которой уже
  несколько узлов, принимает не больше, чем в ней есть.
- **409:** запись — папка (подсказка: `PATCH /folders/{id}/members/{idx}`) или
  подписка.
- **Чтение и отправка обратно:** `raw` из `GET /subs/{id}?reveal=true`
  принимается без правок. Без `reveal` ответ `raw` не содержит.
- Части документа вне `outbounds`/`endpoints` не хранятся; ответ несёт
  `"raw_extras_dropped": true`.

Проверка — `app/test/services/debug/subs_raw_handler_test.dart`.

### Узел в папке — `PATCH /folders/{id}/members/{idx}`

Раньше `raw` и `enabled` записывались до проверки detour: при отказе (сам на
себя, петля в папке, главное Направление без серверов) ответ был 400 или 409, а
текст узла уже сменился. Теперь весь запрос проверяется до первой записи, detour
— по папке, какой она станет после правки текста и `enabled`. JSON-узел до
записи проверяет ядро, как на экране. Папка изменилась, пока шли проверки, — 409,
ничего не записано.

## Правила маршрутизации — лишнее поле в `POST /rules` и `PATCH /rules/{id}`

Добавлено 2026-12-19. Раньше API читал только известные поля, остальные
пропускал. Правило в форме хранения (условия и `outbound` внутри `body`)
получало 201 и создавалось без условий с выходом `direct-out`.

- **400 до записи:** неизвестное поле (и внутри `dns`, `resolve`), поле другого
  вида, `body`. Текст называет поле; для `body` и для `outbound` у пресета
  говорит, куда его писать.
- **`inline` и `srs` — один набор полей.** Вид вычисляется из условий, и `GET`
  отдаёт правило с наборами и доменами как `srs` с `domains`. `POST` терял у
  такого правила домены, а у `inline` — ссылку на набор; теперь хранит всё, как
  и `PATCH`. Смена `kind` между ними условий не выбрасывает (раньше `PATCH` с
  `"kind": "srs"` стирал домены); `kind`, который не следует из полей, — 400.
- **Негодный порт** (`"80-90"`, `"70000"`) — 400. Раньше он пропадал, и правило
  ловило больше, чем просили.
- **`json` в `PATCH`** меняет текст json-правила с той же проверкой, что `POST`.
  Раньше поле не читалось.
- **Правило без условий — 400.** Оно не ловит всё: сборка его пропускает
  (`emitRuleTree`), экран не сохраняет («The rule has no conditions»). `PATCH`
  отклоняется, только если правило стало пустым из-за него.
- **Обратная отправка.** Ответ `GET` принимают `PATCH` (любое правило) и `POST`
  (кроме правил с `body`: групп условий, инверсии, ключей вне формы — их условия
  API не создаёт). `body` в `PATCH` допустим только без изменений. Вычисляемые
  поля не применяются и не сравниваются: `srs.mtime` мог измениться после чтения.

Проверка — `app/test/services/debug/rules_strict_fields_test.dart`.

## Лишнее поле тела — все маршруты

Добавлено 2026-12-19. То же, что у правил, для остальных маршрутов. Раньше
опечатка терялась при ответе об успехе, а там, где запись заменяет всё значение,
стирала сохранённое: `PUT /settings/ping_options` с `group` вместо `groups`
удалял настройки групп, `PUT /settings/node_sort` с `ordr` — ручной порядок.

- **400 до записи:** неизвестное поле (и во вложенных объектах), поле другого
  вида записи, поле, которое этот запрос не применит. Список и примеры — в
  [справочнике](../../../api/debug-api-reference.md#поля-тела-запроса).
- **Обратная отправка.** Ответ `GET` принимает `PATCH`/`PUT` той же записи.
  Вычисляемое не сравнивается; поле только для чтения допустимо неизменённым.
- **Маска адреса подписки.** Ответ без `reveal` несёт маску `url`; отправленная
  обратно, она затирала настоящий адрес. Теперь не применяется.
- **`POST /directions`** проверяет тело до создания. Раньше отказ оставлял
  созданное Направление.
- **Строгость только на входе API.** Разбор хранения, бэкапов и ленты nudges
  терпим, как был.
- **Исключения:** `storage` и `vpn_settings` в `/backup/import` (чужие ключи
  перечисляются в ответе), `/impair/{tag}/set` (тело проверяет ядро).

Проверка полей — `handlers/_body.dart`, тест —
`app/test/services/debug/strict_body_fields_test.dart`: он же следит, что новый
маршрут не читает тело мимо неё.

## Зачем consolidate

§031 (Debug API) + §038 (crash diagnostics) + §043 (AppLog per-source quotas + core logs forwarding) реализационно завязаны друг на друга:

- `/logs/*` endpoints (§031) опираются на per-source split (§043).
- `/diag/applog` (§031) использует `fromPreviousSession` маркер (§038).
- AppLog refactor (§043) трогает persist-формат, который §038 читает на старте.

Single source of truth снижает шанс на рассинхрон между тремя файлами при будущих изменениях.

Файл оставлен как stub (а не удалён) чтобы не ломать существующие cross-ref ссылки в других spec'ах и таскax (`§030 → 031`, `§042 → 031`, `§038 → 031` etc.).
