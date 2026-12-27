import 'dart:math';

import 'package:flutter/services.dart';

import '../../vpn/platform_channels.dart';

/// §725 — замер Path MTU: наибольший IP-пакет, который доходит до цели без
/// фрагментации, мимо туннеля и без ядра.
///
/// Здесь — поиск (бинарный, с повторами и отменой) над пробником
/// [PathMtuProber]; одна проба — нативный примитив `PathMtuProbe.kt`
/// (ICMP-сокет на физической сети с запретом фрагментации). Пробник — интерфейс,
/// чтобы поиск тестировался без устройства.

/// Физическая сеть, по которой идут пробы.
class PathMtuNetwork {
  const PathMtuNetwork({
    required this.iface,
    required this.transport,
    required this.mtu,
  });

  /// Имя интерфейса (`wlan0`, `rmnet_data0`); пусто — система не сказала.
  final String iface;

  /// `wifi` | `cellular` | `ethernet` | `other`.
  final String transport;

  /// MTU интерфейса; `0` — неизвестен.
  final int mtu;
}

enum PathMtuProbeStatus { ok, timeout, tooBig, error }

/// Ответ одной пробы.
class PathMtuProbeReply {
  const PathMtuProbeReply(this.status, {this.rttMs = 0, this.error = ''});

  final PathMtuProbeStatus status;
  final int rttMs;
  final String error;
}

/// Нет физической сети (канал вернул `no_network`).
class PathMtuNoNetwork implements Exception {
  const PathMtuNoNetwork();
}

abstract class PathMtuProber {
  /// Бросает [PathMtuNoNetwork], если физической сети нет.
  Future<PathMtuNetwork> network();

  /// IP цели через DNS физической сети (мимо туннеля); литерал — как есть.
  Future<String> resolve(String host);

  Future<PathMtuProbeReply> probe(
    String ip,
    int size, {
    required int timeoutMs,
    required int seq,
  });
}

/// Пробник через нативный канал.
class ChannelPathMtuProber implements PathMtuProber {
  const ChannelPathMtuProber();

  static const _channel = MethodChannel(PlatformChannels.pathMtu);

  @override
  Future<PathMtuNetwork> network() async {
    try {
      final m = await _channel.invokeMapMethod<String, Object?>('network');
      return PathMtuNetwork(
        iface: m?['iface'] as String? ?? '',
        transport: m?['transport'] as String? ?? 'other',
        mtu: (m?['mtu'] as num?)?.toInt() ?? 0,
      );
    } on PlatformException catch (e) {
      if (e.code == 'no_network') throw const PathMtuNoNetwork();
      rethrow;
    }
  }

  @override
  Future<String> resolve(String host) async {
    try {
      final ip = await _channel.invokeMethod<String>('resolve', {'host': host});
      if (ip == null || ip.isEmpty) throw StateError('no address for $host');
      return ip;
    } on PlatformException catch (e) {
      if (e.code == 'no_network') throw const PathMtuNoNetwork();
      throw StateError(e.message ?? e.code);
    }
  }

  @override
  Future<PathMtuProbeReply> probe(
    String ip,
    int size, {
    required int timeoutMs,
    required int seq,
  }) async {
    try {
      final m = await _channel.invokeMapMethod<String, Object?>('probe', {
        'ip': ip,
        'size': size,
        'timeoutMs': timeoutMs,
        'seq': seq,
      });
      return PathMtuProbeReply(
        switch (m?['status']) {
          'ok' => PathMtuProbeStatus.ok,
          'timeout' => PathMtuProbeStatus.timeout,
          'too_big' => PathMtuProbeStatus.tooBig,
          _ => PathMtuProbeStatus.error,
        },
        rttMs: (m?['rtt_ms'] as num?)?.toInt() ?? 0,
        error: m?['error'] as String? ?? '',
      );
    } on PlatformException catch (e) {
      if (e.code == 'no_network') throw const PathMtuNoNetwork();
      return PathMtuProbeReply(PathMtuProbeStatus.error,
          error: e.message ?? e.code);
    }
  }
}

