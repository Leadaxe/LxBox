// §125 — Настраиваемые Направления роутинга.
//
// `Direction` заменяет статичный `PresetGroup` из `wizard_template.json` как
// source-of-truth: Направления переезжают из template в `lxbox_settings.json`
// (`directions[]`). Template остаётся seed'ом для первого запуска (см. миграцию
// в `settings_storage/directions.dart`).
//
// `tag` — СИСТЕМНЫЙ immutable id: автовыдаётся как `vpn-N` (§393 A3 —
// `nextDirectionTag`, без верхней границы) либо задаётся пользователем при
// создании; после создания не меняется. immutable tag ⇒ ссылки (route_final /
// ping_options / custom-rule outbound / detour) стабильны by design.
//
// Спека: docs/spec/tasks/125F-configurable-channels/spec.md.

import '../config/consts.dart'
    show kDetourTagPrefix, kDirectOutboundTag, kBlockOutboundTag;
import '../services/safe_regex.dart';
import 'auto_select.dart' show kMaxPoolTolerance;
import 'parser_config.dart' show DirectionTemplate, DefaultDirection;

/// §393 A3 — верхняя граница ДЕФОЛТНЫХ имён «VPN ①..VPN ⑩» (Unicode-блок
/// Enclosed Alphanumerics кончается на ⑩). Лимитом на СОЗДАНИЕ Направлений
/// больше НЕ является: паритет с лаунчером
/// (`configtypes.NextDirectionTag` — потолка нет, лимит LxBox в 10 был
/// следствием интерфейса, а не модели). N>10 получает честное «VPN 11»
/// текстом (см. [defaultDirectionLabel]).
const int kMaxDirections = 10;

/// §393 A3 — префикс автоматически выдаваемых тегов. Общий с лаунчером
/// (`configtypes.DirectionTagPrefix`): бэкап с десктопа обязан попадать в
/// существующее Направление, а не заводить рядом второе.
const String kDirectionTagPrefix = 'vpn-';

/// §393 A3 — первый свободный `vpn-N` среди [usedTags]. Порт
/// `configtypes.NextDirectionTag`.
///
/// Ищет первую свободную позицию, а не «максимум + 1»: после удаления
/// среднего Направления номера не должны уползать вверх — иначе `vpn-2`
/// навсегда исчезает из списка, хотя тег свободен, а пользователь видит
/// растущие числа при трёх живых Направлениях.
///
/// Потолка нет: [kMaxDirections] остался границей ДЕФОЛТНЫХ имён, не модели.
String nextDirectionTag(Iterable<String> usedTags) {
  final used = usedTags.toSet();
  for (var i = 1;; i++) {
    final tag = '$kDirectionTagPrefix$i';
    if (!used.contains(tag)) return tag;
  }
}

/// §198 — дефолтный label Направления по номеру: «VPN ①»…«VPN ⑩». Кружок-цифра —
/// Unicode «Enclosed Alphanumerics» (① = U+2460, идут подряд 1..10). N вне
/// 1..10 → без кружка («VPN N»).
String defaultDirectionLabel(int n) {
  if (n < 1 || n > 10) return 'VPN $n';
  return 'VPN ${String.fromCharCode(0x2460 + n - 1)}';
}

/// Номер Направления из tag 'vpn-N' (для дефолтного label). null если не парсится.
int? directionNumberOf(String tag) {
  final m = RegExp(r'^vpn-(\d+)$').firstMatch(tag);
  return m == null ? null : int.tryParse(m.group(1)!);
}

/// §393 A3 — дефолтное имя для НОВОГО Направления с тегом [tag]. Для
/// автовыданного `vpn-N` — «VPN ⓝ» (§198), для произвольного
/// пользовательского тега — сам тег: выдумывать «VPN» для `ru-exit` значило
/// бы врать о содержимом.
String defaultLabelForTag(String tag) {
  final n = directionNumberOf(tag);
  return n == null ? tag : defaultDirectionLabel(n);
}

/// uint16 верхняя граница для `tolerance` (§161 — вне диапазона роняет ядро).
const int _kToleranceMax = 65535;

/// §161 — клэмп tolerance в uint16 [0, 65535] (pool_tolerance — §604 ниже). §219/§221 —
/// публичная (direction_edit клэмпит в снапшоте, симметрично clampDirectionPool).
int clampDirectionTolerance(int v) => v < 0 ? 0 : (v > _kToleranceMax ? _kToleranceMax : v);

/// §604 — `balancer.pool_tolerance` Направления и свёртки: предел узла
/// [kMaxPoolTolerance] (15000 мс), а не uint16. Ядро отвергает > 15000
/// («must be <= 15000»), проверено на эмуляторе 2026-09-30.
int clampDirectionPoolTolerance(int v) =>
    v < 0 ? 0 : (v > kMaxPoolTolerance ? kMaxPoolTolerance : v);

/// Режим выбора узла в авто-группе (`urltest`). §773 (ядро lx.40, SPEC 168):
/// значения хранения — имена режимов ядра плюс `hold`:
/// - `fastest` — один самый быстрый по задержке (умолчание);
/// - `balancer` — балансировка по пулу ([Direction.auto] balancer-поля, §208);
/// - `hold` — удерживать выбранный узел до его отказа (§612); в ядре это
///   `fastest` + `tolerance: false`;
/// - `failover` — первый живой узел по порядку `outbounds`, возврат на узел
///   выше, когда он оживёт (подпись «failback»).
///
/// До §773 хранение писало `least_test` / `round_robin` / `failover` (= Hold):
/// такие документы читает [fromLegacyWire] и переводит миграция
/// [renameLegacyUrltestModes].
enum UrltestMode {
  fastest('fastest'),
  balancer('balancer'),
  hold('hold'),
  failover('failover');

