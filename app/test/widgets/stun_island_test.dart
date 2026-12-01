import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/diagnostics/diagnostic_check.dart';
import 'package:lxbox/services/diagnostics/stun_test.dart';
import 'package:lxbox/vpn/platform_channels.dart';
import 'package:lxbox/widgets/node_diagnostics_tab.dart';

/// §774 — остров STUN [UDP] во вкладке Diagnostics узла.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const methods = MethodChannel(PlatformChannels.methods);
  const progress = EventChannel(PlatformChannels.ccStunTest);

  late List<Map<dynamic, dynamic>> calls;
  late Map<String, Object> reply;

  setUpAll(DiagnosticTargets.load);

  setUp(() {
    calls = [];
    reply = {
      'external_addr': '203.0.113.7:41822',
      'latency_ms': 84,
      'nat_mapping': 2,
      'nat_filtering': 3,
      'nat_type_supported': true,
    };
    messenger.setMockMethodCallHandler(methods, (call) async {
      switch (call.method) {
        case 'getVpnStatus':
          return 'Started';
        case 'ccStunTest':
          calls.add(call.arguments as Map);
          return reply;
      }
      return null;
    });
    messenger.setMockStreamHandler(
        progress, MockStreamHandler.inline(onListen: (_, _) {}));
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(methods, null);
    messenger.setMockStreamHandler(progress, null);
  });

  Future<void> pumpTab(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: NodeDiagnosticsTab(liveTag: 'X')),
    ));
    await tester.pumpAndSettle();
  }

  Finder field() => find.descendant(
      of: find.byKey(const ValueKey('stun-server')),
      matching: find.byType(TextField));

  ButtonStyleButton runButton(WidgetTester tester) =>
      tester.widget<ButtonStyleButton>(find.byKey(const ValueKey('stun-run')));

  testWidgets('проверка через узел: адрес, NAT, вердикт, недавний адрес',
      (tester) async {
    await pumpTab(tester);
    expect(find.text('STUN [UDP]'), findsOneWidget);
    expect(tester.widget<TextField>(field()).controller!.text, kDefaultStunServer);

    await tester.tap(find.byKey(const ValueKey('stun-run')));
    await tester.pumpAndSettle();

    expect(calls.single['tag'], 'X');
    expect(calls.single['server'], kDefaultStunServer);
    expect(find.text('203.0.113.7:41822'), findsOneWidget);
    expect(find.text('84 ms'), findsOneWidget);
    expect(find.text('endpoint-independent'), findsOneWidget);
    expect(find.text('address and port dependent'), findsOneWidget);
    expect(find.text('Restricted NAT: calls and games usually work.'),
        findsOneWidget);
    expect(StunRecentServers.instance.items.first, kDefaultStunServer);
  });

  testWidgets('готовый сервер из списка подставляет адрес', (tester) async {
    await pumpTab(tester);
    final yandex = DiagnosticTargets.cached!.stunServers.last;
    await tester.tap(find.descendant(
        of: find.byKey(const ValueKey('stun-server')),
        matching: find.byIcon(Icons.arrow_drop_down)));
    await tester.pumpAndSettle();
    await tester.tap(find.text(yandex.label).last);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field()).controller!.text, yandex.value);
  });

  testWidgets('кривой адрес — подсказка, Run неактивен', (tester) async {
    await pumpTab(tester);
    await tester.enterText(field(), 'abc');
    await tester.pump();
    expect(find.text('Enter host:port'), findsOneWidget);
    expect(runButton(tester).onPressed, isNull);
  });

  testWidgets('NAT не определён — одна строка вместо двух', (tester) async {
    reply = {
      'external_addr': '203.0.113.7:1',
      'latency_ms': 10,
      'nat_type_supported': false,
    };
    await pumpTab(tester);
    await tester.tap(find.byKey(const ValueKey('stun-run')));
    await tester.pumpAndSettle();
    expect(
        find.text(
            'NAT type was not determined: the server or the path does not support it.'),
        findsOneWidget);
    expect(find.text('NAT mapping'), findsNothing);
  });

  testWidgets('§774 — бюджет вышел после mapping: адрес, mapping, фильтрация не определена, вывод по mapping',
      (tester) async {
    reply = {
      'external_addr': '203.0.113.7:1',
      'latency_ms': 812,
      'nat_mapping': 2,
      'nat_filtering': 0,
      'nat_type_supported': true,
      'partial': true,
    };
    await pumpTab(tester);
    await tester.tap(find.byKey(const ValueKey('stun-run')));
    await tester.pumpAndSettle();
    expect(find.text('203.0.113.7:1'), findsOneWidget);
    expect(find.text('endpoint-independent'), findsOneWidget);
    expect(find.text(
        'no reply to the filtering test — treated as address and port dependent'), findsOneWidget);
    expect(find.text('Restricted NAT: calls and games usually work.'),
        findsOneWidget);
    expect(find.byKey(const ValueKey('stun-error')), findsNothing);
  });

  testWidgets('§774 — бюджет вышел до mapping: тип не определён',
      (tester) async {
    reply = {
      'external_addr': '203.0.113.7:1',
      'latency_ms': 812,
      'nat_type_supported': true,
      'partial': true,
    };
    await pumpTab(tester);
    await tester.tap(find.byKey(const ValueKey('stun-run')));
    await tester.pumpAndSettle();
    expect(find.text('NAT type was not determined.'), findsOneWidget);
    expect(find.text('NAT mapping'), findsNothing);
  });

  testWidgets('§774 — ни одного ответа: своя строка вместо timeout',
      (tester) async {
    reply = {'error': 'timeout', 'timeout': true};
    await pumpTab(tester);
    await tester.tap(find.byKey(const ValueKey('stun-run')));
    await tester.pumpAndSettle();
    expect(find.text('No answer from the STUN server.'), findsOneWidget);
  });

  testWidgets('§774 — ядро lx.43 само отдаёт таймаут binding: своя строка, не сырой текст',
      (tester) async {
    reply = {
      'error': 'binding request: read STUN response: read udp 172.16.0.2:55001: i/o timeout',
    };
    await pumpTab(tester);
    await tester.tap(find.byKey(const ValueKey('stun-run')));
    await tester.pumpAndSettle();
    expect(find.text('No answer from the STUN server.'), findsOneWidget);
    expect(find.textContaining('i/o timeout'), findsNothing);
  });

  testWidgets('ошибка ядра — текстом, кнопка снова активна', (tester) async {
    reply = {'error': 'stun: read: i/o timeout'};
    await pumpTab(tester);
    await tester.tap(find.byKey(const ValueKey('stun-run')));
    await tester.pumpAndSettle();
    expect(find.text('stun: read: i/o timeout'), findsOneWidget);
    expect(runButton(tester).onPressed, isNotNull);
  });
}
