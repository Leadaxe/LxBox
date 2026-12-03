// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/codec/source_record.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/node_warning.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/source_chain.dart';
import 'package:lxbox/models/source_dialect.dart';
import 'package:lxbox/models/template_vars.dart';
import 'package:lxbox/screens/node_settings/node_document.dart';
import 'package:lxbox/services/parser/body_decoder.dart';
import 'package:lxbox/services/parser/parse_all.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../parser/engine_test_setup.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String tempRoot;
  _FakePathProvider(this.tempRoot);
  @override
  Future<String?> getApplicationSupportPath() async => '$tempRoot/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$tempRoot/docs';
}

/// Тело корпуса без строк-комментариев `#` в начале.
String _corpusBody(String name) {
  final lines = File('contract/corpus/body/xray/$name.body')
      .readAsStringSync()
      .split('\n');
  var start = 0;
  while (start < lines.length && lines[start].trimLeft().startsWith('#')) {
    start++;
  }
  return lines.skip(start).join('\n');
}

/// Тип, тело и цепочка узла: то, что член обязан повторить за документом.
List<Object> _shape(NodeSpec n) => [
      for (NodeSpec? x = n; x != null; x = x.chained)
        [x.runtimeType.toString(), x.emit(TemplateVars.empty).map],
    ];

/// Записи всех узловых массивов текста члена.
List<Map> _entries(String raw) {
  final d = jsonDecode(raw) as Map;
  return [
    for (final k in const ['outbounds', 'endpoints'])
      if (d[k] is List) ...(d[k] as List).cast<Map>(),
  ];
}

String _pretty(Object? v) => const JsonEncoder.withIndent('  ').convert(v);

/// Владелец [ownerRaw] и записи его цепочки `dialerProxy` из того элемента
/// Xray-тела [body], где он лежит, — независимый от кода пересчёт.
List<String> _xrayDialChain(String body, String ownerRaw) {
  final decoded = jsonDecode(body);
  for (final el in decoded is List ? decoded : [decoded]) {
    final obs = ((el as Map)['outbounds'] as List).cast<Map>();
    final owner = obs.where((o) => _pretty(o) == ownerRaw).firstOrNull;
    if (owner == null) continue;
    final chain = [owner];
    final seen = {owner['tag']};
    Object? ref = ((owner['streamSettings'] as Map?)?['sockopt']
        as Map?)?['dialerProxy'];
    while (ref != null && seen.add(ref)) {
      final t = obs.firstWhere((o) => o['tag'] == ref);
      chain.add(t);
      ref = ((t['streamSettings'] as Map?)?['sockopt'] as Map?)?['dialerProxy'];
    }
    return chain.map(_pretty).toList();
  }
  throw StateError('owner not found');
}

/// Конфиг генератора WARP (lib/builders/xray.ts): wireguard через `freedom`
/// с `noises`, плюс служебные секции.
final _generatorConfig = jsonEncode({
  'log': {'loglevel': 'warning'},
  'dns': {
    'servers': ['1.1.1.1'],
  },
  'inbounds': [
    {
      'tag': 'socks-in',
      'port': 10808,
      'listen': '127.0.0.1',
      'protocol': 'socks',
      'settings': {'udp': true},
    },
  ],
  'outbounds': [
    {
      'tag': 'warp',
      'protocol': 'wireguard',
      'settings': {
        'secretKey': 'yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk=',
        'address': ['172.16.0.2/32', '2606:4700:110:8a36::1/128'],
        'mtu': 1280,
        'reserved': [1, 2, 3],
        'remoteDNS': ['1.1.1.1'],
        'peers': [
          {
            'endpoint': '162.159.192.1:2408',
            'publicKey': 'bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=',
            'allowedIPs': ['0.0.0.0/0', '::/0'],
          },
        ],
      },
      'streamSettings': {
        'sockopt': {'dialerProxy': 'noise-out'},
      },
    },
    {
      'tag': 'noise-out',
      'protocol': 'freedom',
      'settings': {
        'noises': [
          {'type': 'rand', 'packet': '10-20', 'delay': '10-16'},
        ],
      },
    },
    {'tag': 'direct', 'protocol': 'freedom'},
  ],
  'routing': {
    'rules': [
      {
        'type': 'field',
        'outboundTag': 'direct',
        'ip': ['geoip:private'],
      },
    ],
  },
});

