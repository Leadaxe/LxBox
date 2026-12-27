import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/diagnostics/path_mtu.dart';

/// §725 — поиск Path MTU над поддельным пробником.
class FakeProber implements PathMtuProber {
  FakeProber({
    this.threshold = 1340,
    this.mtu = 1500,
    this.ip = '8.8.8.8',
    this.noNetwork = false,
    this.ifaceLimit,
    this.dropFirstAttemptOf = const {},
  });

  /// Проходит пакет размером не больше порога.
  int threshold;
  final int mtu;
  final String ip;
  final bool noNetwork;

  /// Больше этого — `too_big` (не влезает в интерфейс).
  final int? ifaceLimit;

  /// Размеры, у которых первая попытка теряется.
  final Set<int> dropFirstAttemptOf;

  final sent = <int>[];
  void Function(int size)? onSend;

  @override
  Future<PathMtuNetwork> network() async {
    if (noNetwork) throw const PathMtuNoNetwork();
    return PathMtuNetwork(iface: 'wlan0', transport: 'wifi', mtu: mtu);
  }

  @override
  Future<String> resolve(String host) async => ip;

  @override
  Future<PathMtuProbeReply> probe(String ip, int size,
      {required int timeoutMs, required int seq}) async {
    final first = !sent.contains(size);
    sent.add(size);
    onSend?.call(size);
    final limit = ifaceLimit;
    if (limit != null && size > limit) {
      return const PathMtuProbeReply(PathMtuProbeStatus.tooBig);
    }
    if (first && dropFirstAttemptOf.contains(size)) {
      return const PathMtuProbeReply(PathMtuProbeStatus.timeout);
    }
    return size <= threshold
        ? const PathMtuProbeReply(PathMtuProbeStatus.ok, rttMs: 38)
        : const PathMtuProbeReply(PathMtuProbeStatus.timeout);
  }
}

