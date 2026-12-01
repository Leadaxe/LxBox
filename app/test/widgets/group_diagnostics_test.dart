import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/diagnostics/diagnostic_check.dart';
import 'package:lxbox/vpn/platform_channels.dart';
import 'package:lxbox/widgets/node_diagnostics_tab.dart';

/// §779 — диагностика у группы: Check тестом соединения через тег группы с
/// узлом из стадии group; STUN — выбор на старте; без VPN — текст про группу.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const methods = MethodChannel(PlatformChannels.methods);
  const stun = EventChannel(PlatformChannels.ccStunTest);

  late String vpn;
  late List<String> calls;
  late Map<String, Object?> lastConnTest;

  setUpAll(DiagnosticTargets.load);

  setUp(() {
    vpn = 'Started';
    calls = [];
    lastConnTest = {};
    messenger.setMockMethodCallHandler(methods, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'getVpnStatus':
          return vpn;
        case 'ccGetGroups':
          return [
            {'tag': 'auto', 'type': 'urltest', 'selected': 'DE', 'items': []},
          ];
        case 'ccConnectionTestOnce':
          lastConnTest = Map<String, Object?>.from(call.arguments as Map);
          return {
            'stages': [
              {
                'event': 'stage', 'id': 2, 'parent': 0, 'kind': 'group',
                'subject': 'auto', 'result': 1,
                'attrs': [
                  {'key': 'selected', 'value': 'FR'},
                  {'key': 'fallback_for', 'value': 'DE'},
                ],
              },
            ],
            'result': {
              'event': 'result', 'error': '', 'root_cause': 0,
              'http_status': 200, 'content_type': 'text/plain',
              'body': Uint8List.fromList('ip=203.0.113.7'.codeUnits),
              'body_bytes': 14, 'elapsed_ms': 40, 'headers': [],
            },
          };
        case 'ccStunTest':
          return {
            'external_addr': '203.0.113.7:1', 'latency_ms': 10,
            'nat_type_supported': false,
          };
      }
      return null;
    });
    messenger.setMockStreamHandler(
        stun, MockStreamHandler.inline(onListen: (_, _) {}));
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(methods, null);
    messenger.setMockStreamHandler(stun, null);
  });

  Future<void> pump(WidgetTester tester, {bool isGroup = false}) async {
    tester.view.physicalSize = const Size(800, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: NodeDiagnosticsTab(liveTag: 'auto', isGroup: isGroup)),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('Check у группы: тест соединения через тег группы и узел из стадии',
      (tester) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('diag-run')));
    await tester.pumpAndSettle();
    expect(calls, contains('ccConnectionTestOnce'));
    expect(calls, isNot(contains('ccGetUrlViaOutbound')));
    expect(lastConnTest['tag'], 'auto');
    expect(find.text('Through this group in the running core'), findsOneWidget);
    expect(find.text('Went through FR after DE failed'), findsOneWidget);
    expect(find.textContaining('ip=203.0.113.7'), findsWidgets);
  });

  testWidgets('STUN у группы: выбор на старте', (tester) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('stun-run')));
    await tester.pumpAndSettle();
    expect(find.text('Group selection at start: DE'), findsOneWidget);
    expect(find.text('Through this group in the running core'), findsOneWidget);
  });

  testWidgets('VPN выключен — текст про группу', (tester) async {
    vpn = 'Stopped';
    await pump(tester, isGroup: true);
    await tester.tap(find.byKey(const ValueKey('diag-run')));
    await tester.pumpAndSettle();
    expect(
        find.text(
            'Start the VPN to check this group — it goes through the node the group has selected.'),
        findsOneWidget);
  });
}
