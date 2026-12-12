// §773 — режимы авто-группы под ядро lx.40 (SPEC 168): хранение
// `fastest` | `balancer` | `hold` | `failover`, эмит по именам ядра,
// перевод документов старой формы по версии.
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/auto_select.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/services/builder/source_replace_build.dart';
import 'package:lxbox/services/settings_storage_keys.dart';
import 'package:lxbox/services/storage_migration/migrate_storage.dart';
import 'package:lxbox/services/storage_migration/urltest_mode_names.dart';

Map<String, dynamic> _v1Doc() => {
      kStorageVersionKey: 1,
      'directions': [
        {
          'tag': 'a',
          'auto': {'mode': 'failover', 'tolerance': 50},
        },
        {
          'tag': 'b',
          'auto': {'mode': 'round_robin', 'pool': 3},
        },
        {
          'tag': 'c',
          'auto': {'mode': 'least_test'},
        },
        {
          'tag': 'd',
          'auto': {'interval': '15m'},
        },
      ],
      kSourcesKey: [
        {
          'id': 's1',
          'replace': {
            'mode': 'auto',
            'tag': 'S',
            'auto': {'mode': 'failover'},
          },
          'nodes': [
            {
              'kind': 'auto',
              'group': {
                'group_type': 'urltest',
                'strategy': {'mode': 'failover'},
              },
            },
          ],
        },
      ],
    };

String? _dirMode(Map<String, dynamic> doc, int i) =>
    ((doc['directions'] as List)[i] as Map)['auto']['mode'] as String?;

