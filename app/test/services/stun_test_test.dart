import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/diagnostics/diagnostic_check.dart';
import 'package:lxbox/services/diagnostics/stun_test.dart';

/// §774 — готовые цели диагностики из ассета и разбор STUN-проверки.
void main() {
  group('diagnostics_targets.json', () {
    final raw = File(DiagnosticTargets.assetPath).readAsStringSync();

    test('формат лаунчера: url_checks {label,url,headers?}, stun_servers {label,address}', () {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      for (final e in m['url_checks'] as List) {
        expect((e as Map).keys.toSet().difference({'headers'}), {'label', 'url'});
      }
      for (final e in m['stun_servers'] as List) {
        expect((e as Map).keys.toSet(), {'label', 'address'});
      }
    });

    test('оба списка непусты, адреса разбираются', () {
      final t = DiagnosticTargets.parse(raw);
      expect(t.urlChecks, isNotEmpty);
      expect(t.stunServers, isNotEmpty);
      for (final c in t.urlChecks) {
        final u = Uri.parse(c.value);
        expect(u.scheme, anyOf('http', 'https'), reason: c.value);
        expect(u.host, isNotEmpty, reason: c.value);
      }
      for (final s in t.stunServers) {
        expect(validStunServer(s.value), isTrue, reason: s.value);
      }
    });

    test('блок Check до чтения файла открывается на первом url_checks', () {
      expect(DiagnosticTargets.parse(raw).urlChecks.first.value, kDefaultUrlCheck);
    });

    test('headers записи url_checks: по имени, только у готового адреса', () {
      final t = DiagnosticTargets.parse('''{
        "url_checks": [
          {"label": "A", "url": "https://a/", "headers": {"Origin": "https://o", "Accept": "x"}},
          {"label": "B", "url": "https://b/"}
        ],
        "stun_servers": [{"label": "S", "address": "s:1"}]
      }''');
      expect(t.urlChecks[0].headers, [
        ['Accept', 'x'],
        ['Origin', 'https://o'],
      ]);
      expect(t.urlChecks[1].headers, isEmpty);
    });

    test('Яндекс шлёт Origin', () {
      final y = DiagnosticTargets.parse(raw)
          .urlChecks
          .firstWhere((c) => c.value.contains('yandex.net'));
      expect(y.headers, [
        ['Origin', 'https://yandex.ru'],
      ]);
    });

    test('поле Headers: «Имя: значение», пустые строки пропускаются', () {
      expect(parseRequestHeaders(''), isEmpty);
      expect(parseRequestHeaders('Origin: https://yandex.ru\n\n  X-A :b:c  '), [
        ['Origin', 'https://yandex.ru'],
        ['X-A', 'b:c'],
      ]);
      expect(parseRequestHeaders('no colon'), isNull);
      expect(parseRequestHeaders(': value'), isNull);
      expect(
          formatRequestHeaders([
            ['A', '1'],
            ['B', '2'],
          ]),
          'A: 1\nB: 2');
    });

    test('пустой список — ошибка, а не молчаливый пустой список', () {
      expect(
        () => DiagnosticTargets.parse('{"url_checks": [], "stun_servers": []}'),
        throwsFormatException,
      );
    });
  });

  test('проверка адреса host:port', () {
    for (final ok in [
      'stun.l.google.com:19302',
      '1.2.3.4:3478',
      '[2001:db8::1]:3478',
    ]) {
      expect(validStunServer(ok), isTrue, reason: ok);
    }
    for (final bad in [
      '',
      'abc',
      'host:0',
      'host:70000',
      ':3478',
      '2001:db8::1:3478',
      'stun://host:3478',
      'a b:1',
    ]) {
      expect(validStunServer(bad), isFalse, reason: bad);
    }
  });

  test('числа NAT ядра → смысл и вердикт, как у лаунчера', () {
    final r = StunResult.fromMap({
      'external_addr': '203.0.113.7:41822',
      'latency_ms': 84,
      'nat_mapping': 2,
      'nat_filtering': 3,
      'nat_type_supported': true,
    });
    expect(r.ok, isTrue);
    expect(r.mapping, NatKind.endpointIndependent);
    expect(r.filtering, NatKind.addressAndPortDependent);
    expect(natVerdict(r.mapping, r.filtering), NatVerdict.restricted);
    expect(natVerdict(NatKind.endpointIndependent, NatKind.endpointIndependent),
        NatVerdict.open);
    expect(natVerdict(natMappingKind(4), natFilteringKind(1)), NatVerdict.symmetric);
    expect(natVerdict(natMappingKind(0), natFilteringKind(0)), NatVerdict.unknown);
  });

  test('§774 — «нет ответа»: таймаут клиента и таймаут binding ядра', () {
    expect(StunResult.fromMap({'error': 'timeout', 'timeout': true}).noAnswer, isTrue);
    expect(
        StunResult.fromMap({
          'error': 'binding request: read STUN response: read udp 1.2.3.4:5: i/o timeout'
        }).noAnswer,
        isTrue);
    expect(StunResult.fromMap({'error': 'resolve STUN server: no such host'}).noAnswer,
        isFalse);
    expect(StunResult.fromMap({'error': 'stun test recv: EOF'}).noAnswer, isFalse);
  });

  test('ошибка и отмена', () {
    expect(StunResult.fromMap({'error': 'timeout'}).ok, isFalse);
    final c = StunResult.fromMap({'error': 'cancelled', 'cancelled': true});
    expect(c.cancelled, isTrue);
  });

  test('недавние адреса: новые сверху, без повторов, не больше 10', () {
    final r = StunRecentServers.instance;
    for (var i = 0; i < 12; i++) {
      r.remember('h$i:1');
    }
    r.remember('h5:1');
    expect(r.items.first, 'h5:1');
    expect(r.items.length, StunRecentServers.max);
    expect(r.items.where((e) => e == 'h5:1').length, 1);
  });

  test('итог проверки по правилам: routed, root_cause, ошибка без полей STUN', () {
    final ok = StunResult.fromMap({
      'external_addr': '203.0.113.5:4000',
      'routed': true,
      'root_cause': 0,
    });
    expect(ok.ok, isTrue);
    expect(ok.routed, isTrue);
    expect(ok.rootCause, 0);
    final fail = StunResult.fromMap({
      'error': 'dial: connection refused',
      'routed': true,
      'root_cause': 7,
      'stages_truncated': true,
    });
    expect(fail.ok, isFalse);
    expect(fail.rootCause, 7);
    expect(fail.stagesTruncated, isTrue);
    expect(fail.externalAddr, isEmpty);
  });
}
