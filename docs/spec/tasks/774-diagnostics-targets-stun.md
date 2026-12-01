# 774 — цели диагностики в файле и STUN-тест узла

| | |
|---|---|
| **Статус** | Done |
| **Дата** | 2026-12-01 |
| **Повод** | Владелец 01.12.2026: держать готовые цели диагностики в файле, как у лаунчера (`diagnostics_targets.json`), и добавить STUN-тест в диагностику узла. Подписи и формат одинаковые с лаунчером. |
| **Связанные** | 392 (диагностика узла), 725 (поле Endpoint — комбобокс), 730 (detour источника в probe-ветке), 769 (вид ответа) |

## Проблема

1. Готовые адреса блока Check (четыре пункта) зашиты константой в код. У лаунчера тот же
   список лежит в ассете `core/services/assets/diagnostics_targets.json` (в `develop`
   лаунчера с коммита `9b8bdf75`), рядом — список STUN-серверов. Два источника одного
   списка расходятся при первой же правке.
2. STUN-теста в L×Box нет. Узнать, проходит ли UDP через узел, какой внешний адрес
   видит мир и какой NAT у выхода (годится ли узел для звонков и игр), пользователь не
   может.

## Что даёт ядро

Метод ядра `StartSTUNTest` (тот же, что зовёт лаунчер в daemon-режиме), в биндинге —
`CommandClient.startSTUNTest(server, outboundTag, handler)` → `STUNTestSession`:

- ядро само шлёт STUN-запросы **через указанный исходящий** (тег узла), минуя
  маршрутизацию; пустой тег — исходящий по умолчанию;
- `handler.onProgress(phase, externalAddr, latencyMs, natMapping, natFiltering)` —
  фазы `0` binding, `1` NAT mapping, `2` NAT filtering;
- `handler.onResult(externalAddr, latencyMs, natMapping, natFiltering, natTypeSupported)`
  — итог; `handler.onError(text)` — провал (сервер не ответил, узел не несёт UDP и т. п.);
- mapping: `2` endpoint-independent, `3` address-dependent, `4` address and port
  dependent; filtering: `1`, `2`, `3` в том же порядке; `0` — неизвестно;
- своего таймаута у вызова нет: лаунчер ограничивает проверку 30 с на клиенте и
  закрывает сессию.

## Решение

### 1. Ассет `assets/diagnostics_targets.json`

Копия файла лаунчера байт в байт: ключи `url_checks` (`label`, `url`) и `stun_servers`
(`label`, `address`), служебное поле `_comment`. Порядок в файле — порядок в списке;
первый `url_checks` — адрес, с которым открывается блок Check (как сейчас).

- Модель — `DiagnosticTarget {label, value}`; поле `id` уходит: его никто не читает,
  у лаунчера его нет.
- Загрузка — `DiagnosticTargets.load()` с кешем на процесс по образцу
  `WarpEndpointPicker`. Битый или пустой файл — ошибка сборки, а не молчаливый
  пустой список: тест на ассет проверяет, что оба списка непусты и адреса разбираются.
- Блок Check и вкладка URL Check раздела Diagnostics берут список из ассета. Пока
  файл не прочитан (доли секунды при первом открытии), поле уже стоит на первом
  адресе — его тот же тест сверяет с файлом, отдельной логики нет.
- Подписи пунктов идут через `getLocalText.s(label)` как сейчас; это имена сервисов,
  перевода не получают.

### 2. Остров STUN в диагностике узла

Новый остров в общем виджете вкладки Diagnostics — значит, сразу на всех трёх
экранах узла. Место — под островом Check, над блоком вида узла (Path MTU у direct) и
Notifications. Устройство — как у острова Check:

```
┌ STUN [UDP] ───────────────────────────────────────┐
│ UDP through this node: external address and NAT    │
│                                                   │
│ Server  [ stun.l.google.com:19302          ▾ ]     │
│ [ ▶ Run ]                                         │
│                                                   │
│ External address   203.0.113.7:41822       ⧉     │
│ Latency            84 ms                          │
│ NAT mapping        endpoint-independent           │
│ NAT filtering      address and port dependent     │
│ Restricted NAT: calls and games usually work.     │
│ Through this node in the running core             │
└───────────────────────────────────────────────────┘
```

