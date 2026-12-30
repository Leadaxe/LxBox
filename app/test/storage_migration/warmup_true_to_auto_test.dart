import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/storage_migration/migrate_storage.dart';
import 'package:lxbox/services/storage_migration/warmup_true_to_auto.dart';

String _raw(Object? v) => jsonEncode({
      'type': 'masque-client',
      'handshake_detour_warmup': ?v,
      'server': '192.0.2.1',
    });

Map<String, dynamic> _doc(int version) => {
      'storage_version': version,
      'vars': <String, dynamic>{},
      'sources': [
        for (final v in [true, false, null])
          {
            'kind': 'server',
            'id': 's$v',
            'origin': {'kind': 'singbox', 'raw': _raw(v)},
          },
        {
          'kind': 'folder',
          'id': 'f',
          'nodes': [
            {
              'kind': 'server',
              'origin': {'kind': 'singbox', 'raw': _raw(true)},
            },
          ],
        },
      ],
    };

/// Значения ключа: три сервера, затем член папки.
List<Object?> _values(Map<String, dynamic> doc) => [
      for (final s in doc['sources'] as List)
        for (final n in (s as Map)['nodes'] as List? ?? [s])
          (jsonDecode(((n as Map)['origin'] as Map)['raw'] as String)
              as Map)['handshake_detour_warmup'],
    ];

void main() {
  test('форма 3 и старше: true снят один раз, false остаётся', () {
    for (final v in [1, 2, 3]) {
      final r = migrateStorageDoc(_doc(v));
      expect(r.migrated, isTrue);
      expect(r.doc['storage_version'], 4);
      expect(_values(r.doc), [null, false, null, null], reason: '$v');
      expect(migrateStorageDoc(r.doc).migrated, isFalse);
    }
  });

  test('форма 4: true — выбор Always, не трогается', () {
    final r = migrateStorageDoc(_doc(4));
    expect(r.migrated, isFalse);
    expect(_values(r.doc), [true, false, null, true]);
  });

  test('прочие байты текста на месте, запятые верны', () {
    for (final (from, to) in [
      ('{"a": 1, "handshake_detour_warmup": true}', '{"a": 1}'),
      ('{"handshake_detour_warmup" : true, "a": 1}', '{"a": 1}'),
      ('{"handshake_detour_warmup":true}', '{}'),
      ('{\n  "a": 1,\n  "handshake_detour_warmup": true,\n  "b": 2\n}',
          '{\n  "a": 1,\n  "b": 2\n}'),
      ('{"handshake_detour_warmup": false}', null),
      ('masque://x@1.1.1.1:443', null),
    ]) {
      expect(withoutWarmupTrue(from), to);
    }
  });
}