/// Итог пробы одного размера (после повторов).
class PathMtuProbe {
  const PathMtuProbe(this.size, this.status, {this.rttMs = 0});

  /// Размер IP-пакета целиком.
  final int size;
  final PathMtuProbeStatus status;
  final int rttMs;

  bool get passed => status == PathMtuProbeStatus.ok;
}

enum PathMtuStatus { ok, unreachable, noNetwork, belowFloor, cancelled, error }

/// Имена статусов в Debug API.
const Map<PathMtuStatus, String> kPathMtuStatusNames = {
  PathMtuStatus.ok: 'ok',
  PathMtuStatus.unreachable: 'unreachable',
  PathMtuStatus.noNetwork: 'no_network',
  PathMtuStatus.belowFloor: 'below_floor',
  PathMtuStatus.cancelled: 'cancelled',
  PathMtuStatus.error: 'error',
};

const Map<PathMtuProbeStatus, String> kPathMtuProbeStatusNames = {
  PathMtuProbeStatus.ok: 'ok',
  PathMtuProbeStatus.timeout: 'timeout',
  PathMtuProbeStatus.tooBig: 'too_big',
  PathMtuProbeStatus.error: 'error',
};

class PathMtuResult {
  const PathMtuResult({
    required this.target,
    required this.status,
    this.ip = '',
    this.network,
    this.pathMtu = 0,
    this.probes = const [],
    this.error = '',
  });

  final String target;
  final String ip;
  final PathMtuNetwork? network;
  final PathMtuStatus status;

  /// Наибольший прошедший размер IP-пакета; `0` — ничего не прошло.
  final int pathMtu;
  final List<PathMtuProbe> probes;
  final String error;

  bool get isIpv6 => ip.contains(':');

  /// Ближайшая проба крупнее итога; `null` — крупнее не пробовали.
  PathMtuProbe? get _nextLarger {
    PathMtuProbe? next;
    for (final p in probes) {
      if (p.size > pathMtu && (next == null || p.size < next.size)) next = p;
    }
    return next;
  }

  /// Сеть ничего не срезала: прошёл сам потолок поиска, либо следующий
  /// размер не влез в интерфейс (`too_big`), а не пропал в сети.
  bool get nothingCut {
    if (status != PathMtuStatus.ok) return false;
    final next = _nextLarger;
    return next == null || next.status == PathMtuProbeStatus.tooBig;
  }

  /// Итог упёрся в MTU интерфейса: больший пакет с запретом фрагментации с
  /// устройства не уходит, предел задаёт сеть.
  bool get atInterfaceLimit {
    if (status != PathMtuStatus.ok) return false;
    final next = _nextLarger;
    if (next != null) return next.status == PathMtuProbeStatus.tooBig;
    final mtu = network?.mtu ?? 0;
    return mtu > 0 && pathMtu >= mtu;
  }

  bool get hasRecommendation => status == PathMtuStatus.ok;

  /// MTU узла WireGuard / AWG: внешние IP + UDP + заголовок WG.
  int get wireguardMtu => pathMtu - (isIpv6 ? 80 : 60);

  /// MTU узла MASQUE: внешние IP + UDP (28 / 48) + [kMasqueOverhead], но не
  /// больше [kMasqueHttp3Mtu].
  int get masqueMtu =>
      min(pathMtu - kMasqueOverhead - (isIpv6 ? 48 : 28), kMasqueHttp3Mtu);

  Map<String, Object?> toJson({bool vpnRunning = false}) => {
        'target': target,
        'ip': ip,
        'iface': network?.iface ?? '',
        'transport': network?.transport ?? '',
        'iface_mtu': network?.mtu ?? 0,
        'vpn_running': vpnRunning,
        'path_mtu': pathMtu,
        'status': kPathMtuStatusNames[status],
        if (error.isNotEmpty) 'error': error,
        'recommend': hasRecommendation
            ? {'wireguard': wireguardMtu, 'masque': masqueMtu}
            : null,
        'probes': [
          for (final p in probes)
            {
              'size': p.size,
              'status': kPathMtuProbeStatusNames[p.status],
              'rtt_ms': p.rttMs,
            },
        ],
      };
}

