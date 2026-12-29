// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/services/debug/context.dart';
import 'package:lxbox/services/debug/contract/errors.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/handlers/rules.dart';
import 'package:lxbox/services/debug/transport/request.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/rule_set_downloader.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../../support/multi_part_rule.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String tempRoot;
  _FakePathProvider(this.tempRoot);
  @override
  Future<String?> getApplicationSupportPath() async => '$tempRoot/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$tempRoot/docs';
}

// 031F — `POST /rules` и `PATCH /rules/{id}` не теряют поля молча: поле,
// которое не будет применено, — 400 до записи. Свой же ответ `GET` API
// принимает обратно.

const _a = 'https://example.com/rules/a.srs';
const _b = 'https://example.com/rules/b.srs';

/// По записи на каждый вид правила; `body` — форма хранения.
final _records = <Map<String, dynamic>>[
  {
    'kind': 'inline',
    'id': 'inline1',
    'name': 'Inline',
    'enabled': true,
    'num': 1000,
    'body': {
      'domain_suffix': ['ru'],
      'port': [443],
      'wifi_bssid': ['aa:bb:cc:dd:ee:ff'],
      'network_type': ['cellular'],
      'network_is_expensive': true,
      'outbound': 'vpn-1',
    },
    'dns': {'force_ipv4': true, 'fixed_ips': <String>[]},
  },
  {
    'kind': 'srs',
    'id': 'srs1',
    'name': 'Sets',
    'enabled': false,
    'num': 1001,
    'body': {
      'refs': [_a, _b],
      'domain': ['example.com'],
      'ip_cidr': ['10.0.0.0/8'],
      'action': 'reject',
    },
  },
  {
    'kind': 'preset',
    'id': 'preset1',
    'name': 'VoWiFi',
    'enabled': true,
    'num': 990,
    'ref': 'vowifi',
    'vars': {'outbound': 'vpn-1'},
  },
  {
    'kind': 'inline',
    'verbatim': true,
    'id': 'json1',
    'name': 'Parts',
    'enabled': true,
    'num': 1002,
    'body': jsonDecode(kOwnerTelegramViaOut),
    'vars': {'outbound': 'vpn-1'},
  },
  {
    'kind': 'srs',
    'id': 'group1',
    'name': 'Groups',
    'enabled': true,
    'num': 1003,
    'body': {
      'type': 'logical',
      'mode': 'or',
      'rules': [
        {
          'refs': [_a],
        },
        {
          'domain': ['example-5.com'],
        },
      ],
      'outbound': 'direct-out',
    },
  },
  {
    'kind': 'inline',
    'id': 'invert1',
    'name': 'Invert',
    'enabled': true,
    'num': 1004,
    'body': {
      'domain': ['example-6.com'],
      'invert': true,
      'outbound': 'direct-out',
    },
  },
  {
    'kind': 'inline',
    'id': 'empty1',
    'name': 'Empty',
    'enabled': true,
    'num': 1005,
    'body': {'outbound': 'direct-out'},
  },
];

