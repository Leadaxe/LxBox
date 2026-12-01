part of '../cc_channel.dart';

/// §4.6 — результат `urlTestOutbound`. Источник истины провала — `error`.
class CcDelayResult {
  const CcDelayResult({required this.delay, required this.error});

  final int delay;
  final String error;

  bool get ok => error.isEmpty;

  /// Маппинг в UI-контракт `lastDelay` (§4.6): ok → delay (вкл. 0мс); fail → -1.
  int get lastDelayValue => ok ? delay : -1;

  factory CcDelayResult.fromMap(Map<String, dynamic> m) => CcDelayResult(
    delay: _int(m['delay']),
    error: m['error']?.toString() ?? '',
  );
}

/// §669 — ответ probe-сессии на вызов с чужим/устаревшим runId: прогон вытеснен
/// новым (`ProbeSession.STALE_RUN` на Kotlin-стороне, сверка дословная).
const kProbeStaleRun = 'stale run';

/// §669 — результат `probeStart`: [error] '' при успехе, иначе текст ошибки;
/// [runId] — владелец поднятой сессии (0 при ошибке). Его несут
/// `probeUrlTest`/`probeGetUrl`/`probeCancel`/`probeStop`.
class CcProbeStart {
  const CcProbeStart({required this.error, required this.runId});

  final String error;
  final int runId;

  bool get ok => error.isEmpty;

  factory CcProbeStart.fromMap(Map<String, dynamic> m) => CcProbeStart(
    error: m['error']?.toString() ?? '',
    runId: _int(m['runId']),
  );
}

/// §392 — результат диагностического GET через узел (kernel SPEC 058).
///
/// ИНВАРИАНТ: `error` — единственный признак несостоявшегося обмена (тег не
/// найден, dial/TLS, таймаут). **Не-2xx статус ошибкой НЕ является**: 403 от
/// Cloudflare или 429 от гео-сервиса — ровно те данные, ради которых проба и
/// существует, они приезжают с `error == ''` и заполненным телом.
///
/// [remoteAddr] — адрес, куда цель отрезолвилась ИЗНУТРИ туннеля, а НЕ exit-IP
/// узла: exit-IP несёт тело ответа (строка `ip=` у cdn-cgi/trace).
///
/// [elapsedMs] — время всего обмена вместе с чтением тела; это не замер
/// задержки, и в историю urltest ядро его не пишет.
class CcGetUrlResult {
  const CcGetUrlResult({
    required this.status,
    required this.content,
    required this.truncated,
    required this.contentType,
    required this.remoteAddr,
    required this.elapsedMs,
    required this.error,
    this.headers,
    this.headersTruncated = false,
    this.redirects = const [],
  });

  final int status;
  final String content;
  final bool truncated;
  final String contentType;
  final String remoteAddr;
  final int elapsedMs;
  final String error;

  /// Заголовки итогового ответа (ядро SPEC 058 §2.4): имена отсортированы,
  /// повторы одного имени (Set-Cookie) — отдельными парами. `null` — нативная
  /// сторона их не передала.
  final List<(String, String)>? headers;

  /// Часть заголовков отброшена общим лимитом ядра 16 KiB.
  final bool headersTruncated;

  /// Пройденные редиректы по порядку, до итогового ответа.
  final List<CcRedirectHop> redirects;

  /// Обмен состоялся (ответ получен, любым статусом).
  bool get ok => error.isEmpty;

  factory CcGetUrlResult.fromMap(Map<String, dynamic> m) => CcGetUrlResult(
    status: _int(m['status']),
    content: m['content']?.toString() ?? '',
    truncated: m['truncated'] == true,
    contentType: m['contentType']?.toString() ?? '',
    remoteAddr: m['remoteAddr']?.toString() ?? '',
    elapsedMs: _int(m['elapsedMs']),
    error: m['error']?.toString() ?? '',
    headers: m['headers'] is List ? ccHeaderPairs(m['headers']) : null,
    headersTruncated: m['headersTruncated'] == true,
    redirects: [
      if (m['redirects'] is List)
        for (final e in m['redirects'] as List)
          if (e is Map) CcRedirectHop.fromMap(Map<String, dynamic>.from(e)),
    ],
  );
}

