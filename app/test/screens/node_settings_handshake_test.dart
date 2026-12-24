// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/codec/source_record.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/template_vars.dart';
import 'package:lxbox/screens/node_settings_screen.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/node_address_edit.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../parser/engine_test_setup.dart';
import '../support/handshake_registry.dart';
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

// Строка Handshake detour экрана узла WARP: выбор, несовместимое, пропавший
// помощник, подсказка об адресе и её «Fix» — у сервера и у члена папки.

String _warp({String host = '192.0.2.10', String extra = '&vhttp=h3'}) =>
    'masque://cHJpdmF0ZS1rZXk%3D@$host:443?publickey=cHVibGljLWtleQ%3D%3D'
    '&address=172.16.0.2%2F32&profile=cloudflare$extra&mtu=1280#My%20WARP';

String _vless(String tag) =>
    'vless://11111111-1111-1111-1111-111111111111@198.51.100.7:443'
    '?type=ws&security=tls#${Uri.encodeComponent(tag)}';

const _de = NodeLink(tag: 'DE Frankfurt');
const _dead = '162.159.198.1';
const _good = '162.159.198.2';

ServerList _server(String id, String raw,
        {NodeLink helper = NodeLink.none, NodeLink detour = NodeLink.none}) =>
    sourceFromRecord({
      'kind': 'server',
      'id': id,
      'enabled': true,
      'origin': {'kind': 'uri', 'raw': raw},
      if (helper.isNotEmpty) 'handshake_detour': {'tag': helper.tag},
      if (detour.isNotEmpty) 'detour': {'tag': detour.tag},
    }).value!;

ServerList _folder(String raw,
        {NodeLink helper = NodeLink.none, NodeLink detour = NodeLink.none}) =>
    FolderServers(
      id: 'f1',
      name: 'F',
      enabled: true,
      tagPrefix: '',
      detourPolicy: DetourPolicy(overrideDetour: detour),
      members: [FolderMember(raw: raw, handshakeDetour: helper)],
    );