- **Server** — комбобокс (`VarTextField` с ▾, как Endpoint): в списке подписи из
  `stun_servers`, в поле подставляется адрес; свой адрес допустим. Проверка поля —
  `host:port` (порт 1–65535; IPv6 в скобках), иначе подсказка
  `Enter host:port` и Run неактивен.
- **Сервер по умолчанию** — `stun.l.google.com:19302`, как у лаунчера (у него это
  константа, не первый пункт файла).
- **Run** — пока идёт проверка, кнопка `Running…`, под ней фаза:
  `Checking…` → `Checking NAT mapping…` → `Checking NAT filtering…`; адрес и задержка
  показываются, как только пришли.
- **Итог** — строки `External address` (с копированием), `Latency`, `NAT mapping`,
  `NAT filtering` и вердикт:
  - оба endpoint-independent — `Open NAT: peer-to-peer calls and games work.` (зелёный);
  - mapping endpoint-independent — `Restricted NAT: calls and games usually work.` (зелёный);
  - mapping address-dependent / address and port dependent —
    `Symmetric NAT: peer-to-peer calls and games may fail or go through relays.` (жёлтый);
  - иначе — `NAT type is unknown.`;
  - `natTypeSupported = false` — вместо двух строк NAT:
    `NAT type was not determined: the server or the path does not support it.`
- Под итогом — откуда проверка, теми же строками, что у Check: `Through this node in
  the running core — not through your current route` / `Through this node in a
  temporary core session`; в probe-ветке с detour источника — та же пометка, что у Check.
- **Ошибка** — текст ядра красным под кнопкой, как у Check.
- Все тексты — дословно из лаунчера; ru — его переводы; zh — новые.

### 3. Через что идёт проверка

Как у острова Check (`NodeDiagnosticsRunner`):

- **VPN включён** — боевое ядро, тег узла в боевом конфиге (`liveTag`). Активный
  selector не переключается.
- **VPN выключен** — временная probe-сессия из одного этого узла (с detour источника),
  после ответа закрывается. На экране, где узла нет (просмотр outbound'а собранного
  конфига), — то же пояснение, что у Check: включить VPN.
- **Узел-группа** — как у Check: при включённом VPN проверка идёт через группу (ядро ведёт её
  через выбранный в группе узел), при выключенном — пояснение про VPN, как у Check.
- **Tailscale без exit node** — остров скрыт по тому же правилу, что Check.
- Таймаут 30 с на стороне приложения; уход с экрана или повторный Run закрывает
  сессию проверки.

### 4. Мост

Kotlin: общий помощник `StunTestBridge` — запускает `startSTUNTest` на переданном
клиенте, ждёт итог (не дольше таймаута) и закрывает сессию; одна проверка за раз,
новая или `stop` закрывает прежнюю. Вызовы окна — долгие (полоса `:bg`, как
`ccGetUrlViaOutbound`):

- `ccStunTest(server, tag, timeoutMs)` — боевое ядро, клиент замеров;
- `probeStunTest(runId, server, tag, timeoutMs)` — клиент probe-сессии;
- `ccStopStunTest` — отмена (уход с экрана, выключение VPN).

Ответ — итог `{external_addr, latency_ms, nat_mapping, nat_filtering,
nat_type_supported}` или `{error}`. Фазы идут событиями в EventChannel
`lxbox/cc/stun_test`. Dart: методы в `CcChannel`, ветка `stun` в
`NodeDiagnosticsRunner`.

### 5. Вкладка STUN [UDP] в разделе Diagnostics

Решение владельца 01.12.2026: вкладка нужна, как у лаунчера. Порядок вкладок:
URL Check | STUN [UDP] | Speed Test (у лаунчера STUN идёт сразу за URL check).

- **Server** — тот же комбобокс и та же проверка, что в острове узла.
- **Through** — выпадающий список: `Core: default outbound` (пустой тег: исходящий по
  умолчанию, без правил маршрутизации), дальше узлы выбранной на главной группы.