void main() {
  late Directory tempDir;
  late DebugContext ctx;

  File mainFile() => File('${tempDir.path}/docs/lxbox_settings.json');

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('lxbox-rules-strict');
    await Directory('${tempDir.path}/docs').create(recursive: true);
    await Directory('${tempDir.path}/support').create(recursive: true);
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
    RuleSetDownloader.resetCacheForTesting();
    ctx = DebugContext(
      registry: DebugRegistry.I,
      appStartedAt: DateTime.utc(2026, 12, 19),
    );
    mainFile().writeAsStringSync(
        jsonEncode({'storage_version': 1, 'rules': _records}));
    // Хранение в том виде, в каком его пишет само приложение.
    await SettingsStorage.saveCustomRules(
        await SettingsStorage.getCustomRules());
  });

  tearDown(() async {
    if (tempDir.existsSync()) await tempDir.delete(recursive: true);
  });

  Future<Map<String, dynamic>> call(
    String method,
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    final res = await rulesHandler(
      DebugRequest.forTest(
        method: method,
        path: path,
        query: const {},
        body: body == null ? const [] : utf8.encode(jsonEncode(body)),
      ),
      ctx,
    );
    // Через JSON — как его видит клиент.
    return jsonDecode(jsonEncode((res as JsonResponse).body))
        as Map<String, dynamic>;
  }

  Future<CustomRule> stored(String id) async {
    SettingsStorage.resetCacheForTesting();
    return (await SettingsStorage.getCustomRules())
        .firstWhere((r) => r.id == id);
  }

  /// Запрос отклонён 400, файл хранения и правила в памяти прежние.
  Future<String> refused(
      String method, String path, Map<String, dynamic> body) async {
    final file = mainFile().readAsStringSync();
    final rules = await SettingsStorage.getCustomRules();
    String? message;
    try {
      await call(method, path, body);
    } on BadRequest catch (e) {
      message = e.message;
    }
    if (message == null) fail('ожидался 400: $method $path $body');
    expect(mainFile().readAsStringSync(), file, reason: 'файл хранения');
    expect(await SettingsStorage.getCustomRules(), rules, reason: 'память');
    return message;
  }

  group('POST', () {
    test('условия и outbound внутри body → 400 с подсказкой', () async {
      final m = await refused('POST', '/rules', {
        'name': 'Nested',
        'kind': 'inline',
        'body': {
          'domain_suffix': ['example.com'],
          'outbound': 'vpn-1',
        },
      });
      expect(m, contains('body'));
      expect(m, contains('top level'));
      expect(m, contains('domain_suffixes'));
    });

    test('опечатка в поле → 400, поле названо', () async {
      final m = await refused('POST', '/rules', {
        'name': 'Typo',
        'domains': ['example.com'],
        'domain_suffix': ['example.org'],
      });
      expect(m, contains('unknown field(s) domain_suffix;'));
    });

    test('пресет со скачиваемыми наборами — выключен, если не сказано иное',
        () async {
      Future<Object?> enabled(String preset, [bool? asked]) async =>
          (await call('POST', '/rules', {
            'name': preset,
            'kind': 'preset',
            'preset_id': preset,
            'enabled': ?asked,
          }))['enabled'];
      expect(await enabled('cn-direct'), isFalse);
      expect(await enabled('ru-inside', true), isTrue);
      expect(await enabled('private-ip'), isTrue, reason: 'качать нечего');
    });

    test('поле другого вида → 400', () async {
      expect(
          await refused('POST', '/rules', {
            'name': 'P',
            'kind': 'preset',
            'preset_id': 'tailscale',
            'srs_url': _a,
          }),
          contains('srs_url'));
      expect(
          await refused('POST', '/rules', {
            'name': 'P',
            'kind': 'preset',
            'preset_id': 'tailscale',
            'outbound': 'vpn-1',
          }),
          contains('vars_values'));
      expect(
          await refused('POST', '/rules', {
            'name': 'I',
            'domains': ['example.com'],
            'preset_id': 'tailscale',
          }),
          contains('preset_id'));
      expect(
          await refused('POST', '/rules', {
            'name': 'J',
            'kind': 'json',
            'json': '{"action":"sniff"}',
            'domains': ['example.com'],
          }),
          contains('domains'));
    });

    test('опечатка внутри dns и resolve → 400', () async {
      expect(
          await refused('POST', '/rules', {
            'name': 'D',
            'domains': ['example.com'],
            'dns': {'force_ipv6': true},
          }),
          contains('dns: unknown field(s) force_ipv6'));
      expect(
          await refused('POST', '/rules', {
            'name': 'R',
            'domains': ['example.com'],
            'resolve': {'ttl': 5},
          }),
          contains('resolve: unknown field(s) ttl'));
    });

    test('srs строкой вместо srs_url → 400', () async {
      expect(
          await refused('POST', '/rules', {
            'name': 'S',
            'domains': ['example.com'],
            'srs': _a,
          }),
          contains('srs_url'));
    });

    test('вид, который не следует из полей, → 400', () async {
      expect(
          await refused('POST', '/rules', {
            'name': 'S',
            'kind': 'srs',
            'domains': ['example.com'],
          }),
          contains('srs_urls'));
      expect(
          await refused('POST', '/rules', {
            'name': 'I',
            'kind': 'inline',
            'srs_urls': [_a],
          }),
          contains('srs_urls'));
    });

    test('негодный порт → 400, а не правило без порта', () async {
      for (final bad in ['80-90', '70000', 'http']) {
        final body = {
          'ports': ['443', bad],
        };
        expect(
            await refused('POST', '/rules', {
              'name': 'P',
              'domains': ['example.com'],
              ...body,
            }),
            contains(bad));
        expect(await refused('PATCH', '/rules/inline1', body), contains(bad));
      }
    });

    test('ни одного условия → 400', () async {
      expect(await refused('POST', '/rules', {'name': 'E'}),
          contains('no conditions'));
      expect(
          await refused('POST', '/rules',
              {'name': 'E', 'kind': 'srs', 'outbound': 'vpn-1'}),
          contains('no conditions'));
    });

    test('набор и домены вместе сохраняются оба, вид указывать не нужно',
        () async {
      final created = await call('POST', '/rules', {
        'name': 'Both',
        'srs_urls': [_a],
        'domains': ['example.com'],
      });
      expect(created['kind'], 'srs');
      final r = await stored(created['id'] as String);
      expect(r.srsUrls, [_a]);
      expect(r.domains, ['example.com']);
    });
  });

  group('PATCH', () {
    test('неизвестное поле рядом с верным → 400, верное не применено',
        () async {
      final m = await refused('PATCH', '/rules/inline1', {
        'name': 'New',
        'domain_suffix': ['example.org'],
      });
      expect(m, contains('domain_suffix'));
    });

    test('body заменяет условия целиком; направление в нём → 400', () async {
      expect(
          await refused('PATCH', '/rules/group1', {
            'body': {
              'domain': ['example.org'],
              'outbound': 'block-out',
            },
          }),
          contains('top level'));
      final r = await call('PATCH', '/rules/inline1', {
        'body': {
          'domain_suffix': ['example.org'],
        },
      });
      expect(r['domain_suffixes'], ['example.org']);
      expect(r.containsKey('body'), isFalse);
    });

    test('поле другого вида → 400', () async {
      expect(await refused('PATCH', '/rules/preset1', {'srs_url': _a}),
          contains('srs_url'));
      expect(await refused('PATCH', '/rules/preset1', {'outbound': 'vpn-2'}),
          contains('vars_values'));
      expect(
          await refused('PATCH', '/rules/json1', {
            'domains': ['example.com'],
          }),
          contains('domains'));
      expect(
          await refused('PATCH', '/rules/inline1', {
            'kind': 'json',
            'json': '{"action":"sniff"}',
            'ports': ['80'],
          }),
          contains('ports'));
    });

    test('смена вида inline ↔ srs не теряет условия', () async {
      final toSrs = await call('PATCH', '/rules/inline1', {
        'kind': 'srs',
        'srs_urls': [_a],
      });
      expect(toSrs['kind'], 'srs');
      final r = await stored('inline1');
      expect(r.srsUrls, [_a]);
      expect(r.domainSuffixes, ['ru']);
      // Вид следует из наборов: одного `kind` мало, и это сказано.
      expect(await refused('PATCH', '/rules/inline1', {'kind': 'inline'}),
          contains('srs_urls'));
      final back = await call('PATCH', '/rules/inline1',
          {'kind': 'inline', 'srs_urls': <String>[]});
      expect(back['kind'], 'inline');
      expect(back['domain_suffixes'], ['ru']);
      expect(await refused('PATCH', '/rules/inline1', {'kind': 'srs'}),
          contains('srs_urls'));
      expect(await refused('PATCH', '/rules/group1', {'kind': 'inline'}),
          contains('kind'));
    });

    test('поля ответа с пересборкой принимаются', () async {
      final got = await call('GET', '/rules/inline1');
      final patched = await call('PATCH', '/rules/inline1',
          {...got, 'rebuilt': true, 'config_bytes': 1});
      expect(patched, got);
    });

    test('чужой id в теле → 400', () async {
      expect(await refused('PATCH', '/rules/inline1', {'id': 'srs1'}),
          contains('id'));
    });

    test('json меняет текст json-правила, негодный → 400', () async {
      const text = '{"domain":["example.com"],"outbound":"vpn-2"}';
      final patched = await call('PATCH', '/rules/json1', {'json': text});
      expect(patched['json'], contains('example.com'));
      expect(jsonDecode((await stored('json1')).json), jsonDecode(text));
      expect(await refused('PATCH', '/rules/json1', {'json': '[]'}),
          'Enter at least one rule object.');
      expect(await refused('PATCH', '/rules/json1', {'json': ' '}),
          contains('json'));
    });

    test('смена вида без обязательного поля нового вида → 400', () async {
      expect(await refused('PATCH', '/rules/inline1', {'kind': 'json'}),
          contains('json'));
      expect(await refused('PATCH', '/rules/inline1', {'kind': 'preset'}),
          contains('preset_id'));
    });

    test('последнее условие снять нельзя; уже пустое правило правится',
        () async {
      expect(
          await refused('PATCH', '/rules/srs1', {
            'srs_urls': <String>[],
            'domains': <String>[],
            'ip_cidrs': <String>[],
          }),
          contains('no conditions'));
      final off = await call('PATCH', '/rules/empty1', {'enabled': false});
      expect(off['enabled'], isFalse);
    });
  });

  group('ответ GET принимается обратно', () {
    for (final id in [for (final r in _records) r['id'] as String]) {
      test('PATCH $id — правило не меняется', () async {
        final before = await stored(id);
        final got = await call('GET', '/rules/$id');
        final patched = await call('PATCH', '/rules/$id', got);
        expect(patched, got);
        // `resolve` старой галки Force IPv4 записывается явно, поэтому
        // сравниваются условия и ответы, а не запись целиком.
        final after = await stored(id);
        expect(after.kind, before.kind);
        expect(after.outbound, before.outbound);
        expect(after.orderNum, before.orderNum);
        expect(await call('GET', '/rules/$id'), got);
      });
    }

    for (final id in ['inline1', 'srs1', 'preset1', 'json1']) {
      test('POST $id — такое же правило с новым id', () async {
        final got = await call('GET', '/rules/$id');
        if (id == 'preset1') await call('DELETE', '/rules/$id');
        final created = await call('POST', '/rules', got);
        expect(created['id'], isNot(id));
        Map<String, dynamic> content(Map<String, dynamic> m) =>
            {...m}..remove('id')..remove('num');
        expect(content(created), content(got));
      });
    }

    test('все поля условий, dns и resolve доходят до хранения и обратно',
        () async {
      final full = <String, dynamic>{
        'name': 'Full',
        'kind': 'srs',
        'enabled': true,
        'outbound': 'vpn-1',
        'srs_url': _a,
        'srs_urls': [_a, _b],
        'domains': ['example.com'],
        'domain_suffixes': ['ru'],
        'domain_keywords': ['ads'],
        'domain_regexes': ['^ads'],
        'ip_cidrs': ['10.0.0.0/8'],
        'ports': ['443'],
        'port_ranges': ['8000:9000'],
        'packages': ['org.example.chat'],
        'package_regexes': ['^org'],
        'protocols': ['tls'],
        'network': ['tcp'],
        'ip_is_private': true,
        'source_ip_cidrs': ['192.168.1.0/24'],
        'source_ip_is_private': true,
        'inbounds': ['tun-in'],
        'wifi_ssids': ['Home'],
        'wifi_bssids': ['aa:bb:cc:dd:ee:ff'],
        'network_type': ['wifi'],
        'network_is_expensive': true,
        'dns': {
          'enabled': true,
          'server_tag': 'google_udp',
          'force_ipv4': true,
          'block_https': true,
          'fixed_ips': ['192.168.1.10'],
        },
        'resolve': {
          'only': true,
          'strategy': 'ipv4_only',
          'server_tag': 'google_udp',
          'disable_cache': true,
          'disable_optimistic_cache': true,
          'rewrite_ttl': 60,
          'timeout': '5s',
          'client_subnet': '1.2.3.0/24',
        },
      };
      final created = await call('POST', '/rules', full);
      SettingsStorage.resetCacheForTesting();
      final got = await call('GET', '/rules/${created['id']}');
      for (final e in full.entries) {
        expect(got[e.key], e.value, reason: e.key);
      }
      expect(await call('PATCH', '/rules/${created['id']}', got), got);
    });

    // Условия этих правил плоскими полями не выражаются: раньше POST
    // создавал правило без них.
    for (final id in ['group1', 'invert1']) {
      test('POST $id → 400, а не правило без условий', () async {
        final got = await call('GET', '/rules/$id');
        expect(await refused('POST', '/rules', got), contains('body'));
      });
    }
  });
}
