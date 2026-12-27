// ignore_for_file: depend_on_referenced_packages
@Timeout(Duration(seconds: 180))
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/dns_ref.dart';
import 'package:lxbox/screens/routing_screen.dart';
import 'package:lxbox/screens/routing_screen/widgets/routing_group_tile.dart';
import 'package:lxbox/screens/routing_screen/widgets/custom_rule_tile.dart';
import 'package:lxbox/services/builder/direction_pool_preview.dart';
import 'package:lxbox/services/direction_mutations.dart';
import 'package:lxbox/services/l10n/locale_controller.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/template_loader.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../parser/engine_test_setup.dart';
import 'real_io_pump.dart';

// Экран Routing открыт, а Направления и правила под ним меняют (AI-чат, Debug
// API): правка на экране не стирает того, чего экран ещё не видел.

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String tempRoot;
  _FakePathProvider(this.tempRoot);
  @override
  Future<String?> getApplicationSupportPath() async => '$tempRoot/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$tempRoot/docs';
  @override
  Future<String?> getTemporaryPath() async => '$tempRoot/tmp';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methods = MethodChannel('com.leadaxe.lxbox/methods');
  const ccStatus = MethodChannel('lxbox/cc/status');
  const ccGroups = MethodChannel('lxbox/cc/groups');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUpAll(loadEngineSections);
  tearDownAll(unloadEngineSections);

  late Directory tempDir;
  late SubscriptionController sub;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('routing_dir_reorder_');
    for (final d in ['docs', 'support', 'tmp']) {
      await Directory('${tempDir.path}/$d').create();
    }
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
    for (final ch in [methods, ccStatus, ccGroups]) {
      messenger.setMockMethodCallHandler(ch, (call) async => null);
    }
    // Пул превью (§674) — на main, без isolate.
    directionPoolWorkerForTesting = (input) => input.run();
    sub = SubscriptionController();
    await TemplateLoader.load();
    await SettingsStorage.getAllVars();
    await DirectionMutations.bulkReplace(const [
      Direction(tag: 'vpn-1', label: 'Main'),
      Direction(tag: 'vpn-2', label: 'Second'),
      Direction(tag: 'vpn-3', label: 'Third', include: ['vpn-2']),
    ]);
  });

  tearDown(() async {
    directionPoolWorkerForTesting = null;
    for (final ch in [methods, ccStatus, ccGroups]) {
      messenger.setMockMethodCallHandler(ch, null);
    }
    SettingsStorage.resetCacheForTesting();
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  Future<void> pumpUntil(
    WidgetTester tester,
    Future<bool> Function() done, {
    required String what,
  }) async {
    for (var i = 0; i < 400; i++) {
      if (await done()) return;
      await realIoStep(tester, fakeTime: const Duration(milliseconds: 50));
    }
    fail('не дождались: $what');
  }

  Future<List<String>> storedOrder(WidgetTester tester) async {
    final dirs = await tester.runAsync(SettingsStorage.getDirections);
    return [for (final d in dirs!) d.tag];
  }

  Future<void> pumpScreen(WidgetTester tester,
      {RoutingTab tab = RoutingTab.directions, Type? content}) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    final home = HomeController();
    addTearDown(home.dispose);
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: LocaleController.supportedLocales,
      home: RoutingScreen(
        subController: sub,
        homeController: home,
        initialTab: tab,
      ),
    ));
    await pumpUntil(
        tester,
        () async => tab == RoutingTab.directions
            ? find.byType(RoutingDirectionTile).evaluate().length == 3
            : tab == RoutingTab.rules
                ? find.text('mine').evaluate().isNotEmpty
                : find.byType(CircularProgressIndicator).evaluate().isEmpty &&
                    find.byType(content!).evaluate().isNotEmpty,
        what: 'содержимое вкладки');
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    for (var i = 0; i < 20; i++) {
      await realIoStep(tester);
    }
    await tester.pump(const Duration(seconds: 5));
  }

  testWidgets('Направление, созданное извне, переживает правку соседнего',
      (tester) async {
    await pumpScreen(tester);
    await tester.runAsync(() async {
      final now = await SettingsStorage.getDirections();
      await DirectionMutations.bulkReplace(
          [...now, const Direction(tag: 'vpn-4', label: 'Outside')]);
    });
    await tester.tap(find
        .descendant(
            of: find.byType(RoutingDirectionTile).at(1),
            matching: find.byType(Switch))
        .first);
    for (var i = 0; i < 30; i++) {
      await realIoStep(tester);
    }
    await unmount(tester);
    expect(await storedOrder(tester), contains('vpn-4'));
  });

  testWidgets('правило, добавленное извне, переживает правку соседнего',
      (tester) async {
    await tester.runAsync(() => SettingsStorage.saveCustomRules([
          CustomRuleTree.flat(name: 'mine')..orderNum = 1000,
        ]));
    await pumpScreen(tester, tab: RoutingTab.rules);
    await tester.runAsync(() async {
      final now = await SettingsStorage.getCustomRules();
      await SettingsStorage.saveCustomRules(
          [CustomRuleTree.flat(name: 'outside')..orderNum = 1001, ...now]);
    });
    await tester.tap(find.byType(Switch).last);
    for (var i = 0; i < 30; i++) {
      await realIoStep(tester);
    }
    await unmount(tester);
    final names = [
      for (final r in (await tester.runAsync(SettingsStorage.getCustomRules))!)
        r.name,
    ];
    expect(names, containsAll(['mine', 'outside']));
  });

  Future<void> steps(WidgetTester tester, [int n = 30]) async {
    for (var i = 0; i < n; i++) {
      await realIoStep(tester, fakeTime: const Duration(milliseconds: 50));
    }
  }

  testWidgets('созданное извне видно сразу', (tester) async {
    await pumpScreen(tester);
    await tester.runAsync(() async {
      final now = await SettingsStorage.getDirections();
      await DirectionMutations.bulkReplace(
          [...now, const Direction(tag: 'vpn-4', label: 'Outside')]);
    });
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    sub.notifyListeners();
    await steps(tester);
    expect(find.byType(RoutingDirectionTile), findsNWidgets(4));
    await unmount(tester);
  });

  testWidgets('правка удалённого извне Направления: отказ виден, оно не вернулось',
      (tester) async {
    await pumpScreen(tester);
    await tester.runAsync(() => DirectionMutations.bulkReplace(const [
          Direction(tag: 'vpn-1', label: 'Main'),
          Direction(tag: 'vpn-3', label: 'Third'),
        ]));
    await tester.tap(find
        .descendant(
            of: find.byType(RoutingDirectionTile).at(1),
            matching: find.byType(Switch))
        .first);
    await steps(tester, 10);
    expect(find.text('Not found: Second'), findsOneWidget);
    expect(find.byType(RoutingDirectionTile), findsNWidgets(2));
    await unmount(tester);
    expect(await storedOrder(tester), ['vpn-1', 'vpn-3']);
  });

  testWidgets('правка удалённого извне правила: отказ виден, оно не вернулось',
      (tester) async {
    await tester.runAsync(() => SettingsStorage.saveCustomRules([
          CustomRuleTree.flat(name: 'mine')..orderNum = 1000,
        ]));
    await pumpScreen(tester, tab: RoutingTab.rules);
    await tester.runAsync(() async {
      final now = await SettingsStorage.getCustomRules();
      await SettingsStorage.saveCustomRules(
          [for (final r in now) if (r.name != 'mine') r]);
    });
    await tester.tap(find.descendant(
        of: find.ancestor(
            of: find.text('mine'), matching: find.byType(CustomRuleTile)),
        matching: find.byType(Switch)));
    await steps(tester, 10);
    expect(find.text('Not found: mine'), findsOneWidget);
    await unmount(tester);
    final rules = await tester.runAsync(SettingsStorage.getCustomRules);
    expect([for (final r in rules!) r.name], isNot(contains('mine')));
  });

  testWidgets('вкладка DNS: добавленный извне сервер переживает переключатель',
      (tester) async {
    await pumpScreen(tester, tab: RoutingTab.dns, content: SwitchListTile);
    await tester.runAsync(() async {
      final now = await SettingsStorage.getDnsServers();
      await SettingsStorage.saveDnsServers([
        ...now,
        const DnsServerInline(
            enabled: true,
            tag: 'outside',
            body: {'type': 'udp', 'server': '192.0.2.1'}),
      ]);
    });
    await tester.ensureVisible(find.byKey(const ValueKey('dns_optimistic')));
    await tester.tap(find.byKey(const ValueKey('dns_optimistic')));
    await steps(tester);
    await unmount(tester);
    final servers = await tester.runAsync(SettingsStorage.getDnsServers);
    expect([for (final s in servers!) s.tag], contains('outside'));
    expect(
        await tester
            .runAsync(() => SettingsStorage.getVar('dns_optimistic', '')),
        'false');
  });

  testWidgets('Tunnel apps: добавленное извне приложение остаётся',
      (tester) async {
    await pumpScreen(tester,
        tab: RoutingTab.tunnelApps, content: SegmentedButton<String>);
    await tester.runAsync(() => SettingsStorage.setTunApps(
        const TunAppsConfig(mode: 'off', packages: ['org.example.outside'])));
    await tester.tap(find.text('Deny-list'));
    await steps(tester);
    await unmount(tester);
    final cfg = await tester.runAsync(SettingsStorage.getTunApps);
    expect(cfg!.mode, 'deny');
    expect(cfg.packages, ['org.example.outside']);
  });
}
