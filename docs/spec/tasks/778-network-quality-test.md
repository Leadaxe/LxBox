# 778 — тест качества сети ядра в разделе Diagnostics

| | |
|---|---|
| **Статус** | Done |
| **Дата** | 2026-12-01 |
| **Повод** | Владелец 01.12.2026 (сессия ядра, через ai PM): «пусть появится интерфейс в приложениях под нее» — под тест качества сети ядра `StartNetworkQualityTest`. Решения по виду и границам — ai PM. |
| **Связанные** | 774 (STUN-тест и файл целей диагностики), 687 (раздел Diagnostics), 015F / 634 (Speed Test) |

Спека, макет и строки утверждены ai PM 01.12.2026 (вкладка «Network Quality»; если на
360 dp или шрифте 1.5 не влезает — «Quality»).

## Проблема

В ядре (lx.43, апстримная функция) есть тест качества сети — аналог `networkQuality` в
macOS: ядро скачивает конфиг теста (по умолчанию Apple,
`https://mensura.cdn-apple.com/api/v1/gm/config`), меряет задержку в покое, нагружает канал
вниз и вверх и под нагрузкой меряет отзывчивость (RPM, round-trips per minute). Всё — через
выбранный исходящий ядра. В L×Box вызвать его нечем.

Вкладка Speed Test этого не заменяет: она качает файл приложением по текущему маршруту
устройства и меряет только скорость, без задержки под нагрузкой и без выбора узла.

## Что даёт ядро

libbox `CommandClient.startNetworkQualityTest(configURL, outboundTag, serial,
maxRuntimeSeconds, http3, handler)` → `NetworkQualityTestSession` (`close()` — отмена).

- `handler.onProgress(NetworkQualityProgress)`: `phase` (0 idle, 1 download, 2 upload,
  3 done), `downloadCapacity` / `uploadCapacity` (бит/с), `downloadRPM` / `uploadRPM`,
  `idleLatencyMs`, `elapsedMs`, `…Accuracy` по четырём цифрам (0 low, 1 medium, 2 high).
- `handler.onResult(NetworkQualityResult)` — те же цифры и точности итогом;
  `handler.onError(text)` — провал.
- Пустой тег пока уходит на `route.final` мимо правил маршрутизации (правка в ядре —
  SPEC 139, не вышла).

## Решение

### 1. Вкладка Network Quality

Раздел Diagnostics: **URL Check | STUN [UDP] | Network Quality | Speed Test**. Четыре вкладки не
влезают по ширине даже на 411 dp (эмулятор), поэтому полоса вкладок прокручивается
(`isScrollable`, как у Routing и настроек), подписи не режутся. Устройство —
как у вкладки STUN: путь, запуск, ход с цифрами, итог. Только при включённом VPN (боевое
ядро); выключение VPN или уход с вкладки обрывает тест.

```
┌ Diagnostics ─────────────────────────────────────────┐
│ URL Check │ STUN [UDP] │ Network Quality │ Speed Test │
├──────────────────────────────────────────────────────┤
│ Config  [ Apple                                 ▾ ]   │
│ Through [ Germany #3                            ▾ ]   │
│ The test downloads and uploads for up to 20 s —       │
│ noticeable on mobile data.                            │
│ [ ▶ Run ]                                             │
│                                                       │
│ Download speed  84.2 Mbps                             │
│ Upload speed    21.7 Mbps   low accuracy              │
│ Download RPM    642                                   │
│ Upload RPM      310         low accuracy              │
│ Idle latency    48 ms                                 │
│ Through Germany #3                                    │
└──────────────────────────────────────────────────────┘
```

- **Config** — комбобокс, как Server у STUN: в ▾ подписи из `network_quality_configs`
  файла целей (пока одна запись — Apple), в поле подставляется URL; свой адрес — только
  `http(s)://`, иначе `Enter an http:// or https:// address` (строка уже есть), Run
  неактивен. По умолчанию — первая запись файла.
- **Through** — лист со списком, как у STUN, но **без** пункта `Core: routing rules`: только
  узлы и группы выбранной на главной группы. По умолчанию — активный узел группы. Пункт
  «по правилам» добавится, когда выйдет ядро с правкой SPEC 139 (версию сообщит ai PM).
- **Предупреждение** — одной строкой над Run, всегда видно:
  `The test downloads and uploads for up to 20 s — noticeable on mobile data.`
- **Run** / во время теста — `Stop` (тест тяжёлый и долгий, обрыв нужен под рукой; у STUN
  его нет, тест там короткий). Под кнопкой фаза: `Measuring idle latency…` →
  `Measuring download…` → `Measuring upload…`; цифры обновляются по мере прихода.
- **Итог** — строки, как у STUN (подпись слева, значение справа):
  `Download speed` / `Upload speed` (как у лаунчера) — Мбит/с с одним знаком (`84.2 Mbps`; ≥ 1000 — `1.2 Gbps`),
  `Download RPM` / `Upload RPM` — целое, `Idle latency` — `48 ms`.
  У цифры с точностью low — серая пометка `low accuracy` (medium и high без пометки).
  Ниже — `Through <узел>`.
- **Ошибка** — текст ядра красным под кнопкой; молчащий/недоступный конфиг ядро отдаёт
  своей ошибкой.
- `maxRuntimeSeconds` = 20, `serial` = false, `http3` = false — в UI не выносятся.

### 2. Файл целей: `network_quality_configs`

В `assets/diagnostics_targets.json` — новый ключ рядом со `stun_servers`:

```json
"network_quality_configs": [
  {"label": "Apple", "url": "https://mensura.cdn-apple.com/api/v1/gm/config"}
]
```