  const UrltestMode(this.wire);

  /// Значение режима (`mode`).
  final String wire;

  /// `mode` в записи хранения; `null` — ключ не пишется: Fastest — умолчание
  /// (контракт 1.1.190, явный `fastest` читается и приводится к отсутствию).
  String? get storedWire => this == UrltestMode.fastest ? null : wire;

  /// Значение хранения текущей формы → режим; незнакомое и `null` — Fastest.
  /// Прежние имена `least_test` / `round_robin` понимаются (однозначны);
  /// `failover` — упорядоченный режим: документы старой формы, где он значил
  /// Hold, идут через [fromLegacyWire].
  static UrltestMode fromWire(String? s) => switch (s) {
        'least_test' => UrltestMode.fastest,
        'round_robin' => UrltestMode.balancer,
        _ => UrltestMode.values.firstWhere((m) => m.wire == s,
            orElse: () => UrltestMode.fastest),
      };

  /// Значение хранения ДО §773 (`storage_version` 1, `lx_backup` ≤ 3, URI
  /// `autogroup://`): `failover` — Hold.
  static UrltestMode fromLegacyWire(String? s) =>
      s == 'failover' ? UrltestMode.hold : fromWire(s);

  /// Значение `tolerance` в теле `urltest`: у Hold — `false` (ядро SPEC 168),
  /// у Fastest — число мс [ms]. У balancer и failover ядро lx.40 tolerance не
  /// читает (и предупреждает на старте) — эмит его не пишет ([includesTolerance]).
  Object kernelTolerance(int ms) => this == UrltestMode.hold ? false : ms;

  /// Пишется ли `tolerance` в тело `urltest`: только у Fastest и Hold.
  bool get includesTolerance =>
      this == UrltestMode.fastest || this == UrltestMode.hold;

  /// `mode` тела `urltest`; `null` — ключ не пишется (Fastest — умолчание
  /// ядра).
  String? get kernelMode => switch (this) {
        UrltestMode.fastest => null,
        UrltestMode.balancer => 'balancer',
        UrltestMode.hold => 'fastest',
        UrltestMode.failover => 'failover',
      };

  /// Режим по ТЕЛУ `urltest` (собранный конфиг или срез работающего ядра).
  /// Принимает имена ядра до и после lx.40:
  /// - `tolerance: false` → Hold;
  /// - `mode: failover` → упорядоченный failover;
  /// - `mode: balancer` / `round_robin` или есть `balancer{}` → Load balance;
  /// - иначе (`fastest`, `least_test`, без `mode`) → Fastest.
  static UrltestMode ofBody(Map<String, dynamic>? raw) {
    if (raw == null) return UrltestMode.fastest;
    if (raw['tolerance'] == false) return UrltestMode.hold;
    final mode = raw['mode'];
    if (mode == 'failover') return UrltestMode.failover;
    if (mode == 'balancer' || mode == 'round_robin' || raw['balancer'] is Map) {
      return UrltestMode.balancer;
    }
    return UrltestMode.fastest;
  }
}

/// Фича 033 — эмодзи режима: одна метка у всех авто-групп везде, где показан
/// режим (строка главной, строка группы на экране серверов, пикеры). Решение
/// владельца 01.12.2026, как в лаунчере: 🎯 fastest, 🚦 balancer, 📌 hold,
/// 🔻 priority failover.
String urltestModeEmoji(UrltestMode m) => switch (m) {
      UrltestMode.fastest => '🎯',
      UrltestMode.balancer => '🚦',
      UrltestMode.hold => '📌',
      UrltestMode.failover => '🔻',
    };

/// §612 — режим НОВЫХ авто-групп, свёрток и автовыбора Направлений (форма
/// создания). Запись без `mode` по-прежнему читается `least_test` (умолчание
/// схемы контракта): это про то, что предлагает форма, а не про чтение.
const UrltestMode kNewAutoMode = UrltestMode.hold;

/// §208 — компонент ключа sticky-сессии (round_robin, `balancer.sticky_hash`).
///
/// Чип «domain» в форме — один на три значения: [baseDomain] (по сайту),
/// [siteChain] (по сайту, без домена — программа, без неё — адрес; галочка
/// «+» под чипами) и прежний [domain] (полное имя хоста), который форма
/// показывает как чип без «+» и при сохранении пишет [baseDomain]. Решение
/// владельца 21.12.2026.
enum StickyHashKey {
  process('process'),
  domain('domain'),
  baseDomain('base_domain'),
  siteChain('base_domain|process|dest_ip'),
  sourceIp('source_ip'),
  destIp('dest_ip'),
  destPort('dest_port');

  const StickyHashKey(this.wire);

  /// Значение в config-JSON (элемент `sticky_hash[]`).
  final String wire;

  static StickyHashKey? fromWire(String? s) {
    for (final k in StickyHashKey.values) {
      if (k.wire == s) return k;
    }
    return null;
  }
}

/// §208 — дефолтный sticky-набор для нового round_robin-пула: программа и
/// чип «domain+» (по сайту, без домена — программа, без неё — адрес). С
/// 21.12.2026, было `process` + `domain`.
const List<StickyHashKey> kDefaultStickyHash = [
  StickyHashKey.process,
  StickyHashKey.siteChain,
];

/// Значения, которые показывает один чип «domain» (см. [StickyHashKey]).
const Set<StickyHashKey> kStickySiteKeys = {
  StickyHashKey.domain,
  StickyHashKey.baseDomain,
  StickyHashKey.siteChain,
};

