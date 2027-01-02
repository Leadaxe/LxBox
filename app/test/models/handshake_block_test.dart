import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/handshake_block.dart';
import 'package:lxbox/services/contract/registry.dart';
import 'package:lxbox/services/parser/pasted_links.dart';

import '../parser/engine_test_setup.dart';

Map<String, dynamic> _node(Map<String, Object?> own) =>
    {'type': 'masque-client', 'tag': 'warp', ...own};

void main() {
  setUp(() async {
    unloadEngineSections();
    await loadEngineSections();
  });

  test('ключи и порог — из key_blocks реестра', () {
    for (final type in ['masque', 'masque-client']) {
      final raw = jsonDecode(ContractRegistry
          .I.snapshot!.texts['registry/protocols/$type.json']!) as Map;
      expect((raw['body'] as Map)['key_blocks'], [
        {
          'name': kHandshakeBlockKey,
          'min_core': kHandshakeBlockMinCore,
          'fields': {
            'detour': kHandshakeDetourKey,
            'warmup': kHandshakeWarmupKey,
            'mode': kHandshakeModeKey,
          },
        },
      ]);
    }
  });

  test('раскладывание: действует блок, тег без пары в блоке не теряется', () {
    for (final (own, flat) in [
      (
        {
          'handshake': {'detour': 'de', 'warmup': false, 'mode': 'h2'},
          'handshake_detour': 'us',
          'handshake_detour_mode': 'h3',
        },
        {
          'handshake_detour': 'de',
          'handshake_detour_warmup': false,
          'handshake_detour_mode': 'h2',
        }
      ),
      (
        {
          'handshake': {'mode': 'h3'},
          'handshake_detour': 'us',
          'handshake_detour_warmup': true,
        },
        {'handshake_detour': 'us', 'handshake_detour_mode': 'h3'}
      ),
      ({'handshake': <String, Object?>{}}, <String, Object?>{}),
      (
        {
          'handshake': {'detour': 'de', 'x': 1},
        },
        {'handshake_detour': 'de'}
      ),
      ({'handshake': 'de'}, <String, Object?>{}),
    ]) {
      final body = _node(own);
      expect(unfoldHandshake(body), isTrue);
      expect(body, _node(flat));
    }
    final other = {'type': 'vless', 'handshake': <String, Object?>{}};
    expect(unfoldHandshake(other), isFalse);
    expect(other, hasLength(2));
  });

  test('вставка: блок ведёт себя как плоский ключ', () {
    final one = resolvePastedLinks(jsonEncode(_node({
      'handshake': {'detour': 'gone', 'mode': 'h3'},
    })));
    expect(one.removed.single.field, kHandshakeDetourKey);
    expect(jsonDecode(one.texts.single), _node({kHandshakeModeKey: 'h3'}));

    final doc = resolvePastedLinks(jsonEncode({
      'outbounds': [
        {'type': 'socks', 'tag': 'de', 'server': '192.0.2.1', 'server_port': 1},
      ],
      'endpoints': [
        _node({
          'handshake': {'detour': 'de'},
        }),
      ],
    }));
    expect(doc.removed, isEmpty);
    expect(doc.linked.single.helper, 'de');
    expect(jsonDecode(doc.linked.single.text), _node(const {}));
  });
}