Порядок — порядок в списке; первая запись — по умолчанию. Ключ необязательный: нет его — список пуст, по
умолчанию — Apple. Файл общий с лаунчером байт в
байт: тот же ключ — сессии лаунчера (интерфейса теста там пока нет, ключ просто лежит).

### 3. Мост

По образцу STUN (`StunTestBridge`): `NetworkQualityBridge` — `startNetworkQualityTest`
на клиенте замеров, ждёт итог (бюджет = `maxRuntime` + 15 с на конфиг и разгон), фазы и
цифры — событиями в EventChannel `lxbox/cc/network_quality`, одна проверка за раз, отмена
закрывает сессию; остановка клиента ядра гасит тест. Вызовы окна:
`ccNetworkQualityTest(configUrl, tag, maxRuntimeSeconds)` (долгий), `ccStopNetworkQualityTest`.
Dart: методы в `CcChannel`, сервис `NetworkQualityChecker` (экраны в канал ядра не ходят).

## Вне задачи

- Остров теста в диагностике узла (три экрана узла) — тест долгий и тяжёлый, на вкладке
  выбор узла уже есть.
- Режимы `serial` и `http3`, своё время теста.
- Пункт `Core: routing rules` — до выхода ядра с SPEC 139.

## Проверка

- Локально: тест модели (разбор событий, Мбит/с, пометка точности) и виджет-тест вкладки
  на фейковом мосту.
- CI зелёный.
- Эмулятор (qa-emulator):
  1. VPN включён, узел VLESS → Run: фазы идут, цифры растут, итог за ≤ ~25 с, `low accuracy`
     там, где ядро её отдало.
  2. Через WARP и через группу (auto) — итог.
  3. Stop посреди теста — тест обрывается, кнопка снова Run.
  4. Свой Config `https://example.com/` → ошибка ядра текстом; `abc` → подсказка, Run неактивен.
  5. VPN выключен — `Start VPN to run a check`, Run неактивен; выключение VPN во время теста
     обрывает его.
  6. ru: тексты переведены.

## Доработка: история проверок во вкладках STUN и Network Quality

Решение владельца 01.12.2026 (через ai PM): история, как в URL Check (задача 765), — во
вкладках STUN [UDP] и Network Quality раздела Diagnostics. Остров STUN в диагностике узла —
без истории.

- Блок `History` внизу вкладки: до 20 записей, новые сверху, только в памяти до
  перезапуска приложения. Каждый запуск — своя запись (и повтор того же сервера/узла).
- Строка — как в URL Check: значок итога, первая строка — что проверяли, вторая —
  `ЧЧ:ММ · итог` цветом итога.
- Нажатие на строку — сохранённый результат вверху вкладки без нового прогона, параметры
  (сервер/конфиг, Through) встают в поля, над результатом `Saved result from ЧЧ:ММ`. Новый
  Run или смена поля снимают сохранённый результат.
- Хранилище — общее `DiagnosticsHistory<T>` (у URL Check — оно же), строка и заголовок блока
  — общий виджет; три вкладки различаются только записью.

| Вкладка | Первая строка | Итог (вторая строка) | Значок |
|---|---|---|---|
| STUN | `stun.l.google.com:19302 · Germany #3` (`Core: routing rules` при пустом теге) | `203.0.113.7:41822 · Restricted NAT`; тип не определён — только адрес; ошибка — её текст | Open/Restricted — успех; Symmetric, тип не определён, частичный итог — предупреждение; ошибка — ошибка |
| Network Quality | узел (`Germany #3`) | `↓ 84.2 Mbps · ↑ 21.7 Mbps`; ошибка — её текст; Stop — `Stopped` | итог — успех; есть `low accuracy` — предупреждение; ошибка — ошибка; Stop — нейтральный |

Новые строки: `Open NAT`, `Restricted NAT`, `Symmetric NAT`, `↓ %s · ↑ %s`. Уже есть:
`History`, `Saved result from %s`, `Stopped`.

## Итог проверки (эмулятор, 01.12.2026)

Сборки CI `5deac9ef9` (dev.5) и `a593943da` (dev.6, прокрутка вкладок):

- Network Quality через MASQUE и через группу — итог за 18–26 с; фазы и цифры по ходу,
  Stop, выключение VPN, кривой и чужой Config — как в спеке. VLESS не проверен: стенд
  сбрасывает Reality. Цифры низкие, как у Speed Test через тот же узел (стенд).
- История в STUN, Network Quality и URL Check: строки, цвета, «Saved result from», поля
  подставляются; переживает уход из Diagnostics, после перезапуска пуста; ru переведено.
- Вкладки: подписи целиком на 411 dp, 360 dp и 360 dp со шрифтом 1.5, полоса листается.
- Остаётся как есть: «Stopped» синим (как у URL Check, общий блок), нулевые цифры не
  показываются, «Stop» и «ms» в ru — общие старые ключи.

Решение ai PM 01.12.2026 (через сессию лаунчера, коммит лаунчера `a241c8d5`): вторая запись
`network_quality_configs` — `Cloudflare`
(`https://aim.cloudflare.com/responsiveness/api/v1/config`); Apple остаётся первой и по
умолчанию. Файл совпадает с лаунчером байт в байт.

Правка владельца 01.12.2026 (через ai PM): поля вкладки — одинаково, друг под другом. Config
(и Server на вкладке STUN) — с подписью в рамке и на всю ширину, как Through
(`VarTextField.boxedLabel`); ▾ остаётся. Остров STUN в диагностике узла — без изменений: там
поле в паре с Endpoint того же вида.
