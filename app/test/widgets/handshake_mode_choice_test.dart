import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lxbox/services/builder/handshake_detour.dart';
import 'package:lxbox/services/l10n/locale_controller.dart';
import 'package:lxbox/vpn/cc_channel.dart';
import 'package:lxbox/widgets/handshake_detour_section.dart';
import 'package:lxbox/widgets/masque_tunnel_section.dart';

void main() {
  for (final lang in ['en', 'ru', 'zh']) {
    // Pictures: LXBOX_SHOTS=<folder> ROBOTO=<folder with the fonts>.
    final shots = Platform.environment['LXBOX_SHOTS'];
    final boundary = GlobalKey();

    Future<void> show(WidgetTester tester, Widget child, double height) async {
      await tester.runAsync(() async {
        await initializeDateFormatting();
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
      tester.view.physicalSize = Size(1080, height * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(body: SafeArea(child: child)),
        ),
      ));
      await tester.pumpAndSettle();
    }

    Future<void> shot(WidgetTester tester, String name) async {
      if (shots == null) return;
      await tester.runAsync(() async {
        final img = await (boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary)
            .toImage(pixelRatio: 3);
        final png = await img.toByteData(format: ui.ImageByteFormat.png);
        File('$shots/$name-$lang.png')
            .writeAsBytesSync(png!.buffer.asUint8List());
      });
    }

    testWidgets('mode: three choices, grey on an older core: $lang',
        (tester) async {
      const row = ValueKey('handshake-mode');
      var now = HandshakeMode.auto;
      Widget section({bool supported = true}) => StatefulBuilder(
            builder: (_, set) => HandshakeDetourSection(
              helper: 'DE Frankfurt',
              onPick: () {},
              onWarmup: (_) {},
              mode: now,
              modeSupported: supported,
              onMode: (v) => set(() => now = v),
            ),
          );
      await show(tester, section(), 560);
      await shot(tester, 'mode-row');
      await tester.tap(find.byKey(row));
      await tester.pumpAndSettle();
      expect(find.byType(RadioListTile<HandshakeMode>), findsNWidgets(3));
      await shot(tester, 'mode-choice');
      await tester.tap(find.byKey(const ValueKey('handshake-mode-h3')));
      await tester.pumpAndSettle();
      expect(now, HandshakeMode.h3);

      await show(tester, section(supported: false), 560);
      expect(tester.widget<ListTile>(find.byKey(row)).enabled, isFalse);
      expect(find.textContaining(kHandshakeBlockMinCore), findsOneWidget);
      await shot(tester, 'mode-old-core');
    });

    testWidgets('tunnel through a jump server, every state: $lang',
        (tester) async {
      final unix = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      CcMasqueStatus down(String code, String error) => CcMasqueStatus(
          state: 'down',
          lastError: error,
          lastErrorUnix: unix - 8,
          handshakeFailure: code);
      CcMasqueStatus up(String udp, String tunnel) => CcMasqueStatus(
          state: 'up',
          transport: 'h3',
          connectedSinceUnix: unix - 60,
          handshakeDetour: 'DE Frankfurt',
          handshakeUdp: udp,
          handshakeTunnel: tunnel);
      for (final (name, states) in [
        (
          'opening',
          [
            for (final s in ['udp', 'tunnel', 'moving'])
              CcMasqueStatus(state: 'connecting', handshakeStage: s),
          ]
        ),
        ('opened', [up('ok', ''), up('', 'ok'), up('failed', 'ok')]),
        (
          'failed',
          [
            down('helper', 'handshake detour DE Frankfurt: connection refused'),
            down('no_udp', 'x-raw'),
            down('server_no_http2', 'x-raw'),
            down('server_no_http3', 'x-raw'),
            down('handshake', 'handshake through DE Frankfurt: 403'),
            down('direct_line', 'x-raw'),
          ]
        ),
      ]) {
        await show(
          tester,
          ListView(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              for (final (i, s) in states.indexed)
                MasqueTunnelSection(
                  key: ValueKey('$name$i'),
                  tag: 'warp$i',
                  tunnelUp: true,
                  jump: 'DE Frankfurt',
                  fetch: (_) async => s,
                ),
            ],
          ),
          states.length * (shots == null ? 400 : 170),
        );
        expect(find.byIcon(Icons.more_horiz), findsNWidgets(states.length));
        expect(find.textContaining('DE Frankfurt'), findsWidgets);
        expect(find.textContaining('x-raw'), findsNothing);
        await shot(tester, 'tunnel-$name');
        await tester.pumpWidget(const SizedBox());
      }
    });
  }
}