/// Чипы формы по порядку: чип «domain» представлен [StickyHashKey.baseDomain].
const List<StickyHashKey> kStickyChips = [
  StickyHashKey.process,
  StickyHashKey.baseDomain,
  StickyHashKey.sourceIp,
  StickyHashKey.destIp,
  StickyHashKey.destPort,
];

/// Набор ключей для формы: прежний `domain` становится чипом «domain» без
/// «+» и при сохранении записывается `base_domain`.
Set<StickyHashKey> stickyKeysForForm(Iterable<StickyHashKey> keys) => {
      for (final k in keys)
        k == StickyHashKey.domain ? StickyHashKey.baseDomain : k,
    };

/// `sticky_hash` как он записан, если в нём есть элементы, которых нет среди
/// [StickyHashKey]: компоненты новых ядер (`base_domain`) и цепочки через `|`
/// (контракт 1.1.240). Чипов у них нет, но выбрасывать их нельзя — это
/// настройка пользователя из другого клиента: список хранится и уходит ядру
/// как есть, в том же порядке. Список из одних знакомых элементов не
/// хранится (пусто) — его целиком описывают чипы. `none` — выключение, не
/// элемент.
List<String> stickyHashAsRead(Object? raw) {
  if (raw is! List) return const <String>[];
  final read = [
    for (final e in raw)
      if (e is String && e != 'none') e,
  ];
  return read.any((e) => StickyHashKey.fromWire(e) == null)
      ? List.unmodifiable(read)
      : const <String>[];
}

/// Элементы `sticky_hash` без `none`: чипы [known] поверх записанного
/// [asRead]. Записанный список сохраняет порядок и элементы без чипа; из
/// знакомых в нём остаются только те, чьи чипы включены, а включённые заново
/// дописываются в конец.
List<String> stickyHashElements(
    List<StickyHashKey> known, List<String> asRead) {
  if (asRead.isEmpty) return [for (final k in known) k.wire];
  final on = {for (final k in known) k.wire};
  final out = [
    for (final e in asRead)
      if (StickyHashKey.fromWire(e) == null || on.contains(e)) e,
  ];
  for (final k in known) {
    if (!out.contains(k.wire)) out.add(k.wire);
  }
  return out;
}

/// `sticky_hash` для ядра и для канона: [stickyHashElements]; пустой набор —
/// `["none"]` (ядро схлопывает `[]` в умолчание, §210).
List<String> stickyHashWire(List<StickyHashKey> known, List<String> asRead) {
  final out = stickyHashElements(known, asRead);
  return out.isEmpty ? const ['none'] : out;
}

/// §208 — нижняя граница размера пула. Ядро `0`→дефолт 3, отриц.→ошибка; из UI
/// шлём всегда осмысленное (min 1), кламп на клиенте безопаснее. §219 —
/// публичная (переиспользуется direction_edit_screen для снапшота).
int clampDirectionPool(int v) => v < 1 ? 1 : v;

/// Параметры urltest-двойника Направления (`<tag>-auto`). null-аналог на уровне
/// [Direction.auto] == null означает «галка auto ВЫКЛ, двойник не эмитится».
/// `tag` двойника НЕ хранится — производный (`direction.autoTag`).
class DirectionAuto {
  /// §604 — умолчания одни на конструктор, чтение записи без ключа и пустое
  /// поле редактора (раньше `fromJson` и редактор давали `5m`).
  static const String defaultUrl = 'https://cp.cloudflare.com/generate_204';
  static const String defaultInterval = '15m';

  const DirectionAuto({
    this.url = defaultUrl,
    // §272 — 15m вместо 5m: на mobile каждый цикл проб дайлит узлы (будит
    // спящие, SPEC 020). passive_check снят в §611 (ядро lx.12 удалило ключ),
    // замена — режим failover (§612); interval задаёт скорость реакции на
    // смерть узла.
    // Существующие Направления хранят своё значение в JSON — их это не меняет.
    this.interval = defaultInterval,
    this.tolerance = 50,
    this.idleTimeout = '30m',
    this.interruptExistConnections = false,
    this.mode = UrltestMode.fastest,
    this.pool = 3,
    this.poolTolerance = 0,
    this.stickyHash = kDefaultStickyHash,
    this.stickyAsRead = const [],
  });

  final String url; // urltest test endpoint
  final String interval; // duration ("5m")
  final int tolerance; // ms, uint16 (§161)
  final String idleTimeout; // duration ("30m")
  final bool interruptExistConnections; // urltest.interrupt_exist_connections

  /// §208 — режим выбора узла (least_test / round_robin / §612 failover).
  /// Только round_robin эмитит `balancer{}` в config.
  final UrltestMode mode;

  /// §208 — `balancer.pool`: размер пула round_robin. clamp ≥1 (см. clampDirectionPool).
  final int pool;

  /// §208 — `balancer.pool_tolerance` (мс). 0 = держать пул живых; >0 = отбор
  /// лучших по delay. clamp как tolerance (uint16).
  final int poolTolerance;

  /// §208 — `balancer.sticky_hash[]`: компоненты ключа липкости. Пустой список
  /// → `sticky_hash: []` (липкость выключена, чистая ротация).
  final List<StickyHashKey> stickyHash;

  /// `sticky_hash` как записан, если в нём есть элементы без чипа
  /// ([stickyHashAsRead]); иначе пусто.
  final List<String> stickyAsRead;

