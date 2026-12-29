// Задача 822 — проверка адреса: до «Проверить» пути нет; глубина решает, что
// показать; путь — тот, которым пошло соединение; выключенный VPN виден словами.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/screens/diagnostics/url_check_tab.dart';
import 'package:lxbox/services/diagnostics/connection_test.dart';
import 'package:lxbox/services/diagnostics/url_check_history.dart';
import 'package:lxbox/services/format_utils.dart' show keepUnits;
import 'package:lxbox/vpn/platform_channels.dart';
import 'package:lxbox/widgets/connection_test_stages.dart';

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
  const stages = EventChannel(PlatformChannels.ccConnectionTest);
  late List<Map> tests;
  MockStreamHandlerEventSink? sink;

  Map<String, Object?> way(String set) => {
        'rule_index': 0, 'rule': 'rule_set=$set', 'action': 'route',
        'outbound': 'vpn-1', 'chain': ['vpn-1', 'a'],
        'rule_set': set, 'rule_sets': [set, 'wide'],
        'addresses': ['192.0.2.1'], 'dns_server': 'cf', //
      };

  setUp(() async {
    asked = [];
    tests = [];
    UrlCheckHistory.instance.clear();
    messenger.setMockStreamHandler(
        stages, MockStreamHandler.inline(onListen: (_, s) { sink = s; }));
    core = (_) => way('video');
    messenger.setMockMethodCallHandler(methods, (c) async {
      if (c.method == 'getVpnStatus') return 'Started';
      if (c.method == 'ccStartConnectionTest') {
        tests.add(c.arguments as Map);
        return true;
      }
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
    messenger.setMockStreamHandler(stages, null);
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

  Future<void> pickDepth(WidgetTester t, String name) async {
    await t.tap(find.text('Depth'));
    await t.pumpAndSettle();
    await t.tap(find.text(name).last);
    await t.pumpAndSettle();
  }

  testWidgets('«Маршрут»: путь — после проверки, сайт не открывается; '
      'новый адрес его убирает', (t) async {
    await open(t);
    await pickDepth(t, 'Route');
    await t.enterText(field(), 'a.com');
    await t.pump(const Duration(seconds: 2));
    expect(asked, isEmpty);
    expect(find.text('Where it goes'), findsNothing);
    await t.testTextInput.receiveAction(TextInputAction.go);
    await settle(t);
    expect(asked.single['target'], 'https://a.com/');
    expect(find.text('Where it goes'), findsOneWidget);
    expect(find.text('Through VPN'), findsOneWidget);
    expect(find.textContaining('wide'), findsOneWidget);
    expect(find.byIcon(Icons.expand_more), findsNothing);
    expect(tests, isEmpty);
    expect(UrlCheckHistory.instance.items.single.trace, isNull);
    await t.enterText(field(), 'b.com');
    await settle(t);
    expect(find.text('Where it goes'), findsNothing);
    expect(asked, hasLength(1));
  });

  testWidgets('ответ остановленной проверки не показывается', (t) async {
    final old = Completer<Map<String, Object?>>();
    core = (_) => old.future;
    await open(t);
    await t.enterText(field(), 'old.com');
    await t.testTextInput.receiveAction(TextInputAction.go);
    await settle(t);
    await t.enterText(field(), 'new.com');
    old.complete(way('stale'));
    await settle(t);
    expect(find.textContaining('stale'), findsNothing);
    expect(tests, isEmpty);
  });

  testWidgets('ошибка вызова — её текст; -1 — по умолчанию', (t) async {
    core = (_) => {'error': 'rpc failed'};
    await open(t);
    await pickDepth(t, 'Route');
    await t.enterText(field(), 'a.com');
    await t.testTextInput.receiveAction(TextInputAction.go);
    await settle(t);
    expect(find.text('rpc failed'), findsWidgets);
    core = (_) => {'rule_index': -1, 'rule': 'final', 'action': 'route', 'outbound': 'vpn-1', 'chain': ['vpn-1', 'a']};
    await t.enterText(field(), 'b.com');
    await t.testTextInput.receiveAction(TextInputAction.go);
    await settle(t);
    expect(find.text('No rule matched'), findsOneWidget);
  });

  testWidgets('«Полностью»: в блоке путь соединения, строки «Маршрут» в этапах '
      'нет, разница — в копируемом отчёте', (t) async {
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(400, 1600);
    addTearDown(t.view.reset);
    String? copied;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') {
        copied = (c.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await open(t);
    await t.enterText(field(), 'a.com');
    await t.testTextInput.receiveAction(TextInputAction.go);
    await settle(t);
    expect(tests.single['link'], 'https://a.com/');
    Map stage(int id, String kind, String subject, Map<String, String> attrs) => {
          'event': 'stage', 'id': id, 'kind': kind, 'subject': subject,
          'duration_ms': 5, 'result': 1,
          'attrs': [for (final a in attrs.entries) {'key': a.key, 'value': a.value}], //
        };
    sink!.success([
      stage(1, 'route', 'a.com:443', {'rule': 'final', 'action': 'route', 'outbound': 'direct-out'}),
      stage(2, 'dial', 'direct-out', {}),
      {
        'event': 'result', 'http_status': 200, 'elapsed_ms': 50,
        'findings': [
          {'code': 'partially_reused', 'attrs': [
            {'key': 'count', 'value': '4'}, {'key': 'kinds', 'value': 'dns'},
          ]},
        ],
      }, //
    ]);
    // Поток мока живёт вне подставного времени теста.
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await settle(t);
    expect(find.text('Directly, without VPN'), findsOneWidget);
    expect(find.text('Through VPN'), findsNothing);
    expect(find.text('No rule matched'), findsOneWidget);
    expect(find.text('Route'), findsNothing);
    expect(find.text('Connection'), findsOneWidget);
    expect(find.textContaining('Some steps were reused', findRichText: true),
        findsOneWidget);
    for (final x in ['count=', 'kinds=']) {
      expect(find.textContaining(x, findRichText: true), findsNothing);
    }
    await t.tap(find.text('Directly, without VPN'));
    await settle(t);
    expect(find.textContaining('a.com:443'), findsWidgets);
    await t.tap(find.byIcon(Icons.copy));
    await settle(t);
    expect(copied, contains('route differs: MatchRoute route[0] rule_set=video '
        '-> vpn-1; connection final -> direct-out'));
  });

  for (final (site, rule, title) in [
    ('ads.test', 'route[2] domain_suffix=ads.test', 'Blocked by the rule “ads.test”'),
    ('ads.test:8443', 'route[2] domain_suffix=ads.test', 'Blocked by the rule “ads.test”'),
    ('203.0.113.9', 'route[2]', 'Blocked by a rule'),
  ]) {
    testWidgets('правило блокирует $site: не сбой, этапов после маршрута нет',
        (t) async {
      core = (_) => {'rule_index': 2, 'rule': rule.replaceFirst('route[2] ', ''), 'action': 'reject'};
      await open(t);
      await t.enterText(field(), site);
      await t.testTextInput.receiveAction(TextInputAction.go);
      await settle(t);
      Map stage(int id, String kind, int result, Map<String, String> attrs) => {
            'event': 'stage', 'id': id, 'kind': kind, 'result': result,
            'error': result == 2 ? 'rejected' : '',
            'attrs': [for (final a in attrs.entries) {'key': a.key, 'value': a.value}], //
          };
      sink!.success([
        stage(1, 'app_dns', 1, {'type': 'A', 'answer': 'A 1 203.0.113.9'}),
        stage(2, 'target_tls', 3, {}),
        stage(3, 'route', 2, {'rule': rule, 'action': 'reject'}),
        {
          'event': 'result', 'root_cause': 3, 'elapsed_ms': 5,
          'findings': [
            {'code': 'quic_rejected', 'attrs': [{'key': 'rule', 'value': rule}]},
          ],
        }, //
      ]);
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await settle(t);
      expect(find.text(title), findsWidgets);
      expect(find.textContaining('Failed'), findsNothing);
      expect(find.textContaining('UDP 443', findRichText: true), findsNothing);
      expect(traceToText(UrlCheckHistory.instance.items.single.trace!,
              link: site, depth: ConnectionTestDepth.http),
          contains('quic_rejected'));
      expect(find.text('TLS'), findsNothing);
      expect(find.text('DNS'), findsOneWidget);
      expect(find.textContaining('rejected'), findsNothing);
      expect(UrlCheckHistory.instance.items.single.summary, title);
      await t.tap(find.text('Blocked'));
      await settle(t);
      expect(find.textContaining('rejected'), findsWidgets);
    });
  }

  testWidgets('сбой — этап и причина словами, текст ядра под стрелкой', (t) async {
    await open(t);
    await t.enterText(field(), 'a.com');
    await t.testTextInput.receiveAction(TextInputAction.go);
    await settle(t);
    const raw = 'dial wlan0 (16): dial tcp 127.0.0.1:9: connect: connection refused';
    sink!.success([
      {'event': 'stage', 'id': 1, 'kind': 'dial', 'result': 2, 'error': raw},
      {'event': 'stage', 'id': 2, 'parent': 1, 'kind': 'tcp_connect', 'subject': '127.0.0.1:9', 'result': 2, 'error': raw},
      {'event': 'result', 'root_cause': 2, 'elapsed_ms': 50},
    ]);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await settle(t);
    const title = 'Failed at the step “Connection”: connection refused';
    expect(find.text(title), findsWidgets);
    expect(UrlCheckHistory.instance.items.single.summary, title);
    expect(find.textContaining('wlan0'), findsWidgets);
  });

  testWidgets('раскрытый во время проверки этап не сворачивается, когда он '
      'оказался причиной отказа; свёрнутый остаётся свёрнутым', (t) async {
    await open(t);
    await t.enterText(field(), 'a.com');
    await t.testTextInput.receiveAction(TextInputAction.go);
    await settle(t);
    Future<void> send(List<Map<String, Object?>> events) async {
      sink!.success(events);
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await settle(t);
    }

    Future<void> tapStep() async {
      await t.tap(find.text('Connection'));
      await settle(t);
    }

    const raw = 'connect: connection refused';
    await send([
      {'event': 'stage', 'id': 1, 'kind': 'dial', 'subject': 'a', 'result': 0},
    ]);
    final inStep = find.byType(ConnectionTestStages);
    await tapStep();
    expect(inStep, findsOneWidget);
    await send([
      {'event': 'stage', 'id': 1, 'kind': 'dial', 'result': 2, 'error': raw},
      {'event': 'result', 'root_cause': 1, 'elapsed_ms': 50},
    ]);
    expect(inStep, findsOneWidget);
    await tapStep();
    expect(inStep, findsNothing);
    await send([
      {'event': 'stage', 'id': 2, 'kind': 'dns', 'result': 1},
    ]);
    expect(inStep, findsNothing);
  });

  test('ошибки соединения словами, незнакомая — концом текста', () {
    expect([
      for (final e in [
        'dial tcp 192.0.2.1:443: i/o timeout',
        'context deadline exceeded',
        'connect: network is unreachable',
        'lookup x.com: no such host',
        'rcode NXDOMAIN',
        'x509: certificate has expired',
        'dial wlan0 (16): dial tcp 192.0.2.1:443: something odd',
        'EOF',
        'open connection: endpoint is not ready yet',
        'endpoint did not wake: context deadline exceeded',
      ])
        coreErrorText(e),
    ], [
      'no answer in time', 'no answer in time', 'the network is unavailable',
      'the name was not found', 'the name was not found',
      'the certificate did not pass the check', 'something odd',
      'the connection was closed', 'the server is not ready yet',
      'the server did not wake up', //
    ]);
    expect(keepUnits('Opens · HTTP 200 · 1066 ms'), 'Opens · HTTP 200 · 1066\u00A0ms');
  });

  testWidgets('сайт ответил 403 — отказ, а не «открывается»', (t) async {
    await open(t);
    await t.enterText(field(), 'a.com');
    await t.testTextInput.receiveAction(TextInputAction.go);
    await settle(t);
    sink!.success([
      {'event': 'result', 'http_status': 403, 'elapsed_ms': 50},
    ]);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await settle(t);
    expect(find.textContaining('The site refused: 403'), findsWidgets);
    expect(find.textContaining('Opens'), findsNothing);
    expect(UrlCheckHistory.instance.items.single.outcome, CheckOutcome.warning);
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
    await t.testTextInput.receiveAction(TextInputAction.go);
    await settle(t);
    expect(asked, isEmpty);
    expect(tests, isEmpty);
    expect(find.text('Where it goes'), findsNothing);
    await t.scrollUntilVisible(find.text('Start VPN to run a check'), 100,
        scrollable: find.byType(Scrollable).first);
    expect(t.takeException(), isNull);
  });

  test('причины ядра: известные словами, незнакомая — как есть', () {
    expect(
        coreReasonText(
            'the domain of the connection is unknown; something new'),
        allOf(startsWith('The core learns the name'), endsWith('\nsomething new')));
    expect(coreReasonText('rcode NXDOMAIN'), contains('does not know'));
  });

  test('время этапов: ожидание соединения внутри TLS не считается дважды', () {
    final t = ConnectionTestTrace();
    [
      const TestStage(id: 1, kind: 'app_dns', durationMs: 5),
      const TestStage(id: 2, kind: 'target_tls', startMs: 6, durationMs: 954),
      const TestStage(id: 3, kind: 'dial', startMs: 8, durationMs: 440),
      const TestStage(id: 4, kind: 'first_byte', startMs: 960, durationMs: 70),
    ].forEach(t.applyStage);
    final times = stepTimes(urlCheckSteps(t));
    expect(times, {
      UrlCheckStep.dns: 5,
      UrlCheckStep.connection: 440,
      UrlCheckStep.tls: 514,
      UrlCheckStep.reply: 70,
    });
    final whole = [for (final s in t.stages) s.startMs + s.durationMs]
        .reduce((a, b) => a > b ? a : b);
    expect(times.values.reduce((a, b) => a + b), lessThanOrEqualTo(whole));
  });

  test('отказ QUIC по другому правилу — своя находка', () {
    final t = ConnectionTestTrace()
      ..applyStage(const TestStage(id: 1, kind: 'route', attrs: [
        (key: 'rule', value: 'route[2] domain_suffix=ads.test'),
      ]));
    bool of(String code, String rule) => repeatsBlock(
        TestFinding(code: code, attrs: [(key: 'rule', value: rule)]), t);
    expect([
      of('quic_rejected', 'route[2] domain_suffix=ads.test => reject'),
      of('quic_rejected', 'route[1] network=udp port=443'),
      of('quic_rejected', 'route[1]'),
      of('https_query_rejected', 'route[2] domain_suffix=ads.test'),
    ], [true, false, false, false]);
  });

  test('подробности замечания: известные ключи словами, счётчиков нет', () {
    TestFinding f(String code, List<TestAttr> attrs) =>
        TestFinding(code: code, attrs: attrs);
    List<String> of(TestFinding x) =>
        findingDetails(x, nameOf: (t) => t == 'n1' ? 'Server A' : t);
    expect(of(f('partially_reused', const [
      (key: 'count', value: '4'), (key: 'kinds', value: 'dns,wg_handshake'), //
    ])), isEmpty);
    expect(of(f('dependency_outside_route', const [
      (key: 'node', value: 'n1'), (key: 'dns_server', value: 'cf'),
      (key: 'dependents', value: 'app_dns'), //
    ])), ['Server: Server A', 'DNS server: cf']);
    expect(of(f('https_query_rejected', const [
      (key: 'rule', value: 'dns[0] query_type=HTTPS => reject (HTTPS)'), //
    ])).single, isNot(contains('dns[0]')));
  });

  test('DNS: адрес IPv4 и сервер, который ответил', () {
    final t = ConnectionTestTrace();
    [
      const TestStage(id: 1, kind: 'app_dns', attrs: [
        (key: 'type', value: 'AAAA'),
        (key: 'answer', value: 'AAAA 60 2001:db8::1'),
      ]),
      const TestStage(id: 2, kind: 'app_dns', attrs: [
        (key: 'type', value: 'A'),
        (key: 'answer', value: 'CNAME 60 a.example.'),
        (key: 'answer', value: 'a.example. A 60 192.0.2.1'),
        (key: 'source', value: 'cache'),
      ]),
      const TestStage(id: 3, parent: 2, kind: 'dns', subject: 'cf'),
    ].forEach(t.applyStage);
    expect(dnsStepAnswer(t), '192.0.2.1 · cf · from cache');
    expect(dnsStepAnswer(ConnectionTestTrace()), isNull);
  });

  test('DNS дал адрес — этап прошёл, хотя запрос HTTPS или AAAA не удался', () {
    TestStage q(int id, String type, {String? answer}) => TestStage(
        id: id, kind: 'app_dns',
        result: answer == null ? StageResult.failed : StageResult.ok,
        attrs: [
          (key: 'type', value: type),
          if (answer != null) (key: 'answer', value: answer),
        ]);
    StageResult dns(List<TestStage> stages) {
      final t = ConnectionTestTrace();
      stages.forEach(t.applyStage);
      t.applyStage(const TestStage(id: 9, kind: 'dial', result: StageResult.failed));
      t.result = const TestResult(rootCause: 9);
      return stepResult(t, urlCheckSteps(t)[UrlCheckStep.dns]!);
    }

    final a = q(1, 'A', answer: 'A 60 192.0.2.1');
    expect(dns([a, q(2, 'HTTPS'), q(3, 'AAAA')]), StageResult.ok);
    expect(dns([q(1, 'A'), q(3, 'AAAA', answer: 'AAAA 60 2001:db8::1')]),
        StageResult.ok);
    expect(dns([q(1, 'A'), q(2, 'HTTPS'), q(3, 'AAAA')]), StageResult.failed);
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
    expect(stepTimes(steps).values, [0, 20, 300, 90, 60]);
  });
}
