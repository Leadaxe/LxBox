// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/screens/node_settings_screen.dart';
import 'package:lxbox/services/l10n/locale_controller.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/template_loader.dart';
import 'package:lxbox/services/usage_stats/usage_features.dart'
    show kWarpPeerPublicKey;
import 'package:lxbox/services/warp/device_ipv6.dart';
import 'package:lxbox/services/warp/warp_endpoint_picker.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../parser/engine_test_setup.dart';
import '../support/handshake_registry.dart';
import 'real_io_pump.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String root;
  _FakePathProvider(this.root);
  @override
  Future<String?> getApplicationSupportPath() async => '$root/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$root/docs';
}

const _gateway = '2a00:1098:2b::1:a29f:c602';

String _masque([String host = '162.159.198.2']) =>
    'masque://cHJpdmF0ZS1rZXk%3D@${host.contains(':') ? '[$host]' : host}:443'
    '?publickey=cHVibGljLWtleQ%3D%3D&address=172.16.0.2%2F32'
    '&profile=cloudflare&vhttp=auto&sni=www.apple.com&mtu=1280#WARP%20MASQUE';

String _wg() =>
    'wireguard://AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA%3D'
    '@162.159.192.1:2408'
    '?publickey=${Uri.encodeComponent(kWarpPeerPublicKey)}'
    '&address=172.16.0.2%2F32&mtu=1280&jc=4&jmin=40&jmax=70'
    '&ip=quic&id=www.google.com&ib=chrome#WARP%20WireGuard';