/// Отмена поиска между пробами.
class PathMtuCancel {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() => _cancelled = true;
}

const String kPathMtuDefaultTarget = '8.8.8.8';

/// Известные адреса, отвечающие на ping, — пункты ▾ у поля Target:
/// (подпись, адрес). Названия — имена собственные, не переводятся.
const List<(String, String)> kPathMtuTargets = [
  ('Google · 8.8.8.8', '8.8.8.8'),
  ('Cloudflare · 1.1.1.1', '1.1.1.1'),
  ('Quad9 · 9.9.9.9', '9.9.9.9'),
  ('OpenDNS · 208.67.222.222', '208.67.222.222'),
  ('Yandex · 77.88.8.8', '77.88.8.8'),
  ('Google IPv6 · 2001:4860:4860::8888', '2001:4860:4860::8888'),
  ('Cloudflare IPv6 · 2606:4700:4700::1111', '2606:4700:4700::1111'),
];

/// Хост из введённой цели: у ICMP портов нет, порт молча отбрасывается.
/// `host:443` → `host`, `[2001:db8::1]:443` → `2001:db8::1`; голый IPv6
/// (несколько двоеточий без скобок) остаётся как есть.
String pathMtuHost(String input) {
  final t = input.trim();
  if (t.startsWith('[')) {
    final end = t.indexOf(']');
    return end > 0 ? t.substring(1, end) : t;
  }
  final colon = t.indexOf(':');
  if (colon > 0 && colon == t.lastIndexOf(':')) {
    final port = t.substring(colon + 1);
    if (port.isNotEmpty && int.tryParse(port) != null) {
      return t.substring(0, colon);
    }
  }
  return t;
}

/// Потолок поиска без своего предела, когда система не сообщила MTU
/// интерфейса.
const int kPathMtuFallbackCeiling = 1500;

/// Границы своего предела поиска: от пола IPv4 до jumbo-кадра.
const int kPathMtuLimitMin = 576;
const int kPathMtuLimitMax = 9000;

/// Готовые значения предела — пункты ▾ у поля Upper limit.
const List<int> kPathMtuLimits = [1500, 4000, 9000];

/// Свой предел из поля: пусто — `null` (до MTU интерфейса).
/// Бросает [FormatException] на не-число и число вне границ.
int? parsePathMtuLimit(String input) {
  final t = input.trim();
  if (t.isEmpty) return null;
  final n = int.tryParse(t);
  if (n == null || n < kPathMtuLimitMin || n > kPathMtuLimitMax) {
    throw FormatException('limit', input);
  }
  return n;
}
const int kPathMtuSmallProbe = 84;
const int kPathMtuTimeoutMs = 1000;

/// Надбавка MASQUE внутри UDP: 53 байта по документации Cloudflare (путь 1361
/// = 1280 + 53 + 28) и 1 про запас (решение владельца 28.12.2026).
const int kMasqueOverhead = 54;

/// Больше этого HTTP/3 внутренним пакетом не несёт на любом пути: пакет QUIC
/// не длиннее 1452 байт (`MASQUEHTTP3MTU` ядра, SPEC 196).
const int kMasqueHttp3Mtu = 1408;

