import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/screens/warp_wizard/warp_auto_tab.dart';
import 'package:lxbox/services/warp/masque_account.dart';
import 'package:lxbox/services/warp/quick_start.dart';
import 'package:lxbox/services/warp/scan/scan_pool.dart';
import 'package:lxbox/services/warp/warp_account.dart';

/// Both registrations fail; nothing else is reached.
class _FailingHost implements WarpQuickStartHost {
  @override
  Future<bool> vpnRunning() async => false;
  @override
  Future<ScanPool?> loadPool() async => null;
  @override
  Future<bool> allowV6() async => false;
  @override
  Future<WarpAccount?> cachedWarp() async => null;
  @override
  Future<MasqueAccount?> cachedMasque() async => null;
  @override
  Future<QuickRegistration<WarpAccount>> registerWarp() async =>
      const QuickRegistration.failed('no answer');
  @override
  Future<QuickRegistration<MasqueAccount>> registerMasque() async =>
      const QuickRegistration.failed('no answer');
  @override
  Future<QuickProbeReply> probe(List<NodeSpec> nodes) =>
      throw UnimplementedError();
  @override
  Future<QuickAddResult> addNodes(List<QuickKeptNode> nodes,
          {String? folderId}) =>
      throw UnimplementedError();
}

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

    await tester.tap(find.text('Get WARP'));
    await tester.pumpAndSettle();

    expect(find.text('Registering WireGuard account'), findsOneWidget);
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
}
