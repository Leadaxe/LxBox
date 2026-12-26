// Задача 822 — проверка адреса: путь считается после паузы, новый расчёт
// отменяет прежний, ошибка ядра и выключенный VPN видны словами.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/screens/diagnostics/url_check_tab.dart';
import 'package:lxbox/services/diagnostics/connection_test.dart';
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
  late List<Map> asked;
  late FutureOr<Map<String, Object?>> Function(Map args) core;

  Map<String, Object?> way(String set) => {
        'rule_index': 0, 'rule': 'rule_set=$set', 'action': 'route',
        'outbound': 'vpn-1', 'chain': ['vpn-1', 'a'],
        'rule_set': set, 'rule_sets': [set, 'wide'],
        'addresses': ['192.0.2.1'], 'dns_server': 'cf', //
      };

  setUp(() async {
    asked = [];
    core = (_) => way('video');
    messenger.setMockMethodCallHandler(methods, (c) async {
      if (c.method == 'getVpnStatus') return 'Started';
      if (c.method != 'ccMatchRoute') return null;
      asked.add(c.arguments as Map);
      return core(c.arguments as Map);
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

  Future<void> open(WidgetTester t, {double scale = 1}) async {
    await t.runAsync(setUpTempStorage);
    await t.pumpWidget(MaterialApp(
      home: MediaQuery.withClampedTextScaling(
        minScaleFactor: scale,
        maxScaleFactor: scale,
        child: Scaffold(body: UrlCheckTab(homeController: home)),
      ),
    ));
    await t.pump();
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 10));
    }
  }

  Finder field() => find.byType(TextField).first;

  testWidgets('пауза: одна проверка на последний адрес; Enter — без паузы',
      (t) async {
    await open(t);
    await t.enterText(field(), 'a.com');
    await t.pump(const Duration(milliseconds: 500));
    await t.enterText(field(), 'b.com');
    await t.pump(const Duration(milliseconds: 500));
    expect(asked, isEmpty);
    await t.pump(kRoutePause);
    await settle(t);
    expect([for (final a in asked) a['target']], ['https://b.com/']);
    expect(find.text('Through VPN'), findsOneWidget);
    expect(find.textContaining('wide'), findsOneWidget);
    await t.enterText(field(), 'c.com');
    await t.testTextInput.receiveAction(TextInputAction.go);
    await settle(t);
    expect(asked.last['target'], 'https://c.com/');
    expect(asked, hasLength(2));
  });

  testWidgets('ответ прежнего расчёта не показывается', (t) async {
    final old = Completer<Map<String, Object?>>();
    core = (a) => '${a['target']}'.contains('old') ? old.future : way('fresh');
    await open(t);
    await t.enterText(field(), 'old.com');
    await t.testTextInput.receiveAction(TextInputAction.go);
    await settle(t);
    await t.enterText(field(), 'new.com');
    await t.testTextInput.receiveAction(TextInputAction.go);
    await settle(t);
    old.complete(way('stale'));
    await settle(t);
    expect(find.text('fresh'), findsWidgets);
    expect(find.textContaining('stale'), findsNothing);
  });

  testWidgets('ошибка вызова — её текст; -1 — по умолчанию', (t) async {
    core = (_) => {'error': 'rpc failed'};
    await open(t);
    await t.enterText(field(), 'a.com');
    await t.testTextInput.receiveAction(TextInputAction.go);
    await settle(t);
    expect(find.text('rpc failed'), findsOneWidget);
    core = (_) => {'rule_index': -1, 'rule': 'final', 'action': 'route', 'outbound': 'vpn-1', 'chain': ['vpn-1', 'a']};
    await t.enterText(field(), 'b.com');
    await t.testTextInput.receiveAction(TextInputAction.go);
    await settle(t);
    expect(find.text('No rule matched'), findsOneWidget);
  });

  testWidgets('VPN выключен: ядро не спрашивается; 320 точек, шрифт 1.6',
      (t) async {
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(320, 640);
    addTearDown(t.view.reset);
    home.debugSeedNodeState(group: 'vpn-1', activeNode: 'a', tunnelUp: false);
    await open(t, scale: 1.6);
    await t.enterText(field(), 'a.com');
    await t.pump(kRoutePause);
    await settle(t);
    expect(asked, isEmpty);
    expect(find.text('Start VPN to see where it goes'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  test('причины ядра: известные словами, незнакомая — как есть', () {
    expect(
        coreReasonText(
            'the domain of the connection is unknown; something new'),
        allOf(startsWith('The core learns the name'), endsWith('\nsomething new')));
    expect(coreReasonText('rcode NXDOMAIN'), contains('does not know'));
  });

  test('этап с упавшей стадией не зелёный, даже если причина в другом', () {
    ConnectionTestTrace trace(StageResult dns, StageResult dial, TestResult r) {
      final t = ConnectionTestTrace();
      [
        TestStage(id: 1, kind: 'app_dns', durationMs: 5, result: dns),
        TestStage(id: 2, kind: 'dial', durationMs: 19, result: dial),
        const TestStage(id: 3, kind: 'target_tls', durationMs: 24, result: StageResult.skipped),
      ].forEach(t.applyStage);
      return t..result = r;
    }

    List<StageResult> of(ConnectionTestTrace t) =>
        [for (final p in urlCheckSteps(t).values) stepResult(t, p)];
    const ok = StageResult.ok, bad = StageResult.failed;
    expect(of(trace(bad, bad, const TestResult(rootCause: 1))),
        [bad, bad, StageResult.skipped]);
    expect(of(trace(ok, bad, const TestResult(rootCause: 2))),
        [ok, bad, StageResult.skipped]);
    // Сайт открылся: неудачный запрос по дороге — не отказ.
    expect(of(trace(bad, ok, const TestResult(httpStatus: 200))).take(2), [ok, ok]);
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