/// Один пройденный редирект (ядро SPEC 058): запрошенный адрес, 3xx, куда
/// отправил, адрес соединения и заголовки этого шага (их ядро отбрасывает
/// первыми, когда кончается лимит; статус и Location остаются).
class CcRedirectHop {
  const CcRedirectHop({
    required this.link,
    required this.status,
    required this.location,
    this.remoteAddr = '',
    this.headers = const [],
  });

  final String link;
  final int status;
  final String location;
  final String remoteAddr;
  final List<(String, String)> headers;

  factory CcRedirectHop.fromMap(Map<String, dynamic> m) => CcRedirectHop(
    link: m['link']?.toString() ?? '',
    status: _int(m['status']),
    location: m['location']?.toString() ?? '',
    remoteAddr: m['remoteAddr']?.toString() ?? '',
    headers: ccHeaderPairs(m['headers']),
  );
}

/// Заголовки с нативной стороны: список пар `[name, value]`.
List<(String, String)> ccHeaderPairs(Object? raw) => [
  if (raw is List)
    for (final e in raw)
      if (e is List && e.length == 2) ('${e[0]}', '${e[1]}'),
];

/// §208 (SPEC 019 V2) — один слот пула round_robin-группы (`getPool`). Слоты
/// фиксированы по `slot`; нода в слоте может меняться (дотест). `delay`==0 →
/// мёртвая / не измерена (живая всегда ≥1 — ядро клампит на чтении).
///
/// §759 (ядро SPEC 138 §3.9) — состояние самовосстановления узла в слоте:
/// [quarantined], [connections], [confirmedFailures]. У узла в карантине
/// `delay` НЕ нулевой (история пробы не стирается), поэтому карантин —
/// отдельный признак, а не «мёртвый слот». От ядра без этих полей и вне
/// round_robin все три нулевые.
class CcPoolSlot {
  const CcPoolSlot({
    required this.slot,
    required this.tag,
    required this.delay,
    this.quarantined = false,
    this.connections = 0,
    this.confirmedFailures = 0,
  });

  final int slot;
  final String tag;
  final int delay; // мс, 0 = мёртвая/не измерена

  /// §759 — узел выведен из ротации до следующего прогона / смены сети.
  final bool quarantined;

  /// §759 — счётчики слота с момента, как узел его занял (ядро делит оба
  /// пополам на 256 соединениях — это доля, а не итог за всё время).
  final int connections;
  final int confirmedFailures;

  /// true → нода в слоте жива (есть замер). false → мёртвая/не измерена.
  /// Карантин сюда не входит: см. [quarantined].
  bool get alive => delay > 0;

  factory CcPoolSlot.fromMap(Map<String, dynamic> m) => CcPoolSlot(
    slot: _int(m['slot']),
    tag: m['tag']?.toString() ?? '',
    delay: _int(m['delay']),
    quarantined: m['quarantined'] == true,
    connections: _int(m['connections']),
    confirmedFailures: _int(m['confirmedFailures']),
  );
}

/// §759 (ядро SPEC 138 §3.9) — пул round_robin-группы вместе с состоянием
/// самовосстановления группы (`GetPoolState`). От ядра без этих полей и вне
/// round_robin всё, кроме [slots], нулевое — [hasSelfHealState] == false.
class CcPoolState {
  const CcPoolState({
    this.slots = const [],
    this.shiftedKeys = 0,
    this.markedKeys = 0,
    this.frozen = false,
    this.frozenSeconds = 0,
  });

  final List<CcPoolSlot> slots;

  /// Ключи закрепления, сдвинутые со своего слота.
  final int shiftedKeys;

  /// Ключи с пометкой «проблема в адресе».
  final int markedKeys;

  /// Самовосстановление заморожено: 15 с после пробуждения, смены сети или
  /// скачка часов (ядро ничего не выводит, повтор через другой слот работает).
  final bool frozen;

  /// Остаток заморозки, с, округлён вверх (ядро lx.37-rc.1: при [frozen] ≥ 1).
  final int frozenSeconds;

  /// Есть что показать в шапке пула.
  bool get hasSelfHealState => shiftedKeys > 0 || markedKeys > 0 || frozen;

