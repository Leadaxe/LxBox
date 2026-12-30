import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/screens/warp_wizard/warp_auto_tab.dart';
import 'package:lxbox/services/l10n/locale_controller.dart';
import 'package:lxbox/services/probe/probe_trace.dart';
import 'package:lxbox/services/warp/masque_account.dart';
import 'package:lxbox/services/warp/quick_start.dart';
import 'package:lxbox/services/warp/scan/scan_pool.dart';
import 'package:lxbox/services/warp/warp_account.dart';
import 'package:lxbox/services/warp/warp_reg_diagnostics.dart';

/// Both registrations fail; nothing else is reached. [attempt] — the stage
/// diagnosis the failure carries (the real client puts its lines into the
/// error text as well).
class _FailingHost implements WarpQuickStartHost {
  _FailingHost([this.attempt]);
  final WarpRegAttempt? attempt;

  QuickRegistration<T> _failed<T>() => attempt == null
      ? const QuickRegistration.failed('no answer')
      : QuickRegistration.failed(
          'network error: ${attempt!.userLines().join('; ')}',
          diagnostics: attempt);

  @override
  Future<bool> vpnRunning() async => false;
  @override
  Future<bool> otherVpnOnNetwork() async => false;
  @override
  Future<ScanPool?> loadPool() async => null;
  @override
  Future<bool> allowV6() async => false;
  @override
  Future<WarpAccount?> cachedWarp() async => null;
  @override
  Future<MasqueAccount?> cachedMasque() async => null;
  @override
  Future<QuickRegistration<WarpAccount>> registerWarp() async => _failed();
  @override
  Future<QuickRegistration<MasqueAccount>> registerMasque() async =>
      _failed();
  @override
  Future<QuickProbeReply> probe(List<NodeSpec> nodes) =>
      throw UnimplementedError();
  @override
  Future<ProbeTraceReply> trace(List<ProbeTraceNode> nodes, List<int> t) =>
      throw UnimplementedError();
  @override
  bool hasFolder(String id) => true;
  @override
  Future<QuickAddResult> addNodes(List<QuickKeptNode> nodes,
          {String? folderId}) =>
      throw UnimplementedError();
}

final _cloud = find.byWidgetPredicate((w) =>
    w is Image &&
    w.image is AssetImage &&
    (w.image as AssetImage).assetName == 'assets/icons/cloudflare.png');

