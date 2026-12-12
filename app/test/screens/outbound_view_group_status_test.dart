// ignore_for_file: depend_on_referenced_packages
@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/config_node.dart';
import 'package:lxbox/screens/outbound_view_screen.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String tempRoot;
  _FakePathProvider(this.tempRoot);
  @override
  Future<String?> getApplicationSupportPath() async => '$tempRoot/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$tempRoot/docs';
}

/// Задача 795 — экран авто-узла: строки «Last check» / «Next check», пинг и
/// штрафы участников из `getGroup`, плохой узел цветом ошибки.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const methods = MethodChannel('com.leadaxe.lxbox/methods');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('lxbox_795_');
    await Directory('${tempDir.path}/docs').create(recursive: true);
    await Directory('${tempDir.path}/support').create(recursive: true);
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(methods, null);
    SettingsStorage.resetCacheForTesting();
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  testWidgets('строки проверки, пинг, штрафы, выбранный и плохой узел',
      (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    messenger.setMockMethodCallHandler(methods, (call) async {
      if (call.method != 'ccGetGroup') return null;
      return {
        'tag': 'auto',
        'type': 'urltest',
        'selected': 'a',
        'items': [
          {'tag': 'a', 'urlTestDelay': 167, 'urlTestTime': now, 'penalties': 0},
          {'tag': 'b', 'urlTestDelay': 210, 'urlTestTime': now, 'penalties': 3},
          {'tag': 'c', 'urlTestDelay': 0, 'urlTestTime': now, 'penalties': 1},
        ],
        'itemsTotal': 3,
        'intervalSeconds': 180,
        'lastCheckTime': now - 100,
      };
    });
    final home = HomeController();
    addTearDown(home.dispose);
    home.debugSeedNodeState(group: 'vpn-1', activeNode: 'auto');
    final config = ParsedConfig.parse(jsonEncode({
      'outbounds': [
        {
          'type': 'urltest',
          'tag': 'auto',
          'outbounds': ['a', 'b', 'c'],
          'interval': '3m',
        },
        for (final t in ['a', 'b', 'c'])
          {'type': 'vless', 'tag': t, 'server': '$t.example', 'server_port': 443},
      ],
    }));
    await tester.pumpWidget(MaterialApp(
      home: OutboundViewScreen(
        tag: 'auto',
        kind: 'urltest',
        json: '{}',
        detourCount: 0,
        onCopy: (_) {},
        config: config,
        subController: SubscriptionController(),
        homeController: home,
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Last check'), findsOneWidget);
    expect(find.text('1 min ago'), findsOneWidget);
    expect(find.text('Next check'), findsOneWidget);
    expect(find.text('in 2 min'), findsOneWidget);

    // Members свёрнут (решение владельца) — раскрыть.
    await tester.tap(find.text('Members'));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('167 ms'), findsOneWidget);
    expect(find.text('⚠ 3 penalties'), findsOneWidget);
    expect(find.text('1 penalty'), findsOneWidget);
    expect(find.text('ERR'), findsOneWidget);
    final cs = Theme.of(tester.element(find.text('b'))).colorScheme;
    expect(tester.widget<Text>(find.text('b')).style?.color, cs.error);
    expect(tester.widget<Text>(find.text('a')).style?.fontWeight,
        FontWeight.w600);

    // экран закрыт — опрос остановлен, таймеров не остаётся
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });

  // Идёт проверка — рядом с «Checking…» крутится кружок; проверка
  // кончилась — кружка нет. Анимация бесконечная: только pump со сроком.
  testWidgets('кружок у «Checking…» только пока идёт проверка',
      (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    var running = true;
    messenger.setMockMethodCallHandler(methods, (call) async {
      if (call.method != 'ccGetGroup') return null;
      return {
        'tag': 'auto',
        'type': 'urltest',
        'selected': 'a',
        'items': [
          {'tag': 'a', 'urlTestDelay': 167, 'urlTestTime': now, 'penalties': 0},
        ],
        'itemsTotal': 1,
        'intervalSeconds': 180,
        'lastCheckTime': now - 100,
        'checkRunning': running,
        'checkForced': running,
      };
    });
    final home = HomeController();
    addTearDown(home.dispose);
    home.debugSeedNodeState(group: 'vpn-1', activeNode: 'auto');
    final config = ParsedConfig.parse(jsonEncode({
      'outbounds': [
        {'type': 'urltest', 'tag': 'auto', 'outbounds': ['a'], 'interval': '3m'},
        {'type': 'vless', 'tag': 'a', 'server': 'a.example', 'server_port': 443},
      ],
    }));
    await tester.pumpWidget(MaterialApp(
      home: OutboundViewScreen(
        tag: 'auto',
        kind: 'urltest',
        json: '{}',
        detourCount: 0,
        onCopy: (_) {},
        config: config,
        subController: SubscriptionController(),
        homeController: home,
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    final checking = find.text('Checking… · forced');
    expect(checking, findsOneWidget);
    final spinner = find.byType(CircularProgressIndicator);
    expect(spinner, findsOneWidget);
    // кружок в той же строке, справа от текста
    expect(tester.getCenter(spinner).dy,
        moreOrLessEquals(tester.getCenter(checking).dy, epsilon: 4));
    expect(tester.getTopLeft(spinner).dx,
        greaterThan(tester.getTopLeft(checking).dx));

    running = false;
    // опрос ядра раз в 2 с
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('in 2 min'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });

  // Задача 772 — длинный состав: в блоке 50 строк (выбранный ядром первым)
  // и «View all N…», весь состав — отдельным ленивым экраном.
  group('длинный состав', () {
    Future<HomeController> openAuto(WidgetTester tester, int n) async {
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      messenger.setMockMethodCallHandler(methods, (call) async {
        if (call.method != 'ccGetGroup') return null;
        return {
          'tag': 'auto',
          'type': 'urltest',
          'selected': 'm149',
          'items': [
            {'tag': 'm149', 'urlTestDelay': 99, 'urlTestTime': now, 'penalties': 0},
          ],
          'itemsTotal': n,
          'intervalSeconds': 180,
          'lastCheckTime': now - 100,
        };
      });
      final home = HomeController();
      home.debugSeedNodeState(group: 'vpn-1', activeNode: 'auto');
      final tags = [for (var i = 0; i < n; i++) 'm$i'];
      final config = ParsedConfig.parse(jsonEncode({
        'outbounds': [
          {'type': 'urltest', 'tag': 'auto', 'outbounds': tags, 'interval': '3m'},
          for (final t in tags)
            {'type': 'vless', 'tag': t, 'server': '$t.example', 'server_port': 443},
        ],
      }));
      await tester.pumpWidget(MaterialApp(
        home: OutboundViewScreen(
          tag: 'auto',
          kind: 'urltest',
          json: '{}',
          detourCount: 0,
          onCopy: (_) {},
          config: config,
          subController: SubscriptionController(),
          homeController: home,
        ),
      ));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text('Members'));
      // раскрытие — анимация: первый кадр её запускает, второй доводит
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 400));
      return home;
    }

    Finder rows({Finder? within}) {
      final row = find.byWidgetPredicate(
          (w) => w is Text && RegExp(r'^m\d+$').hasMatch(w.data ?? ''),
          skipOffstage: false);
      return within == null
          ? row
          : find.descendant(of: within, matching: row, skipOffstage: false);
    }

    Future<void> close(WidgetTester tester, HomeController home) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
      home.dispose();
    }

    testWidgets('50 участников — все строки, без перехода', (tester) async {
      final home = await openAuto(tester, 50);
      expect(rows(), findsNWidgets(50));
      expect(find.byKey(const ValueKey('members-view-all'), skipOffstage: false),
          findsNothing);
      await close(tester, home);
    });

    testWidgets('200 участников — 50 строк, выбранный ядром среди них; '
        'View all открывает весь состав', (tester) async {
      final home = await openAuto(tester, 200);
      expect(rows(), findsNWidgets(50));
      expect(find.text('m149', skipOffstage: false), findsOneWidget);
      expect(find.text('m49', skipOffstage: false), findsNothing);
      final viewAll =
          find.byKey(const ValueKey('members-view-all'), skipOffstage: false);
      expect(viewAll, findsOneWidget);
      expect(find.text('View all 200…', skipOffstage: false), findsOneWidget);

      await tester.ensureVisible(viewAll);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(viewAll);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 400));
      final screen = find.byType(Scaffold).last;
      expect(find.descendant(of: screen, matching: find.text('auto')),
          findsOneWidget);
      // Лениво: построены только видимые строки, а не все 200.
      expect(rows(within: screen).evaluate().length, lessThan(100));

      final last = find.text('m199');
      await tester.scrollUntilVisible(last, 300,
          scrollable: find
              .descendant(of: screen, matching: find.byType(Scrollable))
              .first);
      expect(last, findsOneWidget);
      await close(tester, home);
    });
  });
}