  /// Разбор ответа канала. Две формы: список слотов (нативная часть на ядре
  /// без `GetPoolState`) и карта `{slots, shiftedKeys, markedKeys, frozen,
  /// frozenSeconds}`.
  factory CcPoolState.fromWire(Object? wire) {
    if (wire is List) {
      return CcPoolState(slots: _slots(wire));
    }
    if (wire is Map) {
      final rawSlots = wire['slots'];
      return CcPoolState(
        slots: rawSlots is List ? _slots(rawSlots) : const [],
        shiftedKeys: _int(wire['shiftedKeys']),
        markedKeys: _int(wire['markedKeys']),
        frozen: wire['frozen'] == true,
        frozenSeconds: _int(wire['frozenSeconds']),
      );
    }
    return const CcPoolState();
  }

  static List<CcPoolSlot> _slots(List<dynamic> raw) =>
      [for (final m in raw) CcPoolSlot.fromMap(CcChannel._asMap(m))];
}

/// §312 — член DNS-группы из `getDNSGroups` (kernel SPEC 035, схема v3).
class CcDnsGroupMember {
  const CcDnsGroupMember({
    required this.tag,
    required this.serverType,
    required this.clean,
    required this.liveErrors,
    required this.lastErrorAgeMs,
    required this.liveWins,
    required this.current,
    required this.lastRttMs,
  });

  final String tag;
  final String serverType;
  final bool clean; // ноль живых ошибок
  final int liveErrors;
  final int lastErrorAgeMs; // возраст последней живой ошибки; -1 = нет
  final int liveWins; // только fastest
  final bool current; // текущая цель группы
  final int lastRttMs; // последняя успешная проба; 0 = не мерялся

  factory CcDnsGroupMember.fromMap(Map<String, dynamic> m) => CcDnsGroupMember(
    tag: m['tag']?.toString() ?? '',
    serverType: m['serverType']?.toString() ?? '',
    clean: m['clean'] == true,
    liveErrors: _int(m['liveErrors']),
    lastErrorAgeMs: _int(m['lastErrorAgeMs'], fallback: -1),
    liveWins: _int(m['liveWins']),
    current: m['current'] == true,
    lastRttMs: _int(m['lastRttMs']),
  );
}

/// §312 — снапшот состояния DNS-группы из `getDNSGroups` (kernel SPEC 035).
class CcDnsGroup {
  const CcDnsGroup({
    required this.tag,
    required this.mode,
    required this.current,
    required this.members,
  });

  final String tag;
  final String mode; // stable | fastest | parallel
  final String current; // '' = ещё не выбиралась / parallel
  final List<CcDnsGroupMember> members;

  factory CcDnsGroup.fromMap(Map<String, dynamic> m) => CcDnsGroup(
    tag: m['tag']?.toString() ?? '',
    mode: m['mode']?.toString() ?? '',
    current: m['current']?.toString() ?? '',
    members: [
      for (final e in (m['members'] as List<dynamic>? ?? const []))
        if (e is Map) CcDnsGroupMember.fromMap(CcChannel._asMap(e)),
    ],
  );
}

/// §4.7 — правило из `getRules` (route+DNS).
///
/// §771 (ядро SPEC 167) — [index]: позиция в своём списке работающего конфига
/// (`route.rules` / `dns.rules`), у записи финала — длина списка;
/// [matchCount] — срабатываний с последнего старта ядра (нули тоже).
/// [isFinal] — запись финала в конце каждого списка. Старое ядро отдаёт нули и
/// финала не отдаёт.
class CcRule {
  const CcRule({
    required this.type,
    required this.payload,
    required this.action,
    required this.isDNS,
    this.index = 0,
    this.matchCount = 0,
    this.upload = 0,
    this.download = 0,
  });

  final String type;
  final String payload;
  final String action;
  final bool isDNS;
  final int index;
  final int matchCount;
  final int upload;
  final int download;

  bool get isFinal => type == 'final';

  /// Глагол действия: `route(proxy)` → `route`, `reject(drop)` → `reject`.
  String get verb {
    final i = action.indexOf('(');
    return i < 0 ? action : action.substring(0, i);
  }

  factory CcRule.fromMap(Map<String, dynamic> m) => CcRule(
    type: m['type']?.toString() ?? '',
    payload: m['payload']?.toString() ?? '',
    action: m['action']?.toString() ?? '',
    isDNS: m['isDNS'] == true,
    index: _int(m['index']),
    matchCount: _int(m['matchCount']),
    upload: _int(m['upload']),
    download: _int(m['download']),
  );
}

int _int(Object? v, {int fallback = 0}) =>
    v is int ? v : (v is num ? v.toInt() : fallback);
