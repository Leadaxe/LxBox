# 779 — диагностика узла у групп (авто и ручных)

| | |
|---|---|
| **Статус** | Done |
| **Дата** | 2026-12-01 |
| **Повод** | Владелец 01.12.2026 (через ai PM): «в лаунчере и наверное в мобиле в авто группе (да и в ручной) не работает диагностика». Решения по виду — ai PM. |
| **Связанные** | 392 (диагностика узла), 774 (остров STUN), 687 / 769 (тест соединения и ответ), 773 (режимы авто-группы), ядро SPEC 139 / 168 |

## Как сейчас

Вкладка Diagnostics есть у группы на экране «Подробности» (просмотр outbound'а) и у
узла-группы подписки.

- **VPN включён.** Check (`getURLViaOutbound`) и STUN (`startSTUNTest`) с тегом группы уже
  идут: ядро ведёт запрос через текущий выбор группы. Но через **какой** участник — не видно:
  ответ `GetURLResult` этого не несёт (AAR lx.43: `status`, `content`, `headers`,
  `redirects`, `remoteAddr`, `elapsedMs` — и всё).
- **VPN выключен.** Временное ядро из одной группы не собрать (нужны участники) → текст
  «This is an auto-select node — it has no connection of its own. Open a member to diagnose
  it.» — ложный и для ручной группы, и по сути.

## Что даёт ядро (lx.43)

- Тест соединения (`startConnectionTest`) принимает `outboundTag` и пишет стадию `group` на
  каждый выбор: `selected` (узел, через который пошёл запрос; у вложенной группы — её лист),
  `mode`; при повторе failover (SPEC 168) — ещё стадия с `fallback_for` = узел, чей dial
  упал. Ответ сайта (статус, заголовки, тело) тест тоже отдаёт (§769).
- STUN с явным тегом идёт апстримным путём без стадий — участника не узнать; есть только
  выбор группы (`GetGroups` → `selected`).

## Решение

### 1. Check у группы — тестом соединения через тег группы

Для группы (urltest / selector) остров Check запускает тест соединения ядра
(`outboundTag` = тег группы, глубина HTTP, без fresh) вместо `getURLViaOutbound`. Ответ
показывается тем же блоком Response (`HttpReply.fromConnectionTest`), под ним — через какой
узел прошёл запрос, из последней стадии `group`:

```
┌ Check ────────────────────────────────────────────┐
│ Endpoint  [ Cloudflare trace                 ▾ ] │
│ Headers (0) ▸                                      │
│ [ ▶ Run ]                                          │
│ Response — Through this group in the running core  │
│   200 · text/plain · 412 ms                        │
│   fl=… ip=203.0.113.7 … warp=off                   │
│ Went through Germany #3                            │
└───────────────────────────────────────────────────┘
```

- Узел — `selected` последней стадии `group` (вложенные группы ядро само доводит до листа).
- Стадии `group` нет (ручная группа: ядро разворачивает selector само) — стадия `dial`, у
  которой в `via_group` есть эта группа: узел — её subject, перед ним — группы из `via_group`
  после этой (`route/conntest_lx.go`, `beginDialLx`). Найдено на эмуляторе: у VLESS-узла
  ручной группы `inside` нет.
- Иначе attr `inside` последней стадии, где он есть и не равен тегу группы (его пишет только
  WireGuard — соединение внутри туннеля).
- Был повтор failover — строка `Went through %s after %s failed` (`selected`, `fallback_for`).
- Стадии `group` нет (ядро не записало) — выбор группы на старте (`GetGroups`) с подписью
  `Group selection at start: %s`.
- Обычный узел — без изменений (`getURLViaOutbound`).

### 2. STUN у группы — через тег группы, выбор на старте

STUN идёт с тегом группы, как у узла; под итогом — `Group selection at start: %s` (стадий у
STUN с явным тегом нет). Если на старте группа выбрала одно, а ядро успело переключиться —
подпись честно говорит «на старте».

### 3. VPN выключен или группы нет в конфиге ядра

Вместо прежнего текста у обоих островов:
`Start the VPN to check this group — it goes through the node the group has selected.`
Run остаётся активным, текст — после нажатия, как у обычного узла.

### 4. Где

Общий виджет вкладки — значит, все три экрана узла. Остальное (заголовки, история, путь MTU,
уведомления) — без изменений.

## Мост

Отдельный блокирующий вызов `ccConnectionTestOnce(link, tag, …)` (Kotlin
`BoxCommandClient.connectionTestOnce` → `startConnectionTest` с `setOutboundTag`, глубина
HTTP): стадии и итог одним ответом. Поток вкладки URL Check не трогается — там
`startConnectionTest` гасит прежний тест клиента (ограничение «один тест» — наше клиентское,
у вкладки); ядро держит 4 теста сразу (SPEC 139 §5.10), `busy` — только сверх них.

## Тексты (новые)

- `Went through %s`
- `Went through %s after %s failed`
- `Group selection at start: %s`
- `Start the VPN to check this group — it goes through the node the group has selected.`
- `Through this group in the running core` (подпись Response у группы вместо «Through this
  node in the running core — not through your current route»)

Прежний текст про auto-select node уходит.

## Проверка

- Тесты: разбор стадий `group` → узел / повтор / нет стадии; виджет острова у группы на
  фейковом мосту.
- CI зелёный.
- Эмулятор (qa-emulator): авто-группа в режимах `fastest`, `failover`, `balancer` (и `hold`,
  если есть на стенде) и ручная группа — Check и STUN при включённом VPN: ответ и строка
  узла; failover с мёртвым первым узлом — строка с `after … failed`; VPN выключен — новый
  текст.

## Согласование с лаунчером

Правило участника и строки общие с лаунчером (SPEC 200 лаунчера): узел — `selected`
последней стадии `group` (наибольший id); если её subject — не проверяемая группа, перед узлом
эта группа через ` → `; нет стадии — выбор на старте из `GetGroups` с разворотом вложенных
групп (до 8 шагов). Строки — утверждённые ai PM (лаунчер взял их же, develop `662771cf`): `Went through %s`,
`Group selection at start: %s`; повтор failover —
`Went through %s after %s failed`. Текст при выключенном VPN — только
у L×Box (у лаунчера ядро всегда есть).

Подписи островов, когда экран знает, что узел — группа (тип в конфиге, узел подписки):
`Request is sent through the group's current selection` (Check), `UDP request is sent through
the group's current selection` (STUN) — как у лаунчера.

## Доработка после эмулятора (01.12.2026)

- У STUN группы под итогом — та же подпись источника, что у Check: `Through this group in the
  running core`.
- У группы-балансировщика (`balancer`: узел на каждое соединение) строка
  `Group selection at start` под STUN не показывается: на эмуляторе выбор на старте
  (Switzerland) расходился с узлом, через который ушёл UDP (MASQUE). У Check узел из стадии
  `group` верен и для балансировщика.

## Итог проверки (эмулятор, 01.12.2026, сборки `5d2e97758` и `243d8acb5`)

- Авто-группа `fastest`, `hold`, `balancer`: Check — `Went through <узел>`, узел совпадает с
  выбором; `failover` с мёртвым первым узлом — `Went through Canada #3 after WARP (MASQUE)
  failed`. Вложенная группа — `Went through vpn-1-auto → WARP (MASQUE)`.
- STUN у группы — подпись группы и `Group selection at start` (у `balancer` строки нет).
- VPN выключен — текст про группу у обоих островов; обычный узел без изменений; ru переведено.
- **Ручная группа с узлом напрямую** — `Group selection at start: <узел>` вместо `Went through`
  (узел верный). **Закрыто ядром lx.44** (задача 785, ниже). Причина в ядре lx.43: тест соединения с явным тегом (`runViaNode`,
  `daemon/started_service_conntest_lx.go`) пишет `dial` с тегом самого селектора, не
  разворачивая выбор (путь по правилам разворачивает). Задача ядру передана ai PM; клиент
  уже понимает `via_group` и `group`, правок не потребует.

## Ручная группа на ядре lx.44 (02.12.2026)

С ядра `v1.14.7-lx.44` (задача 785, SPEC 139 §4 ядра) тест соединения с тегом ручной группы
разворачивает selector, как путь по правилам: стадия `group` на каждый selector цепочки
(`selected` — его выбор), затем `dial` конечного узла с `via_group`
(`common/lxtrace/trace_lx.go`, `unfoldSelectors`). Клиент берёт узел из последней стадии
`group` (правило 1 `groupMemberFromStages`) — Check ручной группы показывает
`Went through <узел>`, вложенной — `Went through <группа> → <узел>`. Правок в разборе нет;
добавлен тест на стадии в форме lx.44 (`group_member_test.dart`).

STUN у ручной группы по-прежнему без стадий — под итогом `Group selection at start`, как и
у авто-группы.

Проверено на эмуляторе 02.12.2026 (dev.83, ядро lx.44): Check ручной группы — `Went through
MQ2`, после смены выбора — `Went through MQ1`; авто-группы — `Went through <узел>`; STUN ручной
группы — `Group selection at start: MQ1` (норма). Вложенная ручная группа не проверена: в папке
группа не может быть членом группы.
