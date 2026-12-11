// Контракт 1.1.211–1.1.212 (MAPPER_ENGINE §2.2) — распаковщик
// `label_records`: отчёт диагностики, вставленный целиком, даёт узел на
// запись; происхождение узла — напечатанная ссылка, почта и служебные id в
// ней не живут. Корпус `body/adguard/` сверяет состав и отказы; здесь —
// предупреждения записи (их корпусных тел в 1.1.212 нет), имя узла и края.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/node_warning.dart';
import 'package:lxbox/services/parser/body_decoder.dart';
import 'package:lxbox/services/parser/parse_all.dart';

import '../contract_paths.dart';
import 'engine_test_setup.dart';

String _body(String name) {
  final lines =
      File('$kVendorRoot/corpus/body/adguard/$name.body').readAsLinesSync();
  return lines.skipWhile((l) => l.trimLeft().startsWith('#')).join('\n');
}

List<String> _codes(NodeSpec n) => [
      for (final w in n.warnings)
        if (w is RegistryWarning) w.code,
    ];

({List<NodeSpec> nodes, List<NodeWarning> dropped, DecodedBody decoded})
    _parse(String text) {
  final decoded = decode(text);
  final dropped = <NodeWarning>[];
  final nodes = parseAll(decoded, dropped: dropped);
  return (nodes: nodes, dropped: dropped, decoded: decoded);
}

void main() {
  setUpAll(loadEngineSections);
  tearDownAll(unloadEngineSections);

  final basic = _body('report_basic');

  test('отчёт целиком → узел trusttunnel с флагом и городом', () {
    final r = _parse(basic);
    final n = r.nodes.single as UnknownTypeSpec;
    expect(n.type, 'trusttunnel');
    expect(n.label, '🇬🇧 Лондон');
    expect(n.body['server'], '203.0.113.10');
    expect(n.body['server_port'], 443);
    expect(n.body['quic'], isNull);
    expect(r.dropped, isEmpty);
    expect(_codes(n), isNot(contains(startsWith('adguard_'))));
  });

  test('происхождение — ссылка: почты и Application id в ней нет', () {
    for (final name in ['report_basic', 'report_two_in_one_paste']) {
      final r = _parse(_body(name));
      final origin = (r.decoded as UriLines).originText!;
      expect(origin, isNot(contains('example.com＠')));
      expect(origin, isNot(contains('someone')));
      expect(origin, isNot(contains('0000000000000099')));
      for (final n in r.nodes) {
        expect(origin.split('\n'), contains(n.rawSource));
        expect(n.rawSource, startsWith('tt://'));
      }
    }
  });

  test('без ограды ``` и с переводами строк CRLF — то же', () {
    final plain = basic
        .split('\n')
        .where((l) => !l.trim().startsWith('```'))
        .join('\r\n');
    final r = _parse(plain);
    expect(r.nodes.single.label, '🇬🇧 Лондон');
  });

  test('Location ID с выравниванием `=` — флаг Италии', () {
    final r = _parse(_body('report_milan_padded_location'));
    expect(r.nodes.single.label, startsWith('🇮🇹 '));
  });

  test('ни Location ID, ни City — имя по умолчанию; битый Location ID — город',
      () {
    final none = basic
        .split('\n')
        .where((l) => !l.startsWith('Location ID') && !l.startsWith('City'))
        .join('\n');
    expect(_parse(none).nodes.single.label, 'AdGuard VPN');
    final broken =
        basic.replaceFirst('Location ID: Z2JfbG9uZG9u', 'Location ID: !!');
    expect(_parse(broken).nodes.single.label, 'Лондон');
  });

  group('предупреждения записи', () {
    for (final v in ['', 'null', '—']) {
      test('relay «$v» — без кода', () {
        final t = basic.replaceFirst(
            'Active relay address: null', 'Active relay address: $v');
        expect(_codes(_parse(t).nodes.single),
            isNot(contains('adguard_relay_connected')));
      });
    }

    test('relay с адресом — код на узле', () {
      final t = basic.replaceFirst(
          'Active relay address: null', 'Active relay address: 192.0.2.7');
      expect(_codes(_parse(t).nodes.single), contains('adguard_relay_connected'));
    });

    test('лицензия не VALID — код с параметром status, без after', () {
      final t = basic.replaceFirst(
          'License status: VALID', 'License status: EXPIRED');
      final w = _parse(t)
          .nodes
          .single
          .warnings
          .whereType<RegistryWarning>()
          .singleWhere((w) => w.code == 'adguard_license_invalid');
      expect(w.params, {'status': 'EXPIRED'});
    });
  });

  test('отказ: исходник — строка начала и прочитанные строки', () {
    final r = _parse(_body('report_not_connected'));
    expect(r.nodes, isEmpty);
    final w = r.dropped.single as RegistryWarning;
    // 1.1.214 — свой код отказа у поля адреса.
    expect(w.code, 'adguard_not_connected');
    expect(w.params, {'field': 'Connected IPv4'});
    expect(w.ownerTag, startsWith('Tokens\nToken: '));
    expect(w.ownerTag, isNot(contains('Username')));
    expect(w.ownerTag, isNot(contains('Application id')));
  });

  test('две записи: отказ одной не мешает другой', () {
    final t = '$basic\n${basic.replaceFirst('Token: ', 'Tokenx: ')}';
    final r = _parse(t);
    expect(r.nodes, hasLength(1));
    expect((r.dropped.single as RegistryWarning).params['field'], 'Token');
  });
}