/// Экран настроек сервера WARP: поля со списком, запись, строки под адресом.
/// Pictures: a folder in LXBOX_SHOTS (and ROBOTO, ARROWS, EMOJI — the fonts).
void main() {
  late Directory tempDir;
  late StreamController<Object?> network;
  var ipv6 = true;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    unloadEngineSections();
    await loadEngineSections();
    await loadHandshakeRegistry();
    tempDir = await Directory.systemTemp.createTemp('node_warp_');
    await Directory('${tempDir.path}/docs').create();
    await Directory('${tempDir.path}/support').create();
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
    network = StreamController<Object?>.broadcast();
    DeviceIpv6.changes = () => network.stream;
    DeviceIpv6.networks = () async => [
          {
            'type': 'wifi',
            'internet': true,
            'default': true,
            'default_routes': {'ipv4': '1', if (ipv6) 'ipv6': '1'},
            'addresses': ['192.0.2.2/24', if (ipv6) '2001:db9::2/64'],
          },
        ];
  });

  tearDown(() async {
    await network.close();
    LocaleController.I.resetForTesting();
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  final shots = Platform.environment['LXBOX_SHOTS'];
  final boundary = GlobalKey();

  Future<void> settle(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 300 && !done(); i++) {
      await realIoStep(tester);
    }
    expect(done(), isTrue);
    for (var i = 0; i < 10; i++) {
      await realIoStep(tester);
    }
    await tester.pumpAndSettle();
  }

  Future<SubscriptionController> open(WidgetTester tester, String raw,
      {String lang = 'en', String helper = '', double width = 360}) async {
    tester.view.physicalSize = Size(width * 3, 3900);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    SettingsStorage.resetCacheForTesting();
    final c = SubscriptionController();
    await tester.runAsync(() async {
      await LocaleController.I.bootstrap(lang);
      for (final (family, path) in [
        ('Roboto', '${Platform.environment['ROBOTO']}/Roboto-Regular.ttf'),
        (
          'MaterialIcons',
          '${Platform.environment['ROBOTO']}/MaterialIcons-Regular.otf',
        ),
        ('ARROWS', Platform.environment['ARROWS'] ?? ''),
        ('EMOJI', Platform.environment['EMOJI'] ?? ''),
      ]) {
        if (shots == null || !File(path).existsSync()) continue;
        final b = File(path).readAsBytesSync();
        await (FontLoader(family)
              ..addFont(Future.value(ByteData.sublistView(b))))
            .load();
      }
      await File('${tempDir.path}/docs/lxbox_settings.json')
          .writeAsString(jsonEncode({
        'storage_version': 4,
        'directions_migrated': true,
        'sources': [
          {
            'kind': 'server',
            'id': 's1',
            'enabled': true,
            'origin': {'kind': 'uri', 'raw': raw},
            if (helper.isNotEmpty) 'handshake_detour': {'tag': helper},
          },
        ],
      }));
      await c.init();
      WarpEndpointPicker.resetForTest();
      await WarpEndpointPicker.load();
      await TemplateLoader.load();
    });
    await tester.pumpWidget(RepaintBoundary(
      key: boundary,
      child: MaterialApp(
        key: UniqueKey(),
        debugShowCheckedModeBanner: false,
        theme: ThemeData(fontFamilyFallback: const ['ARROWS', 'EMOJI']),
        home: NodeSettingsScreen(
            entry: c.entries.first, index: 0, subController: c),
      ),
    ));
    // Списки загружены — кубик доступен.
    await settle(tester, () {
      final dice = find.byKey(const ValueKey('warp-dice'));
      return dice.evaluate().isNotEmpty &&
          tester.widget<IconButton>(dice).onPressed != null;
    });
    return c;
  }

  Future<void> shot(WidgetTester tester, String name) async {
    if (shots == null) return;
    await tester.runAsync(() async {
      final img = await (boundary.currentContext!.findRenderObject()!
              as RenderRepaintBoundary)
          .toImage(pixelRatio: 3);
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      File('$shots/node-$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  Finder field(String key) => find.descendant(
      of: find.byKey(ValueKey(key)), matching: find.byType(TextField));
  Finder arrow(String key) => find.descendant(
      of: find.byKey(ValueKey(key)),
      matching: find.byIcon(Icons.arrow_drop_down));

  (String, int) at(SubscriptionController c) {
    final n = c.entries.first.list.nodes.first;
    return (n.server, n.port);
  }

  testWidgets('MASQUE: вписанное и выбранное пишется сразу', (tester) async {
    final c = await open(tester, _masque());
    expect(find.text('Server · MASQUE'), findsOneWidget);
    await tester.enterText(field('warp-server'), '[2606:4700:103::2]');
    expect(at(c), ('162.159.198.2', 443));
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester, () => at(c) == ('2606:4700:103::2', 443));
    await tester.enterText(field('warp-port'), '12345');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester, () => at(c) == ('2606:4700:103::2', 12345));
    await tester.tap(arrow('warp-server'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('162.159.199.0/24'));
    await settle(tester, () => at(c).$1.startsWith('162.159.199.'));
    expect(at(c).$2, 12345);
    expect(
        tester.widget<TextField>(field('warp-server')).controller!.text,
        at(c).$1);
  });

  testWidgets('Save при негодном поле: «Saved» нет, тег сохраняется',
      (tester) async {
    Finder snack(String text) => find.descendant(
        of: find.byType(SnackBar), matching: find.textContaining(text));
    Future<void> save() async {
      ScaffoldMessenger.of(tester.element(find.byType(ListView).first))
          .clearSnackBars();
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.save));
      await settle(tester, () => find.byType(SnackBar).evaluate().isNotEmpty);
    }

    for (final (raw, key, bad, error) in [
      (_masque(), 'warp-server', 'bad_host!!', 'Not a valid address.'),
      (_masque(), 'warp-port', '99999', 'Enter a port from 1 to 65535.'),
      (_masque(), 'masque-sni', 'a b', 'Not a valid domain name.'),
      (_wg(), 'masquerade-domain', 'a b', 'Not a valid domain name.'),
    ]) {
      final c = await open(tester, raw);
      final was = at(c);
      await tester.enterText(field(key), bad);
      await save();
      expect(snack('Saved'), findsNothing, reason: key);
      expect(snack(error), findsOneWidget, reason: key);
      expect(at(c), was);

      final tag = find.byWidgetPredicate((w) =>
          w is TextField && (w.controller?.text.startsWith('WARP ') ?? false));
      await tester.enterText(tag, 'New tag');
      await save();
      expect(snack('Saved, except for one field. $error'), findsOneWidget,
          reason: key);
      expect(c.entries.first.list.nodes.first.tag, 'New tag');
      expect(tester.widget<TextField>(field(key)).controller!.text, bad);
    }

    // Годное значение и сразу Save: записаны оба, сообщение обычное.
    final c = await open(tester, _masque());
    await tester.enterText(field('warp-server'), 'bad_host!!');
    await tester.enterText(field('warp-server'), '203.0.113.7');
    await save();
    await settle(tester, () => at(c).$1 == '203.0.113.7');
    expect(snack('Saved'), findsOneWidget);
    expect(at(c).$1, '203.0.113.7');
    await tester.pump(const Duration(seconds: 10));
  });

  for (final width in [360.0, 320.0]) {
  testWidgets('адреса видны целиком на экране $width dp', (tester) async {
    await open(tester, _masque('162.159.199.204'), width: width);
    await tester.enterText(field('warp-port'), '12345');
    for (final key in ['warp-server', 'warp-port']) {
      final f = find.descendant(
          of: find.byKey(ValueKey(key)), matching: find.byType(EditableText));
      final edit = tester.widget<EditableText>(f);
      final painter = TextPainter(
          text: TextSpan(text: edit.controller.text, style: edit.style),
          textDirection: TextDirection.ltr)
        ..layout();
      addTearDown(painter.dispose);
      if (shots != null) {
        expect(tester.getSize(f).width, greaterThanOrEqualTo(painter.width));
      }
    }
    await shot(tester, 'width-${width.round()}');
  });
  }

  testWidgets('нет IPv6: строка под адресом следит за сетью', (tester) async {
    const warn = ValueKey('warp-no-ipv6');
    final note = find.byKey(const ValueKey('warp-gateway-note'));
    Future<void> network6(bool on) async {
      ipv6 = on;
      network.add(null);
      await settle(tester, () => true);
    }

    ipv6 = false;
    await open(tester, _masque('2606:4700:103::2'));
    expect(
        find.text('No IPv6 on your network. Add an IPv4 WARP server in Detour to connect to this IPv6 server.'),
        findsOneWidget);
    expect(note, findsNothing);
    await network6(true);
    expect(find.byKey(warn), findsNothing);
    await network6(false);
    expect(find.byKey(warn), findsOneWidget);

    await open(tester, _masque(_gateway));
    expect(find.text('No IPv6 on your network. Add an IPv4 WARP server in Detour to connect to this IPv6 server.'),
        findsOneWidget);
    expect(note, findsOneWidget);
    // Город вместо адреса, пока поле не правят.
    expect(field('warp-server'), findsNothing);
    await tester.tap(find.descendant(
        of: find.byKey(const ValueKey('warp-server')),
        matching: find.textContaining('Amsterdam')));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field('warp-server')).controller!.text,
        _gateway);
    await network6(true);
    expect(find.byKey(warn), findsNothing);
    expect(note, findsOneWidget);

    // С Handshake detour обычный Detour недоступен: совета о нём нет.
    ipv6 = false;
    for (final host in ['2606:4700:103::2', _gateway]) {
      await open(tester, _masque(host), helper: 'X');
      expect(
          find.text('No IPv6 on your network. This address will not open with '
              'a handshake detour.'),
          findsOneWidget);
      expect(find.textContaining('Add an IPv4 WARP server'), findsNothing);
    }

    await open(tester, _masque());
    await network6(false);
    expect(find.byKey(warn), findsNothing);
    expect(note, findsNothing);
  });

  for (final lang in ['en', 'ru']) {
    testWidgets('pictures: $lang', (tester) async {
      ipv6 = false;
      await open(tester, _masque(), lang: lang);
      await shot(tester, '$lang-masque');
      await tester.tap(arrow('warp-server'));
      await tester.pumpAndSettle();
      await shot(tester, '$lang-masque-server');
      await open(tester, _wg(), lang: lang);
      expect(find.textContaining('· WireGuard'), findsOneWidget);
      await shot(tester, '$lang-wireguard');
      await tester.tap(arrow('masquerade-domain'));
      await tester.pumpAndSettle();
      await shot(tester, '$lang-wireguard-domain');
      await open(tester, _masque('2606:4700:103::2'), lang: lang);
      await shot(tester, '$lang-ipv6');
      await open(tester, _masque(_gateway), lang: lang);
      await shot(tester, '$lang-gateway');
    }, skip: shots == null);
  }
}
