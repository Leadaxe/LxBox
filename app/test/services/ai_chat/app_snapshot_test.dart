// 802 — снимок данных: серверы разобранными узлами, ключи метками, большой
// список кратко.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/services/ai_chat/app_snapshot.dart';
import 'package:lxbox/services/ai_chat/batch_runner.dart';
import 'package:lxbox/services/ai_chat/data_kinds.dart';
import 'package:lxbox/services/ai_chat/secret_labels.dart';
import 'package:lxbox/services/ai_chat/secret_sources.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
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
