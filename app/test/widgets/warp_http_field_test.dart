import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/l10n/locale_controller.dart';
import 'package:lxbox/services/warp/masque_http.dart';
import 'package:lxbox/services/warp/scan/scan_pool.dart';
import 'package:lxbox/services/warp/warp_server.dart';
import 'package:lxbox/widgets/warp_http_field.dart';
import 'package:lxbox/widgets/warp_server_fields.dart';

final _pool = ScanPool.fromFullJson(
    jsonDecode(File('assets/warp_endpoints.json').readAsStringSync())
        as Map<String, dynamic>)!;

void main() {
  for (final lang in ['en', 'ru']) {
    testWidgets('closed, open, with a handshake detour, advice: $lang',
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
        // Roboto of the SDK has no arrow and no flags.
        for (final name in ['ARROWS', 'EMOJI']) {
          final path = Platform.environment[name];
          if (path == null) continue;
          final b = File(path).readAsBytesSync();
          await (FontLoader(name)
                ..addFont(Future.value(ByteData.sublistView(b))))
              .load();
        }
      });
      addTearDown(LocaleController.I.resetForTesting);
      tester.view.physicalSize = const Size(1080, 2100);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final boundary = GlobalKey();
      const field = ValueKey('masque-http');
      final changed = <WarpServer>[];

      Future<void> show(MasqueHttp http,
          {String host = '162.159.198.2',
          bool handshake = false,
          bool masque = true}) async {
        final lists = WarpServerLists(_pool,
            masque: masque, http: http);
        final WarpServer server = (host: host, port: masque ? 443 : 2408);
        await tester.pumpWidget(RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(fontFamilyFallback: const ['ARROWS', 'EMOJI']),
            home: Scaffold(
              body: ListView(children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 20, 4, 8),
                  child: WarpServerFields(
                      server: server, lists: lists, onChanged: (s) async => changed.add(s)),
                ),
                if (masque) Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: WarpHttpField(
                    http: http,
                    server: server,
                    lists: lists,
                    handshake: handshake,
                    onChanged: (_) {},
                    onServer: (_) {},
                  ),
                ),
              ]),
            ),
          ),
        ));
        await tester.pumpAndSettle();
      }

      Future<void> shot(String name) async {
        if (shots == null) return;
        await tester.runAsync(() async {
          final img = await (boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage(pixelRatio: 3);
          final png = await img.toByteData(format: ui.ImageByteFormat.png);
          File('$shots/http-$lang-$name.png')
              .writeAsBytesSync(png!.buffer.asUint8List());
        });
      }

      Future<void> tapField() async {
        await tester.tap(find.byKey(field));
        await tester.pumpAndSettle();
      }

      final reason = getLocalText.s(
          "Not available with a handshake detour: it works only over HTTP/3.");
      await show(MasqueHttp.auto);
      expect(find.text(WarpHttpField.note(MasqueHttp.auto)), findsOneWidget);
      await shot('1-closed');
      await tapField();
      expect(find.text('HTTP/2 (TCP)').hitTestable(), findsOneWidget);
      expect(find.text(reason), findsNothing);
      await shot('2-open');
      await tester.pumpWidget(const SizedBox());

      await show(MasqueHttp.auto, handshake: true);
      await tapField();
      expect(find.text(reason).hitTestable(), findsOneWidget);
      await shot('3-handshake');
      await tester.pumpWidget(const SizedBox());

      await show(MasqueHttp.h2, host: '162.159.198.1');
      expect(find.byKey(const ValueKey('masque-http-fix')), findsOneWidget);
      await shot('4-advice');
      await show(MasqueHttp.h3, host: '162.159.198.77');
      expect(
          find.text(
              getLocalText.s("This address works only over HTTP/2.")),
          findsOneWidget);
      await show(MasqueHttp.h2);
      expect(find.byKey(const ValueKey('masque-http-fix')), findsNothing);

      tester.view.physicalSize = const Size(1080, 7200);
      Finder inField(String key, Finder f) =>
          find.descendant(of: find.byKey(ValueKey(key)), matching: f);
      Future<void> openList(String key) async {
        await tester.tap(inField(key, find.byIcon(Icons.arrow_drop_down)));
        await tester.pumpAndSettle();
      }

      // Отмеченная строка списка: значение.
      bool marked(String text) => tester
          .widgetList<MenuItemButton>(find.ancestor(
              of: find.text(text), matching: find.byType(MenuItemButton)))
          .any((b) => b.style != null);

      // Списки Server и Port: пометки, блоки по версии HTTP.
      for (final (http, h3Only, blocks) in [
        (MasqueHttp.auto, 3, 2),
        (MasqueHttp.h3, 3, 0),
        (MasqueHttp.h2, 0, 2),
      ]) {
        await show(http, host: '162.159.198.77');
        await openList('warp-server');
        final no = getLocalText.s("no handshake detour");
        expect(find.text('${getLocalText.s("HTTP/3 only")} · $no'),
            findsNWidgets(h3Only));
        expect(
            find.text('${getLocalText.s("HTTP/2 only")} · $no · '
                '${getLocalText.s("random address")}'),
            findsNWidgets(blocks));
        if (blocks > 0) expect(marked('162.159.198.0/24'), isTrue);
        expect(find.text(getLocalText.s("Zero Trust only")), findsOneWidget);
        await shot('5-server-${http.name}');
        await tester.pumpWidget(const SizedBox());
      }
      for (final (http, rest) in [
        (MasqueHttp.auto, 5),
        (MasqueHttp.h3, 5),
        (MasqueHttp.h2, 0),
      ]) {
        await show(http);
        await openList('warp-port');
        for (final (t, n) in [
          (getLocalText.s("most reliable"), 1),
          (getLocalText.s("reliable"), 1),
          (getLocalText.s("HTTP/3 not on every network"), rest),
        ]) {
          expect(find.text(t), findsNWidgets(n));
        }
        await shot('6-port-${http.name}');
        await tester.pumpWidget(const SizedBox());
      }

      await show(MasqueHttp.auto, masque: false, host: '8.39.204.7');
      await openList('warp-server');
      expect(find.text(getLocalText.s("random address")), findsNWidgets(13));
      expect(
          find.text('${getLocalText.s("for Zero Trust")} · '
              '${getLocalText.s("random address")}'),
          findsOneWidget);
      expect(marked('8.39.204.0/24'), isTrue);
      expect(marked('8.39.125.0/24'), isFalse);
      await shot('7-wireguard-server');
      await tester.pumpWidget(const SizedBox());

      // Свой адрес и свой порт: печатают в поле, пишется по окончании ввода.
      await show(MasqueHttp.auto, masque: false);
      Future<void> type(String key, String text, {bool enter = true}) async {
        await tester.enterText(inField(key, find.byType(TextField)), text);
        await tester.pump();
        if (enter) {
          await tester.testTextInput.receiveAction(TextInputAction.done);
        } else {
          await tester.tapAt(const Offset(180, 1500));
        }
        await tester.pumpAndSettle();
      }

      final bad = find.byKey(const ValueKey('warp-server-error'));
      await type('warp-server', '1.2.3');
      expect(bad, findsOneWidget);
      await type('warp-server', '162.159.198.2');
      await type('warp-port', '99999');
      expect(find.text(getLocalText.s("Enter a port from 1 to 65535.")),
          findsOneWidget);
      await type('warp-port', '2408');
      expect(bad, findsNothing);
      expect(changed, isEmpty);
      await type('warp-server', '203.0.113.7');
      await type('warp-port', '12345', enter: false);
      expect(changed, [
        (host: '203.0.113.7', port: 2408),
        (host: '162.159.198.2', port: 12345),
      ]);
      // Не записалось — поле показывает прежнее.
      expect(find.text('12345'), findsNothing);

      // Из списка.
      changed.clear();
      await openList('warp-port');
      await tester.tap(find.text('500'));
      await tester.pumpAndSettle();
      await openList('warp-server');
      await tester.tap(find.text('8.39.204.0/24'));
      await tester.pumpAndSettle();
      expect(changed.first, (host: '162.159.198.2', port: 500));
      expect(changed.last.host, matches(r'^8\.39\.204\.\d+$'));
    });
  }
}
