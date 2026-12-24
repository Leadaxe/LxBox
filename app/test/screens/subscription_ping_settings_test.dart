import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/screens/folder_detail_screen.dart';
import 'package:lxbox/screens/home/home_menus.dart';
import 'package:lxbox/screens/subscription_detail_screen.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/template_loader.dart';

import '../parser/engine_test_setup.dart';
import 'real_io_pump.dart';

/// #257 — долгое нажатие на спидометр подписки открывает окно проверки
/// главного экрана с общими значениями; окно показывает то, с чем проверка
/// пойдёт, и пишет только изменённое поле.
void main() {
  setUpAll(loadEngineSections);

  const pp = MethodChannel('plugins.flutter.io/path_provider');
  const methods = MethodChannel('com.leadaxe.lxbox/methods');
  final m = TestWidgetsFlutterBinding.ensureInitialized()
      .defaultBinaryMessenger;
  const templateUrl = 'https://www.gstatic.com/generate_204';
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('lxbox_257_');
    m.setMockMethodCallHandler(pp, (_) async => tmp.path);
    m.setMockMethodCallHandler(methods, (_) async => null);
    SettingsStorage.resetCacheForTesting();
    await TemplateLoader.load();
    // Свои значения текущего Направления к подписке не относятся.
    await SettingsStorage.setGroupPing('vpn-2',
        url: 'https://group.example/204', timeoutMs: 1500);
  });

  tearDown(() async {
    m.setMockMethodCallHandler(pp, null);
    m.setMockMethodCallHandler(methods, null);
    SettingsStorage.resetCacheForTesting();
    await tmp.delete(recursive: true);
  });

  Future<void> until(WidgetTester tester, bool Function() ok) async {
    for (var i = 0; i < 100 && !ok(); i++) {
      await realIoStep(tester, fakeTime: const Duration(milliseconds: 50));
    }
    expect(ok(), isTrue);
  }

  Future<HomeController> open(WidgetTester tester, ServerList list) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final entry = SubscriptionEntry(list: list);
    final sub = SubscriptionController()..debugSetEntries([entry]);
    final home = HomeController();
    addTearDown(home.dispose);
    await tester.runAsync(home.reloadPingOptions);
    home.debugSeedNodeState(group: 'vpn-2', activeNode: 'n');
    await tester.pumpWidget(MaterialApp(
      home: list is FolderServers
          ? FolderDetailScreen(
              entry: entry, controller: sub, homeController: home)
          : SubscriptionDetailScreen(
              entry: entry, controller: sub, homeController: home),
    ));
    await until(tester, () => find.byIcon(Icons.speed).evaluate().isNotEmpty);
    await tester.longPress(find.byIcon(Icons.speed));
    return home;
  }

  final subscription = SubscriptionServers(
    id: 's',
    name: 'Sub',
    enabled: true,
    tagPrefix: '',
    detourPolicy: DetourPolicy.defaults,
    url: 'https://example.com/sub',
    nodes: [
      VlessSpec(
        id: 'n',
        tag: 'n',
        label: 'n',
        server: 'n.example.com',
        port: 443,
        rawSource: '',
        uuid: '00000000-0000-0000-0000-000000000000',
      ),
    ],
  );
  final folder = FolderServers(
    id: 'f',
    name: 'Folder',
    enabled: true,
    tagPrefix: '',
    detourPolicy: DetourPolicy.defaults,
    members: [
      FolderMember(raw: 'vless://u-n@h.com:443?type=ws&security=tls#n'),
    ],
  );

  /// Анимация окна; не pumpAndSettle — экран может держать свой индикатор.
  Future<void> animate(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Finder field(String label) => find.widgetWithText(TextField, label);
  String text(WidgetTester t, String label) =>
      t.widget<TextField>(field(label)).controller!.text;

  Future<(Object?, Object?)> stored(WidgetTester tester) async {
    final o = (await tester.runAsync(SettingsStorage.getPingOptions))!;
    return (o['url'], o['timeout_ms']);
  }

  Future<void> save(WidgetTester tester, String label) async {
    await animate(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await until(tester, () => field(label).evaluate().isEmpty);
    await animate(tester);
  }

  testWidgets('подписка: общие значения, без Направлений', (tester) async {
    await open(tester, subscription);
    await until(tester, () => field('Timeout (ms)').evaluate().isNotEmpty);
    expect(find.text('Ping Settings'), findsOneWidget);
    expect(find.byType(SegmentedButton<bool>), findsNothing);
    expect(find.text('Reset to global'), findsNothing);
    expect(text(tester, 'Test URL'), templateUrl);
    expect(text(tester, 'Timeout (ms)'), '3000');
    await save(tester, 'Timeout (ms)');
    expect(await stored(tester), (null, null));
  });

  testWidgets('подписка: пишется только изменённое, главный экран перечитан',
      (tester) async {
    final home = await open(tester, subscription);
    await until(tester, () => field('Timeout (ms)').evaluate().isNotEmpty);
    await tester.enterText(field('Test URL'), 'https://one.example/204');
    await save(tester, 'Timeout (ms)');
    expect(await stored(tester), ('https://one.example/204', null));
    expect(home.pingUrl, 'https://one.example/204');

    await tester.longPress(find.byIcon(Icons.speed));
    await until(tester, () => field('Timeout (ms)').evaluate().isNotEmpty);
    await tester.enterText(field('Timeout (ms)'), '4000');
    await save(tester, 'Timeout (ms)');
    expect(await stored(tester), ('https://one.example/204', 4000));
    expect(home.pingTimeout, 4000);
  });

  testWidgets('папка: окно показывает действующее, Save без правки не пишет',
      (tester) async {
    await open(tester, folder);
    await until(
        tester, () => find.text('Ping URL & timeout…').evaluate().isNotEmpty);
    await animate(tester);
    await tester.tap(find.text('Ping URL & timeout…'));
    await until(tester, () => field('Timeout, ms').evaluate().isNotEmpty);
    expect(text(tester, 'Test URL'), templateUrl);
    expect(text(tester, 'Timeout, ms'), '3000');
    await save(tester, 'Timeout, ms');
    expect(await stored(tester), (null, null));
  });

  group('главный экран: All directions / Направление', () {
    const groupUrl = 'https://group.example/204';

    /// Окно открыто на vpn-2: у него свои 1500, у общих — 4000.
    Future<void> openHome(WidgetTester tester) async {
      await tester.runAsync(() => SettingsStorage.setGlobalPingTimeout(4000));
      final home = HomeController();
      addTearDown(home.dispose);
      await tester.runAsync(home.reloadPingOptions);
      home.debugSeedNodeState(group: 'vpn-2', activeNode: 'n');
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showPingSettings(context, home),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await until(tester, () => field('Timeout (ms)').evaluate().isNotEmpty);
      await animate(tester);
    }

    Future<void> side(WidgetTester tester, String label) async {
      await tester.tap(find.text(label));
      await animate(tester);
    }

    (String, String) shown(WidgetTester t) =>
        (text(t, 'Test URL'), text(t, 'Timeout (ms)'));

    Future<Object?> groupStored(WidgetTester tester) async =>
        ((await tester.runAsync(SettingsStorage.getPingOptions))!['groups']
            as Map)['vpn-2'];

    const own = {'url': groupUrl, 'timeout_ms': 1500};

    testWidgets('без правок поля показывают выбранную сторону, Save не пишет',
        (tester) async {
      await openHome(tester);
      expect(shown(tester), (groupUrl, '1500'));
      await side(tester, 'All directions');
      expect(shown(tester), (templateUrl, '4000'));
      await side(tester, 'vpn-2');
      expect(shown(tester), (groupUrl, '1500'));
      await side(tester, 'All directions');
      await save(tester, 'Timeout (ms)');
      expect(await stored(tester), (null, 4000));
      expect(await groupStored(tester), own);
    });

    testWidgets('Save у Направления после переключений без правок',
        (tester) async {
      await openHome(tester);
      await side(tester, 'All directions');
      await side(tester, 'vpn-2');
      await save(tester, 'Timeout (ms)');
      expect(await stored(tester), (null, 4000));
      expect(await groupStored(tester), own);
    });

    testWidgets('введённое остаётся при переключении и пишется в выбранное',
        (tester) async {
      await openHome(tester);
      await tester.enterText(field('Timeout (ms)'), '2500');
      await side(tester, 'All directions');
      expect(shown(tester), (templateUrl, '2500'));
      await save(tester, 'Timeout (ms)');
      expect(await stored(tester), (null, 2500));
      expect(await groupStored(tester), own);
    });

    testWidgets('кнопка адреса — тоже правка; туда и обратно', (tester) async {
      await openHome(tester);
      await side(tester, 'All directions');
      await tester.tap(find.text('Cloudflare'));
      await animate(tester);
      final picked = text(tester, 'Test URL');
      expect(picked, isNot(templateUrl));
      await side(tester, 'vpn-2');
      expect(shown(tester), (picked, '1500'));
      await side(tester, 'All directions');
      expect(shown(tester), (picked, '4000'));
      await side(tester, 'vpn-2');
      await save(tester, 'Timeout (ms)');
      expect(await stored(tester), (null, 4000));
      expect(await groupStored(tester), {'url': picked, 'timeout_ms': 1500});
    });
  });
}