void main() {
  testWidgets('Auto tab: idle offers Get WARP; failed registrations end '
      'with the outcome, one Try again and OK', (tester) async {
    final quick = WarpQuickStart(_FailingHost());
    QuickTransport? retried;
    var retryCalls = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: WarpAutoTab(
          quick: quick,
          onStart: () => quick.run(),
          onRetry: (t) {
            retryCalls++;
            retried = t;
          },
          onOk: () {},
        ),
      ),
    ));

    expect(find.text('Get WARP'), findsOneWidget);
    expect(find.text('Registering WireGuard account'), findsNothing);
    expect(_cloud, findsOneWidget);
    expect(find.text('Cloudflare WARP'), findsOneWidget);
    expect(find.byType(WarpTermsLine), findsOneWidget);

    await tester.tap(find.text('Get WARP'));
    await tester.pumpAndSettle();

    expect(find.text('Registering WireGuard account'), findsOneWidget);
    // Steps and outcome take the header's place; the terms line stays.
    expect(_cloud, findsNothing);
    expect(find.text('Cloudflare WARP'), findsNothing);
    expect(find.byType(WarpTermsLine), findsOneWidget);
    expect(find.text('Registering MASQUE account'), findsOneWidget);
    expect(find.text("Not ready: couldn't register with Cloudflare"),
        findsOneWidget);
    expect(find.text('no answer'), findsNWidgets(2));
    expect(find.text('Try again'), findsOneWidget);
    expect(find.text('OK'), findsOneWidget);
    expect(find.text('Connect'), findsNothing);

    await tester.tap(find.text('Try again'));
    expect(retryCalls, 1);
    expect(retried, isNull);
  });

  testWidgets('a failed registration shows each host once, no summary line',
      (tester) async {
    WarpHostAttempt host(String name) => WarpHostAttempt(name, WarpRegMode.plain)
      ..add(WarpRegStage.tcp, 3, 'Connection refused');
    final attempt = WarpRegAttempt()
      ..attempts.addAll(
          [host('api.devices.cloudflare.com'), host('api.cloudflareclient.com')]);
    final quick = WarpQuickStart(_FailingHost(attempt));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: WarpAutoTab(
          quick: quick,
          onStart: () => quick.run(),
          onRetry: (_) {},
          onOk: () {},
        ),
      ),
    ));
    await tester.tap(find.text('Get WARP'));
    await tester.pumpAndSettle();

    for (final l in attempt.userLines()) {
      // One line per host under each of the two failed steps.
      expect(find.text(l), findsNWidgets(2));
    }
    expect(find.textContaining('network error'), findsNothing);
    expect(quick.state.steps[QuickStepId.registerOf(QuickTransport.awg)]!.error,
        isEmpty);
  });

  for (final (lang, answered, none) in [
    (
      'en',
      'AWG: #3 answered (396 ms), #1 silent, #2 failed',
      'MASQUE: none of 15 answered'
    ),
    (
      'ru',
      'AWG: #3 ответил (396 мс), #1 — без ответа, #2 — с ошибкой',
      'MASQUE: ни один из 15 не ответил'
    ),
    ('zh', 'AWG: #3 已响应（396 毫秒）, #1 无响应, #2 失败', 'MASQUE: 15 个均无响应'),
  ]) {
    testWidgets('the lines of the test are translated: $lang', (tester) async {
      // Pictures: LXBOX_SHOTS=<folder> ROBOTO=<folder with the fonts>.
      final shots = Platform.environment['LXBOX_SHOTS'];
      await tester.runAsync(() async {
        await LocaleController.I.bootstrap(lang);
        if (shots == null) return;
        for (final (family, file) in [
          ('Roboto', 'Roboto-Regular.ttf'),
          ('MaterialIcons', 'MaterialIcons-Regular.otf'),
        ]) {
          final b =
              File('${Platform.environment['ROBOTO']}/$file').readAsBytesSync();
          await (FontLoader(family)
                ..addFont(Future.value(ByteData.sublistView(b))))
              .load();
        }
      });
      addTearDown(LocaleController.I.resetForTesting);
      final quick = _ShownRun();
      tester.view.physicalSize = const Size(1080, 1800);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final boundary = GlobalKey();
      await tester.pumpWidget(RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            body: WarpAutoTab(
              quick: quick,
              onStart: () {},
              onRetry: (_) {},
              onOk: () {},
            ),
          ),
        ),
      ));
      await tester.pump();
      expect(find.text(answered), findsOneWidget);
      expect(find.text(none), findsOneWidget);
      // The log and the Debug API stay in English.
      expect(quick.state.transports[QuickTransport.awg]!.summary,
          'AWG: #3 answered (396 ms), #1 silent, #2 failed');

      if (shots == null) return;
      await tester.runAsync(() async {
        final img = await (boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary)
            .toImage(pixelRatio: 3);
        final png = await img.toByteData(format: ui.ImageByteFormat.png);
        File('$shots/auto-lines-$lang.png')
            .writeAsBytesSync(png!.buffer.asUint8List());
      });
    });
  }
}

/// A finished run: AWG kept its third candidate, MASQUE found none.
class _ShownRun extends WarpQuickStart {
  _ShownRun() : super(_FailingHost());

  static QuickCandidateSpec _spec(QuickTransport t, int i) =>
      QuickCandidateSpec(
          index: i, transport: t, host: '192.0.2.$i', port: 443, domain: 'd');

  @override
  QuickStartState get state => QuickStartState(
        steps: {
          for (final id in QuickStepId.values)
            id: QuickStep(id, state: QuickStepState.done)
        },
        outcome: QuickOutcomeKind.partlyReady,
        transports: {
          QuickTransport.awg: QuickTransportState(
            QuickTransport.awg,
            registered: true,
            keptIndex: 3,
            keptTag: 'WARP WireGuard',
            results: [
              QuickCandidateResult(
                  _spec(QuickTransport.awg, 1), QuickVerdict.silent),
              QuickCandidateResult(
                  _spec(QuickTransport.awg, 2), QuickVerdict.error),
              QuickCandidateResult(
                  _spec(QuickTransport.awg, 3), QuickVerdict.answered,
                  delayMs: 396),
            ],
          ),
          QuickTransport.masque: QuickTransportState(
            QuickTransport.masque,
            registered: true,
            results: [
              for (var i = 1; i <= 15; i++)
                QuickCandidateResult(
                    _spec(QuickTransport.masque, i), QuickVerdict.silent),
            ],
          ),
        },
      );
}
