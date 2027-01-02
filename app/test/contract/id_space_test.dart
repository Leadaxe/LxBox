import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/node_warning.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/transport_spec.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/contract/body_edit.dart';
import 'package:lxbox/services/contract/body_sanitizer.dart';
import 'package:lxbox/services/contract/warning_codes.dart';
import 'package:lxbox/services/parser/body_decoder.dart';
import 'package:lxbox/services/parser/parse_all.dart';

import '../parser/engine_test_setup.dart';

const _raised = 'xhttp_session_length_raised';
const _rejected = 'xhttp_session_id_space';
const _uuid = '11111111-1111-1111-1111-111111111111';

Map<String, dynamic> _singbox(String table, Object length) => {
      'type': 'vless',
      'tag': 'n',
      'server': 'example-1.com',
      'server_port': 443,
      'uuid': _uuid,
      'transport': {
        'type': 'xhttp',
        'path': '/p',
        'session_table': table,
        'session_length': length,
      },
    };

String _xray(String table, Object length) => jsonEncode([
      {
        'remarks': 'n',
        'outbounds': [
          {
            'tag': 'proxy',
            'protocol': 'vless',
            'settings': {
              'vnext': [
                {
                  'address': 'example-1.com',
                  'port': 443,
                  'users': [
                    {'id': _uuid, 'encryption': 'none'},
                  ],
                },
              ],
            },
            'streamSettings': {
              'network': 'xhttp',
              'security': 'none',
              'xhttpSettings': {
                'path': '/p',
                'mode': 'packet-up',
                'extra': {'sessionIDTable': table, 'sessionIDLength': length},
              },
            },
          },
        ],
      },
    ]);

String _uri(String table, Object length) {
  final extra = Uri.encodeComponent(
      jsonEncode({'sessionIDTable': table, 'sessionIDLength': length}));
  return 'vless://$_uuid@example-1.com:443?type=xhttp&path=%2Fp&extra=$extra#n';
}

/// `session_length` узла в собранном конфиге; `null` — узла там нет.
Future<Object?> _built(List<NodeSpec> nodes) async {
  final r = await buildConfig(
    lists: [
      SubscriptionServers(
        id: 's1',
        name: 'Provider',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        url: 'https://example-1.com/sub',
        nodes: nodes,
      ),
    ],
    template: WizardTemplate(
      groupTemplates: GroupTemplates(),
      vars: const [],
      varSections: const [],
      config: {
        'outbounds': [
          {'tag': 'direct-out', 'type': 'direct'},
        ],
        'route': {'rules': []},
      },
      selectableRules: const [],
      dnsOptions: const {},
      pingOptions: const {},
      speedTestOptions: const {},
    ),
    settings: const BuildSettings(
      directions: [
        Direction(tag: 'vpn-1', label: 'VPN', auto: DirectionAuto()),
      ],
    ),
  );
  final node = (r.config['outbounds'] as List)
      .cast<Map<String, dynamic>>()
      .where((o) => o['type'] == 'vless')
      .firstOrNull;
  return (node?['transport'] as Map?)?['session_length'];
}

