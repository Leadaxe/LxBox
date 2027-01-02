// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/codec/source_record.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/node_warning.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/screens/folder_detail_screen.dart';
import 'package:lxbox/screens/node_settings_screen.dart';
import 'package:lxbox/screens/subscriptions_screen/entry_warnings.dart';
import 'package:lxbox/screens/subscriptions_screen/widgets/subscription_entry_tile.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/contract/registry_warning.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/warp/device_ipv6.dart';
import 'package:lxbox/services/template_loader.dart';
import 'package:lxbox/widgets/lx_code_editor.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../parser/engine_test_setup.dart';
import 'real_io_pump.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String tempRoot;
  _FakePathProvider(this.tempRoot);
  @override
  Future<String?> getApplicationSupportPath() async => '$tempRoot/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$tempRoot/docs';
}

// Сохранённая запись, которую новая версия отказалась разбирать: причина в
// строке списка, экран открывается с текстом записи, вечной загрузки нет, сама
// запись (в том числе её имя) не меняется.

const _key = 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=';

String _awg(String h) => '[Interface]\nPrivateKey = $_key\n'
    'Address = 10.0.0.2/32\nJc = 4\nJmin = 40\nJmax = 70\n$h\n'
    '[Peer]\nPublicKey = $_key\nAllowedIPs = 0.0.0.0/0, ::/0\n'
    'Endpoint = 198.51.100.1:51820\n';

Map<String, dynamic> _record(String kind, String raw, {String? tag = 'Saved'}) =>
    {
      'kind': 'server',
      'id': 's1',
      'tag': ?tag,
      'enabled': true,
      'origin': {'kind': kind, 'raw': raw},
    };

final _cases = <String, (Map<String, dynamic>, String)>{
  'h1 = h2': (
    _record('wireguard_conf', _awg('H1 = 5\nH2 = 5')),
    'awg_headers_overlap'
  ),
  'цепочка из одного сервера': (
    _record('singbox_outbound',
        '{\n  "type": "chain",\n  "tag": "Saved",\n  "outbounds": ["a"]\n}'),
    'chain_invalid'
  ),
  'chain-hop из JSON': (
    _record('singbox_outbound',
        '{"type":"chain-hop","tag":"Saved","outbound":"a"}'),
    'protocol_unsupported'
  ),
  'повреждённый текст': (_record('uri', 'не ссылка'), 'form_unrecognized'),
};

