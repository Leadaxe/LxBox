// Задача 822 — экраны инструментов: открываются все, путь считается после паузы
// и новый расчёт отменяет прежний, узкий экран и крупный шрифт не ломают вид.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/screens/diagnostics/diagnostics_screen.dart';
import 'package:lxbox/screens/diagnostics/time_tool.dart';
import 'package:lxbox/screens/diagnostics/url_check_tab.dart';
import 'package:lxbox/services/diagnostics/connection_test.dart';
import 'package:lxbox/services/diagnostics/exact_time.dart';
import 'package:lxbox/vpn/platform_channels.dart';

import '../parser/engine_test_setup.dart';
import '../services/assistant/assistant_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadEngineSections);
  const methods = MethodChannel(PlatformChannels.methods);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late HomeController home;
  late List<Map> started;

  setUp(() async {
    await setUpTempStorage();
    started = [];
    messenger.setMockMethodCallHandler(methods, (c) async {
      if (c.method == 'ccStartConnectionTest') started.add(c.arguments as Map);
      return switch (c.method) {
        'getVpnStatus' => 'Started',
        'ccStartConnectionTest' => true,
        _ => null,
      };
    });
    messenger.setMockMethodCallHandler(
        const MethodChannel(PlatformChannels.ccConnectionTest), (_) async => null);
    home = HomeController()
      ..debugSeedNodeState(group: 'vpn-1', activeNode: 'a', groups: ['vpn-1'])
      ..debugSetConfigRaw('{"outbounds":['
          '{"type":"selector","tag":"vpn-1","outbounds":["a"]},'
          '{"type":"vless","tag":"a"}]}');
  });
  tearDown(() {
    home.dispose();
    messenger.setMockMethodCallHandler(methods, null);
    messenger.setMockMethodCallHandler(
        const MethodChannel(PlatformChannels.ccConnectionTest), null);
  });

  Widget app(Widget child, {double scale = 1}) => MaterialApp(
        home: MediaQuery.withClampedTextScaling(
            minScaleFactor: scale, maxScaleFactor: scale, child: child),
      );

  testWidgets('список и новые экраны на 320 точках с крупным шрифтом', (t) async {
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(320, 640);
    addTearDown(t.view.reset);
    for (final tool in [
      null,
      DiagnosticsTool.urlCheck,
      DiagnosticsTool.exits,
      DiagnosticsTool.ruleSets,
      DiagnosticsTool.dns,
      DiagnosticsTool.wireguardKeys,
      DiagnosticsTool.uuid,
    ]) {
      await t.pumpWidget(app(
          DiagnosticsScreen(
              key: ValueKey(tool), homeController: home, tool: tool),
          scale: 1.6));
      await t.pump(const Duration(milliseconds: 50));
      expect(t.takeException(), isNull, reason: '$tool');
    }
    await t.pumpWidget(app(
        Scaffold(
            body: TimeTool(
                check: () async => ExactTimeResult(
                    deviceTime: DateTime.utc(2026, 12, 26),
                    offset: const Duration(seconds: -42),
                    source: ExactTimeSource.ntp,
                    server: 'time.x'))),
        scale: 1.6));
    await t.pump();
    await t.pump();
    expect(t.takeException(), isNull);
    expect(find.text('The clock is wrong'), findsOneWidget);
    expect(find.text('behind by 42 s'), findsOneWidget);
  });

  testWidgets('путь: одна проверка после паузы, новая правка отменяет прежнюю',
      (t) async {
    await t.pumpWidget(app(Scaffold(body: UrlCheckTab(homeController: home))));
    final field = find.byType(TextField).first;
    await t.enterText(field, 'a.com');
    await t.pump(const Duration(milliseconds: 500));
    await t.enterText(field, 'b.com');
    await t.pump(const Duration(milliseconds: 500));
    expect(started, isEmpty);
    await t.pump(kRoutePause);
    await t.pump();
    expect([for (final a in started) (a['link'], a['depth'])],
        [('https://b.com/', ConnectionTestDepth.route.wire)]);
    // Enter — без паузы.
    await t.enterText(field, 'c.com');
    await t.testTextInput.receiveAction(TextInputAction.go);
    await t.pump();
    await t.pump();
    expect(started.last['link'], 'https://c.com/');
    expect(started, hasLength(2));
    // Ответа ядра в тесте нет: дождаться срока, чтобы не осталось таймеров.
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 30));
  });

  test('этапы: стадия идёт за корневым предком', () {
    TestStage s(int id, String kind, {int parent = 0, int at = 0, int ms = 0}) =>
        TestStage(id: id, kind: kind, parent: parent, startMs: at, durationMs: ms, result: StageResult.ok);
    final t = ConnectionTestTrace();
    [
      s(1, 'app_dns', ms: 20),
      s(2, 'dns', parent: 1, at: 1, ms: 19),
      s(3, 'route', at: 21),
      s(4, 'dial', at: 21, ms: 300),
      s(5, 'dns', parent: 4, at: 22, ms: 10),
      s(6, 'target_tls', at: 321, ms: 90),
      s(7, 'http', at: 411, ms: 60),
    ].forEach(t.applyStage);
    final steps = urlCheckSteps(t);
    expect(steps.keys, UrlCheckStep.values);
    expect([for (final x in steps[UrlCheckStep.connection]!.stages) x.id], [4, 5]);
    expect([for (final p in steps.values) stepMs(p)], [0, 20, 300, 90, 60]);
  });
}