  DirectionAuto copyWith({
    String? url,
    String? interval,
    int? tolerance,
    String? idleTimeout,
    bool? interruptExistConnections,
    UrltestMode? mode,
    int? pool,
    int? poolTolerance,
    List<StickyHashKey>? stickyHash,
    List<String>? stickyAsRead,
  }) =>
      DirectionAuto(
        url: url ?? this.url,
        interval: interval ?? this.interval,
        tolerance: tolerance == null ? this.tolerance : clampDirectionTolerance(tolerance),
        idleTimeout: idleTimeout ?? this.idleTimeout,
        interruptExistConnections:
            interruptExistConnections ?? this.interruptExistConnections,
        mode: mode ?? this.mode,
        pool: pool == null ? this.pool : clampDirectionPool(pool),
        poolTolerance:
            poolTolerance == null ? this.poolTolerance : clampDirectionPoolTolerance(poolTolerance),
        stickyHash: stickyHash ?? this.stickyHash,
        stickyAsRead: stickyAsRead ?? this.stickyAsRead,
      );

  factory DirectionAuto.fromJson(Map<String, dynamic> json) {
    // §208 — balancer-поля вложены в `balancer{}` (зеркало config-ядра). Старый
    // Направление без `balancer`/`mode` → leastTest + дефолты (обратная совместимость).
    final bal = json['balancer'];
    final balMap = bal is Map<String, dynamic> ? bal : const <String, dynamic>{};
    final rawSticky = balMap['sticky_hash'];
    final sticky = rawSticky is List
        ? rawSticky
            .map((e) => StickyHashKey.fromWire(e as String?))
            .whereType<StickyHashKey>()
            .toList()
        : kDefaultStickyHash;
    return DirectionAuto(
      url: json['url'] as String? ?? defaultUrl,
      interval: json['interval'] as String? ?? defaultInterval,
      tolerance: clampDirectionTolerance((json['tolerance'] as num?)?.toInt() ?? 50),
      idleTimeout: json['idle_timeout'] as String? ?? '30m',
      interruptExistConnections:
          json['interrupt_exist_connections'] as bool? ?? false,
      mode: UrltestMode.fromWire(json['mode'] as String?),
      pool: clampDirectionPool((balMap['pool'] as num?)?.toInt() ?? 3),
      poolTolerance:
          clampDirectionPoolTolerance((balMap['pool_tolerance'] as num?)?.toInt() ?? 0),
      // rawSticky == null (нет balancer) → дефолт; явный [] остаётся пустым.
      stickyHash: rawSticky is List
          ? sticky // (включая пустой [] = выкл)
          : kDefaultStickyHash,
      stickyAsRead: stickyHashAsRead(rawSticky),
    );
  }

  Map<String, dynamic> toJson() => {
        'url': url,
        'interval': interval,
        'tolerance': clampDirectionTolerance(tolerance),
        'idle_timeout': idleTimeout,
        'interrupt_exist_connections': interruptExistConnections,
        // §208/§773 — mode кроме Fastest (умолчание); balancer всегда (round-trip storage). Билдер
        // решает, эмитить ли balancer в config-ЯДРА (только round_robin).
        'mode': ?mode.storedWire,
        'balancer': {
          'pool': clampDirectionPool(pool),
          'pool_tolerance': clampDirectionPoolTolerance(poolTolerance),
          'sticky_hash': stickyHashElements(stickyHash, stickyAsRead),
        },
      };
}

/// §393 A3 — нормализация `include` на чтении: только непустые строки после
/// trim, без дублей, в порядке файла. Не-список / мусор → пустой список.
List<String> _parseInclude(Object? raw) {
  if (raw is! List) return const [];
  final out = <String>[];
  for (final e in raw) {
    if (e is! String) continue;
    final t = e.trim();
    if (t.isEmpty || out.contains(t)) continue;
    out.add(t);
  }
  return List.unmodifiable(out);
}

/// Задача 783 — цели замены при удалении Направления или группы [deletedTag]:
/// `direct-out`, включённые Направления и всегда vpn-1, кроме самого
/// удаляемого тега и его `<tag>-auto`. `block` не предлагается: на ту же цель
/// уходят DNS-серверы, а DNS-сервер на `block` перестаёт резолвить (редакторы
/// DNS `block` не предлагают). На выбранную цель разом
/// переходят правила, `route_final` и DNS-серверы. Пункта «без цели» нет.
List<String> deleteReplacementTags(
    List<Direction> directions, String deletedTag) {
  final auto = '$deletedTag-auto';
  // vpn-1 — инвариант продукта (список без него чинится при загрузке), цель
  // по умолчанию доступна всегда, даже если список ещё не засеян.
  final hasMain = directions.any((d) => d.isRequired);
  return [
    kDirectOutboundTag,
    if (!hasMain && deletedTag != 'vpn-1') 'vpn-1',
    for (final d in directions)
      if ((d.enabled || d.isRequired) && d.tag != deletedTag && d.tag != auto)
        d.tag,
  ];
}

