// 802 — снимок данных: серверы разобранными узлами, ключи метками, большой
// список кратко.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/core_reject_verdict.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/home_state.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/node_warning.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/source_replace.dart';
import 'package:lxbox/services/ai_chat/app_snapshot.dart';
import 'package:lxbox/services/ai_chat/batch_runner.dart';
import 'package:lxbox/services/ai_chat/data_kinds.dart';
import 'package:lxbox/services/ai_chat/secret_labels.dart';
import 'package:lxbox/services/ai_chat/secret_sources.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/serializers/home_state.dart';
import 'package:lxbox/services/settings_storage.dart';

import '../../contract_paths.dart';
import '../assistant/assistant_fixtures.dart';

void main() {
  late AiSecretLabels labels;
  late AiAppSnapshot snapshot;

  setUpAll(loadTestRegistry);
  setUp(() async {
    await setUpTempStorage();
    labels = AiSecretLabels();
    final collect = AiSecretCollector(labels).collect;
    snapshot = AiAppSnapshot(
      labels: labels,
      collectSecrets: collect,
      runner: AiBatchRunner(labels: labels, collectSecrets: collect),
    );
    DebugRegistry.I.home = HomeController();
    DebugRegistry.I.sub = SubscriptionController();
  });
  tearDown(() {
    DebugRegistry.I.home?.dispose();
    DebugRegistry.I.sub?.dispose();
    DebugRegistry.I.home = null;
    DebugRegistry.I.sub = null;
  });

  Future<Map> config(int nodes) async {
    final sub = subscription(
        's1', [for (var i = 0; i < nodes; i++) wgNode('wg-$i')]);
    await SettingsStorage.saveServerLists([sub]);
    DebugRegistry.I.sub!.debugSetEntries([SubscriptionEntry(list: sub)]);
    final out = await snapshot.build({AiDataKind.config});
    expect(out.keys, ['config']);
    return out['config'] as Map;
  }

  test('до 50 серверов — целиком, без ключей и ссылки подписки', () async {
    final c = await config(50);
    final servers = c['servers'] as Map;
    expect([servers['total'], servers['listed'], servers['full']],
        [50, 50, true]);
    final first = (servers['items'] as List).first as Map;
    expect(first['source'], isNotEmpty);
    expect(jsonEncode(first), contains('192.0.2.1'));
    final text = jsonEncode(c);
    expect(text, isNot(contains('cHJpdmF0ZUtleUJhc2U2NA==')));
    expect(text, isNot(contains('example.com/s1')));
  });

  test('снятые настройки буферов WireGuard: в хранилище есть, помощница не видит',
      () async {
    await SettingsStorage.setVar('wg_read_datagram_count', '2');
    await SettingsStorage.setVar('wg_connected_socket', 'true');
    final c = await config(1);
    expect(c['vars'], containsPair('wg_connected_socket', 'true'));
    expect(c['vars'], isNot(contains('wg_read_datagram_count')));
    expect(await SettingsStorage.getAllVars(),
        isNot(contains('wg_read_datagram_count')));
    expect(await SettingsStorage.getVar('wg_read_datagram_count', ''), '2');
  });

  // 790 — без имени цели помощница ведёт правило в обход группы папки.
  test('цель правила: у группы папки — её имя, у серверов — своё', () async {
    FolderServers folder(String id, String name, List<String> tags,
            {String prefix = '', SourceReplace? replace}) =>
        FolderServers(
          id: id,
          name: name,
          enabled: true,
          tagPrefix: prefix,
          detourPolicy: DetourPolicy.defaults,
          replace: replace,
          members: [
            for (final t in tags)
              FolderMember(
                  raw: 'trojan://pw@198.51.100.1:443?security=tls#$t'),
          ],
        );
    final lists = [
      folder('f-warp', 'QA WARP', ['WARP-Alpha', 'WARP-Beta'],
          replace: const SourceReplace(mode: ReplaceMode.auto, tag: 'WG')),
      folder('f-big', 'QA Big', ['Big-01', 'Big-02', 'Big-03'], prefix: 'B:'),
      subscription('s1', [wgNode('wg-0')]),
    ];
    await SettingsStorage.saveServerLists(lists);
    DebugRegistry.I.sub!
        .debugSetEntries([for (final l in lists) SubscriptionEntry(list: l)]);
    final c = (await snapshot.build({AiDataKind.config}))['config'] as Map;
    expect({
      for (final x in c['sources'] as List)
        (x as Map)['id']: x['rule_target'],
    }, {'f-warp': 'WG', 'f-big': null, 's1': null});
    expect((c['sources'] as List)[1]['make_group']['path'], '/subs/f-big');
    expect({
      for (final x in (c['servers'] as Map)['items'] as List)
        (x as Map)['tag']: x['rule_target'],
    }, {
      'WARP-Alpha': 'WARP-Alpha',
      'WARP-Beta': 'WARP-Beta',
      'Big-01': 'B: Big-01',
      'Big-02': 'B: Big-02',
      'Big-03': 'B: Big-03',
      // Узел подписки целью правила не бывает.
      'wg-0': null,
    });
  });

  test('Направления: выходы видны и без VPN', () async {
    await SettingsStorage.setDirections(
        [const Direction(tag: 'vpn-1', label: 'VPN ①')]);
    DebugRegistry.I.home!.debugSetConfigRaw(jsonEncode({
      'outbounds': [
        {'type': 'selector', 'tag': 'vpn-1', 'outbounds': ['wg-0', 'wg-1']},
      ],
    }));
    final d = ((await config(2))['directions'] as List).single as Map;
    expect([d['label'], d['exit_count'], d['exits_from'], d['exits']],
        ['VPN ①', 2, 'config', ['wg-0', 'wg-1']]);
    expect(d, isNot(contains('auto_selected')));
    DebugRegistry.I.home!.debugSetConfigRaw(jsonEncode({
      'outbounds': [
        {'type': 'selector', 'tag': 'vpn-1',
         'outbounds': [for (var i = 0; i < 25; i++) 'wg-$i']},
      ],
    }));
    final long = ((await config(2))['directions'] as List).single as Map;
    expect([long['exit_count'], long['exits']], [25, hasLength(20)]);
  });

  test('больше 50 — коротко, но каждый сервер', () async {
    final servers = (await config(1230))['servers'] as Map;
    expect([servers['total'], servers['listed'], servers['full']],
        [1230, 1230, false]);
    expect(servers['items'], hasLength(1230));
    expect(servers, isNot(contains('not_listed')));
    expect(((servers['items'] as List).first as Map).keys,
        ['source', 'source_id', 'tag', 'type', 'server', 'enabled', 'in_config']);
  });

  /// Серверы сводки после сборки [config]; [stale] — настройки новее её.
  Future<Map<String, Map>> states(List<ServerList> lists,
      {Map<String, Object?>? config,
      Map<String, NodeSpec> built = const {},
      Map<String, List<NodeWarning>> warnings = const {},
      bool stale = false}) async {
    await SettingsStorage.saveServerLists(lists);
    DebugRegistry.I.home!
        .debugSetConfigRaw(config == null ? '' : jsonEncode(config));
    DebugRegistry.I.sub!
      ..debugSetEntries([for (final l in lists) SubscriptionEntry(list: l)])
      ..debugSetLastEmittedTagMap(built)
      ..debugSetLastBuildWarningsByTag(warnings)
      ..configDirty = stale;
    final c = (await snapshot.build({AiDataKind.config}))['config'] as Map;
    expect((c['servers'] as Map)['config_stale'], stale);
    return {
      for (final n in (c['servers'] as Map)['items'] as List)
        (n as Map)['tag'] as String: n,
    };
  }

  test('выключен сам, выключен источник, выключен член папки', () async {
    final off = wgNode('off-sub');
    final s = await states([
      subscription('s1', [off, wgNode('on-sub')], disabled: {'off-sub': DateTime(2026)}),
      userServer('u1', wgNode('off-own'), enabled: false),
      folder('f1', 'Work',
          [member(wgNode('off-member'), enabled: false), member(wgNode('on'))]),
      folder('f2', 'Off', [
        member(wgNode('by-folder')),
        member(wgNode('both'), enabled: false),
      ], enabled: false),
    ]);
    // Свои, папки, подписки; внутри вида сначала включённые.
    expect(s.keys, [
      'off-own',
      'on', 'off-member', 'by-folder', 'both',
      'on-sub', 'off-sub',
    ]);
    expect({for (final e in s.entries) e.key: e.value['off_by']}, {
      'on': null,
      'on-sub': null,
      'off-own': 'server',
      'off-member': 'server',
      'by-folder': 'source',
      'both': 'both',
      'off-sub': 'server',
    });
    expect(s['on']!['enabled'], isTrue);
    expect(s['off-member']!['enabled'], isFalse);
    // Конфига ещё не собирали.
    expect(s['on']!['in_config'], isNull);
  });

  test('попал ли в конфиг и почему нет', () async {
    final a = wgNode('a'), lost = wgNode('lost');
    final lists = [
      subscription('s1', [a, lost]),
      userServer('u1', wgNode('off'), enabled: false),
    ];
    final config = {
      'endpoints': [
        {'type': 'wireguard', 'tag': 'a-1'},
      ],
    };
    final built = {'a-1': a, 'lost': lost};
    final warnings = {
      'lost': <NodeWarning>[const UnsupportedProtocolWarning('zzz')],
    };
    var s = await states(lists,
        config: config, built: built, warnings: warnings);
    expect([for (final n in s.values) n['in_config']], [false, true, false]);
    expect((s['lost']!['not_in_config_because'] as List).single,
        contains('zzz'));
    expect(s['off'], isNot(contains('not_in_config_because')));
    // Настройки новее: в прежнем конфиге его нет, и сказано почему.
    s = await states(lists,
        config: config, built: built, warnings: warnings, stale: true);
    expect([for (final n in s.values) n['in_config']], [false, true, false]);
    expect(s['lost']!['not_in_config_because'],
        contains(contains('settings are newer')));
  });

  test('выключило приложение по ответу ядра — причина дословно', () async {
    final n = wgNode('bad');
    final s = await states([
      UserServer(
        id: 'u1',
        name: '',
        enabled: false,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        nodes: [n],
        warnings: [StoredWarning.coreRejected('unknown outbound type: x')],
      ),
    ]);
    expect(s['bad']!['off_reason'], 'unknown outbound type: x');
  });

  /// Сводка, когда сервер чата просит все серверы.
  Future<Map> all(List<ServerList> lists, {int? room}) async {
    await SettingsStorage.saveServerLists(lists);
    DebugRegistry.I.sub!.debugSetEntries(
        [for (final l in lists) SubscriptionEntry(list: l)]);
    final c = (await snapshot
        .build({AiDataKind.config}, allServers: true, room: room))['config'];
    if (room != null) {
      expect(utf8.encode(jsonEncode(c)).length, lessThanOrEqualTo(room));
    }
    return c as Map;
  }

  List<NodeSpec> many(int n) => [for (var i = 0; i < n; i++) wgNode('wg-$i')];

  test('просят все — целиком, ключи метками, порядок разделов', () async {
    final c = await all([
      subscription('s1', many(500)),
      folder('f1', 'Work', [member(wgNode('in-folder'))]),
      userServer('u1', wgNode('mine')),
    ]);
    expect(c.keys.first, 'servers');
    expect([for (final x in c['sources'] as List) (x as Map)['kind']],
        ['server', 'folder', 'subscription']);
    final s = c['servers'] as Map;
    expect([s['total'], s['listed'], s['full']], [502, 502, true]);
    expect(s, isNot(contains('not_listed')));
    final items = s['items'] as List;
    expect([for (final x in items.take(3)) (x as Map)['tag']],
        ['mine', 'in-folder', 'wg-0']);
    expect(jsonEncode(items.last), contains('192.0.2.1'));
    // По этим полям сервер чата считает серверы, не читая тел.
    expect((items.last as Map).keys,
        containsAll(['tag', 'type', 'source', 'enabled', 'in_config']));
    expect(jsonEncode(c), isNot(contains('cHJpdmF0ZUtleUJhc2U2NA==')));
    expect(jsonEncode(c), isNot(contains('example.com/s1')));
  });

  test('подписка с GitHub: ссылка открыта, тел нет, строки всех есть', () async {
    const url = 'https://raw.githubusercontent.com/a/b/main/list.txt';
    SubscriptionServers at(String url) =>
        subscription('s1', many(700)).copyWith(url: url);
    var c = await all([at(url)]);
    final s = c['servers'] as Map;
    expect([s['total'], s['listed']], [700, 700]);
    expect((s['items'] as List).first, isNot(contains('peers')));
    final source = (c['sources'] as List).single as Map;
    expect([source['url'], source['bodies']], [url, false]);
    // С ключом в ссылке сервер чата файла не откроет.
    c = await all([at('$url?token=abcdef0123456789abcdef')]);
    expect(((c['sources'] as List).single as Map), isNot(contains('bodies')));
    expect(jsonEncode(c), isNot(contains('abcdef0123456789abcdef')));
  });

  test('больше 500 из непонятного источника: включённые, прочие числом',
      () async {
    final c = await all([
      subscription('s1', many(600), disabled: {
        for (var i = 10; i < 600; i++) 'wg-$i': DateTime(2026),
      }),
    ]);
    final s = c['servers'] as Map;
    expect([s['total'], s['listed']], [600, 10]);
    expect((s['not_listed'] as List).single,
        allOf(containsPair('count', 590), containsPair('enabled', 0)));
    // Такой список — публичный файл: ссылка открыта, но только здесь.
    expect(((c['sources'] as List).single as Map)['url'],
        'https://example.com/s1');
    expect(labels.maskText('see https://example.com/s1'),
        isNot(contains('example.com/s1')));
    expect(jsonEncode(await snapshot.build({AiDataKind.config})),
        isNot(contains('example.com/s1')));
  });

  test('имя и пароль в открытой ссылке вырезаны', () async {
    final c = await all([
      subscription('s1', many(501))
          .copyWith(url: 'https://me:pa55@h.example/list?k=1'),
      subscription('s2', many(500)),
    ]);
    final urls = [for (final x in c['sources'] as List) (x as Map)['url']];
    expect(urls.first, 'https://***@h.example/list?k=1');
    expect(urls.last, isNot(contains('/s2')));
    expect(jsonEncode(c), isNot(contains('pa55')));
  });

  test('не поместились целиком — все, но коротко', () async {
    final s = (await all([subscription('s1', many(500))],
        room: 130 * 1024))['servers'] as Map;
    expect([s['total'], s['listed'], s['full']], [500, 500, false]);
    expect((s['items'] as List).last, isNot(contains('peers')));
  });

  test('не поместились и коротко — первыми уходят выключенные', () async {
    final s = (await all([
      subscription('s1', many(400), disabled: {
        for (var i = 0; i < 300; i++) 'wg-$i': DateTime(2026),
      }),
    ], room: 40 * 1024))['servers'] as Map;
    final listed = s['listed'] as int;
    expect(listed, inInclusiveRange(100, 399));
    expect((s['items'] as List).take(100).every((x) => (x as Map)['enabled']),
        isTrue);
    expect((s['not_listed'] as List).single,
        allOf(containsPair('count', 400 - listed), containsPair('enabled', 0)));
  });

  test('VPN выключен: число узлов в ядре неизвестно, в настройках — есть',
      () async {
    expect(serializeHomeState(HomeState())['nodes_count'], isNull);
    expect(
        serializeHomeState(HomeState(
            tunnel: TunnelStatus.connected,
            nodes: const ['a', 'b']))['nodes_count'],
        2);
    await config(230);
    final runner = AiBatchRunner(labels: labels, collectSecrets: () async {});
    final state = await runner.read('/state') as Map;
    expect([state['nodes_count'], state['servers_in_settings']], [null, 230]);
  });

  test('узлы выключенной подписки не прочитаны: счёт полный, не вошли — названы',
      () async {
    await config(3);
    final sub = DebugRegistry.I.sub!;
    sub.debugSetEntries([
      ...sub.entries,
      SubscriptionEntry(
          list: subscription('s2', const [])
              .copyWith(enabled: false, lastNodeCount: 66)),
      SubscriptionEntry(list: subscription('s3', const [])),
    ]);
    final runner = AiBatchRunner(labels: labels, collectSecrets: () async {});
    expect((await runner.read('/state') as Map)['servers_in_settings'], 69);
    final s = ((await snapshot.build({AiDataKind.config}))['config']
        as Map)['servers'] as Map;
    expect([s['total'], s['listed']], [69, 3]);
    expect((s['not_listed'] as List).single, {
      'source': anything,
      'source_id': 's2',
      'count': 66,
      'enabled': 0,
      'not_loaded': true,
    });
  });

  test('история Wi-Fi с настройками не уходит', () async {
    await SettingsStorage.setVar('wifi_history', '[{"ssid":"HomeNet"}]');
    expect(jsonEncode(await config(1)), isNot(contains('HomeNet')));
  });

  test('имя сети из истории прячется и там, где поля нет', () async {
    await SettingsStorage.setVar(
        'wifi_history', '[{"ssid":"HomeNet5","bssid":"aa:bb:cc:dd:ee:0f"}]');
    await config(1);
    expect(jsonEncode(snapshot.labels.maskWifi('joined HomeNet5')),
        isNot(contains('HomeNet5')));
  });

  test('журнал — только ошибки и предупреждения', () async {
    final out = await snapshot.build({AiDataKind.logs});
    for (final e in out['logs'] as List) {
      expect((e as Map)['level'], isIn(['error', 'warning']));
    }
  });
}
