/// §774 — STUN-проверка ядром через исходящий (метод ядра `StartSTUNTest`,
/// libbox `CommandClient.startSTUNTest`): внешний адрес, задержка, тип NAT.
///
/// Значения NAT — `common/stun` ядра: 0 — неизвестно; mapping 2..4 и
/// filtering 1..3 — endpoint-independent, address-dependent,
/// address-and-port-dependent.
library;

import 'connection_test.dart';
import 'diagnostics_history.dart';

/// Фазы проверки ядра (`common/stun.Phase`).
enum StunPhase { binding, mapping, filtering, done }

/// Тип NAT в одной из двух осей — по смыслу, без чисел ядра.
enum NatKind { unknown, endpointIndependent, addressDependent, addressAndPortDependent }

NatKind natMappingKind(int v) => switch (v) {
      2 => NatKind.endpointIndependent,
      3 => NatKind.addressDependent,
      4 => NatKind.addressAndPortDependent,
      _ => NatKind.unknown,
    };

NatKind natFilteringKind(int v) => switch (v) {
      1 => NatKind.endpointIndependent,
      2 => NatKind.addressDependent,
      3 => NatKind.addressAndPortDependent,
      _ => NatKind.unknown,
    };

/// Промежуточное событие (`lxbox/cc/stun_test`).
class StunProgress {
  const StunProgress({
    required this.phase,
    this.externalAddr = '',
    this.latencyMs = 0,
    this.mapping = NatKind.unknown,
  });

  factory StunProgress.fromMap(Map<String, dynamic> m) => StunProgress(
        phase: _phase((m['phase'] as num?)?.toInt() ?? 0),
        externalAddr: (m['external_addr'] as String?) ?? '',
        latencyMs: (m['latency_ms'] as num?)?.toInt() ?? 0,
        mapping: natMappingKind((m['nat_mapping'] as num?)?.toInt() ?? 0),
      );

  final StunPhase phase;
  final String externalAddr;
  final int latencyMs;

  /// §774 — mapping, уже определённый ядром (приходит после фазы mapping).
  final NatKind mapping;

  static StunPhase _phase(int v) =>
      v >= 0 && v < StunPhase.values.length ? StunPhase.values[v] : StunPhase.binding;
}

/// Итог проверки или причина, по которой её нет ([error] не пуст).
class StunResult {
  const StunResult({
    this.externalAddr = '',
    this.latencyMs = 0,
    this.mapping = NatKind.unknown,
    this.filtering = NatKind.unknown,
    this.natTypeSupported = false,
    this.error = '',
    this.cancelled = false,
    this.routed = false,
    this.rootCause = 0,
    this.stagesTruncated = false,
    this.partial = false,
    this.timedOut = false,
  });

  factory StunResult.fromMap(Map<String, dynamic> m) => StunResult(
        externalAddr: (m['external_addr'] as String?) ?? '',
        latencyMs: (m['latency_ms'] as num?)?.toInt() ?? 0,
        mapping: natMappingKind((m['nat_mapping'] as num?)?.toInt() ?? 0),
        filtering: natFilteringKind((m['nat_filtering'] as num?)?.toInt() ?? 0),
        natTypeSupported: m['nat_type_supported'] == true,
        error: (m['error'] as String?) ?? '',
        cancelled: m['cancelled'] == true,
        routed: m['routed'] == true,
        rootCause: (m['root_cause'] as num?)?.toInt() ?? 0,
        stagesTruncated: m['stages_truncated'] == true,
        partial: m['partial'] == true,
        timedOut: m['timeout'] == true,
      );

  final String externalAddr;
  final int latencyMs;
  final NatKind mapping;
  final NatKind filtering;
  final bool natTypeSupported;
  final String error;

  /// Проверку отменили (уход с экрана, новый запуск) — не ошибка для показа.
  final bool cancelled;

  /// Проверка шла по правилам маршрутизации (пустой тег, ядро lx.42+).
  final bool routed;

  /// id этапа, на котором оборвался путь; 0 — путь пройден (ядро lx.42+).
  final int rootCause;

