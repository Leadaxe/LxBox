// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/warp/device_ipv6.dart';
import 'package:lxbox/services/warp/masque_http.dart';
import 'package:lxbox/widgets/warp_http_field.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/codec/source_record.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/template_vars.dart';
import 'package:lxbox/screens/node_settings_screen.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/builder/core_chain_capability.dart'
    show CoreVersionCache;
import 'package:lxbox/services/builder/direction_pool_preview.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/usage_stats/usage_features.dart'
    show kWarpPeerPublicKey;
import 'package:lxbox/services/warp/warp_profile.dart'
    show kWarpProfileMinCore;
import 'package:lxbox/vpn/cc_channel.dart';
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
// помощник — у сервера и у члена папки.

String _warp({String host = '192.0.2.10', String extra = '&vhttp=h3'}) =>
    'masque://cHJpdmF0ZS1rZXk%3D@$host:443?publickey=cHVibGljLWtleQ%3D%3D'
    '&address=172.16.0.2%2F32&profile=cloudflare$extra&mtu=1280#My%20WARP';

String _vless(String tag) =>
    'vless://11111111-1111-1111-1111-111111111111@198.51.100.7:443'
    '?type=ws&security=tls#${Uri.encodeComponent(tag)}';

const _de = NodeLink(tag: 'DE Frankfurt');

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
    directionPoolWorkerForTesting = (input) => input.run();
    unloadEngineSections();
    await loadEngineSections();
    await loadHandshakeRegistry();
    tempDir = await Directory.systemTemp.createTemp('node_handshake_');
    await Directory('${tempDir.path}/docs').create();
    await Directory('${tempDir.path}/support').create();
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
    DeviceIpv6.changes = () => const Stream.empty();
    // IPv6 в сети есть: предупреждение под адресом здесь ни при чём.
    DeviceIpv6.networks = () async => const [
          {
            'type': 'wifi',
            'internet': true,
            'default': true,
            'default_routes': {'ipv6': '1'},
            'addresses': ['2a00:1450::2/64'],
          },
        ];
  });

  tearDown(() async {
    directionPoolWorkerForTesting = null;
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

  /// Экран узла источника 0.
  Future<SubscriptionController> open(
      WidgetTester tester, List<ServerList> lists,
      {bool warp = true,
      List<Direction> directions = const [
        Direction(tag: 'vpn-1', label: 'Main'),
      ]}) async {
    tester.view.physicalSize = const Size(1080, 2470);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final c = SubscriptionController();
    await tester.runAsync(() async {
      await File('${tempDir.path}/docs/lxbox_settings.json')
          .writeAsString(jsonEncode({
        'storage_version': 1,
        'directions_migrated': true,
        'directions': [for (final d in directions) d.toJson()],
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
        'Works only over HTTP/3. Choose Auto or HTTP/3 in HTTP version.'
      ),
      'IPv6 без своего IPv6': (
        (h) => _server('w', _warp(host: '[2606:4700:103::2]'), helper: h),
        'With an IPv6 server address, this server also needs its own IPv6 address'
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

  testWidgets('IPv6: ядру rc.13 годится, у rc.12 прежняя причина',
      (tester) async {
    addTearDown(CoreVersionCache.resetForTest);
    final v6 = _warp(host: '[2001:db8::2]', extra: '&vhttp=h3')
        .replaceFirst('%2F32', '%2F32%2C2001%3Adb8%3A1%3A%3A2%2F128');
    await open(tester, [_server('w', v6), _server('d', _vless(_de.tag))]);
    expect(inTile('None'), findsOneWidget);
    expect(tester.widget<ListTile>(find.byKey(tile)).enabled, isTrue);

    CoreVersionCache.resetForTest('1.15.0-lx.1-rc.12');
    await tester.pumpWidget(const SizedBox());
    SettingsStorage.resetCacheForTesting();
    await open(tester, [_server('w', v6), _server('d', _vless(_de.tag))]);
    expect(inTile('Needs an IPv4 server address'), findsOneWidget);
    expect(tester.widget<ListTile>(find.byKey(tile)).enabled, isFalse);
  });

  testWidgets('подпись о Direct следит за выбором, пока экран открыт',
      (tester) async {
    final note = find.textContaining('Direct is selected');
    final chosen = find.textContaining('through the server chosen in');
    final later = find.textContaining('A new choice takes effect');
    final home = HomeController();
    DebugRegistry.I.home = home;
    addTearDown(() {
      DebugRegistry.I.home = null;
      home.dispose();
    });
    void select(String tag) => home.debugSetCcGroups([
          CcGroup(
              tag: 'vpn-1', type: 'Selector', selectable: true, selected: tag,
              isExpand: false, items: const []),
        ]);
    home.debugSeedNodeState(group: 'vpn-1', activeNode: _de.tag);
    select('direct-out');
    await open(tester, [
      _server('w', _warp(), helper: const NodeLink(tag: 'vpn-1')),
      _server('d', _vless(_de.tag)),
    ], directions: const [
      Direction(tag: 'vpn-1', label: 'Main', nodeFilter: 'DE', includeDirect: true),
    ]);
    expect(find.byKey(error), findsNothing);
    expect(note, findsOneWidget);
    expect(chosen, findsNothing);
    expect(later, findsOneWidget);
    select(_de.tag);
    await tester.pumpAndSettle();
    expect(note, findsNothing);
    expect(chosen, findsOneWidget);
    expect(later, findsOneWidget);
    select('direct-out');
    await tester.pumpAndSettle();
    expect(note, findsOneWidget);
  });

  testWidgets('Направление с Direct без серверов — красный текст',
      (tester) async {
    await open(tester, [
      _server('w', _warp(), helper: const NodeLink(tag: 'vpn-2')),
      _server('d', _vless(_de.tag)),
    ], directions: const [
      Direction(tag: 'vpn-1', label: 'Main'),
      Direction(
          tag: 'vpn-2', label: 'H', nodeFilter: 'nothing', includeDirect: true),
    ]);
    await settle(tester, () => find.byKey(error).evaluate().isNotEmpty);
    expect(find.textContaining('through the server chosen in'), findsNothing);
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

  // Решение владельца 25.12.2026: приложение не предлагает менять адрес WARP.
  testWidgets('ни у какого адреса нет предложения его заменить', (tester) async {
    for (final host in ['162.159.198.1', '162.159.198.2', '192.0.2.10']) {
      await tester.pumpWidget(const SizedBox());
      SettingsStorage.resetCacheForTesting();
      await open(tester, [
        _server('w', _warp(host: host), helper: _de),
        _server('d', _vless(_de.tag)),
      ]);
      expect(inTile(_de.tag), findsOneWidget, reason: host);
      expect(find.byKey(error), findsNothing, reason: host);
      expect(find.text('Fix'), findsNothing, reason: host);
    }
  });

  for (final (where, list) in [
    ('сервер', _server('s1', _warp(), helper: _de)),
    ('член папки', _folder(_warp(), helper: _de)),
  ]) {
    testWidgets('$where: прогрев виден с помощником, три положения',
        (tester) async {
      const warmup = ValueKey('handshake-warmup');
      final c = await open(tester, [list, _server('s2', _vless('DE Frankfurt'))]);
      Object? key() => c.entries.first.list.nodes.first
          .emit(TemplateVars.empty)
          .map['handshake_detour_warmup'];
      bool shows(String label) => find
          .descendant(
              of: find.byKey(warmup), matching: find.textContaining('$label — '))
          .evaluate()
          .isNotEmpty;
      expect(shows('Auto'), isTrue);
      expect(key(), isNull);
      for (final (name, label, value) in [
        ('never', 'Never', false),
        ('always', 'Always', true),
        ('auto', 'Auto', null),
      ]) {
        await tester.ensureVisible(find.byKey(warmup));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(warmup));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('handshake-warmup-$name')));
        await settle(tester, () => shows(label));
        expect(key(), value);
      }
    });
  }

  for (final folder in [false, true]) {
    testWidgets(
        'версия HTTP: три положения, пишется сразу; '
        '${folder ? 'член папки' : 'сервер'}', (tester) async {
      const row = ValueKey('masque-http');
      const fix = ValueKey('masque-http-fix');
      final c = await open(tester, [
        folder
            ? _folder(_warp(host: '162.159.198.1'))
            : _server('w', _warp(host: '162.159.198.1')),
      ]);
      NodeSpec node() => c.entries.first.list.nodes.first;
      MasqueHttp shown() =>
          tester.widget<DropdownButton<MasqueHttp>>(find.byKey(row)).value!;
      // Ссылка без ключа — HTTP/3, пока человек не выбрал иное.
      expect(shown(), MasqueHttp.h3);
      for (final h in [
        MasqueHttp.h2,
        MasqueHttp.h3,
        MasqueHttp.auto,
        MasqueHttp.h2,
      ]) {
        await tester.ensureVisible(find.byKey(row));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(row));
        await tester.pumpAndSettle();
        for (final t in ['Auto (h3 → h2)', 'HTTP/3 (QUIC)', 'HTTP/2 (TCP)']) {
          expect(find.text(t).hitTestable(), findsWidgets);
        }
        await tester.tap(find.byKey(ValueKey('masque-http-${h.name}')).last);
        await settle(tester, () => shown() == h);
        expect(find.text(WarpHttpField.note(h)), findsOneWidget);
        expect((node() as MasqueSpec).vhttp, h.name);
        // Адрес сам не меняется, у HTTP/2 предложен подходящий.
        expect(node().server, '162.159.198.1');
        expect(find.byKey(fix).evaluate().isNotEmpty, h == MasqueHttp.h2);
      }
      expect(find.text('This address works only over HTTP/3.'),
          findsOneWidget);
      expect(find.text('Use 162.159.198.2'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('masque-http-use')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('masque-http-use')));
      await settle(tester, () => find.byKey(fix).evaluate().isEmpty);
      expect((node().server, node().port, (node() as MasqueSpec).vhttp),
          ('162.159.198.2', 443, 'h2'));
    });
  }

  testWidgets('версия HTTP: с помощником HTTP/2 недоступен, причина рядом',
      (tester) async {
    final c = await open(tester,
        [_server('w', _warp(), helper: _de), _server('d', _vless(_de.tag))]);
    await tester.ensureVisible(find.byKey(const ValueKey('masque-http')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('masque-http')));
    await tester.pumpAndSettle();
    expect(
        find.text('Not available with a handshake detour: '
            'it works only over HTTP/3.'),
        findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('masque-http-h2')).last);
    await tester.pumpAndSettle();
    expect((c.entries.first.list.nodes.first as MasqueSpec).vhttp, 'h3');
  });

  testWidgets('формат WARP: строка у WARP по WireGuard, пишется сразу',
      (tester) async {
    const row = ValueKey('warp-profile');
    CoreVersionCache.resetForTest(kWarpProfileMinCore);
    addTearDown(CoreVersionCache.resetForTest);
    String wg(String peer, {String extra = ''}) =>
        'wireguard://AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA%3D'
        '@162.159.192.1:2408?publickey=${Uri.encodeComponent(peer)}'
        '&address=172.16.0.2%2F32&mtu=1280$extra#W';
    final c = await open(tester, [_server('w', wg(kWarpPeerPublicKey))],
        warp: false);
    bool on() => tester.widget<SwitchListTile>(find.byKey(row)).value;
    await tester.ensureVisible(find.byKey(row));
    await tester.pumpAndSettle();
    expect(on(), isFalse);
    for (final next in [true, false]) {
      await tester.tap(find.byKey(row));
      await settle(tester, () => on() == next);
      expect((c.entries.first.list as UserServer).warpProfile, next);
    }

    // Не дойдёт до ядра: приглушено, причина рядом.
    for (final (extra, core, text) in [
      ('&s1=20', kWarpProfileMinCore, 'AmneziaWG headers'),
      ('', '1.15.0-lx.1-rc.14', 'needs VPN core $kWarpProfileMinCore'),
    ]) {
      CoreVersionCache.resetForTest(core);
      await tester.pumpWidget(const SizedBox());
      SettingsStorage.resetCacheForTesting();
      await open(tester, [_server('w', wg(kWarpPeerPublicKey, extra: extra))],
          warp: false);
      await tester.ensureVisible(find.byKey(row));
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(find.byKey(row)).onChanged, isNull);
      expect(find.textContaining(text), findsOneWidget);
    }

    await tester.pumpWidget(const SizedBox());
    SettingsStorage.resetCacheForTesting();
    await open(
        tester,
        [_server('v', wg('bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbA='))],
        warp: false);
    expect(find.byKey(row), findsNothing);
  });

  testWidgets('без помощника строки прогрева нет', (tester) async {
    await open(tester, [_server('s1', _warp())]);
    expect(find.byKey(const ValueKey('handshake-warmup')), findsNothing);
  });

  testWidgets('SNI: список имён и свой ввод, пустое убирает', (tester) async {
    const row = ValueKey('masque-sni');
    final c = await open(tester, [_server('s1', _warp())]);
    String sni() => (c.entries.first.list.nodes.first as MasqueSpec).sni;
    Finder inRow(Finder f) => find.descendant(of: find.byKey(row), matching: f);
    Future<void> type(String text) async {
      await tester.enterText(inRow(find.byType(TextField)), text);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }

    await tester.scrollUntilVisible(find.byKey(row), 200,
        scrollable: find
            .descendant(
                of: find.byType(ListView), matching: find.byType(Scrollable))
            .first);
    await tester.ensureVisible(find.byKey(row));
    await tester.pumpAndSettle();
    expect(inRow(find.text('Empty: the core uses www.cloudflare.com.')),
        findsOneWidget);
    await tester.tap(inRow(find.byIcon(Icons.arrow_drop_down)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('www.microsoft.com').last);
    await settle(tester, () => sni() == 'www.microsoft.com');
    await settle(tester,
        () => inRow(find.text('www.microsoft.com')).evaluate().isNotEmpty);
    await type('https://a b');
    expect(inRow(find.text('Not a valid domain name.')), findsOneWidget);
    expect(sni(), 'www.microsoft.com');
    await type('');
    await settle(tester, () => sni().isEmpty);
  });

  testWidgets('SNI: у узла не WARP строки нет', (tester) async {
    await open(tester, [_server('s1', _vless('DE'))], warp: false);
    expect(find.byKey(const ValueKey('masque-sni')), findsNothing);
  });
}
