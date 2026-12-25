// 802 — снимок данных: серверы разобранными узлами, ключи метками, большой
// список кратко.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/home_state.dart';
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
        ['source', 'source_id', 'tag', 'type', 'server']);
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
        [(x as Map)['source_id'], x['count']],
    ], [
      ['s1', 32],
      ['s2', 2],
    ]);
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