void main() {
  late Directory tempDir;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    unloadEngineSections();
    await loadEngineSections();
    await loadHandshakeRegistry();
    tempDir = await Directory.systemTemp.createTemp('node_handshake_');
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

  Future<void> settle(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 300 && !done(); i++) {
      await realIoStep(tester);
    }
    expect(done(), isTrue);
    await tester.pumpAndSettle();
  }

  const tile = ValueKey('handshake-detour-tile');
  const error = ValueKey('handshake-detour-error');
  const address = ValueKey('handshake-detour-address');
  const fix = ValueKey('handshake-detour-fix');

  /// Экран узла источника 0.
  Future<SubscriptionController> open(
      WidgetTester tester, List<ServerList> lists,
      {bool warp = true}) async {
    tester.view.physicalSize = const Size(1080, 2470);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final c = SubscriptionController();
    await tester.runAsync(() async {
      await File('${tempDir.path}/docs/lxbox_settings.json')
          .writeAsString(jsonEncode({
        'storage_version': 1,
        'directions_migrated': true,
        'directions': [const Direction(tag: 'vpn-1', label: 'Main').toJson()],
        'sources': [for (final l in lists) sourceToRecord(l)],
      }));
      await c.init();
    });
    await tester.pumpWidget(MaterialApp(
      home: NodeSettingsScreen(
        entry: c.entries.first,
        index: 0,
        subController: c,
        memberIndex: lists.first is FolderServers ? 0 : null,
      ),
    ));
    await settle(tester, () => find.text('Protocol').evaluate().isNotEmpty);
    if (warp) await settle(tester, () => find.byKey(tile).evaluate().isNotEmpty);
    // Хвост загрузки (пул адресов) — после первого показа строки.
    for (var i = 0; i < 10; i++) {
      await realIoStep(tester);
    }
    await tester.pumpAndSettle();
    return c;
  }

  Finder inTile(String text) =>
      find.descendant(of: find.byKey(tile), matching: find.text(text));

  NodeLink stored(SubscriptionController c) => switch (c.entries.first.list) {
        final UserServer u => u.handshakeDetour,
        final FolderServers f => f.members.first.handshakeDetour,
        _ => NodeLink.none,
      };

  testWidgets('не выбран: None и пояснение; у другого узла строки нет',
      (tester) async {
    await open(tester, [_server('w', _warp())]);
    expect(inTile('None'), findsOneWidget);
    expect(find.textContaining('Open WARP through another server'),
        findsOneWidget);
    expect(tester.widget<ListTile>(find.byKey(tile)).enabled, isTrue);

    await tester.pumpWidget(const SizedBox());
    SettingsStorage.resetCacheForTesting();
    await open(tester, [_server('v', _vless('DE'))], warp: false);
    expect(find.byKey(tile), findsNothing);
  });

  for (final inFolder in [false, true]) {
    final where = inFolder ? 'член папки' : 'сервер';
    ServerList node({String host = '192.0.2.10', NodeLink helper = NodeLink.none}) =>
        inFolder
            ? _folder(_warp(host: host), helper: helper)
            : _server('w', _warp(host: host), helper: helper);

    testWidgets('$where: выбор пишется сразу, None снимает и узел в конфиге',
        (tester) async {
      final c = await open(tester, [node(), _server('d', _vless(_de.tag))]);
      await tester.tap(find.byKey(tile));
      await settle(tester, () => find.text('VLESS · 198.51.100.7:443').evaluate().isNotEmpty);
      // None — первым.
      expect(tester.getTopLeft(find.byIcon(Icons.block_flipped)).dy,
          lessThan(tester.getTopLeft(find.text(_de.tag)).dy));
      await tester.tap(find.text(_de.tag));
      await settle(tester, () => inTile(_de.tag).evaluate().isNotEmpty);
      expect(stored(c), _de);
      expect(
          find.text("WARP opens through DE Frankfurt, then traffic goes "
              "directly. Websites see that server's country."),
          findsOneWidget);
      expect(find.byKey(error), findsNothing);
      // Обычный detour приглушён с причиной.
      expect(find.text('Not available with a handshake detour'), findsOneWidget);

      Future<List<Object?>> tags() async {
        final r = await buildConfig(
            lists: [for (final e in c.entries) e.list],
            settings: const BuildSettings(coreVersion: '1.15.0-lx.1-rc.9'));
        return [for (final e in r.config['endpoints'] as List? ?? const []) e['tag']];
      }

      await tester.runAsync(() async {
        // Старое ядро: с помощником узла нет.
        expect(await tags(), isEmpty);
      });
      await tester.tap(find.byKey(tile));
      await settle(tester, () => find.byIcon(Icons.block_flipped).evaluate().isNotEmpty);
      await tester.tap(find.byIcon(Icons.block_flipped));
      await settle(tester, () => inTile('None').evaluate().isNotEmpty);
      expect(stored(c), NodeLink.none);
      expect(find.text('Not available with a handshake detour'), findsNothing);
      await tester.runAsync(() async => expect(await tags(), ['My WARP']));
    });

    testWidgets('$where: Fix меняет только адрес, несохранённое имя цело',
        (tester) async {
      final c = await open(tester,
          [node(host: _dead, helper: _de), _server('d', _vless(_de.tag))]);
      expect(find.byKey(address), findsOneWidget);
      expect(
          find.textContaining(
              'This server address does not work with a handshake detour. '
              'Use $_good.'),
          findsOneWidget);
      await tester.enterText(find.byType(TextField).first, 'New name');
      await tester.pumpAndSettle();

      Map<String, dynamic> body() =>
          c.entries.first.list.nodes.first.emit(TemplateVars.empty).map;
      final before = body();
      await tester.ensureVisible(find.byKey(fix));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(fix));
      await settle(tester, () => find.byKey(address).evaluate().isEmpty);
      // Строка Server — вверху списка, он прокручен к «Fix».
      await tester.drag(find.byKey(tile), const Offset(0, 900));
      await tester.pumpAndSettle();
      expect(find.text('$_good:443'), findsOneWidget);

      expect(find.byKey(address), findsNothing);
      expect(body(), {...before, 'server': _good});
      expect(stored(c), _de);
      expect(find.widgetWithText(TextField, 'New name'), findsOneWidget);
      expect(c.entries.first.list.nodes.first.tag, 'My WARP');
      // Записано на диск.
      await tester.runAsync(() async {
        SettingsStorage.resetCacheForTesting();
        final l = (await SettingsStorage.getServerLists()).first;
        expect(l.nodes.first.server, _good);
        expect(l.nodes.first.port, 443);
      });
    });
  }

  group('несовместимое: приглушено с причиной, выбранное — красным', () {
    final deServer = _vless(_de.tag);
    final cases = <String, (ServerList Function(NodeLink), String)>{
      'detour у узла': (
        (h) => _server('w', _warp(), helper: h, detour: _de),
        'Not available with a detour server'
      ),
      'detour у папки': (
        (h) => _folder(_warp(), helper: h, detour: _de),
        'Not available: the folder has a detour'
      ),
      'HTTP/2': (
        (h) => _server('w', _warp(extra: '&vhttp=h2'), helper: h),
        'Works only over HTTP/3'
      ),
      'IPv6': (
        (h) => _server('w', _warp(host: '[2606:4700:103::2]'), helper: h),
        'Needs an IPv4 server address'
      ),
      'профиль': (
        (h) => _server('w', _warp().replaceFirst('=cloudflare', '=standard'),
            helper: h),
        'Works only with Cloudflare WARP'
      ),
    };
    cases.forEach((name, c) {
      testWidgets(name, (tester) async {
        await open(tester, [c.$1(NodeLink.none), _server('d', deServer)]);
        expect(inTile(c.$2), findsOneWidget);
        expect(tester.widget<ListTile>(find.byKey(tile)).enabled, isFalse);
        expect(find.byKey(error), findsNothing);

        await tester.pumpWidget(const SizedBox());
        SettingsStorage.resetCacheForTesting();
        await open(tester, [c.$1(_de), _server('d', deServer)]);
        expect(inTile(_de.tag), findsOneWidget);
        expect(tester.widget<ListTile>(find.byKey(tile)).enabled, isTrue);
        expect(
            find.descendant(
                of: find.byKey(error), matching: find.text(c.$2)),
            findsOneWidget);
      });
    });
  });

  testWidgets('помощник пропал или ведёт обратно — красный текст',
      (tester) async {
    const text = 'DE Frankfurt is not available, so this server is left out '
        'of the VPN. Pick another server or None.';
    for (final lists in [
      [_server('w', _warp(), helper: _de)],
      [
        _server('w', _warp(), helper: _de),
        _server('d', _vless(_de.tag), detour: const NodeLink(tag: 'My WARP')),
      ],
    ]) {
      await tester.pumpWidget(const SizedBox());
      SettingsStorage.resetCacheForTesting();
      await open(tester, lists);
      expect(
          find.descendant(of: find.byKey(error), matching: find.text(text)),
          findsOneWidget);
      expect(tester.widget<ListTile>(find.byKey(tile)).enabled, isTrue);
    }
  });

  testWidgets('подсказки об адресе нет без помощника и у прочих адресов',
      (tester) async {
    for (final (host, helper) in [
      (_dead, NodeLink.none),
      (_good, _de),
      ('162.159.199.2', _de),
    ]) {
      await tester.pumpWidget(const SizedBox());
      SettingsStorage.resetCacheForTesting();
      await open(tester, [
        _server('w', _warp(host: host), helper: helper),
        _server('d', _vless(_de.tag)),
      ]);
      expect(find.byKey(address), findsNothing, reason: host);
    }
  });

  testWidgets('подсказка есть у каждого адреса, где помощник не открывается',
      (tester) async {
    for (final host in [_dead, '162.159.199.1', '162.159.192.1']) {
      await tester.pumpWidget(const SizedBox());
      SettingsStorage.resetCacheForTesting();
      await open(tester, [
        _server('w', _warp(host: host), helper: _de),
        _server('d', _vless(_de.tag)),
      ]);
      expect(find.byKey(address), findsOneWidget, reason: host);
    }
  });

  test('замена адреса: ссылка, JSON с пометками, второй узел цел', () {
    expect(withServerAddress(_warp(host: _dead), _dead, _good),
        _warp(host: _good));
    const json = '''
{
  // мой WARP, было $_dead
  "type": "masque", "tag": "w", "server": "$_dead", "server_port": 443,
  "private_key": "cHJpdmF0ZS1rZXk=", "public_key": "cHVibGljLWtleQ==",
  "ip": "172.16.0.2/32"
}''';
    expect(withServerAddress(json, _dead, _good),
        json.replaceFirst('"server": "$_dead"', '"server": "$_good"'));
    expect(withServerAddress(_warp(host: '${_dead}0'), _dead, _good), isNull);
    expect(withServerAddress('мусор', _dead, _good), isNull);
  });
}