/// Контракт 1.1.248 и 1.1.305 — пара `session_table` / `session_length`:
/// те же случаи и ответы, что у `nodeflow.TestIDSpaceJudged` лаунчера.
void main() {
  setUpAll(loadEngineSections);

  // `null` — узел уходит.
  const cases = <(String, Object, String?)>[
    ('Base62', '6', '6'),
    ('Base62', 6, '6'), // длина числом
    ('Base62', '6-8', '6-8'),
    ('Base62', '6 - 8', '6 - 8'),
    ('Base62', '4-8', '6-8'),
    ('Base62', '4-6', '6'),
    ('Base62', '8-4', '6-8'), // перевёрнутая пара
    ('Base62', '4', null), // 4PDA 22.12.2026: 62^4 < 2^31
    ('Base62', 4, null),
    ('Base62', '4-5', null),
    ('Base62', '0-8', null),
    ('hex', '8', '8'),
    ('hex', '4-8', '8'),
    ('hex', '4-7', null),
    ('number', '4-12', '10-12'),
    ('number', '9', null),
    ('base62', '12', '12'), // регистр значим: литерал из шести символов
    ('ab', '31', '31'), // 2^31 ровно — порог включительно
    ('ab', '30', null),
    ('abcdefg', '1-11', null), // ядру мало и наибольшей длины
    ('abcdefg', '1-12', '12'),
    ('a', '100', null),
    ('абв', '40', null), // не ASCII
  ];
  for (final (table, length, want) in cases) {
    test('$table, ${jsonEncode(length)} → ${want ?? 'узел уходит'}', () {
      final res = RegistrySanitizer.sanitize(_singbox(table, length),
          scheme: 'vless', coreVersion: '1.14.12');
      final codes = [for (final w in res.warnings) w.code];
      if (want == null) {
        expect(res.body, isNull);
        expect(codes, [_rejected]);
        return;
      }
      // Число в строку переводит модель — ниже, «длина числом».
      expect('${(res.body!['transport'] as Map)['session_length']}', want);
      if (want == '$length') {
        expect(codes, isEmpty);
      } else {
        expect(codes, [_raised]);
        expect(res.warnings.single.path, 'transport.session_length');
        expect(res.warnings.single.value, length);
        expect(res.warnings.single.params['value'], length);
        expect(res.warnings.single.params['used'], want);
      }
    });
  }

  // Путь целиком: вход → модель → собранный конфиг.
  final inputs = <String, String Function(String, Object)>{
    'подписка Xray-JSON': _xray,
    'ссылка vless с extra': _uri,
    'sing-box JSON': (t, l) => jsonEncode({
          'outbounds': [_singbox(t, l)],
        }),
  };
  for (final MapEntry(key: name, value: body) in inputs.entries) {
    test('$name: «4-8» → «6-8» в модели, ссылке и конфиге', () async {
      final node = parseAll(decode(body('Base62', '4-8'))).single;
      expect(node.warnings.map(warningCodeOf), contains(_raised));
      final t = (node as VlessSpec).transport as XhttpTransport;
      expect(t.sessionLength, '6-8');
      expect(await _built([node]), '6-8');

      // «Поделиться» и повторный разбор исходного диапазона не возвращают.
      final again = parseAll(decode(node.toUri())).single;
      expect(((again as VlessSpec).transport as XhttpTransport).sessionLength,
          '6-8');
    });

    test('$name: длина числом 6 → «6» без предупреждения', () async {
      final node = parseAll(decode(body('Base62', 6))).single;
      expect(node.warnings.map(warningCodeOf), isNot(contains(_raised)));
      expect(await _built([node]), '6');
    });

    test('$name: «4» — узел уходит', () {
      final dropped = <NodeWarning>[];
      expect(parseAll(decode(body('Base62', '4')), dropped: dropped), isEmpty);
      expect(dropped.map(warningCodeOf), contains(_rejected));
    });
  }

  // Правило жёсткое (`core_rejects`): своё тело получает то же.
  group('авторское тело', () {
    SanitizeResult settle(String length) {
      final raw = _singbox('Base62', length);
      return settleSanitized(
        'vless',
        raw,
        RegistrySanitizer.sanitize(_singbox('Base62', length),
            scheme: 'vless',
            coreVersion: '1.14.12',
            source: BodySource.singbox),
        authored: true,
      );
    }

    test('граница поднята', () {
      final res = settle('4-8');
      expect((res.body!['transport'] as Map)['session_length'], '6-8');
      expect(res.warnings.single.code, _raised);
      expect(res.warnings.single.applied, true);
    });

    test('поднимать некуда — узел уходит', () {
      final res = settle('4');
      expect(res.body, isNull);
      expect(res.warnings.single.code, _rejected);
    });
  });
}