const _socksRelay = {
  'type': 'socks',
  'tag': 'relay',
  'server': 'r.example',
  'server_port': 1080,
};

/// sing-box: vless-outbound с `detour` на соседний socks.
final _singboxOutboundDetour = jsonEncode({
  'log': {'level': 'warn'},
  'dns': {
    'servers': [
      {'type': 'udp', 'tag': 'dns', 'server': '1.1.1.1'},
    ],
  },
  'inbounds': [
    {'type': 'tun', 'tag': 'tun-in'},
  ],
  'outbounds': [
    {
      'type': 'vless',
      'tag': 'main',
      'server': 'a.example',
      'server_port': 443,
      'uuid': '11111111-2222-3333-4444-555555555555',
      'detour': 'relay',
    },
    _socksRelay,
    {'type': 'direct', 'tag': 'direct'},
  ],
  'route': {'final': 'main'},
});

/// sing-box: WireGuard-эндпоинт с `detour` на outbound.
final _singboxEndpointDetour = jsonEncode({
  'endpoints': [
    {
      'type': 'wireguard',
      'tag': 'wg',
      'address': ['10.0.0.2/32'],
      'private_key': 'yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk=',
      'peers': [
        {
          'address': 'wg.example',
          'port': 51820,
          'public_key': 'bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=',
          'allowed_ips': ['0.0.0.0/0'],
        },
      ],
      'detour': 'relay',
    },
  ],
  'outbounds': [
    _socksRelay,
    {'type': 'direct', 'tag': 'direct'},
  ],
  'route': {'final': 'wg'},
});

/// Xray: два сервера, у первого — релей `freedom` с `fragment`.
final _xrayTwoServers = jsonEncode({
  'outbounds': [
    {
      'tag': 'one',
      'protocol': 'vless',
      'settings': {
        'vnext': [
          {
            'address': 'one.example',
            'port': 443,
            'users': [
              {'id': '11111111-2222-3333-4444-555555555555'},
            ],
          },
        ],
      },
      'streamSettings': {
        'network': 'tcp',
        'security': 'tls',
        'tlsSettings': {'serverName': 'one.example'},
        'sockopt': {'dialerProxy': 'frag'},
      },
    },
    {
      'tag': 'two',
      'protocol': 'vless',
      'settings': {
        'vnext': [
          {
            'address': 'two.example',
            'port': 443,
            'users': [
              {'id': '66666666-2222-3333-4444-555555555555'},
            ],
          },
        ],
      },
      'streamSettings': {'network': 'tcp', 'security': 'tls'},
    },
    {
      'tag': 'frag',
      'protocol': 'freedom',
      'settings': {
        'fragment': {'packets': 'tlshello', 'length': '10-20', 'interval': '10'},
      },
    },
  ],
});

