# 776 — Лента «поддержи автора»: имя `support` → `nudges`

| | |
|---|---|
| **Статус** | Done |
| **Дата** | 2026-12-01 |
| **Повод** | Владелец освобождает имя `support` в коде под будущую ИИ-поддержку внутри приложения. Ленту timed-сообщений назвать `nudges` (имя выбрал владелец). |
| **Связанные** | 356 (лента), 357 (Debug API и кнопки `lxbox://`), 422 (единственный источник `app/assets/support.json`), 020-APP_SHELL (функция ленты) |

## Проблема

Под именем `support` в коде живёт лента из восьми сообщений, которые показываются по накопленным часам активного использования. Это сервис `services/support/`, экран `SupportMessageScreen`, ассет `support.json`, маршруты Debug API `/support/*`, файл состояния `support_state.json` и dart-define `LXBOX_SUPPORT_URL`. Имя нужно под другую функцию.

Ограничения:
- Установленные версии ≥ 2.23 качают ленту по адресу `raw.githubusercontent.com/Leadaxe/LxBox/main/app/assets/support.json`. Этот адрес должен продолжать отдавать актуальную ленту.
- У пользователей уже накоплено состояние в `support_state.json`: какие сообщения закрыты, часы, кэш ленты. После обновления лента продолжается с того же места.
- Видимые пользователю тексты не меняются. `support_url` подписок и строка «Support» на экране подписки — другое понятие, их не трогаем. Каталог тестовых помощников `app/test/support/` к ленте отношения не имеет.

## Решение

### Имена

| Было | Стало |
|---|---|
| `app/lib/services/support/` | `app/lib/services/nudges/` |
| `support_message.dart`: `SupportMessage`, `SupportFeed`, `SupportMessageService`, `SupportPreviewRequest` | `nudge_service.dart`: `Nudge`, `NudgeFeed`, `NudgeService`, `NudgePreviewRequest` |
| `support_nav.dart`: `SupportLinkAction`, `isResolvableSupportAction`, `isInPlaceSupportAction` | `nudge_nav.dart`: `NudgeLinkAction`, `isResolvableNudgeAction`, `isInPlaceNudgeAction` |
| `support_state.dart`: `SupportState` | `nudge_state.dart`: `NudgeState` |
| `active_time_tracker.dart` | то же имя, в новой папке |
| `screens/home/support_message_screen.dart`: `SupportMessageScreen` | `screens/home/nudge_screen.dart`: `NudgeScreen` |
| `services/debug/handlers/support.dart`: `supportHandler` | `services/debug/handlers/nudges.dart`: `nudgesHandler` |
| Debug API `/support/state`, `/support/reset`, `/support/preview` | `/nudges/state`, `/nudges/reset`, `/nudges/preview`; старые маршруты удалены, алиасов нет |
| `--dart-define LXBOX_SUPPORT_URL` | `LXBOX_NUDGES_URL` |
| `app/assets/support.test.json` | `app/assets/nudges.test.json` |
| бандл `assets/support.json` | бандл `assets/nudges.json` |
| `support_state.json` в documents | `nudges_state.json` |
| `HomeController.requestSupportPreview` / `takeSupportPreview`, `_maybeShowSupport` и прочие приватные имена главного экрана | `…Nudge…` |
| тесты `support_message_test`, `support_nav_test`, `support_message_screen_test` | `nudge_service_test`, `nudge_nav_test`, `nudge_screen_test` |

Содержимое ленты (тексты, `id`, ссылки `lxbox://`) не меняется: тот же файл читают старые версии.

### Раздача: две копии в репозитории

- `app/assets/nudges.json` — источник. Бандлится в APK, новые версии качают его с `main`.
- `app/assets/support.json` — раздача для установленных версий 2.23 и новее. В APK не входит, в `pubspec.yaml` не указан.
- Синхронность держит тест `nudges_served_copy_test.dart`: файлы равны побайтово. Правка ленты = правка обоих файлов в одном коммите; тест падает, если забыть второй.

Почему копия, а не генерация. Задача 422 отвергла копию, потому что копирование пришлось бы повторять в CI, в локальном скрипте и в `prebuild` fdroiddata: копия была нужна сборке. Здесь `support.json` в сборке не участвует. Это просто файл в git, который читает GitHub raw, и генерировать его негде. Symlink не годится: raw.githubusercontent отдаёт для симлинка текст пути, а не содержимое.

**`docs/support.json` не возвращается.** Задача 422 удалила его, и владелец принял, что версии ≤ 2.22.0 получают 404 и живут на своём кэше. Здесь это решение не пересматривается.

**До релиза.** Файла `main/app/assets/nudges.json` нет, пока develop не влит в `main`. Сборка с develop получает 404, берёт ленту из кэша (`cache_json`, перенесённый из старого состояния), а без кэша — из бандла. 404 кэш не затирает: `cache_json` пишется только при ответе 200 с разобранной лентой. На эмуляторе это ожидаемо.