/// §393 A3 — вычеркнуть [deletedTag] из `include` каждого Направления списка.
/// Чистая функция: возвращает новый список и число вычеркнутых ссылок.
///
/// Третий род ссылки на Направление (после rules и detours, §202-паттерн) и
/// единственный, живущий не в чужом storage-ключе, а в САМОМ списке
/// Направлений. Из-за этого он нуждается в двух вызовах одной и той же
/// функции: storage лечит свою копию в `_deleteDirection`, экран роутинга —
/// свой буфер `_directions`, который он после мутации перезаписывает на диск
/// через `DirectionMutations.bulkReplace` (иначе stale-буфер воскресил бы
/// вычеркнутый тег). Отсюда — общая чистая функция вместо двух реализаций.
///
/// Зовётся ТОЛЬКО на удалении. Выключение обратимо: цель остаётся в списке,
/// форма рисует её снятым чекбоксом, билдер деградирует лишь выхлоп с
/// warning'ом — а вычистка `include` применила бы к обратимому действию
/// необратимость Решения B (§202).
///
/// Auto-двойник `<tag>-auto` вычищается заодно: в `include` он невалиден и так
/// (билдер сверяет теги с эмитированными СЕЛЕКТОРАМИ), но Debug API и
/// правленый бэкап записать его туда могут — та же причина, по которой его
/// проверяет `_healDirectionRefs`.
({List<Direction> healed, int count}) clearIncludeDirectionRefs(
  List<Direction> directions,
  String deletedTag,
) {
  final autoTag = '$deletedTag-auto';
  var count = 0;
  final out = <Direction>[];
  for (final c in directions) {
    final kept = c.include
        .where((t) => t != deletedTag && t != autoTag)
        .toList(growable: false);
    if (kept.length == c.include.length) {
      out.add(c);
      continue;
    }
    count += c.include.length - kept.length;
    out.add(c.copyWith(include: kept));
  }
  return (healed: out, count: count);
}

/// Задача 820 — имена групп источников в Направлении по [retarget] (старое →
/// новое): опции `include` и умолчание, записанное этим именем целиком
/// (`Name` или `^Name$`, NODE_LINK §6 «литеральный preferredDefault»).
/// Прочие регулярки не трогаются. Без изменений — тот же объект.
Direction retargetDirectionNames(Direction d, Map<String, String> retarget) {
  final hit = d.include.any(retarget.containsKey);
  final filter = _retargetLiteralFilter(d.defaultFilter, retarget);
  if (!hit && filter == d.defaultFilter) return d;
  return d.copyWith(
    include: hit ? {for (final t in d.include) retarget[t] ?? t}.toList() : null,
    defaultFilter: filter,
  );
}

String _retargetLiteralFilter(String pattern, Map<String, String> retarget) {
  for (final MapEntry(key: from, value: to) in retarget.entries) {
    for (final literal in {from, RegExp.escape(from)}) {
      if (pattern == literal) return RegExp.escape(to);
      if (pattern == '^$literal\$') return '^${RegExp.escape(to)}\$';
    }
  }
  return pattern;
}

/// §673 — допустимые позиции перетаскиваемого Направления `list[index]` по
/// правилу 026 «Other directions — только Направления выше» (UX-правило
/// владельца: порядок списка задаёт, кто кого может включать, циклы
/// исключены по построению; ядру порядок безразличен).
///
/// [min]/[max] — границы КОНЕЧНОГО индекса X в списке без него самого
/// (семантика `newIndex` у `onReorderItem`), включительно:
///   • снизу — самое верхнее Направление Y ниже X, у которого `include`
///     содержит X ([includedBy]): X нельзя опустить ниже Y → `max` = индекс
///     Y в списке без X;
///   • сверху — самое нижнее Направление Z выше X из `include` самого X
///     ([includesAbove]): X нельзя поднять выше Z → `min` = индекс Z + 1.
/// Ссылки, УЖЕ стоящие вниз (данные старого бэкапа), зону не порождают —
/// иначе текущее место X само оказалось бы запретным. Выключенные
/// Направления участвуют как обычные: ссылка на выключенное хранится и
/// оживает при включении. Ссылки на свёртки источников порядка не имеют.
({int min, int max, Direction? includedBy, Direction? includesAbove})
    directionMoveBounds(List<Direction> list, int index) {
  final x = list[index];
  var min = 0;
  Direction? includesAbove;
  for (var i = index - 1; i >= 0; i--) {
    if (x.include.contains(list[i].tag)) {
      includesAbove = list[i];
      min = i + 1; // выше X индексы в списке без X не меняются
      break;
    }
  }
  var max = list.length - 1;
  Direction? includedBy;
  for (var i = index + 1; i < list.length; i++) {
    if (list[i].include.contains(x.tag)) {
      includedBy = list[i];
      max = i - 1; // индекс Y в списке без X
      break;
    }
  }
  return (
    min: min,
    max: max,
    includedBy: includedBy,
    includesAbove: includesAbove,
  );
}

/// §673 — нарушение правила 026 «Other directions — только выше»:
/// [direction] называет в `include` цель [includes]. [reason] —
/// [kIncludeNotAbove] / [kIncludeSelf] / [kIncludeUnknown]; формат пары —
/// тело 409 Debug API (`conflicts`).
typedef DirectionIncludeConflict = ({
  String direction,
  String includes,
  String reason,
});

const String kIncludeNotAbove = 'not_above';
const String kIncludeSelf = 'self';
const String kIncludeUnknown = 'unknown';

Map<String, String> directionIncludeConflictJson(DirectionIncludeConflict c) =>
    {'direction': c.direction, 'includes': c.includes, 'reason': c.reason};

/// §673 — ссылки `include`, которые порядок [order] ставит «вниз», а порядок
/// [before] вниз не ставил. Ссылки, уже стоявшие вниз до перестановки (старый
/// бэкап), перестановку не блокируют — сборка снимает их со своим
/// предупреждением. Учитываются только цели-Направления: свёртки источников
/// от порядка не зависят, самоссылку перестановка не создаёт и не лечит.
List<DirectionIncludeConflict> directionOrderConflicts(
  List<Direction> order, {
  List<Direction> before = const [],
}) {
  Set<String> downward(List<Direction> list) {
    final pos = {for (var i = 0; i < list.length; i++) list[i].tag: i};
    return {
      for (var i = 0; i < list.length; i++)
        for (final t in list[i].include)
          if (t != list[i].tag && (pos[t] ?? -1) > i) '${list[i].tag}\n$t',
    };
  }

  final was = downward(before);
  final pos = {for (var i = 0; i < order.length; i++) order[i].tag: i};
  final out = <DirectionIncludeConflict>[];
  for (var i = 0; i < order.length; i++) {
    final d = order[i];
    for (final t in d.include) {
      if (t == d.tag || (pos[t] ?? -1) <= i) continue;
      if (was.contains('${d.tag}\n$t')) continue;
      out.add((direction: d.tag, includes: t, reason: kIncludeNotAbove));
    }
  }
  return out;
}