void main() {
  setUpAll(loadEngineSections);

  late Directory tempDir;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('folder_dialer_');
    await Directory('${tempDir.path}/docs').create();
    await Directory('${tempDir.path}/support').create();
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
  });

  tearDown(() async {
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  Future<SubscriptionController> makeController() async {
    final c = SubscriptionController();
    await c.init();
    return c;
  }

  /// Вставка [input] в новую папку → её члены.
  Future<List<FolderMember>> paste(String input) async {
    final c = await makeController();
    await c.addFolder('F');
    expect(await c.addMembersToFolder(0, input), isNull);
    return (c.entries.single.list as FolderServers).members;
  }

  /// Член повторяет узел документа: тип, тело, цепочка и предупреждения
  /// (у конфига генератора — `xray_noise_partial` за `delay` шума, часть 2).
  void expectSameNode(FolderMember m, NodeSpec fromDoc) {
    expect(m.node, isNotNull, reason: m.raw);
    expect(m.node!.tag, fromDoc.tag);
    expect(_shape(m.node!), _shape(fromDoc));
    expect(m.node!.warnings.map((w) => '$w').toList(),
        fromDoc.warnings.map((w) => '$w').toList());
    expect(
        m.node!.warnings
            .whereType<RegistryWarning>()
            .every((w) => w.code == 'xray_noise_partial'),
        isTrue);
  }

  /// Текст члена — только владелец и его цели: без чужих записей и секций.
  void expectOnlyOwnerAndTargets(FolderMember m, List<String> tags) {
    final d = jsonDecode(m.raw) as Map;
    expect(d.keys.toSet().difference({'outbounds', 'endpoints'}), isEmpty);
    expect(_entries(m.raw).map((e) => e['tag']).toList(), tags);
  }

  group('791 paste — Xray', () {
    const bodies = [
      'dialer_proxy_freedom_fragment',
      'dialer_chain_hop_freedom_fragment',
      'dialer_chain_vless_relay',
      'dialer_proxy',
      'dialer_chain',
      'finalmask_tcp_fragment_freedom_dialer',
    ];
    for (final name in bodies) {
      test('corpus $name: the member reads as the document', () async {
        final body = _corpusBody(name);
        final docNodes = parseAll(decode(body), own: true);
        expect(docNodes, isNotEmpty);
        final members = await paste(body);
        expect(members, hasLength(docNodes.length));
        for (var i = 0; i < members.length; i++) {
          final m = members[i];
          expectSameNode(m, docNodes[i]);
          expect(m.dialect, SourceDialect.xray);
          // Владелец — первым, его текст — как в источнике; дальше ровно
          // цепочка `dialerProxy` из исходного элемента, и ничего больше.
          final entries = _entries(m.raw);
          expect(entries.length, greaterThan(1));
          expect(entries.map(_pretty).toList(),
              _xrayDialChain(body, docNodes[i].rawSource));
          final d = jsonDecode(m.raw) as Map;
          expect(d.keys, ['outbounds']);
        }
      });
    }

    test('generator config: wireguard + freedom noises', () async {
      final docNodes = parseAll(decode(_generatorConfig), own: true);
      expect(docNodes, hasLength(1));
      expect(docNodes.single, isA<WireguardSpec>());
      final members = await paste(_generatorConfig);
      expectSameNode(members.single, docNodes.single);
      expect(members.single.node, isA<WireguardSpec>());
      expectOnlyOwnerAndTargets(members.single, ['warp', 'noise-out']);
    });
  });

  group('791 paste — sing-box', () {
    test('outbound with detour to a sibling outbound', () async {
      final docNodes = parseAll(decode(_singboxOutboundDetour), own: true);
      expect(docNodes, hasLength(1));
      expect(docNodes.single.chained, isNotNull);
      final m = (await paste(_singboxOutboundDetour)).single;
      expectSameNode(m, docNodes.single);
      expect(m.dialect, SourceDialect.singbox);
      expectOnlyOwnerAndTargets(m, ['main', 'relay']);
      expect((jsonDecode(m.raw) as Map).keys, ['outbounds']);
    });

    test('WireGuard endpoint with detour to an outbound', () async {
      final docNodes = parseAll(decode(_singboxEndpointDetour), own: true);
      expect(docNodes, hasLength(1));
      expect(docNodes.single.chained, isNotNull);
      final m = (await paste(_singboxEndpointDetour)).single;
      expectSameNode(m, docNodes.single);
      expect(m.dialect, SourceDialect.singbox);
      // Запись остаётся в своём контейнере, контейнер владельца — первым.
      final d = jsonDecode(m.raw) as Map;
      expect(d.keys, ['endpoints', 'outbounds']);
      expect((d['endpoints'] as List).single['tag'], 'wg');
      expect((d['outbounds'] as List).single['tag'], 'relay');
    });
  });

  test('791 two servers in one document: the relay goes to its owner only',
      () async {
    final docNodes = parseAll(decode(_xrayTwoServers), own: true);
    expect(docNodes, hasLength(2));
    final members = await paste(_xrayTwoServers);
    expect(members, hasLength(2));
    for (var i = 0; i < 2; i++) {
      expectSameNode(members[i], docNodes[i]);
    }
    final one = members.firstWhere((m) => m.node!.tag == docNodes[0].tag);
    final two = members.firstWhere((m) => m.node!.tag == docNodes[1].tag);
    expectOnlyOwnerAndTargets(one, ['one', 'frag']);
    // Без ссылки — `rawSource` байт в байт.
    expect(two.raw, docNodes[1].rawSource);
  });

  for (final name in const ['wireguard_settings_full', 'no_tag_solo']) {
    test('791 corpus $name without a reference: rawSource byte for byte',
        () async {
      final body = _corpusBody(name);
      final docNodes = parseAll(decode(body), own: true);
      final members = await paste(body);
      expect(members, hasLength(docNodes.length));
      for (var i = 0; i < members.length; i++) {
        expect(members[i].raw, docNodes[i].rawSource);
        expect(members[i].node, isNotNull);
      }
    });
  }

  test('791 the same node added twice gives the same text', () async {
    final c = await makeController();
    await c.addFolder('F');
    await c.addMembersToFolder(0, _generatorConfig);
    await c.addMembersToFolder(0, _generatorConfig);
    final members = (c.entries.single.list as FolderServers).members;
    expect(members, hasLength(2));
    expect(members[0].raw, members[1].raw);
  });

  test('791 one-time import by URL gives the same member text as paste',
      () async {
    final pasted = (await paste(_generatorConfig)).single;

    SettingsStorage.resetCacheForTesting();
    final c = await makeController();
    c.httpClientForTesting =
        MockClient((req) async => http.Response(_generatorConfig, 200));
    await c.addFolder('U');
    final idx = c.entries.indexWhere((e) => e.list.name == 'U');
    expect(await c.addUrlSnapshotToFolder(idx, 'https://example.com/sub'),
        isNull);
    final m = (c.entries[idx].list as FolderServers).members.single;
    expect(m.raw, pasted.raw);
    expect(m.node, isA<WireguardSpec>());
  });

  test('791 storage round trip keeps the node', () async {
    final c = await makeController();
    await c.addFolder('F');
    await c.addMembersToFolder(0, _singboxEndpointDetour);
    await c.addMembersToFolder(0, _corpusBody('dialer_chain'));
    final live = c.entries.single.list as FolderServers;

    // Запись `sources[]` и обратно.
    final back = sourceFromRecord(sourceToRecord(live)).value! as FolderServers;
    // Файл состояния, прочитанный заново.
    SettingsStorage.resetCacheForTesting();
    final saved =
        (await SettingsStorage.getServerLists()).single as FolderServers;
    for (final f in [back, saved]) {
      expect(f.members, hasLength(live.members.length));
      for (var i = 0; i < live.members.length; i++) {
        expect(f.members[i].raw, live.members[i].raw);
        expect(f.members[i].dialect, live.members[i].dialect);
        expectSameNode(f.members[i], live.members[i].node!);
      }
    }
  });

  group('791 move from the root', () {
    test('Xray document with a relay: the member keeps the chain, '
        'a chain position follows the node', () async {
      final c = await makeController();
      await c.addFromInput(_corpusBody('dialer_chain_vless_relay'));
      final server = c.entries.single.list as UserServer;
      final rootNode = server.nodes.single;
      expect(rootNode.chained, isNotNull);
      await SettingsStorage.setChains([
        SourceChain(tag: 'route', hops: [NodeLink(tag: rootNode.tag)]),
      ]);
      await c.addFolder('F');

      expect(await c.moveServerToFolder(0, 1), isNull);
      final folder = c.entries.single.list as FolderServers;
      final m = folder.members.single;
      expectSameNode(m, rootNode);
      expect(m.raw, isNot(contains('"routing"')));

      final chains = await SettingsStorage.getChains();
      expect(chains.single.hops,
          [NodeLink(folderId: folder.id, tag: rootNode.tag)]);
    });

    test('the document comes from the stored body after a restart', () async {
      final c = await makeController();
      await c.addFromInput(_generatorConfig);
      await c.addFolder('F');
      // Новый контроллер читает сервер из хранилища: узлы разобраны заново
      // из `rawBody`.
      SettingsStorage.resetCacheForTesting();
      final c2 = await makeController();
      final rootNode = (c2.entries.first.list as UserServer).nodes.single;
      expect(await c2.moveServerToFolder(0, 1), isNull);
      final m = (c2.entries.single.list as FolderServers).members.single;
      expectSameNode(m, rootNode);
      // Запись владельца — из тела сервера как есть (с именем, которое
      // вписал ввод в корень).
      expectOnlyOwnerAndTargets(
          m, [(jsonDecode(rootNode.rawSource) as Map)['tag'], 'noise-out']);
    });
  });

  group('791 memberRawFor', () {
    test('without sourceExtended the document argument is the source', () {
      final n = parseAll(decode(_generatorConfig), own: true).single
        ..sourceExtended = null;
      expect(SubscriptionController.memberRawFor(n), n.rawSource);
      final raw =
          SubscriptionController.memberRawFor(n, document: _generatorConfig);
      expect(_entries(raw).map((e) => e['tag']), ['warp', 'noise-out']);
      // Массив конфигов: берётся элемент, где лежит владелец.
      final arr = '[$_xrayTwoServers, $_generatorConfig]';
      expect(SubscriptionController.memberRawFor(n, document: arr), raw);
    });

    test('target not in the document: rawSource as before', () {
      final n = parseAll(decode(_generatorConfig), own: true).single
        ..sourceExtended = null;
      final doc = jsonDecode(_generatorConfig) as Map;
      (doc['outbounds'] as List).removeWhere((o) => o['tag'] == 'noise-out');
      expect(
          SubscriptionController.memberRawFor(n, document: jsonEncode(doc)),
          n.rawSource);
    });

    test('a reference ring stops on the repeated tag', () {
      final n = parseAll(decode(_generatorConfig), own: true).single
        ..sourceExtended = null;
      final doc = jsonDecode(_generatorConfig) as Map;
      final noise = (doc['outbounds'] as List)
          .firstWhere((o) => o['tag'] == 'noise-out') as Map;
      noise['streamSettings'] = {
        'sockopt': {'dialerProxy': 'warp'},
      };
      final raw =
          SubscriptionController.memberRawFor(n, document: jsonEncode(doc));
      expect(_entries(raw).map((e) => e['tag']), ['warp', 'noise-out']);
    });

    test('sing-box detour to a group: rawSource as before', () {
      final n = parseAll(decode(_singboxOutboundDetour), own: true).single
        ..sourceExtended = null;
      final doc = jsonDecode(_singboxOutboundDetour) as Map;
      final outs = doc['outbounds'] as List;
      outs[1] = {
        'type': 'selector',
        'tag': 'relay',
        'outbounds': ['direct'],
      };
      // Такой документ и в корне узла не даёт: случай члену не достаётся.
      final dropped = <NodeWarning>[];
      expect(parseAll(decode(jsonEncode(doc)), own: true, dropped: dropped),
          isEmpty);
      expect(dropped.single, isA<DetourToGroupWarning>());
      expect(
          SubscriptionController.memberRawFor(n, document: jsonEncode(doc)),
          n.rawSource);
    });
  });

  group('791 places that take the member text', () {
    Future<SubscriptionController> withMember(String input) async {
      final c = await makeController();
      await c.addFolder('F');
      await c.addMembersToFolder(0, input);
      return c;
    }

    FolderMember member(SubscriptionController c) =>
        (c.entries.single.list as FolderServers).members.single;

    test('Source Save of the unchanged text keeps the node', () async {
      final c = await withMember(_generatorConfig);
      final before = member(c);
      final prep = prepareNodeDocumentForSave(before.raw, before.node!.tag,
          tagTouched: false);
      expect(prep, isA<NodeDocumentReady>());
      final ready = prep as NodeDocumentReady;
      expect(ready.isDocument, isTrue);
      expect(ready.droppedExtras, isFalse);
      expect(ready.dialect, SourceDialect.xray);
      expect(
          await c.updateMemberAt(0, 0, ready.text,
              nameHint: ready.nameHint, dialect: ready.dialect),
          isNull);
      final after = member(c);
      expect(after.raw, before.raw);
      expectSameNode(after, before.node!);
    });

    test('rename changes the record name, not the text', () async {
      final c = await withMember(_singboxOutboundDetour);
      final before = member(c);
      expect(
          await c.updateMemberAt(0, 0, before.raw,
              nameHint: 'Renamed', dialect: before.dialect),
          isNull);
      final after = member(c);
      expect(after.raw, before.raw);
      expect(after.node!.tag, 'Renamed');
      expect(_shape(after.node!).skip(1), _shape(before.node!).skip(1));
    });

    test('ungroup: the server out of the folder keeps the chain', () async {
      final c = await withMember(_corpusBody('dialer_chain'));
      final before = member(c);
      await c.ungroupMemberAt(0, 0);
      final us = c.entries
          .map((e) => e.list)
          .whereType<UserServer>()
          .single;
      expect(us.rawBody, before.raw);
      expect(_shape(us.nodes.single), _shape(before.node!));
    });
  });
}
