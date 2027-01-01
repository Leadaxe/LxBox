import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/screens/warp_wizard_screen.dart';
import 'package:lxbox/services/l10n/locale_controller.dart';
import 'package:lxbox/services/warp/warp_endpoint_picker.dart';

Future<void> _pickPort(WidgetTester tester, String port) async {
  final field = find.byType(DropdownButtonFormField<String>).last;
  await tester.ensureVisible(field);
  await tester.pump(const Duration(seconds: 1));
  await tester.tap(field);
  await tester.pump(const Duration(seconds: 1));
  await tester.tap(find.text(port).last);
  await tester.pump(const Duration(seconds: 1));
  final text = find
      .descendant(
          of: find.byType(DropdownButtonFormField<String>).last,
          matching: find.text(port))
      .evaluate()
      .single
      .renderObject! as RenderParagraph;
  expect(text.size.width,
      greaterThanOrEqualTo(text.getMaxIntrinsicWidth(double.infinity)));
}

/// Get WARP → Manual → MASQUE: адрес из 15 знаков виден целиком на экране
/// шириной 360 dp.
void main() {
  for (final lang in ['en', 'ru']) {
    testWidgets('Endpoint IP виден целиком: $lang', (tester) async {
      // Pictures: LXBOX_SHOTS=<folder>.
      final shots = Platform.environment['LXBOX_SHOTS'];
      await tester.runAsync(() async {
        await LocaleController.I.bootstrap(lang);
        await WarpEndpointPicker.load();
        final fonts =
            '${Platform.environment['FLUTTER_ROOT']}'
            '/bin/cache/artifacts/material_fonts';
        for (final (family, file) in [
          ('Roboto', 'Roboto-Regular.ttf'),
          ('MaterialIcons', 'MaterialIcons-Regular.otf'),
        ]) {
          final b = File('$fonts/$file').readAsBytesSync();
          await (FontLoader(
            family,
          )..addFont(Future.value(ByteData.sublistView(b)))).load();
        }
      });
      addTearDown(LocaleController.I.resetForTesting);
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final boundary = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            home: WarpWizardScreen(
              subController: SubscriptionController(),
              onAdded: () async {},
            ),
          ),
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.byType(Tab).last);
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('MASQUE'));
      await tester.pump(const Duration(seconds: 1));

      final address = find.descendant(
        of: find.ancestor(
          of: find.text(getLocalText.s("Endpoint IP")),
          matching: find.byType(DropdownMenu<String>),
        ),
        matching: find.byType(EditableText),
      );
      tester.widget<EditableText>(address.first).controller.text =
          '162.159.199.204';
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      if (shots != null) {
        await tester.runAsync(() async {
          final img =
              await (boundary.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary)
                  .toImage(pixelRatio: 3);
          final png = await img.toByteData(format: ui.ImageByteFormat.png);
          File(
            '$shots/wizard-$lang.png',
          ).writeAsBytesSync(png!.buffer.asUint8List());
        });
      }
      // Порт из четырёх цифр тоже целиком.
      await _pickPort(tester, '8443');
      final edit = tester.widget<EditableText>(address.first);
      final painter = TextPainter(
        text: TextSpan(text: edit.controller.text, style: edit.style),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      addTearDown(painter.dispose);
      expect(
        tester.getSize(address.first).width,
        greaterThanOrEqualTo(painter.width),
      );

      // Блок ставит случайный адрес; версия, которую адрес не принимает, его
      // убирает.
      String ip() =>
          tester.widget<EditableText>(address.first).controller.text;
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pump(const Duration(seconds: 1));
        await tester.tap(f);
        await tester.pump(const Duration(seconds: 1));
      }

      Future<void> version(String label) async {
        await tap(find.byType(DropdownButtonFormField<String>).first);
        await tap(find.text(label).last);
      }

      await tap(address.first);
      if (shots != null) {
        await tester.runAsync(() async {
          final img =
              await (boundary.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary)
                  .toImage(pixelRatio: 3);
          final png = await img.toByteData(format: ui.ImageByteFormat.png);
          File(
            '$shots/wizard-menu-$lang.png',
          ).writeAsBytesSync(png!.buffer.asUint8List());
        });
      }
      await tap(find.text('162.159.199.0/24').last);
      expect(ip(), matches(r'^162\.159\.199\.\d+$'));
      final picked = ip();
      await version('HTTP/2 (TCP)');
      expect(ip(), picked);
      await version('HTTP/3 (QUIC)');
      expect(ip(), isEmpty);
    });
  }
}