/// §673 — проверка нового `include` Направления [tag] на списке [list]
/// (Направления нет в списке → оно встанет последним, как при создании):
/// цель — Направление ВЫШЕ либо свёртка источника из [foldTags].
List<DirectionIncludeConflict> directionIncludeConflicts(
  List<Direction> list,
  String tag,
  List<String> include, {
  Set<String> foldTags = const {},
}) {
  var idx = list.indexWhere((d) => d.tag == tag);
  if (idx < 0) idx = list.length;
  final pos = {for (var i = 0; i < list.length; i++) list[i].tag: i};
  final out = <DirectionIncludeConflict>[];
  for (final t in include) {
    final String? reason;
    if (t == tag) {
      reason = kIncludeSelf;
    } else if (pos.containsKey(t)) {
      reason = pos[t]! < idx ? null : kIncludeNotAbove;
    } else {
      reason = foldTags.contains(t) ? null : kIncludeUnknown;
    }
    if (reason != null) {
      out.add((direction: tag, includes: t, reason: reason));
    }
  }
  return out;
}

/// §393 A3 — теги, которые не может занять Направление: служебные outbound'ы
/// принимающего конфига и псевдо-цели правил sing-box.
///
/// `direct-out`/`block` — эмитятся шаблоном (`magic_nodes`) и предлагаются
/// опциями селектора (`include_direct`/`include_block`); Направление с таким
/// тегом дало бы дубль тега в `outbounds[]` — ядро отвергает конфиг целиком.
/// `block-out`/`dns-out` — заняты аллокатором тегов билдера
/// (`_BuildCtx._taken`). `reject`/`drop`/`direct` — ACTION-псевдоцели правил
/// (`custom_rule.dart:kOutboundReject`, `lx_backup._reservedOutbounds`):
/// Направление с таким именем сделало бы цель правила двусмысленной.
///
/// Тегов `<tag>-auto` тут нет намеренно: они зависят от текущего состава и
/// проверяются отдельно (см. [directionTagConflict]).
const Set<String> kReservedDirectionTags = {
  kDirectOutboundTag,
  kBlockOutboundTag,
  'block-out',
  'dns-out',
  'direct',
  'reject',
  'drop',
};

/// §393 A3 — суффикс парного urltest-двойника. Источник формулы — тот же,
/// что у [Direction.autoTag] (`magic_nodes.auto.tpl` = `{parent_tag}-auto`).
const String kDirectionAutoSuffix = '-auto';

/// §393 A3 — почему [tag] нельзя выдать новому Направлению; null = можно.
///
/// Возвращает МАШИННЫЙ код причины (call-site рисует текст): `empty`,
/// `reserved`, `duplicate`, `auto_twin` (тег занят двойником существующего
/// Направления либо сам порождает двойник, тезкой уже существующего тега).
///
/// [existingTags] — теги уже существующих Направлений.
String? directionTagConflict(String tag, Iterable<String> existingTags) {
  final t = tag.trim();
  if (t.isEmpty) return 'empty';
  if (kReservedDirectionTags.contains(t)) return 'reserved';
  final existing = existingTags.toSet();
  if (existing.contains(t)) return 'duplicate';
  // Новый тег не должен совпасть с двойником существующего Направления
  // (`vpn-1-auto` при живом `vpn-1`) …
  if (t.endsWith(kDirectionAutoSuffix) &&
      existing.contains(
          t.substring(0, t.length - kDirectionAutoSuffix.length))) {
    return 'auto_twin';
  }
  // … и его собственный двойник не должен затереть существующий тег
  // (`vpn-1` при живом `vpn-1-auto`).
  if (existing.contains('$t$kDirectionAutoSuffix')) return 'auto_twin';
  return null;
}

/// Пользовательское Направление роутинга. Хранится в `directions[]`. На первом запуске
/// seeded из `template.groupTemplates` (`default_directions` + `direction`-шаблон;
/// см. миграцию, §267).
class Direction {
  const Direction({
    required this.tag,
    required this.label,
    this.enabled = true,
    this.includeDirect = false,
    this.includeBlock = false,
    this.preferBlock = false,
    this.include = const [],
    this.nodeFilter = '',
    this.nodeFilterInvert = false,
    this.defaultFilter = '',
    this.interruptExistConnections = true,
    this.auto,
    this.isDetour = false,
  });

  /// Системный immutable id: автовыданный `vpn-N` либо произвольный тег,
  /// заданный при СОЗДАНИИ (§393 A3). После создания не правится.
  final String tag;

  /// Отображаемое имя ("Моя Германия") — единственное, что юзер вводит как «имя».
  final String label;

  /// Вкл/выкл (заменяет enabled_groups[]). vpn-1 всегда true инвариантом.
  final bool enabled;

  /// Галка: добавить `direct-out` опцией в селектор Направления.
  final bool includeDirect;

  /// §201 — галка: добавить `block` (дроп трафика) опцией в селектор Направления.
  final bool includeBlock;

