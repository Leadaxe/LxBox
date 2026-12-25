// 802 — снимок данных: серверы разобранными узлами, ключи метками, большой
// список кратко.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/core_reject_verdict.dart';
import 'package:lxbox/models/home_state.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/node_warning.dart';
import 'package:lxbox/models/server_list.dart';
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

  test('больше 50 — краткий список, не больше 200', () async {
    final servers = (await config(230))['servers'] as Map;
    expect([servers['total'], servers['listed'], servers['full']],
        [230, 200, false]);
    expect(servers['items'], hasLength(200));
    expect(((servers['items'] as List).first as Map).keys,
        ['source', 'source_id', 'tag', 'type', 'server', 'enabled', 'in_config']);
  });

  test('свой сервер и папка за большой подпиской — первыми, прочие по источникам',
      () async {
    final lists = [
      subscription('s1', [for (var i = 0; i < 230; i++) wgNode('wg-$i')]),
      userServer('u1', wgNode('my-server')),
      folder('f1', 'Work', [member(wgNode('in-folder'))]),
      subscription('s2', [wgNode('last-1'), wgNode('last-2')]),
    ];
    await SettingsStorage.saveServerLists(lists);
    DebugRegistry.I.sub!.debugSetEntries(
        [for (final l in lists) SubscriptionEntry(list: l)]);
    final servers = ((await snapshot.build({AiDataKind.config}))['config']
        as Map)['servers'] as Map;
    final items = servers['items'] as List;
    expect([for (final n in items.take(3)) (n as Map)['tag']],
        ['my-server', 'in-folder', 'wg-0']);
    expect([servers['total'], servers['listed']], [234, 200]);
    expect([
      for (final x in servers['not_listed'] as List)
        [(x as Map)['source_id'], x['count'], x['enabled']],
    ], [
      ['s1', 32, 32],
      ['s2', 2, 2],
    ]);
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
    // Включённые первыми, в каждой части сначала свои.
    expect(s.keys, [
      'on', 'on-sub', // включённые
      'off-own', 'off-member', 'by-folder', 'both', 'off-sub',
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
    expect([for (final n in s.values) n['in_config']], [true, false, false]);
    expect((s['lost']!['not_in_config_because'] as List).single,
        contains('zzz'));
    expect(s['off'], isNot(contains('not_in_config_because')));
    // Настройки новее: про не вошедший пока неизвестно.
    s = await states(lists,
        config: config, built: built, warnings: warnings, stale: true);
    expect([for (final n in s.values) n['in_config']], [true, null, false]);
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

  /// Сводка с [n] серверами, когда сервер чата просит все.
  Future<Map> all(int n, {int? room}) async {
    await config(n);
    final c = (await snapshot
        .build({AiDataKind.config}, allServers: true, room: room))['config'];
    if (room != null) {
      expect(utf8.encode(jsonEncode(c)).length, lessThanOrEqualTo(room));
    }
    return (c as Map)['servers'] as Map;
  }

  test('просят все — целиком, ключи метками', () async {
    final s = await all(1000);
    expect([s['total'], s['listed'], s['full']], [1000, 1000, true]);
    expect(s, isNot(contains('not_listed')));
    final items = s['items'] as List;
    expect(items, hasLength(1000));
    expect(jsonEncode(items.last), contains('192.0.2.1'));
    // По этим полям сервер чата считает серверы, не читая тел.
    expect((items.last as Map).keys,
        containsAll(['tag', 'type', 'source', 'enabled', 'in_config']));
    expect(jsonEncode(s), isNot(contains('cHJpdmF0ZUtleUJhc2U2NA==')));
  });

  test('не поместились целиком — все, но коротко', () async {
    final s = await all(1000, room: 250 * 1024);
    expect([s['total'], s['listed'], s['full']], [1000, 1000, false]);
    expect((s['items'] as List).last, isNot(contains('peers')));
  });

  test('не поместились и коротко — сколько вошло, остаток назван', () async {
    final s = await all(1000, room: 40 * 1024);
    final listed = s['listed'] as int;
    expect(listed, inInclusiveRange(50, 400));
    expect(s['items'], hasLength(listed));
    expect(((s['not_listed'] as List).single as Map)['count'], 1000 - listed);
  });

  test('вошли все — перечня не вошедших нет', () async {
    for (final n in [50, 200]) {
      expect(((await config(n))['servers'] as Map).keys,
          isNot(contains('not_listed')));
    }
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

  test('история Wi-Fi с настройками не уходит', () async {
    await SettingsStorage.setVar('wifi_history', '[{"ssid":"HomeNet"}]');
    expect(jsonEncode(await config(1)), isNot(contains('HomeNet')));
  });

  test('журнал — только ошибки и предупреждения', () async {
    final out = await snapshot.build({AiDataKind.logs});
    for (final e in out['logs'] as List) {
      expect((e as Map)['level'], isIn(['error', 'warning']));
    }
  });
}
