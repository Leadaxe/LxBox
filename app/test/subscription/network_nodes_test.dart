// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/codec/source_record.dart';
import 'package:lxbox/models/core_reject_verdict.dart';
import 'package:lxbox/models/import_rule.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/node_hash.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/subscription/http_cache.dart';
import 'package:lxbox/services/subscription/network_nodes.dart';
import 'package:lxbox/services/workspaces/workspace_store.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../parser/engine_test_setup.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.tempRoot);
  final String tempRoot;
  @override
  Future<String?> getApplicationSupportPath() async => '$tempRoot/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$tempRoot/docs';
}

/// Узел, входящий в чужую сеть, подписка приносит выключенным; включает его
/// человек, и обновление этого не меняет.
void main() {
  setUpAll(loadEngineSections);

  late Directory tmp;
  const url = 'https://example.com/sub';

  Map<String, dynamic> ts(String tag, {String host = 'a'}) =>
      {'type': 'tailscale', 'tag': tag, 'hostname': host};
  Map<String, dynamic> trojan(String tag, {String? detour, String pass = 'p'}) =>
      {
        'type': 'trojan',
        'tag': tag,
        'server': 'a.example.com',
        'server_port': 443,
        'password': pass,
        'detour': ?detour,
      };
  String doc(List<Map<String, dynamic>> nodes) => jsonEncode({
        'endpoints': [
          for (final n in nodes)
            if (n['type'] == 'tailscale') n,
        ],
        'outbounds': [
          for (final n in nodes)
            if (n['type'] != 'tailscale') n,
        ],
      });

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = await Directory.systemTemp.createTemp('lxbox_network_');
    await Directory('${tmp.path}/docs').create();
    await Directory('${tmp.path}/support').create();
    PathProviderPlatform.instance = _FakePathProvider(tmp.path);
    SettingsStorage.resetCacheForTesting();
    SubscriptionController.debugTailscaleStateRoot = '${tmp.path}/support';
    SubscriptionController.debugCoreStopped = () async => true;
  });

  tearDown(() async {
    SubscriptionController.debugTailscaleStateRoot = null;
    SubscriptionController.debugCoreStopped = null;
    try {
      if (tmp.existsSync()) await tmp.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  SubscriptionServers subscription({
    Map<String, DateTime>? known = const {},
    DateTime? lastUpdated,
    List<ImportRule> rules = const [],
  }) =>
      SubscriptionServers(
        id: 's1',
        name: 'Sub',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        url: url,
        lastUpdated: lastUpdated,
        networkNodes: known,
        importRules: rules,
      );

  Future<SubscriptionController> open() async {
    SettingsStorage.resetCacheForTesting();
    final c = SubscriptionController();
    await c.init();
    await c.rehydrationDone;
    return c;
  }

  Future<SubscriptionController> boot(List<ServerList> lists) async {
    await File('${tmp.path}/docs/lxbox_settings.json').writeAsString(jsonEncode({
      'storage_version': 1,
      'sources': [for (final l in lists) sourceToRecord(l)],
    }));
    return open();
  }

  Future<void> refresh(
      SubscriptionController c, List<Map<String, dynamic>> nodes) async {
    c.httpClientForTesting =
        MockClient((_) async => http.Response(doc(nodes), 200));
    await c.refreshEntry(c.entries.first);
  }

  SubscriptionServers listOf(SubscriptionController c) =>
      c.entries.first.list as SubscriptionServers;

  /// Включённые узлы подписки.
  Set<String> on(SubscriptionController c) => {
        for (final id in sourceDisableKeys(listOf(c).nodes).values)
          if (!listOf(c).disabledHashes.containsKey(id)) id,
      };

  Future<void> toggle(SubscriptionController c, String tag) =>
      c.toggleSubscriptionNode(
          0, listOf(c).nodes.firstWhere((n) => n.tag == tag));

  Future<Set<String>> inConfig(SubscriptionController c) async {
    final config = jsonDecode((await c.generateConfig())!) as Map;
    return {
      for (final key in ['outbounds', 'endpoints'])
        for (final e in config[key] as List? ?? const [])
          if (const {'tailscale', 'openconnect', 'trojan'}.contains(e['type']))
            e['tag'] as String,
    };
  }

  test('corpus subscription_off', () async {
    final corpus = jsonDecode(
        File('contract/corpus/subscription_off/subscription_off.json')
            .readAsStringSync()) as Map<String, dynamic>;
    List<Map<String, dynamic>> body(Map<dynamic, dynamic> node, Object? hop) => [
          {...node, 'tag': 'n', if (hop != null) 'detour': 'h'}.cast(),
          if (hop is Map) {...hop, 'tag': 'h'}.cast(),
        ];
    String text(List<Map<String, dynamic>> nodes) => jsonEncode({
          'endpoints': [
            for (final n in nodes)
              if (const {'tailscale', 'openconnect', 'wireguard'}
                  .contains(n['type']))
                n,
          ],
          'outbounds': [
            for (final n in nodes)
              if (!const {'tailscale', 'openconnect', 'wireguard'}
                  .contains(n['type']))
                n,
          ],
        });
    for (final c in (corpus['cases'] as List).cast<Map<String, dynamic>>()) {
      final name = c['name'] as String;
      final saved = c['saved'] as Map?;
      final ctrl = await boot([subscription()]);
      Future<void> fetch(List<Map<String, dynamic>> nodes) async {
        ctrl.httpClientForTesting =
            MockClient((_) async => http.Response(text(nodes), 200));
        await ctrl.refreshEntry(ctrl.entries.first);
      }

      if (saved != null) {
        await fetch(body(saved['body'] as Map, saved['hop']));
        if (on(ctrl).contains('n') != saved['enabled']) {
          await toggle(ctrl, 'n');
        }
        expect(on(ctrl).contains('n'), saved['enabled'], reason: name);
      }
      await fetch(body(c['fresh'] as Map, c['hop']));
      final list = listOf(ctrl);
      final node = list.nodes.firstWhere((n) => n.tag == 'n');
      expect(on(ctrl).contains('n'), c['enabled'], reason: name);
      expect(offByDefaultNodes(list).contains(node), c['warned'], reason: name);
      if (c['hop_in_config'] case final bool hop) {
        final config = await ctrl.generateConfig();
        expect(config!.contains('"tag":"h"') || config.contains('"tag": "h"'),
            hop,
            reason: name);
      }
      await HttpCache.remove(url);
    }
  });

  test('turned on by the user: kept by a refresh, a restart and a client name',
      () async {
    final c = await boot([subscription()]);
    await refresh(c, [ts('net'), trojan('a')]);
    expect(on(c), {'a'});
    expect(await inConfig(c), {'a'});

    await toggle(c, 'net');
    expect(await inConfig(c), {'net', 'a'});
    await refresh(c, [ts('net', host: 'b'), trojan('a')]);
    expect(on(c), {'net', 'a'});

    final again = await open();
    expect(on(again), {'net', 'a'});
    await again.replaceList(
        0,
        listOf(again).copyWith(
            identity: const SubscriptionIdentityOverride(
          userAgent: 'other',
          sendHwid: false,
          hwid: '',
          deviceOs: '',
          verOs: '',
          deviceModel: '',
        )));
    // Под другим именем клиента узла в ответе может не быть.
    await refresh(again, [trojan('a')]);
    await refresh(again, [ts('net'), trojan('a')]);
    expect(on(again), {'net', 'a'});

    await toggle(again, 'net');
    await refresh(again, [ts('net', host: 'c'), trojan('a')]);
    expect(on(again), {'a'});
  });

  test('gone for longer than the marks live: new again', () async {
    final c = await boot([subscription()]);
    await refresh(c, [ts('net'), trojan('a')]);
    await toggle(c, 'net');
    await c.replaceList(
        0,
        listOf(c).copyWith(networkNodes: {
          'net': DateTime.now().subtract(const Duration(days: 31)),
        }));
    await refresh(c, [trojan('a')]);
    expect(listOf(c).networkNodes, isEmpty);
    await refresh(c, [ts('net'), trojan('a')]);
    expect(on(c), {'a'});
  });

  test('nodes from before this version stay on, new ones come off', () async {
    await HttpCache.save(
        url, doc([ts('old'), trojan('via', detour: 'old2'), ts('old2')]), const {});
    final c = await boot(
        [subscription(known: null, lastUpdated: DateTime.now())]);
    expect(on(c), containsAll(['old', 'via']));
    await refresh(c, [
      ts('old'),
      trojan('via', detour: 'old2'),
      ts('old2'),
      ts('new'),
    ]);
    expect(on(c), containsAll(['old', 'via']));
    expect(on(c), isNot(contains('new')));
  });

  test('a cached body newer than the record: its nodes come off', () async {
    await HttpCache.save(url, doc([ts('net'), trojan('a')]), const {});
    final c = await boot([subscription(lastUpdated: DateTime.now())]);
    expect(on(c), {'a'});
    expect(on(await open()), {'a'});
  });

  test('a name of a server the core refused: the verdict goes, it stays off',
      () async {
    final c = await boot([subscription()]);
    await refresh(c, [trojan('n'), trojan('a')]);
    await c.replaceList(
        0,
        listOf(c).copyWith(disabledHashes: {
          'n': DateTime.now(),
        }, nodeWarnings: {
          'n': [StoredWarning.coreRejected('refused')],
        }));
    await refresh(c, [ts('n'), trojan('a')]);
    expect(on(c), {'a'});
    expect(listOf(c).nodeWarnings, isEmpty);
  });

  test('an import rule of the user turns such a node on', () async {
    final c = await boot([
      subscription(rules: [
        ImportRule.fromJson(const {'pattern': 'net', 'action': 'enable'}),
      ]),
    ]);
    await refresh(c, [ts('net'), ts('other')]);
    expect(on(c), {'net'});
  });

  test('own servers and a pasted document are not changed', () async {
    final c = await boot(const []);
    await c.addFromInput(jsonEncode(ts('mine')));
    expect(c.entries.single.list.enabled, isTrue);
    await c.addFromInput(jsonEncode({
      'endpoints': [ts('p')],
      'outbounds': [
        trojan('q'),
        {
          'type': 'selector',
          'tag': 'g',
          'outbounds': ['p', 'q'],
        },
      ],
    }));
    final again = await open();
    for (final e in again.entries) {
      if (e.list case final SubscriptionServers s) {
        expect(s.disabledHashes, isEmpty);
      }
    }
  });

  test('a subscription from a file', () async {
    final c = await boot(const []);
    expect(await c.addFileSubscription(doc([ts('net'), trojan('a')]), 'f.json'),
        isTrue);
    expect(on(c), {'a'});
  });

  test('a workspace keeps the choice', () async {
    final c = await boot([subscription()]);
    await refresh(c, [ts('net'), ts('off'), trojan('a')]);
    await toggle(c, 'net');
    await WorkspaceStore.I.saveAs('Home');
    await WorkspaceStore.I.saveAs('Work');
    await WorkspaceStore.I.load('Home');
    final again = await open();
    expect(on(again), {'net', 'a'});
    await refresh(again, [ts('net'), ts('off'), trojan('a')]);
    expect(on(again), {'net', 'a'});
  });

  test('record: the memory is read back, its absence means an old record', () {
    final known = {
      'net': DateTime.fromMillisecondsSinceEpoch(1784368800000, isUtc: true),
    };
    SubscriptionServers trip(SubscriptionServers s) =>
        sourceFromRecord(sourceToRecord(s)).value! as SubscriptionServers;
    final now = DateTime.now();
    expect(trip(subscription(known: known)).networkNodes, known);
    expect(trip(subscription(lastUpdated: now)).networkNodes, isEmpty);
    expect(trip(subscription(known: null, lastUpdated: now)).networkNodes, isNull);
  });
}
