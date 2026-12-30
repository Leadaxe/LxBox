// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/codec/source_record.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/node_warning.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/singbox_entry.dart';
import 'package:lxbox/services/background_update/start_repair.dart';
import 'package:lxbox/services/contract/registry.dart';
import 'package:lxbox/services/lx_backup.dart';
import 'package:lxbox/services/own_only_fields.dart';
import 'package:lxbox/services/probe/probe_config.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/subscription/http_cache.dart';
import 'package:lxbox/services/tailscale_state/state_keys.dart';
import 'package:lxbox/services/workspaces/workspace_store.dart';
import 'package:lxbox/vpn/box_vpn_client.dart' show CoreCheck;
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

/// Задача 824 — поля, действующие только у своего сервера, из узла подписки в
/// конфиг не идут. Проверка по каждому входу.
void main() {
  setUpAll(loadEngineSections);

  late Directory tmp;
  late String root;
  const url = 'https://example.com/sub';

  Map<String, dynamic> tailscale(String tag) => {
        'type': 'tailscale',
        'tag': tag,
        'auth_key': 'k',
        'ssh_server': {'enabled': true},
        'state_directory': '/other/state',
        'taildrop_directory': '/other/files',
        'disable_taildrop': false,
      };
  Map<String, dynamic> openconnect(String tag) => {
        'type': 'openconnect',
        'tag': tag,
        'server': 'vpn.example.com',
        'server_port': 443,
        'username': 'u',
        'password': 'p',
        'csd': {'wrapper_path': '/other/a', 'keep': 'x'},
        'hip': {'wrapper_path': '/other/b'},
        'tncc': {'wrapper_path': '/other/c', 'device_id': 'd'},
      };
  final document = jsonEncode({
    'endpoints': [
      tailscale('ts'),
      tailscale('hop'),
      openconnect('oc'),
    ],
    'outbounds': [
      {
        'type': 'http',
        'tag': 'via',
        'server': '100.64.0.10',
        'server_port': 3128,
        'detour': 'hop',
      },
    ],
  });

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = await Directory.systemTemp.createTemp('lxbox_foreign_');
    await Directory('${tmp.path}/docs').create();
    await Directory('${tmp.path}/support').create();
    root = '${tmp.path}/support';
    PathProviderPlatform.instance = _FakePathProvider(tmp.path);
    SettingsStorage.resetCacheForTesting();
    SubscriptionController.debugTailscaleStateRoot = root;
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

  Future<SubscriptionController> open() async {
    SettingsStorage.resetCacheForTesting();
    final c = SubscriptionController();
    await c.init();
    await c.rehydrationDone;
    return c;
  }

  Future<SubscriptionController> boot(List<ServerList> lists) async {
    await File('${tmp.path}/docs/lxbox_settings.json')
        .writeAsString(jsonEncode({
      'storage_version': 1,
      'sources': [for (final l in lists) sourceToRecord(l)],
    }));
    return open();
  }

  SubscriptionServers subscription() => SubscriptionServers(
        id: 's1',
        name: 'Sub',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        url: url,
        // Запись прежней версии: её узлы Tailscale и OpenConnect включены.
        lastUpdated: DateTime.now(),
        networkNodes: null,
      );

  /// Подписка, как она лежит после прошлого обновления: запись и тело.
  Future<SubscriptionController> bootSaved() async {
    await HttpCache.save(url, document, const {});
    return boot([subscription()]);
  }

  List<Map<String, dynamic>> endpointsOf(String? config, String type) => [
        for (final e in (jsonDecode(config!) as Map)['endpoints'] as List)
          if ((e as Map)['type'] == type) e.cast<String, dynamic>(),
      ];

  void expectOwnTailscale(Map<String, dynamic> e) {
    expect(e, isNot(contains('ssh_server')));
    expect(e['state_directory'], startsWith('$root/tailscale/'));
    expect(e['taildrop_directory'], '${e['state_directory']}/taildrop');
    expect(e['disable_taildrop'], isTrue);
    expect(e['auth_key'], 'k');
  }

  void expectClean(String? config) {
    final ts = endpointsOf(config, 'tailscale');
    expect(ts, hasLength(2), reason: 'узел и звено цепочки');
    ts.forEach(expectOwnTailscale);
    expect({for (final e in ts) e['state_directory']}, hasLength(2));
    final oc = endpointsOf(config, 'openconnect').single;
    expect(oc['username'], 'u');
    for (final k in ['csd', 'hip', 'tncc']) {
      expect(oc, isNot(contains(k)));
    }
  }

  test('subscription: a fresh download', () async {
    final c = await boot([subscription()]);
    c.httpClientForTesting =
        MockClient((_) async => http.Response(document, 200));
    await c.refreshEntry(c.entries.single);
    await c.setAllSubscriptionNodes(0, enabled: true);
    expectClean(await c.generateConfig());
  });

  test('cold start: a saved subscription is read from the cache', () async {
    expectClean(await (await bootSaved()).generateConfig());
  });

  test('copy of a subscription node, also after a restart', () async {
    final c = await bootSaved();
    final nodes = c.entries.single.list.nodes;
    for (final tag in ['ts', 'oc']) {
      final node = nodes.firstWhere((n) => n.tag == tag);
      expect(await c.duplicateSubscriptionNode(0, node), isNotNull);
    }
    // Копии выключены: включить и собрать только их.
    await c.toggleAt(0);
    await c.toggleAt(1);
    await c.toggleAt(2);
    for (final ctrl in [c, await open()]) {
      final config = await ctrl.generateConfig();
      expectOwnTailscale(endpointsOf(config, 'tailscale').single);
      final oc = endpointsOf(config, 'openconnect').single;
      expect(oc, isNot(contains('csd')));
      expect(oc, isNot(contains('tncc')));
    }
  });

  test('one-time download into a folder', () async {
    final c = await boot(const []);
    await c.addFolder('F');
    c.httpClientForTesting =
        MockClient((_) async => http.Response(document, 200));
    expect(await c.addUrlSnapshotToFolder(0, url), isNull);
    final folder = c.entries.single.list as FolderServers;
    expect([for (final m in folder.members) m.enabled], everyElement(isFalse));
    await c.setMembersEnabled(
        0, {for (var i = 0; i < folder.members.length; i++) i}, true);
    expectClean(await c.generateConfig());
  });

  test('workspace: saved, loaded and built', () async {
    await bootSaved();
    await WorkspaceStore.I.saveAs('Home');
    await WorkspaceStore.I.saveAs('Work');
    await WorkspaceStore.I.load('Home');
    expectClean(await (await open()).generateConfig());
  });

  test('build without a window', () async {
    final c = await bootSaved();
    String? saved;
    await repairRefusedStart(
      sub: c,
      error: 'x',
      check: (_) async => const CoreCheck(ok: true),
      matchesFile: (_) async => false,
      save: (config) async {
        saved = config;
        return true;
      },
      halted: () => false,
    );
    expectClean(saved);
  });

  UserServer own(Map<String, dynamic> body) => UserServer(
        id: 'u-${body['tag']}',
        name: '',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        rawBody: jsonEncode(body),
      );

  /// Поля своего сервера в конфиге — как в тексте.
  void expectOwn(String? config, {required int count}) {
    final ts = endpointsOf(config, 'tailscale');
    final oc = endpointsOf(config, 'openconnect');
    expect(ts, hasLength(count));
    expect(oc, hasLength(count));
    for (final e in ts) {
      expect(e, tailscale(e['tag'] as String));
    }
    for (final e in oc) {
      for (final k in ['csd', 'hip', 'tncc']) {
        expect(e[k], openconnect('')[k]);
      }
    }
  }

  test('own server and folder member are not changed', () async {
    final c = await boot([
      own(tailscale('ts')),
      own(openconnect('oc')),
      FolderServers(
        id: 'f',
        name: 'F',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        members: [
          FolderMember(raw: jsonEncode(tailscale('ts2'))),
          FolderMember(raw: jsonEncode(openconnect('oc2'))),
        ],
      ),
    ]);
    expectOwn(await c.generateConfig(), count: 2);
  });

  test('a server pasted as text is not changed', () async {
    final c = await boot(const []);
    await c.addFromInput(jsonEncode(tailscale('ts')));
    await c.addFromInput(jsonEncode(openconnect('oc')));
    expectOwn(await c.generateConfig(), count: 1);
  });

  test('settings copy: a node with origin.sub_url', () async {
    Map<String, dynamic> record(Map<String, dynamic> body,
            {required bool raw, String? subUrl}) =>
        {
          'kind': 'server',
          'tag': body['tag'],
          'enabled': true,
          'body': {...body}..remove('tag'),
          'origin': {
            'kind': 'singbox',
            if (raw) 'raw': jsonEncode(body),
            'sub_url': ?subUrl,
          },
        };
    Future<String?> build(String? subUrl) async {
      final file = parseLxBackup(jsonEncode({
        'lx_backup': 2,
        'exported_by': {'app': 'launcher', 'version': 'test'},
        'exported_at': '2026-12-30T00:00:00Z',
        'sources': [
          {...record(tailscale('ts'), raw: true, subUrl: subUrl), 'id': 'a'},
          {
            'kind': 'folder',
            'id': 'f',
            'name': 'F',
            'enabled': true,
            'nodes': [
              record(tailscale('hop'), raw: false, subUrl: subUrl),
              record(openconnect('oc'), raw: true, subUrl: subUrl),
            ],
          },
        ],
      }));
      final lists =
          mergeBackupServers(const [], file.servers, folders: file.folders)
              .lists;
      return (await boot(lists)).generateConfig();
    }

    expectClean(await build(url));
    final kept = await build(null);
    expect(endpointsOf(kept, 'openconnect').single['csd'],
        openconnect('')['csd']);
    for (final e in endpointsOf(kept, 'tailscale')) {
      expect(e['state_directory'], '/other/state');
    }
  });

  test('latency test config', () {
    String config(NodeSpec node) => buildProbeConfig([node]).configJson!;
    final own = FolderMember(raw: jsonEncode(openconnect('oc'))).node!;
    expect(config(own), contains('wrapper_path'));
    final sub = subscription().copyWith(
        nodes: [FolderMember(raw: jsonEncode(openconnect('oc'))).node!]);
    final text = config(sub.nodes.single);
    expect(text, contains('"openconnect"'));
    expect(text, isNot(contains('wrapper_path')));
  });

  test('corpus own_only', () {
    final corpus = jsonDecode(
            File('contract/corpus/own_only/own_only.json').readAsStringSync())
        as Map<String, dynamic>;
    for (final c in (corpus['cases'] as List).cast<Map<String, dynamic>>()) {
      final name = c['name'] as String;
      final sub = c['from_subscription'] as bool;
      final body = (c['body'] as Map).cast<String, dynamic>();
      final expected = c['expect'] as Map;
      final node = FolderMember(raw: jsonEncode({...body, 'tag': 'n'})).node!;
      if (sub) subscription().copyWith(nodes: [node]);
      final entry = node.getEntries(null).main;
      stripOwnOnlyFields(entry);
      expect({...entry.map}..remove('tag'), expected['body'], reason: name);
      if (sub) warnOwnOnlyFields([node]);
      expect([
        for (final w in node.warnings.whereType<RegistryWarning>())
          if (w.code == 'field_own_server_only') {'code': w.code, 'path': w.path},
      ], expected['warnings'], reason: name);
    }
  });

  test('the fields left out are the own_only fields of the registry', () {
    for (final name in ContractRegistry.I.ownOnlyFieldNames) {
      final e = Endpoint({'type': 'x', name: 1})..fromSubscription = true;
      stripOwnOnlyFields(e);
      expect(e.map, isNot(contains(name)));
    }
    expect(ContractRegistry.I.ownOnlyFieldNames, hasLength(6));
  });

  // Случаи корпуса `own_only/own_only.json` контракта 1.1.296.
  test('field cases', () {
    Map<String, dynamic> run(Map<String, dynamic> body, {bool sub = true}) {
      final e = Endpoint({...body})..fromSubscription = sub;
      stripOwnOnlyFields(e);
      return e.map;
    }

    const ts = {'type': 'tailscale', 'accept_routes': true};
    const tsOwn = {
      ...ts,
      'state_directory': '/srv/state',
      'ssh_server': {'enabled': true},
      'taildrop_directory': '/srv/files',
    };
    const oc = {'type': 'openconnect', 'server': 'a', 'reported_os': 'win'};
    const ocOwn = {
      ...oc,
      'csd': {'wrapper_path': '/opt/a'},
      'hip': {'wrapper_path': '/opt/b'},
      'tncc': {'wrapper_path': '/opt/c'},
    };
    expect(run(tsOwn), ts);
    expect(run(tsOwn, sub: false), tsOwn);
    expect(run(ts), ts);
    expect(run(ocOwn), oc);
    expect(run(ocOwn, sub: false), ocOwn);
    expect(run({...oc, 'CSD': {}, 'Hip': {}}), oc);
    const trojan = {'type': 'trojan', 'server': 'a', 'password': 'p'};
    expect(run(trojan), trojan);
    // Имя ключа в другом регистре — тот же ключ.
    expect(
        run({
          ...ts,
          'Ssh_Server': true,
          'STATE_DIRECTORY': '/x',
          '\u017ftate_directory': '/x',
          'TailDrop_Directory': '/x',
          'Disable_Taildrop': false,
          'Type': 'other',
        }),
        ts);
  });

  test('text without such fields is returned as is', () {
    const text = '{"type":"vless", "tag":"a"}';
    expect(withoutOwnOnlyFields(text), same(text));
    expect(withoutOwnOnlyFields('vless://a@b:1#c'), 'vless://a@b:1#c');
  });

  test('subscription node gets an index record, its own path is ignored', () {
    final node = TailscaleSpec(
        id: 'n', tag: '..', label: '', body: const {'state_directory': '/x'});
    final scan = scanTailscaleStateNodes([
      SubscriptionServers(
        id: 'S',
        name: '',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        url: url,
        nodes: [node],
      ),
    ]);
    expect(scan.explicitDirs, isEmpty);
    expect(scan.nodes.single.baseName, '__');
  });
}
