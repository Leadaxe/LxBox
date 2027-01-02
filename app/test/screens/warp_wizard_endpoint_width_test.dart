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
          // Roboto of the SDK has no arrow and no flags.
          for (final n in ['ARROWS', 'EMOJI'])
            if (Platform.environment[n] case final path?) (n, path),
        ]) {
          final b = File(file.startsWith('/') ? file : '$fonts/$file')
              .readAsBytesSync();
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
            theme: ThemeData(fontFamilyFallback: const ['ARROWS', 'EMOJI']),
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
      Future<void> shot(String name) async {
        if (shots == null) return;
        await tester.runAsync(() async {
          final img =
              await (boundary.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary)
                  .toImage(pixelRatio: 3);
          final png = await img.toByteData(format: ui.ImageByteFormat.png);
          File(
            '$shots/wizard-$lang-$name.png',
          ).writeAsBytesSync(png!.buffer.asUint8List());
        });
      }

      Finder combo(Finder inside) => find.descendant(
        of: find.ancestor(
          of: inside,
          matching: find.byType(DropdownMenu<String>),
        ),
        matching: find.byType(EditableText),
      );
      final port = combo(find.text(getLocalText.s("Port"))).first;
      String textOf(Finder f) => tester.widget<EditableText>(f).controller.text;
      String ip() => textOf(address.first);
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pump(const Duration(seconds: 1));
        await tester.tap(f);
        await tester.pump(const Duration(seconds: 1));
      }

      Future<void> type(Finder f, String text) async {
        await tap(f);
        await tester.enterText(f, text);
        await tester.pump(const Duration(seconds: 1));
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump(const Duration(seconds: 1));
      }

      void fits(Finder f) {
        final edit = tester.widget<EditableText>(f);
        final painter = TextPainter(
          text: TextSpan(text: edit.controller.text, style: edit.style),
          textDirection: TextDirection.ltr,
          maxLines: 1,
        )..layout();
        addTearDown(painter.dispose);
        expect(
          tester.getSize(f).width,
          greaterThanOrEqualTo(painter.width),
          reason: edit.controller.text,
        );
      }

      Future<void> version(String label) async {
        await tap(find.byType(DropdownButtonFormField<String>).first);
        await tap(find.text(label).last);
        await tester.pump(const Duration(seconds: 1));
      }

      await shot('masque');
      fits(address.first);

      // Порт: пометки в пунктах, выбор и своё число.
      final rest = find.text(getLocalText.s("HTTP/3 not on every network"));
      await tap(port);
      expect(rest.hitTestable(), findsWidgets);
      await shot('masque-port');
      await tap(find.text('8443').last);
      expect(textOf(port), '8443');
      // «80» есть в «8095», но вписанное остаётся.
      await type(port, '80');
      expect(textOf(port), '80');
      await type(port, '12345');
      fits(port);

      // Свой адрес, похожий на адрес из списка.
      await type(address.first, '162.159.198.2');
      await type(address.first, '162.159.19');
      expect(ip(), '162.159.19');

      // Блок ставит случайный адрес. Смена версии адрес и порт не трогает:
      // под полем совет.
      await tap(address.first);
      await shot('masque-server');
      await tap(find.text('162.159.199.0/24').last);
      expect(ip(), matches(r'^162\.159\.199\.\d+$'));
      final picked = ip();
      final fix = find.byKey(const ValueKey('masque-http-fix'));
      await version('HTTP/2 (TCP)');
      expect((ip(), textOf(port)), (picked, '12345'));
      expect(fix, findsNothing);
      await tap(port);
      expect(rest.hitTestable(), findsNothing);
      await shot('masque-port-h2');
      await tap(find.text('1701').last);
      await version('HTTP/3 (QUIC)');
      expect((ip(), textOf(port)), (picked, '1701'));
      expect(fix, findsOneWidget);
      await shot('masque-advice');
      await tap(find.byKey(const ValueKey('masque-http-use')));
      expect((ip(), textOf(port)), ('162.159.198.2', '1701'));

      // Порт вне 1–65535 до регистрации не доходит.
      await type(port, '99999');
      await tap(find.text(getLocalText.s("Register")));
      expect(
        find.text(getLocalText.s("Enter a port from 1 to 65535.")),
        findsOneWidget,
      );

      // WireGuard: блоки и ненадёжный адрес, своё значение остаётся.
      await tap(find.text('WireGuard'));
      await tap(find.text(getLocalText.s("Advanced")));
      final endpoint = find.byWidgetPredicate(
        (w) =>
            w is EditableText &&
            w.controller.text == 'engage.cloudflareclient.com:2408',
      );
      final own = tester.widget<EditableText>(endpoint.first).controller;
      final field = find.byWidgetPredicate(
        (w) => w is EditableText && w.controller == own,
      );
      await tester.drag(
        find.byType(SingleChildScrollView).first,
        const Offset(0, -350),
      );
      await tester.pump(const Duration(seconds: 1));
      await tap(field.first);
      await shot('wireguard-endpoint');
      final block = find.text('8.39.204.0/24').last;
      await tester.ensureVisible(block);
      await tester.pump(const Duration(seconds: 1));
      await shot('wireguard-endpoint-blocks');
      await tap(block);
      expect(own.text, matches(r'^8\.39\.204\.\d+:2408$'));
      await tap(field.first);
      await tester.ensureVisible(find.text('162.159.193.0/24').last);
      await tester.pump(const Duration(seconds: 1));
      expect(
        find
            .text(
              '${getLocalText.s("for Zero Trust")} · '
              '${getLocalText.s("random address")}',
            )
            .hitTestable(),
        findsOneWidget,
      );
      await shot('wireguard-endpoint-end');
      await tap(find.text('162.159.193.0/24').last);
      expect(own.text, matches(r'^162\.159\.193\.\d+:2408$'));
      await type(field.first, '162.159.192.1:24');
      expect(own.text, '162.159.192.1:24');
    });
  }
}
