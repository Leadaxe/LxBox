import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/dns_ref.dart';
import 'package:lxbox/services/debug/context.dart';
import 'package:lxbox/services/debug/contract/errors.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/handlers/backup.dart';
import 'package:lxbox/services/debug/handlers/rules.dart';
import 'package:lxbox/services/debug/handlers/settings.dart';
import 'package:lxbox/services/debug/transport/request.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/template_loader.dart';

import '../../storage_migration/golden_harness.dart';

typedef _Handler = Future<DebugResponse> Function(DebugRequest, DebugContext);

/// 031 — чужое значение списочной настройки: адресные записи отвечают 400 до
/// записи, импорт снимка его не применяет и называет настройку в ответе.
void main() {
  late StorageSandbox box;
  setUp(() async => box = await StorageSandbox.create());
  tearDown(() => box.dispose());

  Future<Object?> call(_Handler h, String method, String path,
      [Object? body, Map<String, String> query = const {}]) async {
    final r = await h(
      DebugRequest.forTest(
        method: method,
        path: path,
        query: query,
        body: body == null ? const [] : utf8.encode(jsonEncode(body)),
      ),
      DebugContext(
          registry: DebugRegistry.I, appStartedAt: DateTime.utc(2026, 12, 19)),
    );
    return (r as JsonResponse).body;
  }

  Future<void> refused(_Handler h, String method, String path, Object body,
      List<String> named) async {
    final before = await SettingsStorage.exportRaw();
    await expectLater(
      call(h, method, path, body),
      throwsA(isA<BadRequest>().having((e) => e.message, 'message',
          allOf([for (final n in named) contains(n)]))),
    );
    expect(await SettingsStorage.exportRaw(), before);
  }

  /// Ответ, каким его видит клиент: после JSON.
  Map<String, dynamic> wire(Object? v) =>
      jsonDecode(jsonEncode(v)) as Map<String, dynamic>;

  group('пресет-правило', () {
    Map<String, dynamic> rule(Map<String, String> vars) => {
          'kind': 'preset',
          'name': 'RU',
          'preset_id': 'ru-direct',
          'vars_values': vars,
        };

    test('имя, которого у пресета нет, — 400 с перечнем', () async {
      TemplateLoader.invalidate();
      await refused(rulesHandler, 'POST', '/rules', rule({'dns_udp': 'false'}),
          ['vars_values.dns_udp', 'dns_enable', 'force_ipv4', 'outbound']);
      final r = wire(await call(rulesHandler, 'POST', '/rules', rule({})));
      await refused(rulesHandler, 'PATCH', '/rules/${r['id']}', {
        'vars_values': {'dns_udp': 'false'},
      }, ['vars_values.dns_udp', 'dns_enable']);
    });

    test('POST: чужое — 400 со списком, годное и пустое — пишется', () async {
      TemplateLoader.invalidate();
      await refused(rulesHandler, 'POST', '/rules', rule({'dns_ip': '9.9.9.9'}),
          ['vars_values.dns_ip', '"77.88.8.8"', '"77.88.8.1"']);
      // `outbound` и переключатели списка не объявляют.
      await call(rulesHandler, 'POST', '/rules',
          rule({'dns_ip': '77.88.8.1', 'dns_dot_ip': '', 'outbound': 'my'}));
      final raw = await SettingsStorage.exportRaw();
      expect(((raw['rules'] as List).single as Map)['vars'],
          {'dns_ip': '77.88.8.1', 'outbound': 'my'});
    });

    test('PATCH: чужое — 400; ответ GET принимается обратно', () async {
      final made = wire(await call(
          rulesHandler, 'POST', '/rules', rule({'dns_ip': '77.88.8.1'})));
      final path = '/rules/${made['id']}';
      await refused(rulesHandler, 'PATCH', path, {
        'vars_values': {'dns_ip': '9.9.9.9'},
      }, ['vars_values.dns_ip', '"77.88.8.8"']);
      final got = wire(await call(rulesHandler, 'GET', path));
      expect(wire(await call(rulesHandler, 'PATCH', path, got)), got);
    });

    test('чужое значение, записанное раньше, правку и возврат GET не держит',
        () async {
      await box.settingsFile.writeAsString(jsonEncode({
        'storage_version': 1,
        'rules': [
          {
            'kind': 'preset',
            'id': 'p1',
            'ref': 'ru-direct',
            'enabled': true,
            'vars': {'dns_ip': '9.9.9.9'},
          },
        ],
      }));
      resetStorageCaches();
      final id = ((await SettingsStorage.getCustomRules()).single).id;
      final got = wire(await call(rulesHandler, 'GET', '/rules/$id'));
      expect(got['vars_values'], {'dns_ip': '9.9.9.9'});
      await call(rulesHandler, 'PATCH', '/rules/$id', got);
      await call(rulesHandler, 'PATCH', '/rules/$id', {'enabled': false});
      await refused(rulesHandler, 'PATCH', '/rules/$id', {
        'vars_values': {'dns_ip': '9.9.9.10'},
      }, ['vars_values.dns_ip']);
    });
  });

  group('DNS-сервер шаблона', () {
    Map<String, dynamic> servers(Map<String, String> vars,
            {bool enabled = true}) =>
        {
          'servers': [
            {
              'kind': 'template',
              'tag': 'google_udp',
              'enabled': enabled,
              'vars': vars,
            },
          ],
        };
    const path = '/settings/dns_options/servers';

    test('чужое — 400 со списком, годное — пишется', () async {
      await refused(settingsHandler, 'PUT', path, servers({'dns_ip': '1.2.3.4'}),
          ['servers[0].vars.dns_ip', '"8.8.8.8"', '"8.8.4.4"']);
      await call(settingsHandler, 'PUT', path,
          servers({'dns_ip': '8.8.4.4', 'outbound': 'my'}));
      await refused(settingsHandler, 'PUT', path, servers({'dns_ip': '1.2.3.4'}),
          ['servers[0].vars.dns_ip']);
    });

    test('сохранённая запись принимается обратно и с другим enabled', () async {
      await box.settingsFile.writeAsString(jsonEncode({
        'storage_version': 1,
        'dns': servers({'dns_ip': '1.2.3.4'}),
      }));
      resetStorageCaches();
      final dns = (await SettingsStorage.exportRaw())['dns'] as Map;
      await call(settingsHandler, 'PUT', path, {'servers': dns['servers']});
      await call(settingsHandler, 'PUT', path,
          servers({'dns_ip': '1.2.3.4'}, enabled: false));
    });
  });

  group('node_sort и vpn_mode', () {
    test('node_sort: режимы приложения пишутся, чужой — 400', () async {
      const path = '/settings/node_sort';
      for (final m in ['defaultOrder', 'latencyAsc', 'nameAsc', 'manual', '']) {
        await call(settingsHandler, 'PUT', path, {'mode': m});
        final got = wire(await call(settingsHandler, 'GET', path));
        expect(got['mode'], m);
        await call(settingsHandler, 'PUT', path, got);
      }
      await refused(settingsHandler, 'PUT', path, {'mode': 'latency'},
          ['"latencyAsc"', '"manual"', '"defaultOrder"', '"nameAsc"', '""']);
    });

    test('node_sort: слово, записанное раньше, GET → PUT проходит', () async {
      await SettingsStorage.setNodeSort('latency', ['A']);
      final got =
          wire(await call(settingsHandler, 'GET', '/settings/node_sort'));
      await call(settingsHandler, 'PUT', '/settings/node_sort', got);
    });

    test('vpn_mode: чужой режим — 400, а не 500', () async {
      await refused(settingsHandler, 'PUT', '/settings/vpn_mode',
          {'mode': 'tun'}, ['"vpn"', '"proxy"', '"vpn_proxy"']);
    });
  });

  group('POST /backup/import', () {
    Map<String, dynamic> foreign() => {
          'storage_version': 1,
          'vars': {
            'tun_stack': 'lwip',
            'log_level': 'loud',
            'mtu_align': 'fill',
            'urltest_interval': '7m',
          },
          'rules': [
            {
              'kind': 'preset',
              'id': 'p9',
              'ref': 'ru-direct',
              'enabled': true,
              'vars': {'dns_ip': '9.9.9.9', 'dns_dot_ip': 'off'},
            },
          ],
          'dns': {
            'servers': [
              {
                'kind': 'template',
                'tag': 'google_udp',
                'enabled': true,
                'vars': {'dns_ip': '1.2.3.4', 'outbound': 'direct-out'},
              },
            ],
          },
          'node_sort_mode': 'latency',
          'vpn_mode': {'mode': 'tun', 'proxy_port': 3456},
        };
    const names = [
      'vars.tun_stack',
      'vars.log_level',
      'rules.ru-direct.vars.dns_ip',
      'dns.servers.google_udp.vars.dns_ip',
      'node_sort_mode',
      'vpn_mode.mode',
    ];

    Future<Map<String, dynamic>> import(Map<String, dynamic> storage,
            {bool merge = false}) async =>
        wire(await call(backupHandler, 'POST', '/backup/import',
            {'storage': storage}, {if (merge) 'merge': 'true'}));

    List<Object?> dropped(Map<String, dynamic> answer) =>
        ((answer['applied'] ?? answer) as Map)['dropped_keys'] as List? ??
        const [];

    Map presetVars(Map<String, dynamic> raw) =>
        ((raw['rules'] as List)
                .whereType<Map>()
                .firstWhere((r) => r['ref'] == 'ru-direct')['vars'] ??
            const {}) as Map;
    Map dnsVars(Map<String, dynamic> raw) =>
        (((raw['dns'] as Map)['servers'] as List)
                .whereType<Map>()
                .firstWhere((s) => s['tag'] == 'google_udp')['vars'] ??
            const {}) as Map;

    Map<String, dynamic> mine() => {
          'storage_version': 1,
          'vars': {'tun_stack': 'system', 'log_level': 'info'},
          'rules': [
            {
              'kind': 'preset',
              'id': 'p1',
              'ref': 'ru-direct',
              'enabled': false,
              'vars': {'dns_ip': '77.88.8.1'},
            },
          ],
          'dns': {
            'servers': [
              {
                'kind': 'template',
                'tag': 'google_udp',
                'enabled': true,
                'vars': {'dns_ip': '8.8.4.4'},
              },
            ],
          },
          'node_sort_mode': 'nameAsc',
          'vpn_mode': {'mode': 'vpn_proxy', 'proxy_port': 2080},
        };

    test('новая установка: умолчания, годное применено, чужое названо',
        () async {
      expect(dropped(await import(foreign())), unorderedEquals(names));
      final raw = await SettingsStorage.exportRaw();
      expect(raw['vars'], isNot(contains('tun_stack')));
      expect(raw['vars'], isNot(contains('log_level')));
      expect((raw['vars'] as Map)['mtu_align'], 'fill');
      expect((raw['vars'] as Map)['urltest_interval'], '7m');
      expect(presetVars(raw), {'dns_dot_ip': 'off'});
      expect(dnsVars(raw), {'outbound': 'direct-out'});
      expect(raw, isNot(contains('node_sort_mode')));
      final vpn = await SettingsStorage.getVpnMode();
      expect((vpn.mode, vpn.proxyPort), ('vpn', 3456));
    });

    test('замена: вместо чужого остаётся действующее', () async {
      expect(dropped(await import(mine())), isEmpty);
      expect(dropped(await import(foreign())), unorderedEquals(names));
      final raw = await SettingsStorage.exportRaw();
      expect((raw['vars'] as Map)['tun_stack'], 'system');
      expect((raw['vars'] as Map)['log_level'], 'info');
      expect(presetVars(raw), {'dns_ip': '77.88.8.1', 'dns_dot_ip': 'off'});
      expect(dnsVars(raw), {'dns_ip': '8.8.4.4', 'outbound': 'direct-out'});
      expect(raw['node_sort_mode'], 'nameAsc');
      final vpn = await SettingsStorage.getVpnMode();
      expect((vpn.mode, vpn.proxyPort), ('vpn_proxy', 3456));
    });

    test('merge=true: значение получателя не тронуто', () async {
      await import(mine());
      expect(
          dropped(await import(foreign(), merge: true)), unorderedEquals(names));
      final raw = await SettingsStorage.exportRaw();
      expect((raw['vars'] as Map)['tun_stack'], 'system');
      expect((raw['vars'] as Map)['log_level'], 'info');
      expect((raw['vars'] as Map)['mtu_align'], 'fill');
      // Пресет есть у получателя: остаётся как у него, с его параметрами
      // (§633, доработка 21.12.2026), хотя в файле он включён.
      expect(presetVars(raw), {'dns_ip': '77.88.8.1'});
      expect(dnsVars(raw), {'dns_ip': '8.8.4.4'});
      expect(raw['node_sort_mode'], 'nameAsc');
      expect((raw['vpn_mode'] as Map)['mode'], 'vpn_proxy');
    });

    // Значение не строкой: до конфига оно дошло бы текстом "null" или "{a: 1}".
    Map<String, dynamic> raws(Object? v) => {
          'storage_version': 1,
          // `urltest_interval` — без закрытого списка.
          'vars': {'tun_stack': v, 'log_level': v, 'urltest_interval': v},
          'rules': [
            {
              'kind': 'preset',
              'id': 'p9',
              'ref': 'ru-direct',
              'enabled': true,
              'vars': {'dns_ip': v, 'dns_dot_ip': ''},
            },
          ],
          'dns': {
            'servers': [
              {
                'kind': 'template',
                'tag': 'google_udp',
                'enabled': true,
                'vars': {'dns_ip': v},
              },
            ],
          },
          'node_sort_mode': v,
          'vpn_mode': {'mode': v, 'proxy_port': 3456},
        };

    for (final (what, v) in <(String, Object?)>[
      ('null', null),
      ('объект', {'a': 1}),
      ('список', ['go']),
      ('число', 5),
      ('флаг', true),
    ]) {
      for (final own in [false, true]) {
        test('$what вместо значения — как чужое (своё ${own ? 'есть' : 'нет'})',
            () async {
          if (own) await import(mine());
          // Число и флаг у настройки без списка — обычное значение.
          final open = v is num || v is bool;
          expect(dropped(await import(raws(v))),
              unorderedEquals([...names, if (!open) 'vars.urltest_interval']));
          final raw = await SettingsStorage.exportRaw();
          // HWID импорт заводит, как старт приложения (§658), — не из файла.
          final vars = {...raw['vars'] as Map}..remove('subscription_hwid');
          expect(vars, {
            if (own) ...{'tun_stack': 'system', 'log_level': 'info'},
            if (open) 'urltest_interval': v,
          });
          expect(
              (await SettingsStorage.getCustomRules())
                  .whereType<CustomRulePreset>()
                  .single
                  .varsValues,
              own ? {'dns_ip': '77.88.8.1'} : isEmpty);
          expect(
              (await SettingsStorage.getDnsServers())
                  .whereType<DnsServerTemplate>()
                  .firstWhere((s) => s.tag == 'google_udp')
                  .varValues,
              own ? {'dns_ip': '8.8.4.4'} : isEmpty);
          expect(raw['node_sort_mode'], own ? 'nameAsc' : null);
          final vpn = await SettingsStorage.getVpnMode();
          expect((vpn.mode, vpn.proxyPort), (own ? 'vpn_proxy' : 'vpn', 3456));
        });
      }
    }

    test('vpn_mode не объектом: режим остаётся прежним', () async {
      await import(mine());
      for (final v in [null, 'tun', 5, <Object>[]]) {
        expect(
            dropped(await import({'storage_version': 1, 'vpn_mode': v})),
            ['vpn_mode']);
        final vpn = await SettingsStorage.getVpnMode();
        expect((vpn.mode, vpn.proxyPort), ('vpn_proxy', 2080));
      }
    });

    test('снятый ключ приложения API называет', () async {
      expect(
          dropped(await import({
            'storage_version': 1,
            'vars': {'hijack_dns_enabled': 'false'},
          })),
          ['vars.hijack_dns_enabled']);
    });

    test('gvisor и mixed читаются как go и отброшенными не считаются',
        () async {
      for (final name in ['gvisor', 'mixed']) {
        await import(mine());
        final answer = await import({
          'storage_version': 1,
          'vars': {'tun_stack': name},
        });
        expect(dropped(answer), isEmpty, reason: name);
        expect((await SettingsStorage.getAllVars())['tun_stack'], 'go',
            reason: name);
      }
    });

    test('свой снимок возвращается без отброшенных', () async {
      await import(mine());
      final raw = await SettingsStorage.exportRaw();
      expect(dropped(await import(raw)), isEmpty);
      expect(await SettingsStorage.exportRaw(), raw);
    });
  });
}