void main() {
  late Directory tempDir;

  setUpAll(() async {
    await loadEngineSections();
    await TemplateLoader.load();
  });

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('unreadable_');
    await Directory('${tempDir.path}/docs').create();
    await Directory('${tempDir.path}/support').create();
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
    DeviceIpv6.changes = () => const Stream.empty();
    DeviceIpv6.networks = () async => const [
          {'type': 'wifi', 'internet': true, 'default': true},
        ];
  });

  tearDown(() async {
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  File settings() => File('${tempDir.path}/docs/lxbox_settings.json');

  Future<SubscriptionController> load(
      WidgetTester tester, List<Map<String, dynamic>> sources) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final c = SubscriptionController();
    await tester.runAsync(() async {
      await settings().writeAsString(jsonEncode({
        'storage_version': 1,
        'directions_migrated': true,
        'directions': [const Direction(tag: 'vpn-1', label: 'Main').toJson()],
        'sources': sources,
      }));
      await c.init();
    });
    return c;
  }

  Future<void> settle(WidgetTester tester, Finder f) async {
    for (var i = 0; i < 200 && f.evaluate().isEmpty; i++) {
      await realIoStep(tester);
    }
    expect(f, findsWidgets);
    await tester.pumpAndSettle();
  }

  Widget screen(SubscriptionController c, {int? member}) => MaterialApp(
        home: NodeSettingsScreen(
            entry: c.entries.first,
            index: 0,
            subController: c,
            memberIndex: member),
      );

  String titleOf(List<NodeWarning> ws, String code) =>
      ws.whereType<RegistryWarning>().firstWhere((w) => w.code == code).message();

  final unreadable = find.byKey(const ValueKey('node-unreadable'));

  _cases.forEach((name, c0) {
    final (record, code) = c0;
    final raw = (record['origin'] as Map)['raw'] as String;

    testWidgets('$name: причина в строке, экран с именем и текстом',
        (tester) async {
      final c = await load(tester, [record]);
      final entry = c.entries.single;
      final server = entry.list as UserServer;
      expect(server.nodes, isEmpty);
      expect(entry.displayName, 'Saved');
      final title = titleOf(userServerWarnings(server), code);

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SubscriptionEntryTile(
            entry: entry,
            subController: c,
            dragIndex: 0,
            onToggle: () {},
            onLaunchUrl: (_) {},
            onLongPress: (_) {},
            onTap: (_) {},
          ),
        ),
      ));
      expect(find.text('Saved'), findsOneWidget);
      expect(find.text(title), findsOneWidget);

      await tester.pumpWidget(screen(c));
      await settle(tester, unreadable);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Saved'), findsOneWidget);
      expect(find.text(title), findsWidgets);
      expect(
          tester
              .widget<LxTextCodeField>(
                  find.byKey(const ValueKey('node-source-editor')))
              .controller
              .text,
          raw);
      expect(find.byKey(const ValueKey('node-unreadable-delete')),
          findsOneWidget);
    });

    test('$name: запись не меняется, член папки — тоже', () {
      final server = sourceFromRecord(record).value!;
      final again = sourceToRecord(server);
      expect(again['tag'], 'Saved');
      expect((again['origin'] as Map)['raw'], raw);

      final folder = sourceFromRecord({
        'kind': 'folder',
        'id': 'f1',
        'name': 'F',
        'enabled': true,
        'nodes': [
          {...record}..remove('id'),
        ],
      }).value! as FolderServers;
      expect(folder.members.single.node, isNull);
      final node = (sourceToRecord(folder)['nodes'] as List).single as Map;
      expect(node['tag'], 'Saved');
      expect((node['origin'] as Map)['raw'], raw);
      // Значок папки: один член с причиной — единица счётчика.
      expect(entryWarningSummary(SubscriptionEntry(list: folder))!.actionableCount,
          1);
    });
  });

  testWidgets('записи без имени и без текста экран тоже показывает',
      (tester) async {
    for (final raw in ['', '{"type":', 'https://']) {
      SettingsStorage.resetCacheForTesting();
      final c = await load(tester, [_record('uri', raw, tag: null)]);
      if (c.entries.isEmpty) continue;
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(screen(c));
      await settle(tester, unreadable);
      expect(find.byType(CircularProgressIndicator), findsNothing, reason: raw);
    }
  });

  testWidgets('правка: узел прочитан — обычный экран, имя прежнее',
      (tester) async {
    final c = await load(tester, [_cases['h1 = h2']!.$1]);
    await tester.pumpWidget(screen(c));
    await settle(tester, unreadable);
    tester
        .widget<LxTextCodeField>(find.byKey(const ValueKey('node-source-editor')))
        .controller
        .text = _awg('H1 = 5\nH2 = 6');
    await tester.tap(find.byIcon(Icons.save));
    await settle(tester, find.text('INI'));
    expect(unreadable, findsNothing);
    expect((c.entries.single.list as UserServer).nodes.single.tag, 'Saved');
  });

  testWidgets('удаление убирает запись', (tester) async {
    final c = await load(tester, [_cases['chain-hop из JSON']!.$1]);
    await tester.pumpWidget(screen(c));
    await settle(tester, unreadable);
    await tester.tap(find.byKey(const ValueKey('node-unreadable-delete')));
    await settle(tester, find.byType(AlertDialog));
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.text('Delete')));
    for (var i = 0; i < 100 && c.entries.isNotEmpty; i++) {
      await realIoStep(tester);
    }
    expect(c.entries, isEmpty);
  });

  testWidgets('член папки: причина в строке, тап открывает экран',
      (tester) async {
    final (record, code) = _cases['h1 = h2']!;
    final c = await load(tester, [
      {
        'kind': 'folder',
        'id': 'f1',
        'name': 'F',
        'enabled': true,
        'nodes': [
          {...record}..remove('id'),
        ],
      },
    ]);
    await tester.pumpWidget(MaterialApp(
        home: FolderDetailScreen(entry: c.entries.single, controller: c)));
    await settle(tester, find.text('Saved'));
    final overlap = registryTitle(code, RegistryLang.en,
        params: const {'a': 'h1', 'b': 'h2'});
    expect(find.text(overlap), findsOneWidget);
    await tester.tap(find.text('Saved'));
    await settle(tester, unreadable);
    expect(find.text(overlap), findsWidgets);
  });

  // Узел с сервером IPv6 и Handshake detour на старом ядре разбирается:
  // причину даёт сборка, экран обычный.
  testWidgets('IPv6 у Handshake detour на старом ядре', (tester) async {
    final c = await load(tester, [
      {
        ..._record(
            'uri',
            'masque://cHJpdmF0ZS1rZXk%3D@[2001:db8::2]:443'
                '?publickey=cHVibGljLWtleQ%3D%3D'
                '&address=172.16.0.2%2F32%2C2001%3Adb8%3A1%3A%3A2%2F128'
                '&profile=cloudflare&vhttp=h3#Saved'),
        'handshake_detour': {'tag': 'de'},
      },
      {
        'kind': 'server',
        'id': 's2',
        'enabled': true,
        'origin': {
          'kind': 'uri',
          'raw': 'vless://11111111-1111-1111-1111-111111111111'
              '@198.51.100.7:443?type=ws&security=tls#de',
        },
      },
    ]);
    final server = c.entries.first.list as UserServer;
    final r = (await tester.runAsync(() => buildConfig(
          lists: [for (final e in c.entries) e.list],
          settings: const BuildSettings(coreVersion: '1.15.0-lx.1-rc.12'),
        )))!;
    final ws = userServerWarnings(server,
        buildWarningsByTag: r.nodeBuildWarningsByEmittedTag,
        emittedTagMap: r.nodeByEmittedTag);
    expect(ws.whereType<RegistryWarning>().map((w) => w.code),
        contains('handshake_detour_conflict'));
    await tester.pumpWidget(screen(c));
    await settle(tester, find.text('Protocol'));
    expect(unreadable, findsNothing);
  });
}
