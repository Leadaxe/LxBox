import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/builder/handshake_detour.dart';
import 'package:lxbox/services/l10n/locale_controller.dart';
import 'package:lxbox/widgets/handshake_detour_section.dart';

void main() {
  for (final (lang, auto, always, never) in [
    ('en', 'Auto', 'Always', 'Never'),
    ('ru', 'Авто', 'Всегда', 'Никогда'),
    ('zh', null, null, null),
  ]) {
    testWidgets('three choices, the chosen one in the row: $lang',
        (tester) async {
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
      tester.view.physicalSize = const Size(1080, 1700);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final boundary = GlobalKey();
      Future<void> shot(String name) async {
        if (shots == null) return;
        await tester.runAsync(() async {
          final img = await (boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage(pixelRatio: 3);
          final png = await img.toByteData(format: ui.ImageByteFormat.png);
          File('$shots/warmup-$name-$lang.png')
              .writeAsBytesSync(png!.buffer.asUint8List());
        });
      }

      var now = HandshakeWarmup.auto;
      await tester.pumpWidget(RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            body: SafeArea(
              child: StatefulBuilder(
                builder: (_, set) => HandshakeDetourSection(
                  helper: 'DE Frankfurt',
                  warmup: now,
                  onPick: () {},
                  onWarmup: (v) => set(() => now = v),
                ),
              ),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      const row = ValueKey('handshake-warmup');
      await shot('row');
      await tester.tap(find.byKey(row));
      await tester.pumpAndSettle();
      expect(find.byType(RadioListTile<HandshakeWarmup>), findsNWidgets(3));
      for (final t in [auto, always, never].nonNulls) {
        expect(find.text(t), findsOneWidget);
      }
      await shot('choice');
      await tester.tap(find.byKey(const ValueKey('handshake-warmup-always')));
      await tester.pumpAndSettle();
      expect(now, HandshakeWarmup.always);
      if (always != null) {
        expect(
            find.descendant(
                of: find.byKey(row), matching: find.textContaining('$always — ')),
            findsOneWidget);
      }
    });
  }
}