  /// Этапов больше предела ядра: список неполный.
  final bool stagesTruncated;

  /// §774 — бюджет вышел, итог из уже полученного: фильтрация не успела
  /// ([filtering] неизвестна), mapping — если ядро успело его прислать.
  final bool partial;

  /// Бюджет вышел, а ядро не прислало ничего ([error] = `timeout`).
  final bool timedOut;

  /// §774 — сервер не ответил на первый запрос: бюджет клиента вышел без
  /// единого ответа или ядро вернуло ошибку binding по таймауту чтения (lx.43
  /// с потолком RTO отдаёт её само, за ~5 с).
  bool get noAnswer {
    if (timedOut) return true;
    final e = error.toLowerCase();
    return e.contains('binding request') &&
        (e.contains('timeout') || e.contains('read stun response'));
  }

  bool get ok => error.isEmpty;
}

/// Вердикт для звонков и игр (P2P по UDP) — как у лаунчера.
enum NatVerdict { open, restricted, symmetric, unknown }

NatVerdict natVerdict(NatKind mapping, NatKind filtering) {
  if (mapping == NatKind.endpointIndependent) {
    return filtering == NatKind.endpointIndependent
        ? NatVerdict.open
        : NatVerdict.restricted;
  }
  if (mapping == NatKind.addressDependent ||
      mapping == NatKind.addressAndPortDependent) {
    return NatVerdict.symmetric;
  }
  return NatVerdict.unknown;
}

/// Адрес STUN-сервера `host:port` (IPv6 — в скобках), порт 1–65535.
bool validStunServer(String raw) {
  final s = raw.trim();
  if (s.isEmpty || s.contains(' ') || s.contains('/')) return false;
  final String host;
  final String port;
  if (s.startsWith('[')) {
    final end = s.indexOf(']');
    if (end < 2 || end + 1 >= s.length || s[end + 1] != ':') return false;
    host = s.substring(1, end);
    port = s.substring(end + 2);
  } else {
    final i = s.lastIndexOf(':');
    if (i <= 0 || s.indexOf(':') != i) return false;
    host = s.substring(0, i);
    port = s.substring(i + 1);
  }
  final p = int.tryParse(port);
  return host.isNotEmpty && p != null && p >= 1 && p <= 65535;
}

/// Сервер по умолчанию — как у лаунчера (`constants.DefaultSTUNServer`).
const kDefaultStunServer = 'stun.l.google.com:19302';

/// Бюджет проверки: три фазы (binding, mapping, filtering), как у лаунчера.
const kStunTestTimeout = Duration(seconds: 30);

/// §774 — недавние адреса STUN: новые сверху, без повторов, до выхода из
/// приложения. Общие для острова узла и вкладки Diagnostics.
class StunRecentServers {
  StunRecentServers._();
  static final instance = StunRecentServers._();

  /// Предел списка — как у лаунчера (`diagnosticsRecentMax`).
  static const max = 10;

  final List<String> _items = [];

  List<String> get items => List.unmodifiable(_items);

  void remember(String server) {
    final s = server.trim();
    if (s.isEmpty) return;
    _items
      ..remove(s)
      ..insert(0, s);
    if (_items.length > max) _items.removeRange(max, _items.length);
  }
}

/// §778 — запись истории вкладки STUN: параметры прогона и его итог.
class StunCheckRecord {
  const StunCheckRecord({
    required this.server,
    required this.through,
    required this.result,
    required this.error,
    required this.at,
    this.trace,
  });

  final String server;

  /// Тег исходящего; '' — по правилам маршрутизации.
  final String through;

  /// Итог; при ошибке — `null`, текст в [error].
  final StunResult? result;
  final String error;
  final DateTime at;

  /// Этапы маршрута (проверка по правилам) — показываются из истории.
  final ConnectionTestTrace? trace;
}

/// §778 — история вкладки STUN (только память процесса).
final stunCheckHistory = DiagnosticsHistory<StunCheckRecord>();