void main() {
  group('эмит тела urltest', () {
    Map<String, dynamic> twin(UrltestMode m) => buildAutoGroup(
          tag: 'vpn-1-auto',
          outbounds: const ['a', 'b'],
          a: DirectionAuto(mode: m, tolerance: 70),
        );

    test('hold = fastest + tolerance:false, без balancer', () {
      final g = twin(UrltestMode.hold);
      expect(g['mode'], 'fastest');
      expect(g['tolerance'], false);
      expect(g.containsKey('balancer'), isFalse);
    });

    test('balancer = balancer + balancer{}, без tolerance', () {
      final g = twin(UrltestMode.balancer);
      expect(g['mode'], 'balancer');
      expect(g.containsKey('tolerance'), isFalse);
      expect(g['balancer'], isA<Map>());
    });

    test('fastest — без mode, число tolerance', () {
      final g = twin(UrltestMode.fastest);
      expect(g.containsKey('mode'), isFalse);
      expect(g['tolerance'], 70);
    });

    test('failback — mode failover, без tolerance и balancer', () {
      final g = twin(UrltestMode.failover);
      expect(g['mode'], 'failover');
      expect(g.containsKey('tolerance'), isFalse);
      expect(g.containsKey('balancer'), isFalse);
    });

    test('авто-группа папки — та же форма', () {
      final hold = const AutoSelectParams(mode: UrltestMode.hold).toJson();
      expect(hold['mode'], 'fastest');
      expect(hold['tolerance'], false);
      final pool =
          const AutoSelectParams(mode: UrltestMode.balancer).toJson();
      expect(pool['mode'], 'balancer');
      final fb = const AutoSelectParams(mode: UrltestMode.failover).toJson();
      expect(fb['mode'], 'failover');
      expect(fb.containsKey('tolerance'), isFalse);
    });
  });

  group('хранение', () {
    test('значения формы 2', () {
      for (final m in UrltestMode.values) {
        expect(UrltestMode.fromWire(m.wire), m);
        expect(UrltestMode.fromWire(m.storedWire), m);
      }
      expect(UrltestMode.fastest.storedWire, isNull);
      expect(UrltestMode.fromWire(null), UrltestMode.fastest);
      expect(UrltestMode.fromWire('bogus'), UrltestMode.fastest);
    });

    test('прежние имена: least_test / round_robin однозначны, failover — '
        'только по версии', () {
      expect(UrltestMode.fromWire('least_test'), UrltestMode.fastest);
      expect(UrltestMode.fromWire('round_robin'), UrltestMode.balancer);
      expect(UrltestMode.fromWire('failover'), UrltestMode.failover);
      expect(UrltestMode.fromLegacyWire('failover'), UrltestMode.hold);
    });
  });

  group('режим по телу', () {
    test('новые имена', () {
      expect(UrltestMode.ofBody({'mode': 'fastest', 'tolerance': false}),
          UrltestMode.hold);
      expect(UrltestMode.ofBody({'mode': 'balancer', 'balancer': {}}),
          UrltestMode.balancer);
      expect(UrltestMode.ofBody({'mode': 'failover'}), UrltestMode.failover);
      expect(UrltestMode.ofBody({'mode': 'fastest', 'tolerance': 50}),
          UrltestMode.fastest);
      expect(UrltestMode.ofBody({'tolerance': 50}), UrltestMode.fastest);
      expect(UrltestMode.ofBody(null), UrltestMode.fastest);
    });

    test('прежние имена', () {
      expect(UrltestMode.ofBody({'mode': 'round_robin', 'balancer': {}}),
          UrltestMode.balancer);
      expect(UrltestMode.ofBody({'mode': 'least_test'}), UrltestMode.fastest);
    });
  });

  group('перевод документа старой формы', () {
    test('renameLegacyUrltestModes: все три места записи', () {
      final doc = _v1Doc();
      expect(renameLegacyUrltestModes(doc), 5);
      expect(_dirMode(doc, 0), 'hold');
      expect(_dirMode(doc, 1), 'balancer');
      // Fastest хранится без ключа (контракт 1.1.190).
      expect(_dirMode(doc, 2), isNull);
      expect(((doc['directions'] as List)[2] as Map)['auto'],
          isNot(contains('mode')));
      expect(_dirMode(doc, 3), isNull);
      final src = (doc[kSourcesKey] as List).first as Map;
      expect(src['replace']['auto']['mode'], 'hold');
      expect((src['nodes'] as List).first['group']['strategy']['mode'],
          'hold');
    });

    test('незнакомое значение не трогается', () {
      final doc = <String, dynamic>{
        'directions': [
          {
            'auto': {'mode': 'weird'},
          },
        ],
      };
      expect(renameLegacyUrltestModes(doc), 0);
      expect(_dirMode(doc, 0), 'weird');
    });

    test('storage_version 1 → 2: failover становится hold', () {
      final v1 = _v1Doc();
      expect(storageDocNeedsMigration(v1), isTrue);
      final r = migrateStorageDoc(v1);
      expect(r.migrated, isTrue);
      expect(r.urltestModesRenamed, 5);
      expect(r.doc[kStorageVersionKey], kStorageVersion);
      expect(_dirMode(r.doc, 0), 'hold');
      // Вход не мутируется.
      expect(_dirMode(v1, 0), 'failover');
    });

    test('форма 2: failover остаётся упорядоченным, повтор — без изменений',
        () {
      final v2 = migrateStorageDoc(_v1Doc()).doc;
      ((v2['directions'] as List)[0] as Map)['auto']['mode'] = 'failover';
      expect(storageDocNeedsMigration(v2), isFalse);
      final again = migrateStorageDoc(v2);
      expect(again.migrated, isFalse);
      expect(_dirMode(again.doc, 0), 'failover');
    });

    test('форма 2.23.2 (без версии) получает форму 2 с переводом', () {
      final r = migrateStorageDoc(<String, dynamic>{
        'directions': [
          {
            'tag': 'a',
            'auto': {'mode': 'failover'},
          },
        ],
      });
      expect(r.doc[kStorageVersionKey], kStorageVersion);
      expect(_dirMode(r.doc, 0), 'hold');
    });
  });
}