/// Поиск Path MTU до [target].
///
/// [limit] — свой потолок поиска (576…9000). Без него потолок — MTU
/// интерфейса, каким его сообщила система. С ним MTU интерфейса — первая
/// большая проба, но не предел: размеры выше пробуются принудительно
/// (сверх настоящего MTU интерфейса ядро отклоняет сразу, `too_big`).
///
/// [onNetwork] — сеть известна (до первой пробы); [onProbe] — каждая
/// завершённая проба по мере прихода.
Future<PathMtuResult> findPathMtu(
  PathMtuProber prober,
  String target, {
  PathMtuCancel? cancel,
  int? limit,
  void Function(PathMtuNetwork network)? onNetwork,
  void Function(PathMtuProbe probe)? onProbe,
}) async {
  target = pathMtuHost(target);
  final probes = <PathMtuProbe>[];
  PathMtuNetwork? net;
  var ip = '';
  var seq = 0;

  PathMtuResult done(PathMtuStatus status, {int pathMtu = 0, String error = ''}) =>
      PathMtuResult(
        target: target,
        ip: ip,
        network: net,
        status: status,
        pathMtu: pathMtu,
        probes: List.unmodifiable(probes),
        error: error,
      );

  try {
    net = await prober.network();
  } on PathMtuNoNetwork {
    return done(PathMtuStatus.noNetwork);
  } catch (e) {
    return done(PathMtuStatus.error, error: '$e');
  }
  onNetwork?.call(net);
  if (cancel?.isCancelled ?? false) return done(PathMtuStatus.cancelled);

  try {
    ip = await prober.resolve(target);
  } on PathMtuNoNetwork {
    return done(PathMtuStatus.noNetwork);
  } catch (e) {
    return done(PathMtuStatus.error, error: '$e');
  }

  final v6 = ip.contains(':');
  final floor = v6 ? 1280 : 576;
  // Потолок: свой предел, иначе MTU интерфейса. Первая большая проба — MTU
  // интерфейса, если он ниже потолка.
  final max = limit ?? (net.mtu > 0 ? net.mtu : kPathMtuFallbackCeiling);
  final hi = net.mtu > 0 && net.mtu < max ? net.mtu : max;

  /// Проба размера: до двух попыток; `too_big` — без повтора.
  Future<PathMtuProbe?> attempt(int size) async {
    PathMtuProbeReply? last;
    for (var i = 0; i < 2; i++) {
      if (cancel?.isCancelled ?? false) return null;
      seq = (seq + 1) & 0xffff;
      last = await prober.probe(ip, size,
          timeoutMs: kPathMtuTimeoutMs, seq: seq);
      if (last.status == PathMtuProbeStatus.ok ||
          last.status == PathMtuProbeStatus.tooBig) {
        break;
      }
    }
    final p = PathMtuProbe(size, last!.status, rttMs: last.rttMs);
    probes.add(p);
    onProbe?.call(p);
    return p;
  }

  try {
    // Достижимость: маленький пакет.
    final small = await attempt(kPathMtuSmallProbe);
    if (small == null) return done(PathMtuStatus.cancelled);
    if (!small.passed) return done(PathMtuStatus.unreachable);
    var lo = kPathMtuSmallProbe;

    final top = await attempt(hi);
    if (top == null) return done(PathMtuStatus.cancelled, pathMtu: lo);
    int bad;
    if (top.passed) {
      if (hi >= max) return done(PathMtuStatus.ok, pathMtu: hi);
      // На байт больше заявленного: не влез в интерфейс — упёрлись в него;
      // пропал — режет сеть; прошёл — система занизила MTU, ищем выше.
      lo = hi;
      final above = await attempt(hi + 1);
      if (above == null) return done(PathMtuStatus.cancelled, pathMtu: lo);
      if (!above.passed) return done(PathMtuStatus.ok, pathMtu: lo);
      lo = hi + 1;
      if (lo >= max) return done(PathMtuStatus.ok, pathMtu: lo);
      final atMax = await attempt(max);
      if (atMax == null) return done(PathMtuStatus.cancelled, pathMtu: lo);
      if (atMax.passed) return done(PathMtuStatus.ok, pathMtu: max);
      bad = max;
    } else {
      bad = hi;
      if (floor >= hi) return done(PathMtuStatus.belowFloor, pathMtu: lo);
      final atFloor = await attempt(floor);
      if (atFloor == null) return done(PathMtuStatus.cancelled, pathMtu: lo);
      if (!atFloor.passed) return done(PathMtuStatus.belowFloor, pathMtu: lo);
      lo = floor;
    }

    while (bad - lo > 1) {
      final mid = (lo + bad) ~/ 2;
      final p = await attempt(mid);
      if (p == null) return done(PathMtuStatus.cancelled, pathMtu: lo);
      if (p.passed) {
        lo = mid;
      } else {
        bad = mid;
      }
    }
    return done(PathMtuStatus.ok, pathMtu: lo);
  } on PathMtuNoNetwork {
    return done(PathMtuStatus.noNetwork);
  }
}
