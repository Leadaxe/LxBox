// Задача 822 — экраны инструментов: открываются все, узкий экран и крупный шрифт не ломают вид.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/screens/diagnostics/diagnostics_screen.dart';
import 'package:lxbox/screens/diagnostics/time_tool.dart';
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

  setUp(() async {
    await setUpTempStorage();
    messenger.setMockMethodCallHandler(methods, (c) async {
      return c.method == 'getVpnStatus' ? 'Started' : null;
    });
    home = HomeController()
      ..debugSeedNodeState(group: 'vpn-1', activeNode: 'a', groups: ['vpn-1'])
      ..debugSetConfigRaw('{"outbounds":['
          '{"type":"selector","tag":"vpn-1","outbounds":["a"]},'
          '{"type":"vless","tag":"a"}]}');
  });
  tearDown(() {
    home.dispose();
    messenger.setMockMethodCallHandler(methods, null);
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

  testWidgets('остановленный обход: сколько проверено, строки без ответа нет',
      (t) async {
    final hang = Completer<Object?>();
    messenger.setMockMethodCallHandler(methods, (c) async => switch (c.method) {
          'getVpnStatus' => 'Started',
          'ccConnectionTestOnce' => await hang.future,
          _ => null,
        });
    await t.pumpWidget(app(
        DiagnosticsScreen(homeController: home, tool: DiagnosticsTool.exits)));
    await t.enterText(find.byType(TextField).first, 'a.com');
    await t.testTextInput.receiveAction(TextInputAction.go);
    await t.pump(const Duration(milliseconds: 50));
    expect(find.text('Directly, without a server'), findsOneWidget);
    await t.tap(find.text('Stop the check'));
    await t.pump(const Duration(milliseconds: 50));
    expect(find.text('Stopped, checked 0 of 1'), findsOneWidget);
    expect(find.text('Directly, without a server'), findsNothing);
    hang.complete(null);
    await t.pump(const Duration(seconds: 11));
  });
}