- Только при включённом VPN; при выключенном — `Start VPN to run a check`, Run
  неактивен (как у URL Check). Выключение VPN во время проверки её обрывает.
- Вывод итога, фазы, ошибка — тот же виджет, что в острове узла. Пути «этот
  компьютер без ядра» у лаунчера на телефоне нет.

### 6. Недавние адреса

Решение владельца 01.12.2026: как у лаунчера. Адрес каждого запуска запоминается,
новые сверху, без повторов; до выхода из приложения, на диск не пишется. Список общий
для острова узла и вкладки; в ▾ — после готовых серверов.

## Вне задачи

- Кнопка «список публичных STUN-серверов» лаунчера.

## Проверка

- Локально: тест виджета вкладки (остров STUN: список из ассета, проверка поля,
  вывод итога по фейковому мосту, скрытие у Tailscale без exit) и тест ассета.
- CI зелёный.
- Эмулятор (сессия qa-emulator), сценарий:
  1. VPN включён, узел VLESS/WG → Run: адрес, задержка, NAT, вердикт; фазы видны.
  2. VPN выключен, тот же узел из подписки → Run: результат с пометкой temporary core
     session.
  3. Узел без UDP (или сервер `127.0.0.1:1`) → ошибка текстом, кнопка снова активна.
  4. Свой адрес `stun.cloudflare.com:3478`; кривой `abc` → подсказка, Run неактивен.
  5. Уход с экрана во время проверки — без зависшей сессии (повторный Run работает).
  6. Блок Check: список адресов тот же, по умолчанию — Cloudflare trace.
  7. Вкладка Diagnostics → STUN [UDP]: VPN выключен — Run неактивен; включён — через
     `Core: default outbound` и через узел из списка; запущенный адрес виден в ▾.

## Итог проверки (эмулятор, 01.12.2026, CI-сборка коммита `04f49c084`)

- При выключенном VPN STUN во временной сессии ядра проходит через WireGuard (WARP) и через
  VLESS: внешний адрес и задержка приходят.
- Вкладка STUN: лист Through на группе в 6 тыс. узлов открывается с замиранием до 0,1 с.
- Старт VPN после проверки без VPN — 1,2 с, временная сессия закрыта.
- Ни один готовый сервер из файла лаунчера тип NAT не определяет (нет поддержки RFC 5780):
  итог — «NAT type was not determined». Тип определяется на сервере
  `stunserver2025.stunprotocol.org:3478`, введённом вручную (через WARP — симметричный NAT).
- Текст ошибки — как отдаёт ядро (молчащий сервер: `… i/o timeout` через 5–7 с), как у лаунчера.
- Не проверено отдельно: MASQUE-узел; надписи фаз (проверка быстрее снимка экрана).

## Доработка: серверы, определяющие тип NAT

Решение владельца 01.12.2026 (через ai PM): добавить два сервера расширенной диагностики,
сервер по умолчанию не менять. Готовые серверы лаунчера тип NAT не определяют: нет
OTHER-ADDRESS (RFC 5780), и ядро сразу отдаёт `natTypeSupported = false`.

В конец `stun_servers` (тот же порядок и те же строки в файле лаунчера):

| label | address |
|---|---|
| `stunprotocol.org (NAT type)` | `stunserver2025.stunprotocol.org:3478` |
| `VoIPgate (NAT type)` | `stun.voipgate.com:3478` |

Проверено с хоста 01.12.2026: оба отдают OTHER-ADDRESS, второй адрес сервера отвечает и
на основном, и на дополнительном порту. Это те два запроса, которыми ядро определяет
mapping. Отсеяны: `stun.stunprotocol.org` (имя не резолвится), `stun.siptrunk.com`
(второй адрес молчит), `stun.sipgate.net` (второй адрес с тем же IP),
`stun.freeswitch.org` (второй адрес из частной сети).

Решение владельца 01.12.2026 (через сессию лаунчера): `Mozilla` (`stun.services.mozilla.com:3478`)
убран из списка — имя больше не резолвится (NXDOMAIN). Файл совпадает с лаунчером (`90662edf`).