  /// Пока сервер не выбран, а включены и direct, и block, Направление стоит на
  /// block, а не на direct (issue #275). Ставится при СОЗДАНИИ (решение
  /// владельца 29.12.2026: «только для новых создаваемых направлений»);
  /// у прежних, шаблонных и пришедших из старой копии — нет.
  final bool preferBlock;

  /// Начальный выбор Направления — block (см. [preferBlock]).
  bool get startsBlocked => preferBlock && includeDirect && includeBlock;

  /// §393 A3 — теги ДРУГИХ Направлений, предлагаемых опциями внутри этого
  /// (канон `direction.schema.json:include`, лаунчер —
  /// `Direction.AddOutbounds`). НЕ пересекается с [includeDirect]/
  /// [includeBlock]: те две — служебные опции `direct-out`/`block`, живут
  /// отдельными флагами и в `include` не попадают.
  ///
  /// АНТИЦИКЛ. Разрешены только Направления, стоящие ВЫШЕ по списку: порядок
  /// исключает циклы по построению. Инвариант принуждается в ДВУХ местах,
  /// как у лаунчера:
  ///   • форма не предлагает кандидатов ниже текущего (`tagsAbove` лаунчера,
  ///     `direction_edit_screen`);
  ///   • билдер эмитит в состав только те include-теги, что уже эмитированы
  ///     ВЫШЕ (`_buildDirectionGroups`); ссылка вниз / на несуществующее /
  ///     на выключенное Направление молча не эмитится, но даёт warning.
  ///
  /// Хранение ссылку НЕ санитайзит (лаунчер тоже: reorder только меняет
  /// порядок): пользователь вправе подвинуть Направление обратно и вернуть
  /// смысл ссылке. Деградирует ВЫХЛОП, не данные.
  ///
  /// Парный `<tag>-auto` сюда не попадает — двойник является опцией только
  /// своего Направления (канон схемы + `direction_twins.go`).
  final List<String> include;

  /// regex по ИТОГОВОМУ tag ноды (§048-style, `n.tag.contains`/`RegExp.hasMatch`).
  /// '' → все ноды (текущее поведение).
  final String nodeFilter;

  /// §197 — инверсия node_filter (как `!`-тогл в §048). true → в Направление попадают
  /// ноды, чей tag НЕ матчит [nodeFilter] (исключающий фильтр). Пустой
  /// nodeFilter → инверсия игнорируется (все ноды).
  final bool nodeFilterInvert;

  /// regex; первая matched нода → `options.default`. '' → default не выставляется.
  final String defaultFilter;

  /// selector.interrupt_exist_connections (template = true).
  final bool interruptExistConnections;

  /// urltest-двойник. null → галка ВЫКЛ, `<tag>-auto` не эмитится.
  final DirectionAuto? auto;

  /// §248/§274 — РАЗРЕШЕНИЕ выбирать Направление как detour-мишень для
  /// серверов/папок/подписок (пикер §239). Роль в правилах ортогональна:
  /// Направление с флагом остаётся валидной целью route_final / custom-rule
  /// outbound (§274 снял взаимоисключение ролей §248). Маркер в UI —
  /// префикс ⚙ ([displayLabel]). Единственный инвариант («vpn-1 не
  /// detour») принуждается в [Direction.fromJson] — restore из backup пишет
  /// raw JSON мимо UI/storage/API, только read-time коэрс закрывает все пути.
  final bool isDetour;

  /// §274 — ⚙ живёт в САМОМ label (storage), как ⚙-метка в тегах
  /// detour-серверов §080/§090: [normalizeLabel] в [copyWith]/[fromJson]
  /// переименовывает Направление при смене флага (set → '⚙ <label>', unset →
  /// префикс срезается; ⚙ зарезервирован как маркер — руками его не снять,
  /// нормализация вернёт). Display-сайты берут имя отсюда: это label (или
  /// tag, если label пуст) + страховочный префикс для объектов, созданных
  /// прямым конструктором мимо нормализации. Дедуп гарантирован.
  String get displayLabel {
    final base = label.isNotEmpty ? label : tag;
    if (!isDetour || base.startsWith(kDetourTagPrefix)) return base;
    return '$kDetourTagPrefix$base';
  }

  /// §274 — единая точка «переименования» detour-Направления: label обязан
  /// начинаться с [kDetourTagPrefix] при [isDetour] и НЕ начинаться без
  /// него. Пустой label не трогаем (display-фолбэк на tag — в
  /// [displayLabel]). Зовётся из [copyWith] (редактор, Debug API, storage)
  /// и [fromJson] (restore из backup / ручная правка файла).
  static String normalizeLabel(String label, bool isDetour) {
    if (label.isEmpty) return label;
    final marked = label.startsWith(kDetourTagPrefix);
    if (isDetour && !marked) return '$kDetourTagPrefix$label';
    if (!isDetour && marked) return label.substring(kDetourTagPrefix.length);
    return label;
  }

  /// Производный tag urltest-двойника. В storage НЕ хранится.
  ///
  /// §267 — источник истины формулы = `magic_nodes.auto.tpl` в шаблоне
  /// (`'{parent_tag}-auto'`), эквивалентно `resolveTpl(tpl, tag)`. Значение
  /// здесь захардкожено (дефис!): менять нельзя — сломает матч auto-двойников
  /// (`vpn-1-auto`) в фильтрах/сортировке. Инвариант равенства покрыт тестом.
  String get autoTag => '$tag-auto';

  /// vpn-1 — продуктово-привилегированный: всегда enabled, неудаляемый,
  /// дефолт route_final. Намеренный хардкод (продуктовое решение).
  bool get isRequired => tag == 'vpn-1';

