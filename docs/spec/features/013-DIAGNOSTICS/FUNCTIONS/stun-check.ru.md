[English](stun-check.md) · [Русский](stun-check.ru.md)

# STUN-проверка — внешний адрес, задержка и тип NAT по UDP через работающее ядро

| Поле | Значение |
|------|----------|
| Фича | [013-DIAGNOSTICS](../FEATURE.ru.md) |
| Обещания | P27 |
| Состояние | ✅ написана по коду, 2026-12-09 |

## Что делает

Отвечает на «звонки и игры не соединяются через VPN»: вкладка STUN [UDP]
раздела Diagnostics просит ядро отправить STUN-запрос по UDP и показывает
внешний адрес, который увидел сервер, задержку и, у серверов с такой
поддержкой, тип NAT с выводом для звонков и игр напрямую между устройствами.
По умолчанию запрос идёт по правилам маршрутизации, и вкладка показывает
этапы его маршрута, как URL Check.

## Параметры

| Элемент | Значение |
|---------|----------|
| Server | комбобокс, по умолчанию `stun.l.google.com:19302`; ▾ — готовые серверы по именам (Cloudflare, Google, Twilio, Nextcloud, Yandex (Telemost), stunprotocol.org (NAT type), VoIPgate (NAT type)) и под ними недавние адреса; свой адрес — `host:port` (IPv6 в скобках, порт 1–65535), иначе «Enter host:port» |
| Through | `Core: routing rules` (по умолчанию) или узел группы, выбранной на Home; в списке есть поиск |
| Бюджет времени | 30 с на три фазы: binding, mapping, filtering |

Готовые серверы берутся из файла целей диагностики, общего с десктопным
лаунчером. Тип NAT умеют определять только серверы с пометкой «(NAT type)».
Недавние адреса: до 10, новые сверху, до выхода из приложения; список общий с
блоком STUN диагностики узла.

## Входы / Выходы

**Входы:** элементы выше, состояние VPN; фазы, этапы маршрута и итог
STUN-теста ядра.

**Выходы:**

| Что видно | Когда |
|-----------|-------|
| «Checking…» / «Checking NAT mapping…» / «Checking NAT filtering…» | пока идёт проверка |
| External address (с кнопкой копирования), Latency `N ms` | как только ядро их прислало |
| NAT mapping и NAT filtering: endpoint-independent / address-dependent / address and port dependent / unknown | итог, сервер и путь поддерживают проверку NAT |
| Вывод: «Open NAT: peer-to-peer calls and games work.» / «Restricted NAT: calls and games usually work.» / «Symmetric NAT: peer-to-peer calls and games may fail or go through relays.» / «NAT type is unknown.» | под строками NAT |
| «NAT type was not determined: the server or the path does not support it.» | сервер или путь не поддерживают проверку NAT |
| «NAT type was not determined.» | бюджет вышел до итога mapping; адрес и задержка остаются |
| NAT filtering «no reply to the filtering test — treated as address and port dependent» | бюджет вышел в фазе filtering |
| Дерево этапов маршрута | только `Core: routing rules` |
| «No answer from the STUN server.» | сервер не ответил на первый запрос |
| «The core could not run the STUN test through <путь>: <ошибка>» | другой отказ ядра |
| «Start VPN to run a check» | VPN выключен; Run недоступен |
| Блок истории | после первой завершённой проверки |

## Правила и инварианты

- Работает только при включённом VPN, в работающем ядре; одна проверка за
  раз. Пока она идёт, кнопка показывает «Running…» и недоступна; Stop нет.
- Падение VPN и уход с экрана Diagnostics завершают проверку.
- **Вывод:** mapping endpoint-independent при filtering endpoint-independent —
  Open; mapping endpoint-independent при другом filtering — Restricted;
  mapping address-dependent или address and port dependent — Symmetric;
  иначе unknown.
- Проверка, которой не хватило бюджета 30 с, сохраняет полученное (адрес,
  задержку, mapping) и называет недостающее вместо голого таймаута.
- Выбранный узел, который ушёл из группы Home, заменяется на
  `Core: routing rules`.
- Смена Server или Through убирает показанный итог.
- **История:** последние 20 проверок с итогом или ошибкой; проверка, которую
  оборвало падение VPN или уход с экрана, не сохраняется. Строка показывает `сервер · путь`, внешний адрес и
  короткий тип NAT или ошибку. Open и Restricted — успех; Symmetric, unknown и
  неполный итог — предупреждение. Тап показывает итог, этапы маршрута и
  параметры той проверки с «Saved result from <время>», без нового прогона.
  История живёт в памяти до перезапуска приложения.

## Границы

- Блок STUN одного узла или группы в его подробностях — часть
  [диагностики узла](../../009-NODE_HEALTH/FUNCTIONS/node-diagnostics.ru.md).
- Метод проверки NAT — на стороне ядра; приложение рисует фазы и итог.
- Through показывает только узлы группы, выбранной на Home.

## Ревизии

| # | Ревизия | Статус | Суть |
|---|---------|--------|------|
| 1 | [774](../../../tasks/774-diagnostics-targets-stun.md) | Released v2.26.1 | Вкладка STUN [UDP]: STUN-тест ядра через узел или по правилам маршрутизации, этапы маршрута, готовые серверы из общего файла целей, неполный итог по таймауту |
| 2 | [778](../../../tasks/778-network-quality-test.md) | Released v2.26.2 | История проверок |
| 3 | [793](../../../tasks/793-node-picker-search.md) | Released v2.26.3 | Поиск в списке Through |
