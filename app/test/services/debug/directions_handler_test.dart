// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/dns_ref.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/debug/context.dart';
import 'package:lxbox/services/debug/contract/errors.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/handlers/directions.dart';
import 'package:lxbox/services/debug/transport/request.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/direction_facts.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/vpn/cc_channel.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String tempRoot;
  _FakePathProvider(this.tempRoot);
  @override
  Future<String?> getApplicationSupportPath() async => '$tempRoot/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$tempRoot/docs';
}

/// §238 — `/directions/*` handler поверх реального SettingsStorage
/// (temp-dir через fake path provider, как в folder_test.dart).
void main() {
  late Directory tempDir;

  DebugContext ctx() => DebugContext(
    registry: DebugRegistry.I,
    appStartedAt: DateTime.utc(2026, 7, 4),
  );

  DebugRequest req(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String> query = const {},
  }) => DebugRequest.forTest(
    method: method,
    path: path,
    query: query,
    body: body == null ? const [] : utf8.encode(jsonEncode(body)),
  );

  Map<String, dynamic> asMap(DebugResponse r) =>
      (r as JsonResponse).body as Map<String, dynamic>;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('directions_handler_');
    await Directory('${tempDir.path}/docs').create();
    await Directory('${tempDir.path}/support').create();
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
    // Инвариант продукта: vpn-1 существует всегда (обычно — из миграции).
    await SettingsStorage.setDirections([
      const Direction(tag: 'vpn-1', label: 'VPN ①'),
    ]);
  });

  tearDown(() async {
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  test('GET /directions — список storage-shape', () async {
    final r = await directionsHandler(req('GET', '/directions'), ctx());
    final list = (r as JsonResponse).body as List;
    expect(list, hasLength(1));
    expect((list.single as Map)['tag'], 'vpn-1');
  });

  test('выходы: без VPN из собранного конфига, с ним — из работающего; '
      'не знаем — null, а не ноль', () async {
    await SettingsStorage.setDirections([
      const Direction(tag: 'vpn-1', label: 'VPN ①'),
      const Direction(tag: 'off', label: 'Off', enabled: false),
      const Direction(tag: 'none', label: 'None'),
    ]);
    final home = HomeController();
    DebugRegistry.I.home = home;
    addTearDown(() {
      DebugRegistry.I.home = null;
      SettingsStorage.configDirty = false;
      home.dispose();
    });
    SettingsStorage.configDirty = false;
    String config(int n) => jsonEncode({
          'outbounds': [
            {'type': 'selector', 'tag': 'vpn-1',
             'outbounds': [for (var i = 0; i < n; i++) 's$i']},
            {'type': 'selector', 'tag': 'none', 'outbounds': <String>[]},
          ],
        });
    Future<Map<String, List<Object?>>> got() async => {
          for (final d in ((await directionsHandler(
                  req('GET', '/directions'), ctx())) as JsonResponse).body as List)
            '${(d as Map)['tag']}': [
              d['exit_count'], d['exits_from'], (d['exits'] as List?)?.length,
              d['config_stale'],
            ],
        };

    expect((await got())['vpn-1'], [null, '', null, null], reason: 'не собирали');
    home.debugSetConfigRaw(config(60));
    expect(await got(), {
      'vpn-1': [60, 'config', 50, null],
      'off': [null, '', null, null],
      'none': [0, 'config', 0, null],
    });
    final one = asMap(await directionsHandler(req('GET', '/directions/vpn-1'), ctx()));
    expect(one['exits'], [for (var i = 0; i < 60; i++) 's$i']);
    SettingsStorage.configDirty = true;
    expect((await got())['vpn-1'], [60, 'config', 50, true]);
    SettingsStorage.configDirty = false;
    home
      ..debugSeedNodeState(group: 'vpn-1', activeNode: 's0')
      ..debugSetRunningConfigRaw(config(2));
    expect((await got())['vpn-1'], [2, 'core', 2, null]);
    home.debugSeedNodeState(group: 'vpn-1', activeNode: 's0', tunnelUp: false);
    expect((await got())['vpn-1'], [60, 'config', 50, null]);
  });

  test('ответ GET уходит обратно в PATCH и POST: сведения о работе '
      'пропускаются и не хранятся', () async {
    final home = HomeController();
    DebugRegistry.I.home = home;
    addTearDown(() {
      DebugRegistry.I.home = null;
      SettingsStorage.configDirty = false;
      home.dispose();
    });
    final config = jsonEncode({
      'outbounds': [
        {'type': 'selector', 'tag': 'vpn-1', 'outbounds': ['vpn-1-auto', 'nl']},
      ],
    });
    home
      ..debugSetConfigRaw(config)
      ..debugSetCcGroups([
        const CcGroup(
            tag: 'vpn-1', type: 'Selector', selectable: true,
            selected: 'vpn-1-auto', isExpand: false, items: []),
      ]);
    Future<List<Object?>> stored() async =>
        (await SettingsStorage.exportRaw())['directions'] as List;
    for (final on in [true, false]) {
      home.debugSeedNodeState(
          group: 'vpn-1', activeNode: 'vpn-1-auto', tunnelUp: on);
      if (on) home.debugSetRunningConfigRaw(config);
      SettingsStorage.configDirty = true;
      final shown =
          asMap(await directionsHandler(req('GET', '/directions/vpn-1'), ctx()));
      expect({...shown.keys}.intersection(kDirectionFacts),
          on ? kDirectionFacts : kDirectionFacts.difference({'auto_selected'}));
      final before = jsonEncode(await stored());
      await directionsHandler(
          req('PATCH', '/directions/vpn-1', body: shown), ctx());
      expect(jsonEncode(await stored()), before);
      await directionsHandler(
          req('POST', '/directions', body: {...shown, 'tag': 'copy-$on'}), ctx());
      final copy = (await stored()).last as Map;
      expect(copy['tag'], 'copy-$on');
      expect({...copy.keys}.intersection(kDirectionFacts), isEmpty);
    }
  });

  test('auto_selected: выбран ли автоузел; не знаем — поля нет', () async {
    final home = HomeController();
    DebugRegistry.I.home = home;
    addTearDown(() {
      DebugRegistry.I.home = null;
      home.dispose();
    });
    Future<List<Object?>> got() async => [
          for (final r in [
            ((await directionsHandler(req('GET', '/directions'), ctx()))
                as JsonResponse).body as List,
            [asMap(await directionsHandler(req('GET', '/directions/vpn-1'), ctx()))],
          ])
            (r.single as Map).containsKey('auto_selected')
                ? (r.single as Map)['auto_selected']
                : 'absent',
        ];
    void groups(List<String> selected) => home.debugSetCcGroups([
          for (final s in selected)
            CcGroup(
                tag: 'vpn-1', type: 'Selector', selectable: true, selected: s,
                isExpand: false, items: const []),
        ]);

    expect(await got(), ['absent', 'absent']);
    home.debugSeedNodeState(group: 'vpn-1', activeNode: 'nl');
    expect(await got(), ['absent', 'absent'], reason: 'групп ещё нет');
    groups(['']);
    expect(await got(), ['absent', 'absent']);
    groups(['vpn-1-auto']);
    expect(await got(), [true, true]);
    groups(['nl']);
    expect(await got(), [false, false]);
    home.debugSeedNodeState(group: 'vpn-1', activeNode: 'nl', tunnelUp: false);
    expect(await got(), ['absent', 'absent'], reason: 'VPN выключен');
  });

  test(
    'POST /directions — первый свободный vpn-N + PATCH-поля в один вызов',
    () async {
      final r = await directionsHandler(
        req(
          'POST',
          '/directions',
          body: {
            'label': 'Germany',
            'node_filter': 'DE|Frankfurt',
            'auto': {'interval': '3m'},
          },
        ),
        ctx(),
      );
      expect((r as JsonResponse).status, 201);
      final body = r.body as Map<String, dynamic>;
      expect(body['tag'], 'vpn-2');
      expect(body['label'], 'Germany');
      expect(body['node_filter'], 'DE|Frankfurt');
      expect((body['auto'] as Map)['interval'], '3m');
      // Немодифицированные auto-поля — дефолты, не null.
      expect((body['auto'] as Map)['tolerance'], 50);
      // §612 — новый автовыбор без `mode` в body получает kNewAutoMode.
      expect((body['auto'] as Map)['mode'], kNewAutoMode.wire);

      final stored = await SettingsStorage.getDirections();
      expect(stored.map((c) => c.tag), ['vpn-1', 'vpn-2']);
    },
  );

  test('§393 A3 — POST /directions без лимита: 11-е создаётся', () async {
    for (var i = 0; i < 10; i++) {
      await directionsHandler(req('POST', '/directions'), ctx());
    }
    final stored = await SettingsStorage.getDirections();
    expect(stored.length, kMaxDirections + 1);
    expect(stored.last.tag, 'vpn-11');
    expect(stored.last.label, 'VPN 11'); // кружок-цифра кончилась на ⑩
  });

  test('§393 A3 — POST /directions с кастомным тегом', () async {
    final r = await directionsHandler(
      req('POST', '/directions', body: {'tag': 'ru-exit', 'label': 'Russia'}),
      ctx(),
    );
    expect(asMap(r)['tag'], 'ru-exit');
    expect(asMap(r)['label'], 'Russia');
  });

  test('§393 A3 — POST /directions с занятым/служебным тегом → 409', () async {
    for (final bad in ['vpn-1', 'direct-out', 'block', 'vpn-1-auto', '  ']) {
      await expectLater(
        directionsHandler(
          req('POST', '/directions', body: {'tag': bad}),
          ctx(),
        ),
        throwsA(isA<Conflict>()),
        reason: bad,
      );
    }
  });

  test('§393 A3 — PATCH тега по-прежнему запрещён (immutable)', () async {
    await expectLater(
      directionsHandler(
        req('PATCH', '/directions/vpn-1', body: {'tag': 'x'}),
        ctx(),
      ),
      throwsA(isA<BadRequest>()),
    );
  });

  test('§393 A3 — include принимается PATCH и POST', () async {
    await directionsHandler(req('POST', '/directions'), ctx()); // vpn-2
    final r = await directionsHandler(
      req(
        'PATCH',
        '/directions/vpn-2',
        body: {
          'include': ['vpn-1'],
        },
      ),
      ctx(),
    );
    expect(asMap(r)['include'], ['vpn-1']);
    final stored = await SettingsStorage.getDirections();
    expect(stored.firstWhere((c) => c.tag == 'vpn-2').include, ['vpn-1']);
  });

  test('GET /directions/{tag} — single + 404 на неизвестный', () async {
    final r = await directionsHandler(req('GET', '/directions/vpn-1'), ctx());
    expect(asMap(r)['tag'], 'vpn-1');
    await expectLater(
      directionsHandler(req('GET', '/directions/vpn-9'), ctx()),
      throwsA(isA<NotFound>()),
    );
  });

  group('PATCH /directions/{tag}', () {
    test('частичный update не трогает прочие поля', () async {
      await directionsHandler(
        req('POST', '/directions', body: {'node_filter': 'NL'}),
        ctx(),
      );
      final r = await directionsHandler(
        req('PATCH', '/directions/vpn-2', body: {'label': 'Renamed'}),
        ctx(),
      );
      final body = asMap(r);
      expect(body['label'], 'Renamed');
      expect(body['node_filter'], 'NL');
    });

    test('auto — merge, не replace; auto:null снимает галку', () async {
      await directionsHandler(
        req(
          'POST',
          '/directions',
          body: {
            'auto': {'url': 'https://ping.example/gen204', 'interval': '9m'},
          },
        ),
        ctx(),
      );
      // Merge: меняем tolerance — url/interval сохраняются.
      final r1 = await directionsHandler(
        req(
          'PATCH',
          '/directions/vpn-2',
          body: {
            'auto': {'tolerance': 100},
          },
        ),
        ctx(),
      );
      final auto1 = asMap(r1)['auto'] as Map;
      expect(auto1['url'], 'https://ping.example/gen204');
      expect(auto1['interval'], '9m');
      expect(auto1['tolerance'], 100);
      // §612 — режим из создания (kNewAutoMode) переживает merge-PATCH.
      expect(auto1['mode'], kNewAutoMode.wire);

      // Вложенный balancer тоже мержится.
      final r2 = await directionsHandler(
        req(
          'PATCH',
          '/directions/vpn-2',
          body: {
            'auto': {
              'mode': 'round_robin',
              'balancer': {'pool': 4},
            },
          },
        ),
        ctx(),
      );
      final auto2 = asMap(r2)['auto'] as Map;
      expect(auto2['mode'], 'balancer'); // §773 — синоним формы 1 пишется именем формы 2
      expect((auto2['balancer'] as Map)['pool'], 4);
      expect(auto2['url'], 'https://ping.example/gen204');

      // null — снять галку.
      final r3 = await directionsHandler(
        req('PATCH', '/directions/vpn-2', body: {'auto': null}),
        ctx(),
      );
      expect(asMap(r3)['auto'], isNull);
    });

    test('vpn-1 нельзя выключить → 409', () async {
      await expectLater(
        directionsHandler(
          req('PATCH', '/directions/vpn-1', body: {'enabled': false}),
          ctx(),
        ),
        throwsA(isA<Conflict>()),
      );
    });

    test('tag immutable → 400; битый regex → 400', () async {
      await expectLater(
        directionsHandler(
          req('PATCH', '/directions/vpn-1', body: {'tag': 'vpn-5'}),
          ctx(),
        ),
        throwsA(isA<BadRequest>()),
      );
      await expectLater(
        directionsHandler(
          req('PATCH', '/directions/vpn-1', body: {'node_filter': '('}),
          ctx(),
        ),
        throwsA(isA<BadRequest>()),
      );
    });

    test('выключение Направления деградирует route_final на vpn-1', () async {
      await directionsHandler(req('POST', '/directions'), ctx());
      await SettingsStorage.saveRouteFinal('vpn-2');
      await directionsHandler(
        req('PATCH', '/directions/vpn-2', body: {'enabled': false}),
        ctx(),
      );
      expect(await SettingsStorage.getRouteFinal(), 'vpn-1');
    });
  });

  group('DELETE /directions/{tag}', () {
    test('удаляет + деградирует ссылки; vpn-1 → 409; unknown → 404', () async {
      await directionsHandler(req('POST', '/directions'), ctx());
      await SettingsStorage.saveRouteFinal('vpn-2');

      final r = await directionsHandler(
        req('DELETE', '/directions/vpn-2'),
        ctx(),
      );
      expect(asMap(r)['ok'], isTrue);
      expect((await SettingsStorage.getDirections()).map((c) => c.tag), [
        'vpn-1',
      ]);
      expect(await SettingsStorage.getRouteFinal(), 'vpn-1');

      await expectLater(
        directionsHandler(req('DELETE', '/directions/vpn-1'), ctx()),
        throwsA(isA<Conflict>()),
      );
      await expectLater(
        directionsHandler(req('DELETE', '/directions/vpn-2'), ctx()),
        throwsA(isA<NotFound>()),
      );
    });

    // Задача 783 — ?target=: правила, route_final и DNS (и ссылки на
    // `-auto`) переходят на одну цель; без параметра — vpn-1.
    test('?target= переводит rules, route_final и DNS на выбранную цель',
        () async {
      await directionsHandler(req('POST', '/directions'), ctx()); // vpn-2
      await directionsHandler(req('POST', '/directions'), ctx()); // vpn-3
      await SettingsStorage.saveRouteFinal('vpn-2-auto');
      await SettingsStorage.saveDnsServers([
        const DnsServerInline(
            enabled: true,
            tag: 'doh',
            body: {'type': 'https', 'server': '1.1.1.1', 'detour': 'vpn-2'}),
      ]);
      final r = await directionsHandler(
        req('DELETE', '/directions/vpn-2', query: {'target': 'vpn-3'}),
        ctx(),
      );
      final healed = asMap(r)['healed'] as Map;
      expect(healed['target'], 'vpn-3');
      expect(healed['rules'], 1);
      expect(healed['dns_servers'], 1);
      expect(await SettingsStorage.getRouteFinal(), 'vpn-3');
      final dns = (await SettingsStorage.getDnsServers()).single
          as DnsServerInline;
      expect(dns.body['detour'], 'vpn-3');
    });

    test('?target= не из целей правила → 400, ничего не удалено', () async {
      await directionsHandler(req('POST', '/directions'), ctx()); // vpn-2
      for (final bad in ['vpn-2', 'vpn-2-auto', 'nope']) {
        await expectLater(
          directionsHandler(
              req('DELETE', '/directions/vpn-2', query: {'target': bad}),
              ctx()),
          throwsA(isA<BadRequest>()),
        );
      }
      expect((await SettingsStorage.getDirections()).map((c) => c.tag),
          ['vpn-1', 'vpn-2']);
    });
  });

  group('§248/§274 — detour-роль Направления', () {
    test('GET/PATCH roundtrip поля detour', () async {
      await directionsHandler(req('POST', '/directions'), ctx()); // vpn-2
      final r1 = await directionsHandler(
        req('PATCH', '/directions/vpn-2', body: {'detour': true}),
        ctx(),
      );
      expect(asMap(r1)['detour'], isTrue);
      final r2 = await directionsHandler(
        req('GET', '/directions/vpn-2'),
        ctx(),
      );
      expect(asMap(r2)['detour'], isTrue);
      // Снятие роли — тем же полем.
      final r3 = await directionsHandler(
        req('PATCH', '/directions/vpn-2', body: {'detour': false}),
        ctx(),
      );
      expect(asMap(r3)['detour'], isFalse);
    });

    test('vpn-1 может стать detour (решение 13.12.2026)', () async {
      final r = await directionsHandler(
        req('PATCH', '/directions/vpn-1', body: {'detour': true}),
        ctx(),
      );
      expect(asMap(r)['detour'], isTrue);
    });

    test('detour + include_block в одном body — совместимы (§274)', () async {
      await directionsHandler(req('POST', '/directions'), ctx()); // vpn-2
      final r = await directionsHandler(
        req(
          'PATCH',
          '/directions/vpn-2',
          body: {'detour': true, 'include_block': true},
        ),
        ctx(),
      );
      expect(asMap(r)['detour'], isTrue);
      expect(asMap(r)['include_block'], isTrue);
      final stored = (await SettingsStorage.getDirections()).firstWhere(
        (c) => c.tag == 'vpn-2',
      );
      expect(stored.isDetour, isTrue);
      expect(stored.includeBlock, isTrue);
    });

    test(
      'include_block:true на уже-detour Направлении — принимается (§274)',
      () async {
        await directionsHandler(
          req('POST', '/directions', body: {'detour': true}),
          ctx(),
        ); // vpn-2
        final r = await directionsHandler(
          req('PATCH', '/directions/vpn-2', body: {'include_block': true}),
          ctx(),
        );
        expect(asMap(r)['include_block'], isTrue);
        expect(asMap(r)['detour'], isTrue);
      },
    );

    test('detour:true не трогает сохранённый include_block (§274)', () async {
      // Запрет Q1 снят §274: PATCH одним полем detour не нормализует
      // ранее выставленный include_block — галка выживает.
      await directionsHandler(
        req('POST', '/directions', body: {'include_block': true}),
        ctx(),
      );
      final r = await directionsHandler(
        req('PATCH', '/directions/vpn-2', body: {'detour': true}),
        ctx(),
      );
      expect(asMap(r)['detour'], isTrue);
      expect(asMap(r)['include_block'], isTrue);
      final stored = (await SettingsStorage.getDirections()).firstWhere(
        (c) => c.tag == 'vpn-2',
      );
      expect(stored.isDetour, isTrue);
      expect(stored.includeBlock, isTrue);
    });

    test('healed в PATCH: flag-set НЕ лечит rules-ссылки (§274)', () async {
      await directionsHandler(req('POST', '/directions'), ctx()); // vpn-2
      await SettingsStorage.saveRouteFinal('vpn-2');
      final r = await directionsHandler(
        req('PATCH', '/directions/vpn-2', body: {'detour': true}),
        ctx(),
      );
      expect(asMap(r)['healed'], {
        'rules': 0,
        'detours': 0,
        'includes': 0,
        'chain_positions': 0,
        'dns_servers': 0,
      });
      expect(await SettingsStorage.getRouteFinal(), 'vpn-2');
    });

    test('healed в DELETE: rules → vpn-1, detour-ссылки → \'\'', () async {
      await directionsHandler(
        req('POST', '/directions', body: {'detour': true}),
        ctx(),
      ); // vpn-2
      await SettingsStorage.saveRouteFinal('vpn-2'); // Debug API может и так
      await SettingsStorage.saveServerLists([
        UserServer(
          id: 'u1',
          name: 'Solo',
          enabled: true,
          tagPrefix: '',
          detourPolicy: const DetourPolicy(overrideDetour: NodeLink(tag: 'vpn-2')),
          origin: UserSource.paste,
        ),
      ]);

      final r = await directionsHandler(
        req('DELETE', '/directions/vpn-2'),
        ctx(),
      );
      expect(asMap(r)['healed'], {
        'target': 'vpn-1',
        'rules': 1,
        'detours': 1,
        'includes': 0,
        'chain_positions': 0,
        'dns_servers': 0,
      });
      expect(await SettingsStorage.getRouteFinal(), 'vpn-1');
      final solo = (await SettingsStorage.getServerLists()).single;
      expect(solo.detourPolicy.overrideDetour, NodeLink.none);
    });

    test('§393 A3 — healed.includes в DELETE: тег вычеркнут из include '
        'остальных Направлений', () async {
      await directionsHandler(req('POST', '/directions'), ctx()); // vpn-2
      await directionsHandler(
        req(
          'POST',
          '/directions',
          body: {
            'include': ['vpn-2', 'vpn-1'],
          },
        ),
        ctx(),
      ); // vpn-3

      final r = await directionsHandler(
        req('DELETE', '/directions/vpn-2'),
        ctx(),
      );
      expect(asMap(r)['healed'], {
        'target': 'vpn-1',
        'rules': 0,
        'detours': 0,
        'includes': 1,
        'chain_positions': 0,
        'dns_servers': 0,
      });
      final vpn3 = (await SettingsStorage.getDirections()).firstWhere(
        (c) => c.tag == 'vpn-3',
      );
      expect(vpn3.include, ['vpn-1']);
    });

    test(
      '§393 A3 — PATCH enabled:false include НЕ трогает (обратимо)',
      () async {
        await directionsHandler(req('POST', '/directions'), ctx()); // vpn-2
        await directionsHandler(
          req(
            'POST',
            '/directions',
            body: {
              'include': ['vpn-2'],
            },
          ),
          ctx(),
        ); // vpn-3

        final r = await directionsHandler(
          req('PATCH', '/directions/vpn-2', body: {'enabled': false}),
          ctx(),
        );
        expect((asMap(r)['healed'] as Map)['includes'], 0);
        final vpn3 = (await SettingsStorage.getDirections()).firstWhere(
          (c) => c.tag == 'vpn-3',
        );
        expect(vpn3.include, ['vpn-2']);
      },
    );
  });

  group('POST /directions/reorder', () {
    test('переставляет; неполный набор → 400', () async {
      await directionsHandler(req('POST', '/directions'), ctx()); // vpn-2
      await directionsHandler(req('POST', '/directions'), ctx()); // vpn-3

      final r = await directionsHandler(
        req(
          'POST',
          '/directions/reorder',
          body: {
            'order': ['vpn-3', 'vpn-1', 'vpn-2'],
          },
        ),
        ctx(),
      );
      expect(asMap(r)['count'], 3);
      expect((await SettingsStorage.getDirections()).map((c) => c.tag), [
        'vpn-3',
        'vpn-1',
        'vpn-2',
      ]);

      await expectLater(
        directionsHandler(
          req(
            'POST',
            '/directions/reorder',
            body: {
              'order': ['vpn-1', 'vpn-2'],
            },
          ),
          ctx(),
        ),
        throwsA(isA<BadRequest>()),
      );
      await expectLater(
        directionsHandler(
          req(
            'POST',
            '/directions/reorder',
            body: {
              'order': ['vpn-1', 'vpn-2', 'vpn-9'],
            },
          ),
          ctx(),
        ),
        throwsA(isA<BadRequest>()),
      );
    });

    // §673 — правило 026 «Other directions — только выше» держит и reorder.
    test('§673 — порядок со ссылкой include вниз → 409 с парами, '
        'хранилище не меняется; без нарушения → 200', () async {
      await directionsHandler(req('POST', '/directions'), ctx()); // vpn-2
      await directionsHandler(
        req('POST', '/directions', body: {
          'include': ['vpn-2'],
        }),
        ctx(),
      ); // vpn-3 includes vpn-2

      Conflict? err;
      try {
        await directionsHandler(
          req('POST', '/directions/reorder', body: {
            'order': ['vpn-1', 'vpn-3', 'vpn-2'],
          }),
          ctx(),
        );
      } on Conflict catch (e) {
        err = e;
      }
      expect(err, isNotNull);
      expect(err!.status, 409);
      expect(err.toJson()['conflicts'], [
        {'direction': 'vpn-3', 'includes': 'vpn-2', 'reason': 'not_above'},
      ]);
      expect((await SettingsStorage.getDirections()).map((c) => c.tag),
          ['vpn-1', 'vpn-2', 'vpn-3']);

      final r = await directionsHandler(
        req('POST', '/directions/reorder', body: {
          'order': ['vpn-2', 'vpn-3', 'vpn-1'],
        }),
        ctx(),
      );
      expect(r.status, 200);
      expect((await SettingsStorage.getDirections()).map((c) => c.tag),
          ['vpn-2', 'vpn-3', 'vpn-1']);
    });

    test('§673 — ссылка вниз из старого бэкапа reorder не блокирует',
        () async {
      await SettingsStorage.setDirections(const [
        Direction(tag: 'vpn-1', label: 'A', include: ['vpn-3']),
        Direction(tag: 'vpn-2', label: 'B'),
        Direction(tag: 'vpn-3', label: 'C'),
      ]);
      final r = await directionsHandler(
        req('POST', '/directions/reorder', body: {
          'order': ['vpn-2', 'vpn-1', 'vpn-3'],
        }),
        ctx(),
      );
      expect(r.status, 200);
    });
  });

  group('§673 — include в PATCH/POST только на Направления выше', () {
    test('PATCH include вниз / сам себя / неизвестный → 409, не пишется',
        () async {
      await directionsHandler(req('POST', '/directions'), ctx()); // vpn-2
      await directionsHandler(req('POST', '/directions'), ctx()); // vpn-3

      Future<Conflict> patch(List<String> include) async {
        try {
          await directionsHandler(
            req('PATCH', '/directions/vpn-2', body: {'include': include}),
            ctx(),
          );
        } on Conflict catch (e) {
          return e;
        }
        fail('ожидался 409 для $include');
      }

      final e = await patch(['vpn-1', 'vpn-3', 'vpn-2', 'nope']);
      expect(e.status, 409);
      expect(e.toJson()['conflicts'], [
        {'direction': 'vpn-2', 'includes': 'vpn-3', 'reason': 'not_above'},
        {'direction': 'vpn-2', 'includes': 'vpn-2', 'reason': 'self'},
        {'direction': 'vpn-2', 'includes': 'nope', 'reason': 'unknown'},
      ]);
      final vpn2 = (await SettingsStorage.getDirections())
          .firstWhere((c) => c.tag == 'vpn-2');
      expect(vpn2.include, isEmpty);
    });

    test('POST с include на несуществующий тег → 409, не создаётся',
        () async {
      await expectLater(
        directionsHandler(
          req('POST', '/directions', body: {
            'include': ['vpn-7'],
          }),
          ctx(),
        ),
        throwsA(isA<Conflict>()),
      );
      expect((await SettingsStorage.getDirections()).map((c) => c.tag),
          ['vpn-1']);
    });
  });

  /// §275 — зеркальный ресинк `_entries` контроллера после storage-heal
  /// detour-ссылок. Storage лечится сам; без ресинка следующий `_persist()`
  /// воскресил бы вылеченную ссылку на диске (heal показан юзеру и отменён).
  /// Мутации идут через `DirectionMutations`, поэтому разделить heal и ресинк
  /// хендлер не может — тесты пиннят это поведение на всех трёх глаголах.
  group('§275 — detour-ресинк контроллера', () {
    /// Одиночка со stale `overrideDetour` на [tag] + rawBody (без него
    /// `entries` контроллера пусты — нода не парсится).
    UserServer soloWithDetour(String tag) => UserServer(
      id: 'u1',
      name: 'Solo',
      enabled: true,
      tagPrefix: '',
      detourPolicy: DetourPolicy(overrideDetour: NodeLink(tag: tag)),
      origin: UserSource.paste,
      rawBody: 'vless://u-a@h.com:443?type=ws&security=tls#solo-node',
    );

    /// Контроллер, поднятый на том же temp-storage и вложенный в registry —
    /// хендлер берёт его из `ctx.registry.sub`.
    Future<SubscriptionController> seedControllerWithStaleRef(
      String tag,
    ) async {
      await SettingsStorage.saveServerLists([soloWithDetour(tag)]);
      final c = SubscriptionController();
      await c.init();
      expect(
        c.entries.single.list.detourPolicy.overrideDetour,
        NodeLink(tag: tag),
        reason: 'stale-ссылка должна доехать до in-memory entries',
      );
      DebugRegistry.I.sub = c;
      addTearDown(() => DebugRegistry.I.sub = null);
      return c;
    }

    test(
      'POST /directions: heal при enabled:false зеркалится в entries',
      () async {
        // Сценарий restore из backup: ссылка на vpn-2 есть, самого Направления нет.
        final c = await seedControllerWithStaleRef('vpn-2');

        // POST с PATCH-полем enabled:false → disabling-переход → heal обоих
        // родов ссылок. Это достижимый путь до detours > 0 на создании.
        final r = await directionsHandler(
          req('POST', '/directions', body: {'enabled': false}),
          ctx(),
        );
        expect(asMap(r)['healed'], {
          'rules': 0,
          'detours': 1,
          'includes': 0,
          'chain_positions': 0,
          'dns_servers': 0,
        });

        // Storage вылечен...
        final solo = (await SettingsStorage.getServerLists()).single;
        expect(solo.detourPolicy.overrideDetour, NodeLink.none);
        // ...и зеркало контроллера тоже — иначе _persist воскресит ссылку.
        expect(
          c.entries.single.list.detourPolicy.overrideDetour,
          NodeLink.none,
          reason: 'без ресинка следующий _persist воскресил бы vpn-2',
        );
      },
    );

    test(
      'POST /directions: _persist после ресинка не воскрешает ссылку',
      () async {
        final c = await seedControllerWithStaleRef('vpn-2');
        await directionsHandler(
          req('POST', '/directions', body: {'enabled': false}),
          ctx(),
        );

        // Любая контроллерная мутация с _persist пишет entries на диск.
        // §439 — имя одиночного сервера записью не хранится, след записи —
        // выключение.
        await c.toggleAt(0);
        SettingsStorage.resetCacheForTesting(); // читаем реально с диска
        final saved = (await SettingsStorage.getServerLists()).single;
        expect(saved.enabled, isFalse);
        expect(
          saved.detourPolicy.overrideDetour,
          NodeLink.none,
          reason: '_persist после ресинка не должен воскрешать ссылку',
        );
      },
    );

    test('PATCH /directions/{tag}: flag-unset зеркалится в entries', () async {
      await directionsHandler(
        req('POST', '/directions', body: {'detour': true}),
        ctx(),
      ); // vpn-2
      final c = await seedControllerWithStaleRef('vpn-2');

      final r = await directionsHandler(
        req('PATCH', '/directions/vpn-2', body: {'detour': false}),
        ctx(),
      );
      expect(asMap(r)['healed'], {
        'rules': 0,
        'detours': 1,
        'includes': 0,
        'chain_positions': 0,
        'dns_servers': 0,
      });
      expect(c.entries.single.list.detourPolicy.overrideDetour, NodeLink.none);
    });

    test('DELETE /directions/{tag}: heal зеркалится в entries', () async {
      await directionsHandler(
        req('POST', '/directions', body: {'detour': true}),
        ctx(),
      ); // vpn-2
      final c = await seedControllerWithStaleRef('vpn-2');

      final r = await directionsHandler(
        req('DELETE', '/directions/vpn-2'),
        ctx(),
      );
      expect(asMap(r)['healed'], {
        'target': 'vpn-1',
        'rules': 0,
        'detours': 1,
        'includes': 0,
        'chain_positions': 0,
        'dns_servers': 0,
      });
      expect(c.entries.single.list.detourPolicy.overrideDetour, NodeLink.none);
    });

    test('sub == null (UI не готов): heal storage без падения', () async {
      await SettingsStorage.saveServerLists([soloWithDetour('vpn-2')]);
      expect(DebugRegistry.I.sub, isNull);

      final r = await directionsHandler(
        req('POST', '/directions', body: {'enabled': false}),
        ctx(),
      );
      expect(asMap(r)['healed'], {
        'rules': 0,
        'detours': 1,
        'includes': 0,
        'chain_positions': 0,
        'dns_servers': 0,
      });
      final solo = (await SettingsStorage.getServerLists()).single;
      expect(
        solo.detourPolicy.overrideDetour,
        NodeLink.none,
        reason: 'без контроллера нет и entries, которые разъезжаются',
      );
    });
  });
}
