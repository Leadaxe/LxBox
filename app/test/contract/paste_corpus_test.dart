import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/config/consts.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/screens/subscriptions_screen/clipboard_analysis.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/node_link_address.dart';
import 'package:lxbox/services/settings_storage.dart';

import '../contract_paths.dart';
import '../parser/engine_test_setup.dart';

/// Корпус `paste/` (контракт 1.1.278): вставка JSON в Servers и в папку. Те же
/// кейсы гоняет лаунчер.
void main() {
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory tmp;
  late SubscriptionController sub;

  setUpAll(loadEngineSections);
  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = await Directory.systemTemp.createTemp('lxbox_paste_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => tmp.path);
    SettingsStorage.resetCacheForTesting();
    sub = SubscriptionController();
    await sub.init();
  });
  tearDown(() async {
    sub.dispose();
    SettingsStorage.resetCacheForTesting();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    try {
      await tmp.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  List<String> hops(NodeSpec n) => [
        for (NodeSpec? h = n.chained; h != null; h = h.chained) h.tag,
      ];

  /// Имя сервера → его связи; ссылка помощника сверяется с адресом узла.
  Map<String, Map<String, Object?>> links(SubscriptionController sub) {
    final at = <NodeLink, String>{
      for (final e in sub.entries)
        for (final n in e.list.nodes) ?nodeAddressIn(e.list, n): n.tag,
    };
    Map<String, Object?> of(NodeSpec n, NodeLink h) => {
          if (n.chained != null) 'detour': hops(n),
          if (h.isNotEmpty) 'handshake_detour': at[h] ?? 'никуда: $h',
        };
    return {
      for (final e in sub.entries)
        ...switch (e.list) {
          final FolderServers f => {
              for (final m in f.members)
                if (m.node case final n? when !n.isGroup)
                  n.tag: of(n, m.handshakeDetour),
            },
          final UserServer u => {
              for (final n in u.nodes)
                if (!n.isGroup) n.tag: of(n, u.handshakeDetour),
            },
          final l => {
              for (final n in l.nodes)
                if (!n.isGroup) n.tag: of(n, NodeLink.none),
            },
        },
    };
  }

  final dir = Directory('$kVendorRoot/corpus/paste');
  final cases = [
    if (dir.existsSync())
      for (final f in dir.listSync().whereType<File>())
        if (f.path.endsWith('.json')) f,
  ]..sort((a, b) => a.path.compareTo(b.path));
  test('корпус не пуст', () => expect(cases, isNotEmpty));

  for (final f in cases) {
    final name = f.path.split('/').last;
    for (final folder in [false, true]) {
      test('$name, ${folder ? 'папка' : 'Servers'}', () async {
        final c = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
        final text = jsonEncode(c['paste']);
        expect(analyzeClipboard(text).dropped, isEmpty);
        if (folder) {
          await sub.addFolder('F');
          final refusal = await sub.addMembersToFolder(0, text);
          expect(refusal, isNull);
        } else {
          await sub.addFromInput(text);
          expect(sub.lastError, isNull);
        }
        expect(links(sub), c['servers']);
        expect({
          for (final l in sub.lastRemovedLinks) (l.tag, l.field, l.target),
        }, {
          for (final l in c['removed'] as List)
            (l['tag'], l['field'], l['target']),
        });
        // Прочитано с диска — то же самое.
        SettingsStorage.resetCacheForTesting();
        final again = SubscriptionController();
        await again.init();
        await again.rehydrationDone;
        expect(links(again), c['servers']);
        again.dispose();
      });
    }
  }

  test('пометки автора в тексте одного сервера остаются', () async {
    await sub.addFromInput('''{
  // мой сервер
  "type": "trojan",
  "tag": "a",
  "detour": "gone", // чужой
  "server": "192.0.2.1", "server_port": 443,
  "password": "p",
  "handshake_detour": "far"
}''');
    expect(sub.lastError, isNull);
    final raw = (sub.entries.single.list as UserServer).rawBody;
    expect(raw, contains('// мой сервер'));
    expect(raw, isNot(contains('detour')));
    expect(sub.entries.single.list.nodes.single.tag, 'a');
  });

  test('имя занято: ссылка ведёт на добавленный сервер, а не на тёзку',
      () async {
    final de = {
      'type': 'trojan', 'tag': 'de', 'server': '192.0.2.1', //
      'server_port': 443, 'password': 'p',
    };
    await sub.addFromInput(jsonEncode(de));
    await sub.addFromInput(jsonEncode([
      {
        'type': 'masque-client', 'tag': 'w', 'server': '192.0.2.44', //
        'server_port': 443, 'profile': 'cloudflare',
        'private_key': 'cHJpdmF0ZS1rZXk=', 'public_key': 'cHVibGljLWtleQ==',
        'address': ['172.16.0.2/32'], 'handshake_detour': 'de',
      },
      {...de, 'server': '192.0.2.2'},
    ]));
    final w = sub.entries
        .firstWhere((e) => e.list.nodes.single.tag == 'w')
        .list as UserServer;
    final added = sub.entries.firstWhere(
        (e) => e.list.nodes.single.server == '192.0.2.2');
    expect(w.handshakeDetour, nodeAddressIn(added.list, added.list.nodes.single));
    expect(added.list.nodes.single.tag, isNot('de'));
  });

  test('HTTP/2 вместе с handshake_detour: добавлен, в конфиг не идёт, прочие '
      'работают', () async {
    Map<String, Object?> tr(String tag, String host) => {
          'type': 'trojan', 'tag': tag, 'server': host, //
          'server_port': 443, 'password': 'p',
        };
    Map<String, Object?> warp(String type, String tag, Object http2) => {
          'type': type, 'tag': tag, 'server': '162.159.198.2', //
          'server_port': 443, 'profile': 'cloudflare',
          'private_key': 'cHJpdmF0ZS1rZXk=', 'public_key': 'cHVibGljLWtleQ==',
          if (type == 'masque') ...{'ip': '172.16.0.2/32', 'vhttp': http2},
          if (type != 'masque') ...{
            'address': ['172.16.0.3/32'],
            'version': http2,
          },
          'handshake_detour': 'de',
        };
    await sub.addFromInput(jsonEncode([
      warp('masque', 'old', 'h2'),
      warp('masque-client', 'new', 2),
      tr('de', '192.0.2.1'),
      tr('nl', '192.0.2.2'),
    ]));
    expect(links(sub), {
      'old': {'handshake_detour': 'de'},
      'new': {'handshake_detour': 'de'},
      'de': <String, Object?>{},
      'nl': <String, Object?>{},
    });
    final r = await buildConfig(
      lists: [for (final e in sub.entries) e.list],
      template: WizardTemplate(
        groupTemplates: GroupTemplates(),
        vars: const [],
        varSections: const [],
        config: {
          'outbounds': [
            {'tag': kDirectOutboundTag, 'type': 'direct'},
          ],
          'route': {'rules': <dynamic>[]},
        },
        selectableRules: const [],
        dnsOptions: const {},
        pingOptions: const {},
        speedTestOptions: const {},
      ),
      settings: const BuildSettings(
        directions: [Direction(tag: 'vpn-1', label: 'VPN')],
        coreVersion: '1.15.0-lx.1-rc.14',
      ),
    );
    final tags = {
      for (final k in ['outbounds', 'endpoints'])
        for (final o in (r.config[k] as List?) ?? const []) (o as Map)['tag'],
    };
    expect(tags, containsAll(['de', 'nl']));
    expect(tags, isNot(anyElement(isIn(['old', 'new']))));
    expect([for (final w in r.buildCodes) w.code],
        ['handshake_detour_conflict', 'handshake_detour_conflict']);
  });
}