  /// §604 — узлы Направления после [nodeFilter]: регистронезависимо (§301),
  /// пустой или битый regex → все [tags], [nodeFilterInvert] оставляет
  /// НЕ совпавшие (§197). Один фильтр на сборку и счётчик экрана Routing.
  List<String> filterNodeTags(List<String> tags) {
    if (nodeFilter.isEmpty) return tags;
    final re = tryCompileRegex(nodeFilter, caseSensitive: false);
    if (re == null) return tags;
    return tags.where((t) => re.hasMatch(t) != nodeFilterInvert).toList();
  }

  Direction copyWith({
    String? label,
    bool? enabled,
    bool? includeDirect,
    bool? includeBlock,
    bool? preferBlock,
    List<String>? include,
    String? nodeFilter,
    bool? nodeFilterInvert,
    String? defaultFilter,
    bool? interruptExistConnections,
    DirectionAuto? auto,
    bool clearAuto = false,
    bool? isDetour,
  }) =>
      Direction(
        tag: tag, // immutable — не параметр copyWith
        // §274 — смена detour-флага переименовывает Направление (⚙ в label).
        label: normalizeLabel(label ?? this.label, isDetour ?? this.isDetour),
        enabled: enabled ?? this.enabled,
        includeDirect: includeDirect ?? this.includeDirect,
        includeBlock: includeBlock ?? this.includeBlock,
        preferBlock: preferBlock ?? this.preferBlock,
        include: include ?? this.include,
        nodeFilter: nodeFilter ?? this.nodeFilter,
        nodeFilterInvert: nodeFilterInvert ?? this.nodeFilterInvert,
        defaultFilter: defaultFilter ?? this.defaultFilter,
        interruptExistConnections:
            interruptExistConnections ?? this.interruptExistConnections,
        auto: clearAuto ? null : (auto ?? this.auto),
        isDetour: isDetour ?? this.isDetour,
      );

  factory Direction.fromJson(Map<String, dynamic> json) {
    final rawAuto = json['auto'];
    final tag = json['tag'] as String? ?? '';
    // §248/§274 — detour-флаг читается как записан, у главного Направления
    // тоже (решение владельца 13.12.2026: галка «Use as detour» есть и у
    // vpn-1). Коэрция include_block у detour-Направления снята §274 —
    // комбинация легальна.
    final isDetour = json['detour'] as bool? ?? false;
    return Direction(
      tag: tag,
      // §274 — read-time нормализация ⚙-префикса (restore/ручная правка).
      label: normalizeLabel(json['label'] as String? ?? tag, isDetour),
      enabled: json['enabled'] as bool? ?? true,
      includeDirect: json['include_direct'] as bool? ?? false,
      includeBlock: json['include_block'] as bool? ?? false,
      preferBlock: json['prefer_block'] as bool? ?? false,
      // §393 A3 — отсутствие ключа = пустой список (байт-совместимость §221:
      // существующие storage/бэкапы ключа не имеют). Мусор (не-строки,
      // пустые после trim, дубли) отсеиваем на чтении — билдер не должен
      // разгребать вход руками правленного файла / restore из backup.
      include: _parseInclude(json['include']),
      nodeFilter: json['node_filter'] as String? ?? '',
      nodeFilterInvert: json['node_filter_invert'] as bool? ?? false,
      defaultFilter: json['default_filter'] as String? ?? '',
      interruptExistConnections:
          json['interrupt_exist_connections'] as bool? ?? true,
      auto: rawAuto is Map<String, dynamic>
          ? DirectionAuto.fromJson(rawAuto)
          : null,
      isDetour: isDetour,
    );
  }

  Map<String, dynamic> toJson() => {
        'tag': tag,
        'label': label,
        'enabled': enabled,
        'include_direct': includeDirect,
        'include_block': includeBlock,
        if (preferBlock) 'prefer_block': true,
        // §393 A3 — пустой список ключа НЕ пишет: байт-совместимость §221 с
        // существующими storage-файлами и бэкапами (у них ключа нет вовсе,
        // и появление `"include": []` меняло бы diff всем сразу).
        if (include.isNotEmpty) 'include': include,
        'node_filter': nodeFilter,
        'node_filter_invert': nodeFilterInvert,
        'default_filter': defaultFilter,
        'interrupt_exist_connections': interruptExistConnections,
        'auto': auto?.toJson(), // null остаётся null в JSON (галка ВЫКЛ)
        'detour': isDetour, // §248
      };

  /// §267 — seed-Направление из `default_directions[i]` + общего шаблона `direction`
  /// (миграция first-run). `auto` берётся снаружи (нужен доступ к urltest-vars),
  /// здесь — только структурные поля. `include` содержит role-ключи
  /// `magic_nodes` (`direct`/`auto`/`block`) — это роли, НЕ теги. См.
  /// `_migrateDirectionsIfNeeded`.
  static Direction seedFromDefault(
    DefaultDirection dc,
    DirectionTemplate tpl, {
    required bool enabled,
    DirectionAuto? auto,
  }) =>
      Direction(
        tag: dc.tag,
        label: dc.label.isEmpty ? dc.tag : dc.label,
        enabled: enabled,
        includeDirect: tpl.include.contains('direct'),
        includeBlock: tpl.include.contains('block'), // §201 (в дефолте нет → false)
        nodeFilter: '',
        defaultFilter: '', // Решение 6 — старый default не regex, не мигрируем
        interruptExistConnections:
            tpl.options['interrupt_exist_connections'] as bool? ?? true,
        auto: auto,
      );
}