### Перенос состояния

Перенос встроен в `NudgeState._load()`, при первом чтении состояния в процессе. Отдельный шаг на старте не нужен: любой читатель и писатель (`ActiveTimeTracker` пишет раз в минуту) проходит через `_load()`, поэтому никто не увидит пустое состояние до переноса.

| Что лежит в documents | Действие |
|---|---|
| только `nudges_state.json` | читаем его, ничего не делаем |
| только `support_state.json` | `rename` в `nudges_state.json` (атомарно, старое имя исчезает) |
| оба файла | главный `nudges_state.json`, старый удаляется |
| ни одного | пустое состояние |
| `rename` не удался | содержимое старого файла читается в память; первая запись кладёт его в `nudges_state.json`, после удачной записи старый файл удаляется |
| старый файл битый (не JSON) | переименовывается как есть; чтение даёт пустое состояние, как и раньше для битого файла |

Пишет и читает состояние один изолят (UI): `ActiveTimeTracker`, сервис ленты и Debug API работают в нём. Фоновых писателей нет, гонки на переносе нет.

Другие места с именем `support`:
- ключей ленты в `lxbox_settings.json` нет;
- в LX Backup файл не входит (бэкап собирается из настроек);
- в слоты Workspaces не входит (список `kSlotEntries`, комментарий в `workspace_store.dart` обновлён на новое имя);
- нативная сторона файл не читает.

## Файлы

| Файл | Изменение |
|---|---|
| `app/lib/services/nudges/*` | `git mv` из `services/support/`, переименование классов, перенос в `nudge_state.dart` |
| `app/lib/screens/home/nudge_screen.dart` | `git mv`, `NudgeScreen` |
| `app/lib/screens/home_screen.dart`, `app/lib/controllers/home_controller.dart` | новые имена |
| `app/lib/services/debug/handlers/nudges.dart`, `transport/server.dart`, `handlers/help.dart` | маршруты `/nudges/*` |
| `app/assets/nudges.json` (новый), `nudges.test.json` (`git mv`), `pubspec.yaml` | бандл `nudges.json` |
| комментарии в `about_screen`, `debug_screen`, `subscriptions_screen`, `home_dialogs`, `project_links`, `workspace_store` | новые имена |
| `app/test/services/nudge_*`, `app/test/screens/nudge_screen_test.dart`, `app/test/support/test_globals.dart` | новые имена |
| `app/test/services/nudge_state_migration_test.dart` | перенос: только старый, оба, битый старый, повторный запуск |
| `app/test/services/nudges_served_copy_test.dart` | равенство `nudges.json` и `support.json` |
| доки | `STORAGE.md`, `FDROID.md`, `BUILD.md`, `ARCHITECTURE.md`, `api/debug-api-reference.md`, 020-APP_SHELL (функция `nudges.md`), 027-DEBUG_API, задачи 356, 357, 422 |

Опубликованные тексты (`CHANGELOG.md` вне Unreleased, `docs/releases/v*.md`, fastlane changelogs) не переписываются.

## Проверка

- Юниты: перенос состояния (4 случая), равенство копий, переименованные тесты ленты.
- Эмулятор (сессия-проверяющий): поставить сборку до переименования → накопить состояние ленты через Debug API (`/support/preview`, «Got it», время туннеля) → снять `/support/state` → обновиться на новую сборку →
  - `/nudges/state` отдаёт те же `read`, `active_seconds` (не меньше), `cache_json`;
  - `support_state.json` в documents нет, `nudges_state.json` есть;
  - закрытые сообщения не показываются снова;
  - `/support/state` отвечает 404.
  `baseline` при смене версии сдвигается штатно (356), поэтому немедленный показ следующего сообщения не критерий.

## Docs to update

- [x] `CHANGELOG.md` — Unreleased → Changed
- [x] `docs/STORAGE.md`, `docs/FDROID.md`, `docs/BUILD.md`, `docs/ARCHITECTURE.md`
- [x] `docs/api/debug-api-reference.md`, 027-DEBUG_API
- [x] 020-APP_SHELL, задачи 356, 357, 422

## Результат

Эмулятор 01.12.2026, обновление v2.26.0 → 2.26.0-dev.153 (071317f2d):
- `read` (`001-welcome-guide`, `002-telegram`), `snooze_after_seconds` и `cache_json` перенеслись без изменений, `active_seconds` продолжил расти;
- `baseline` сдвинулся на новую версию после подъёма туннеля, как и положено при смене версии;
- `/support/state` → 404, `/nudges/preview` показывает экран сообщения;
- в documents нет `support_state.json`, есть `nudges_state.json`;
- две минуты с туннелем на главном экране — прочитанные сообщения не показались;
- после force-stop и запуска `/nudges/state` совпадает байт в байт.

