import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/builder/line_tags_gate.dart';
import 'package:lxbox/services/contract/registry.dart';

import '../parser/engine_test_setup.dart';

// Контракт 1.1.271 — строки I1–I5. Сборку целиком проверяет корпус
// `node_build/awg_line_*`.

const _rc12 = '1.15.0-lx.1-rc.12';
const _rc13 = '1.15.0-lx.1-rc.13';

void main() {
  setUpAll(loadEngineSections);

  String? bad(String line, {String? core}) => ContractRegistry.I
      .schemaFor('wireguard')!
      .fields['i1']!
      .lineTags!
      .badTag(line, coreVersion: core);

  test('счётчик <c>: с rc.13 и у пробной сборки, раньше и без версии — нет', () {
    for (final core in [_rc13, '1.15.0-lx.1', '1.16.0-lx.1']) {
      expect(bad('<b 0x01ff><c><t>', core: core), isNull, reason: core);
    }
    for (final core in [_rc12, '1.14.11-lx.61', '', 'unknown']) {
      expect(bad('<b 0x01ff><c>', core: core), '<c>', reason: core);
    }
    expect(bad('<c>'), isNull);
    expect(bad('<c 8>', core: _rc13), '<c 8>');
  });

  test('формы тегов', () {
    for (final ok in ['', 'текст', '<b 01FF>', '<r 0>', '<r 65535>', '< t >', '<b 0x01 x>']) {
      expect(bad(ok, core: _rc13), isNull, reason: ok);
    }
    for (final no in ['<q>', '<>', '<B 01>', '<b 0x>', '<b 0x1>', '<r>', '<r 0x10>', '<r 65536>', '<b 01']) {
      expect(bad(no, core: _rc13), no);
    }
    expect(bad('<b 01>\nh1=5'), r'\n');
    expect(bad('<${'q' * 40}>'), '<${'q' * 23}…');
  });

  test('снимается строка, а не узел; тело прежнее; запись одна на источник', () {
    final nodes = [
      for (var i = 0; i < 7; i++)
        {'type': 'wireguard', 'tag': 'n$i', 'i1': '<b 01>', 'i2': '<q>'},
    ];
    final c = <String, dynamic>{'endpoints': nodes};
    final lines = removeUnreadableLines(c, coreVersion: _rc13);
    expect((c['endpoints'] as List).first,
        {'type': 'wireguard', 'tag': 'n0', 'i1': '<b 01>'});
    expect(nodes.first['i2'], '<q>');

    final codes = removedLineCodes(lines,
        sourceOf: (n) => n == 'n6' ? 'other' : 'folder');
    expect([for (final r in codes) r.sourceId], ['folder', 'other']);
    expect(codes.first.warning.params, {
      'path': 'i2',
      'value': '<q>',
      'count': '6',
      'tags': 'n0, n1, n2, n3, n4, …',
    });
  });
}