void main() {
  test('порог 1340 — итог 1340, рекомендации от него', () async {
    final r = await findPathMtu(FakeProber(), '8.8.8.8');
    expect(r.status, PathMtuStatus.ok);
    expect(r.pathMtu, 1340);
    expect(r.wireguardMtu, 1280);
    expect(r.masqueMtu, 1258);
    expect(r.nothingCut, isFalse);
    expect(r.probes.first.size, kPathMtuSmallProbe);
  });

  test('всё проходит — итог равен MTU интерфейса, выше не пробуется',
      () async {
    final p = FakeProber(threshold: 9000, mtu: 1480);
    final r = await findPathMtu(p, '8.8.8.8');
    expect(r.pathMtu, 1480);
    expect(r.nothingCut, isTrue);
    expect(r.atInterfaceLimit, isTrue);
    expect(p.sent, [kPathMtuSmallProbe, 1480]);
  });

  test('MTU интерфейса неизвестен — потолок 1500', () async {
    final r = await findPathMtu(FakeProber(threshold: 9000, mtu: 0), 'x');
    expect(r.pathMtu, 1500);
    expect(r.atInterfaceLimit, isFalse);
    // 1500 − 82 = 1418, но HTTP/3 несёт не больше 1408.
    expect(r.masqueMtu, 1408);
  });

  group('свой предел', () {
    test('9000 на интерфейсе 1500 — упор в интерфейс тремя пробами',
        () async {
      final p = FakeProber(threshold: 9000, mtu: 1500, ifaceLimit: 1500);
      final r = await findPathMtu(p, '8.8.8.8', limit: 9000);
      expect(r.pathMtu, 1500);
      expect(r.nothingCut, isTrue);
      expect(r.atInterfaceLimit, isTrue);
      expect(p.sent, [kPathMtuSmallProbe, 1500, 1501]);
    });

    test('сеть режет ровно на MTU интерфейса — не «ничего не режется»',
        () async {
      final r = await findPathMtu(
          FakeProber(threshold: 1500, mtu: 1500), '8.8.8.8',
          limit: 9000);
      expect(r.pathMtu, 1500);
      expect(r.nothingCut, isFalse);
      expect(r.atInterfaceLimit, isFalse);
    });

    test('система занизила MTU интерфейса — поиск идёт выше', () async {
      final p = FakeProber(threshold: 4000, mtu: 1500, ifaceLimit: 9000);
      final r = await findPathMtu(p, '8.8.8.8', limit: 9000);
      expect(r.pathMtu, 4000);
      expect(r.nothingCut, isFalse);
    });

    test('занижен MTU, упёрлись в настоящий интерфейс', () async {
      final p = FakeProber(threshold: 9000, mtu: 1500, ifaceLimit: 3000);
      final r = await findPathMtu(p, '8.8.8.8', limit: 9000);
      expect(r.pathMtu, 3000);
      expect(r.atInterfaceLimit, isTrue);
    });

    test('предел ниже MTU интерфейса — поиск до предела', () async {
      final p = FakeProber(threshold: 9000, mtu: 1500);
      final r = await findPathMtu(p, '8.8.8.8', limit: 1400);
      expect(r.pathMtu, 1400);
      expect(r.atInterfaceLimit, isFalse);
      expect(p.sent, [kPathMtuSmallProbe, 1400]);
    });

    test('jumbo: интерфейс 9000, сеть режет на 1500', () async {
      final r = await findPathMtu(
          FakeProber(threshold: 1500, mtu: 9000), '8.8.8.8',
          limit: 9000);
      expect(r.pathMtu, 1500);
      expect(r.nothingCut, isFalse);
    });

    test('разбор поля', () {
      expect(parsePathMtuLimit(''), isNull);
      expect(parsePathMtuLimit(' 9000 '), 9000);
      expect(() => parsePathMtuLimit('9001'), throwsFormatException);
      expect(() => parsePathMtuLimit('575'), throwsFormatException);
      expect(() => parsePathMtuLimit('x'), throwsFormatException);
    });
  });

  test('маленький не проходит — unreachable после двух попыток', () async {
    final p = FakeProber(threshold: 10);
    final r = await findPathMtu(p, '8.8.8.8');
    expect(r.status, PathMtuStatus.unreachable);
    expect(r.hasRecommendation, isFalse);
    expect(p.sent, [kPathMtuSmallProbe, kPathMtuSmallProbe]);
  });

  test('потеря одной попытки не ломает результат', () async {
    final p = FakeProber(dropFirstAttemptOf: {kPathMtuSmallProbe, 1038});
    final r = await findPathMtu(p, '8.8.8.8');
    expect(r.status, PathMtuStatus.ok);
    expect(r.pathMtu, 1340);
  });

  test('too_big на потолке — без повтора, поиск ниже', () async {
    final p = FakeProber(threshold: 9000, ifaceLimit: 1400);
    final r = await findPathMtu(p, '8.8.8.8');
    expect(p.sent.where((s) => s == 1500), hasLength(1));
    expect(r.probes[1].status, PathMtuProbeStatus.tooBig);
    expect(r.pathMtu, 1400);
  });

  test('IPv6: пол 1280, ниже пола — below_floor', () async {
    final p = FakeProber(ip: '2001:4860:4860::8888', threshold: 1200);
    final r = await findPathMtu(p, 'dns.google');
    expect(r.status, PathMtuStatus.belowFloor);
    expect(r.pathMtu, kPathMtuSmallProbe);
    expect(p.sent, contains(1280));
    expect(p.sent.where((s) => s < 1280 && s > kPathMtuSmallProbe), isEmpty);
  });

  test('IPv6: рекомендация WireGuard — минус 80', () async {
    final r = await findPathMtu(
        FakeProber(ip: '2001:db8::1', threshold: 1400), 'h');
    expect(r.pathMtu, 1400);
    expect(r.wireguardMtu, 1320);
    expect(r.masqueMtu, 1298);
  });

  test('нет сети — no_network', () async {
    final r = await findPathMtu(FakeProber(noNetwork: true), '8.8.8.8');
    expect(r.status, PathMtuStatus.noNetwork);
  });

  test('отмена между пробами', () async {
    final cancel = PathMtuCancel();
    final p = FakeProber();
    p.onSend = (size) {
      if (size == 1500) cancel.cancel();
    };
    final seen = <PathMtuProbe>[];
    final r = await findPathMtu(p, '8.8.8.8',
        cancel: cancel, onProbe: seen.add);
    expect(r.status, PathMtuStatus.cancelled);
    expect(p.sent.last, 1500);
    expect(seen.map((e) => e.size), [kPathMtuSmallProbe]);
  });

  test('порт в цели отбрасывается', () async {
    expect(pathMtuHost(' example.com:443 '), 'example.com');
    expect(pathMtuHost('1.2.3.4:51820'), '1.2.3.4');
    expect(pathMtuHost('[2001:db8::1]:443'), '2001:db8::1');
    expect(pathMtuHost('[2001:db8::1]'), '2001:db8::1');
    expect(pathMtuHost('2001:db8::1'), '2001:db8::1');
    expect(pathMtuHost('example.com'), 'example.com');
    final r = await findPathMtu(FakeProber(), '8.8.8.8:53');
    expect(r.target, '8.8.8.8');
    expect(r.status, PathMtuStatus.ok);
  });

  test('JSON для Debug API', () async {
    final r = await findPathMtu(FakeProber(), '8.8.8.8');
    final j = r.toJson(vpnRunning: true);
    expect(j['status'], 'ok');
    expect(j['path_mtu'], 1340);
    expect(j['iface'], 'wlan0');
    expect(j['vpn_running'], true);
    expect(j['recommend'], {'wireguard': 1280, 'masque': 1258});
    expect((j['probes'] as List).first, {
      'size': kPathMtuSmallProbe,
      'status': 'ok',
      'rtt_ms': 38,
    });
  });
}
