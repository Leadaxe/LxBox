import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/screens/warp_wizard/warp_auto_tab.dart';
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
}
