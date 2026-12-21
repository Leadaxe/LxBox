// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/config_node.dart';
import 'package:lxbox/screens/outbound_view_screen.dart';
import 'package:lxbox/services/diagnostics/diagnostic_check.dart';
import 'package:lxbox/services/diagnostics/path_mtu.dart';
import 'package:lxbox/vpn/platform_channels.dart';
import 'package:lxbox/services/selector_info.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/widgets/node_diagnostics_tab.dart';
import 'package:lxbox/widgets/path_mtu_island.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../services/path_mtu_test.dart' show FakeProber;

/// §725 — остров Path MTU, комбобокс Endpoint в острове Check, остров только
/// у узла direct.
class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String tempRoot;
  _FakePathProvider(this.tempRoot);
  @override
  Future<String?> getApplicationSupportPath() async => '$tempRoot/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$tempRoot/docs';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  group('остров Path MTU', () {
    String? clipboard;

    setUp(() {
      clipboard = null;
      messenger.setMockMethodCallHandler(SystemChannels.platform,
          (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = (call.arguments as Map)['text'] as String?;
        }
        return null;
      });
    });

    tearDown(() =>
        messenger.setMockMethodCallHandler(SystemChannels.platform, null));

    Future<void> pump(WidgetTester tester, FakeProber p) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ListView(children: [PathMtuIsland(prober: p)]),
        ),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('MTU интерфейса виден до запуска', (tester) async {
      await pump(tester, FakeProber());
      expect(find.text('wlan0 (Wi-Fi) · MTU 1500'), findsOneWidget);
      expect(find.byKey(const ValueKey('path-mtu-value')), findsNothing);
    });

    testWidgets('итог, рекомендация, пробы, копирование', (tester) async {
      await pump(tester, FakeProber());
      await tester.tap(find.byKey(const ValueKey('path-mtu-run')));
      await tester.pumpAndSettle();

      expect(find.text('Path MTU 1340'), findsOneWidget);
      expect(find.byKey(const ValueKey('path-mtu-recommend')), findsOneWidget);
      expect(find.textContaining('1280'), findsWidgets);
      expect(find.textContaining('1261'), findsOneWidget);

      await tester.tap(find.textContaining('Probes ('));
      await tester.pumpAndSettle();
      expect(find.text('84 · ok 38 ms'), findsOneWidget);
      expect(find.text('1500 · no reply'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('path-mtu-copy')));
      await tester.pump();
      expect(clipboard, contains('Path MTU 1340'));
      expect(clipboard, contains('MASQUE ≤ 1261'));
      expect(clipboard, contains('1500 · no reply'));
    });

    testWidgets('цель не отвечает — без чисел и рекомендации',
        (tester) async {
      await pump(tester, FakeProber(threshold: 10));
      await tester.tap(find.byKey(const ValueKey('path-mtu-run')));
      await tester.pumpAndSettle();
      expect(find.text('Target does not answer ping'), findsOneWidget);
      expect(find.byKey(const ValueKey('path-mtu-value')), findsNothing);
      expect(find.byKey(const ValueKey('path-mtu-recommend')), findsNothing);
    });

    testWidgets('путь пропускает всё', (tester) async {
      final p = FakeProber(threshold: 9000, ifaceLimit: 1500);
      await pump(tester, p);
      await tester.tap(find.byKey(const ValueKey('path-mtu-run')));
      await tester.pumpAndSettle();
      expect(find.text('Path MTU 1500'), findsOneWidget);
      expect(
          find.text('Nothing is cut on the way. The limit is the interface '
              'MTU (1500), it is set by the network, not by L×Box'),
          findsOneWidget);
      expect(p.sent, [kPathMtuSmallProbe, 1500]);
    });

    testWidgets('шестерёнка открывает Upper limit; свой предел уходит в замер',
        (tester) async {
      final p = FakeProber(threshold: 9000, ifaceLimit: 1500);
      await pump(tester, p);
      expect(find.byKey(const ValueKey('path-mtu-limit')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('path-mtu-settings')));
      await tester.pumpAndSettle();
      final field = find.descendant(
          of: find.byKey(const ValueKey('path-mtu-limit')),
          matching: find.byType(TextField));
      expect(field, findsOneWidget);

      await tester.enterText(field, '9001');
      await tester.pumpAndSettle();
      expect(
          tester
              .widget<FilledButton>(find.byKey(const ValueKey('path-mtu-run')))
              .onPressed,
          isNull);

      await tester.enterText(field, '9000');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('path-mtu-run')));
      await tester.pumpAndSettle();
      expect(p.sent, [kPathMtuSmallProbe, 1500, 1501]);
      expect(find.text('Path MTU 1500'), findsOneWidget);
    });

    testWidgets('нет сети', (tester) async {
      await pump(tester, FakeProber(noNetwork: true));
      expect(find.text('No network'), findsOneWidget);
    });
  });

  group('Endpoint в острове Check', () {
    const methods = MethodChannel(PlatformChannels.methods);
    late List<String> links;
    late List<Object?> headers;

    setUp(() {
      links = [];
      headers = [];
      messenger.setMockMethodCallHandler(methods, (call) async {
        switch (call.method) {
          case 'getVpnStatus':
            return 'Started';
          case 'ccGetUrlViaOutbound':
            links.add((call.arguments as Map)['link'] as String);
            headers.add((call.arguments as Map)['headers']);
            return {'status': 200, 'content': 'ok', 'error': ''};
        }
        return null;
      });
    });

    tearDown(() => messenger.setMockMethodCallHandler(methods, null));

    // §774 — список адресов из ассета; читаем до теста, вне fake async.
    setUpAll(DiagnosticTargets.load);

    Future<void> pumpTab(WidgetTester tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: NodeDiagnosticsTab(liveTag: 'X')),
      ));
      await tester.pumpAndSettle();
    }

    Finder field() => find.descendant(
        of: find.byKey(const ValueKey('diag-endpoint')),
        matching: find.byType(TextField));

    ButtonStyleButton runButton(WidgetTester tester) =>
        tester.widget<ButtonStyleButton>(
            find.byKey(const ValueKey('diag-run')));

    testWidgets('выбор из списка подставляет URL', (tester) async {
      await pumpTab(tester);
      expect(find.text(DiagnosticTargets.cached!.urlChecks.first.value), findsOneWidget);
      await tester.tap(find.descendant(
          of: find.byKey(const ValueKey('diag-endpoint')),
          matching: find.byIcon(Icons.arrow_drop_down)));
      await tester.pumpAndSettle();
      await tester.tap(find.text(DiagnosticTargets.cached!.urlChecks[3].label).last);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field()).controller!.text,
          DiagnosticTargets.cached!.urlChecks[3].value);
      await tester.tap(find.byKey(const ValueKey('diag-run')));
      await tester.pumpAndSettle();
      expect(links, [DiagnosticTargets.cached!.urlChecks[3].value]);
    });

    testWidgets('§774 — у готовой записи уходят её заголовки', (tester) async {
      await pumpTab(tester);
      final yandex = DiagnosticTargets.cached!.urlChecks
          .firstWhere((c) => c.value.contains('yandex'));
      await tester.tap(find.descendant(
          of: find.byKey(const ValueKey('diag-endpoint')),
          matching: find.byIcon(Icons.arrow_drop_down)));
      await tester.pumpAndSettle();
      await tester.tap(find.text(yandex.label).last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('diag-run')));
      await tester.pumpAndSettle();
      expect(links, [yandex.value]);
      expect(headers, [
        [
          ['Origin', 'https://yandex.ru'],
        ],
      ]);
    });

    testWidgets('§774 — свой адрес не сбрасывает заголовки, кривая строка — Run неактивен',
        (tester) async {
      await pumpTab(tester);
      final yandex = DiagnosticTargets.cached!.urlChecks
          .firstWhere((c) => c.value.contains('yandex'));
      await tester.tap(find.descendant(
          of: find.byKey(const ValueKey('diag-endpoint')),
          matching: find.byIcon(Icons.arrow_drop_down)));
      await tester.pumpAndSettle();
      await tester.tap(find.text(yandex.label).last);
      await tester.pumpAndSettle();
      expect(find.text('Headers (1)'), findsOneWidget);
      await tester.enterText(field(), 'https://example.com/ip');
      await tester.pump();
      expect(find.text('Headers (1)'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('request-headers-toggle')));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const ValueKey('request-headers')), 'Origin: https://x\nbad');
      await tester.pump();
      expect(find.text('Each header line is Name: value.'), findsOneWidget);
      expect(runButton(tester).onPressed, isNull);
      await tester.enterText(
          find.byKey(const ValueKey('request-headers')), 'Origin: https://x');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('diag-run')));
      await tester.pumpAndSettle();
      expect(links, ['https://example.com/ip']);
      expect(headers, [
        [
          ['Origin', 'https://x'],
        ],
      ]);
    });

    testWidgets('свой URL уходит в прогон', (tester) async {
      await pumpTab(tester);
      await tester.enterText(field(), 'https://example.com/ip');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('diag-run')));
      await tester.pumpAndSettle();
      expect(links, ['https://example.com/ip']);
    });

    testWidgets('невалидный URL блокирует Run', (tester) async {
      await pumpTab(tester);
      await tester.enterText(field(), 'ftp://example.com');
      await tester.pump();
      expect(runButton(tester).onPressed, isNull);
      expect(find.text('Enter an http:// or https:// address'), findsOneWidget);
      await tester.enterText(field(), 'http://example.com');
      await tester.pump();
      expect(runButton(tester).onPressed, isNotNull);
    });
  });

  group('остров только у direct', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('lxbox_725_');
      await Directory('${tempDir.path}/docs').create(recursive: true);
      await Directory('${tempDir.path}/support').create(recursive: true);
      PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
      SettingsStorage.resetCacheForTesting();
      SelectorInfo.I.resetForTesting();
    });

    tearDown(() async {
      SettingsStorage.resetCacheForTesting();
      SelectorInfo.I.resetForTesting();
      try {
        if (tempDir.existsSync()) await tempDir.delete(recursive: true);
      } on FileSystemException {
        // ignore
      }
    });

    Future<void> openDiagnostics(WidgetTester tester, String tag) async {
      // §774 — над островом Path MTU стоит остров STUN: высокий экран, чтобы
      // ленивый ListView построил остров без прокрутки.
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final home = HomeController();
      addTearDown(home.dispose);
      final config = ParsedConfig.parse(jsonEncode({
        'outbounds': [
          {'type': 'direct', 'tag': 'direct-out'},
          {'type': 'vless', 'tag': 'X', 'server': 'x.example',
            'server_port': 443},
        ],
      }));
      await tester.pumpWidget(MaterialApp(
        home: OutboundViewScreen(
          tag: tag,
          kind: 'outbound',
          json: '{}',
          detourCount: 0,
          onCopy: (_) {},
          config: config,
          subController: SubscriptionController(),
          homeController: home,
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Diagnostics'));
      await tester.pumpAndSettle();
    }

    testWidgets('direct — остров есть', (tester) async {
      await openDiagnostics(tester, 'direct-out');
      expect(find.byType(PathMtuIsland), findsOneWidget);
    });

    testWidgets('прокси-узел — острова нет', (tester) async {
      await openDiagnostics(tester, 'X');
      expect(find.text('Check'), findsOneWidget);
      expect(find.byType(PathMtuIsland), findsNothing);
    });
  });
}
