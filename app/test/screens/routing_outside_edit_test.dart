// ignore_for_file: depend_on_referenced_packages
@Timeout(Duration(seconds: 180))
library;

import 'dart:async';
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
import 'package:lxbox/models/link_group.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/source_chain.dart';
import 'package:lxbox/screens/chain_edit/chain_edit_flow.dart';
import 'package:lxbox/screens/chain_edit_screen.dart';
import 'package:lxbox/screens/custom_rule_edit_screen.dart';
import 'package:lxbox/screens/direction_edit_screen.dart';
import 'package:lxbox/screens/dns_server_edit_screen.dart';
import 'package:lxbox/screens/link_group/link_group_edit_flow.dart';
import 'package:lxbox/screens/link_group_edit_screen.dart';
import 'package:lxbox/screens/routing_screen.dart';
import 'package:lxbox/screens/vpn_mode_tab.dart';
import 'package:lxbox/screens/routing_screen/widgets/routing_group_tile.dart';
import 'package:lxbox/services/app_info_cache.dart';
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
          CustomRuleTree.flat(name: 'mine', domainSuffixes: ['mine.example'])..orderNum = 1000,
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
    await steps(tester);
    expect(find.byType(RoutingDirectionTile), findsNWidgets(4));
    await unmount(tester);
  });

  testWidgets('новое Направление записано один раз, и его фильтр тоже',
      (tester) async {
    await pumpScreen(tester);
    await tester.tap(find.textContaining('Add direction'));
    await steps(tester, 10);
    await tester.tap(find.text('Create'));
    await pumpUntil(tester,
        () async => find.byType(DirectionEditScreen).evaluate().isNotEmpty,
        what: 'редактор');
    await steps(tester);
    expect(await storedOrder(tester), ['vpn-1', 'vpn-2', 'vpn-3', 'vpn-4']);
    final created =
        (await tester.runAsync(SettingsStorage.getDirections))!.last;
    tester.state<NavigatorState>(find.byType(Navigator).first).pop(
        DirectionEditResult.saved(created.copyWith(nodeFilter: 'DE')));
    await steps(tester);
    expect(find.byType(RoutingDirectionTile), findsNWidgets(4));
    await unmount(tester);
    final stored = (await tester.runAsync(SettingsStorage.getDirections))!;
    expect([for (final d in stored) (d.tag, d.nodeFilter)],
        [('vpn-1', ''), ('vpn-2', ''), ('vpn-3', ''), ('vpn-4', 'DE')]);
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
    expect(find.text('“Second” was deleted. The change is not saved.'), findsOneWidget);
    expect(find.byType(RoutingDirectionTile), findsNWidgets(2));
    await unmount(tester);
    expect(await storedOrder(tester), ['vpn-1', 'vpn-3']);
  });

  testWidgets('правка удалённого извне правила: отказ виден, оно не вернулось',
      (tester) async {
    await tester.runAsync(() => SettingsStorage.saveCustomRules([
          CustomRuleTree.flat(name: 'mine', domainSuffixes: ['mine.example'])..orderNum = 1000,
        ]));
    await pumpScreen(tester, tab: RoutingTab.rules);
    await tester.tap(find.text('mine'));
    await steps(tester);
    expect(find.byType(CustomRuleEditScreen), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'renamed');
    await tester.pump();
    await tester.runAsync(() async {
      final now = await SettingsStorage.getCustomRules();
      await SettingsStorage.saveCustomRules(
          [for (final r in now) if (r.name != 'mine') r]);
    });
    await steps(tester, 10);
    await tester.tap(find.byTooltip('Save'));
    await steps(tester, 10);
    expect(find.text('“renamed” was deleted. The change is not saved.'), findsOneWidget);
    await unmount(tester);
    final rules = await tester.runAsync(SettingsStorage.getCustomRules);
    expect([for (final r in rules!) r.name], isNot(contains('renamed')));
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
    messenger.setMockMethodCallHandler(
        methods,
        (call) async => switch (call.method) {
              'getInstalledApps' => <Object>[],
              'getAppIcon' => '',
              'getAppInfo' => {
                  'packageName': 'org.example.outside',
                  'appName': 'x',
                  'isSystemApp': false,
                },
              _ => null,
            });
    addTearDown(AppInfoCache.resetForTest);
    await tester.runAsync(() => SettingsStorage.setTunApps(
        const TunAppsConfig(mode: 'off', packages: ['org.example.outside'])));
    await tester.tap(find.text('Deny-list'));
    await steps(tester);
    await unmount(tester);
    final cfg = await tester.runAsync(SettingsStorage.getTunApps);
    expect(cfg!.mode, 'deny');
    expect(cfg.packages, ['org.example.outside']);
  });

  testWidgets('VPN mode: порт сменили извне, имя — человек',
      (tester) async {
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    final home = HomeController();
    addTearDown(home.dispose);
    final template = (await tester.runAsync(TemplateLoader.load))!;
    await tester.runAsync(() => SettingsStorage.setVpnMode(
        const VpnModeConfig.defaults().copyWith(mode: 'proxy')));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: VpnModeTab(
            homeController: home, subController: sub, template: template),
      ),
    ));
    await steps(tester, 5);
    await tester.runAsync(() async => SettingsStorage.setVpnMode(
        (await SettingsStorage.getVpnMode()).copyWith(proxyPort: 23456)));
    final user = find.widgetWithText(
        TextField, template.vars.firstWhere((v) => v.name == 'proxy_user').title);
    await tester.ensureVisible(user);
    await tester.enterText(user, 'mine');
    await steps(tester);
    await unmount(tester);
    final cfg = (await tester.runAsync(SettingsStorage.getVpnMode))!;
    expect(cfg.proxyPort, 23456);
    expect(cfg.proxyUsername, 'mine');
  });

  /// Открыть редактор кнопкой; [flow] ждёт его ответа.
  Future<void> openFlow(WidgetTester tester,
      Future<void> Function(BuildContext) flow, Type screen) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (c) => TextButton(
              onPressed: () => flow(c), child: const Text('open')),
        ),
      ),
    ));
    SettingsStorage.configDirty = false;
    await tester.tap(find.text('open'));
    await steps(tester);
    expect(find.byType(screen), findsOneWidget);
  }

  void answer(WidgetTester tester, Object result) =>
      tester.state<NavigatorState>(find.byType(Navigator)).pop(result);

  testWidgets('цепочка: чужая правка цела, удалённая не вернулась',
      (tester) async {
    final home = HomeController();
    addTearDown(home.dispose);
    const chain = SourceChain(tag: 'route', hops: [NodeLink(tag: 'vpn-1')]);
    await tester.runAsync(() => SettingsStorage.addChain(tag: 'route'));
    await tester.runAsync(() => SettingsStorage.updateChain(chain));
    Future<void> flow(BuildContext c) => editChainAndPersist(c, chain,
        subController: sub, homeController: home);
    Future<List<SourceChain>> stored() async =>
        (await tester.runAsync(SettingsStorage.getChains))!;

    await openFlow(tester, flow, ChainEditScreen);
    await tester.runAsync(
        () => SettingsStorage.updateChain(chain.copyWith(enabled: false)));
    answer(
        tester,
        ChainEditResult.saved(chain.copyWith(
            hops: const [NodeLink(tag: 'vpn-1'), NodeLink(tag: 'vpn-2')])));
    await steps(tester, 10);
    final one = (await stored()).single;
    expect(one.enabled, isFalse);
    expect([for (final h in one.hops) h.tag], ['vpn-1', 'vpn-2']);

    await openFlow(tester, flow, ChainEditScreen);
    await tester.runAsync(() => SettingsStorage.deleteChain('route'));
    answer(tester, ChainEditResult.saved(one.copyWith(enabled: true)));
    await steps(tester, 10);
    expect(find.text('“route” was deleted. The change is not saved.'), findsOneWidget);
    expect(await stored(), isEmpty);
    await unmount(tester);
  });

  testWidgets('группа: удалённая не вернулась, отказ виден', (tester) async {
    final home = HomeController();
    addTearDown(home.dispose);
    final group = (await tester.runAsync(() =>
        SettingsStorage.addLinkGroup(const LinkGroup(tag: 'group-1'))))!;
    await openFlow(
        tester,
        (c) => editLinkGroupAndPersist(c, group,
            subController: sub, homeController: home),
        LinkGroupEditScreen);
    await tester.runAsync(() => SettingsStorage.removeLinkGroup('group-1'));
    answer(tester, LinkGroupEditResult.saved(group.copyWith(enabled: false)));
    await steps(tester, 10);
    expect(find.text('“group-1” was deleted. The change is not saved.'), findsOneWidget);
    expect(await tester.runAsync(SettingsStorage.getLinkGroups), isEmpty);
    await unmount(tester);
  });

  testWidgets('второй Routing поверх первого: его правка видна в первом',
      (tester) async {
    await pumpScreen(tester);
    final home = HomeController();
    addTearDown(home.dispose);
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(nav.push(MaterialPageRoute<void>(
        builder: (_) => RoutingScreen(
            subController: sub,
            homeController: home,
            initialTab: RoutingTab.directions))));
    await steps(tester);
    // «Second» выключили во втором.
    await tester.tap(find
        .descendant(
            of: find.byType(RoutingDirectionTile).at(1),
            matching: find.byType(Switch))
        .first);
    await steps(tester, 10);
    nav.pop();
    await steps(tester);
    expect(
        tester
            .widget<Switch>(find
                .descendant(
                    of: find.byType(RoutingDirectionTile).at(1),
                    matching: find.byType(Switch))
                .first)
            .value,
        isFalse);
    // Правка в первом её не стирает.
    await tester.tap(find
        .descendant(
            of: find.byType(RoutingDirectionTile).at(2),
            matching: find.byType(Switch))
        .first);
    await steps(tester, 10);
    await unmount(tester);
    final dirs = await tester.runAsync(SettingsStorage.getDirections);
    expect([for (final d in dirs!) d.enabled], [true, false, false]);
  });

  testWidgets(
      'DNS-сервер удалён извне, в окне его переименовали: не вернулся',
      (tester) async {
    await tester.runAsync(() async => SettingsStorage.saveDnsServers([
          const DnsServerInline(
              enabled: true,
              tag: 'mine-dns',
              body: {'type': 'udp', 'server': '192.0.2.1'}),
          ...await SettingsStorage.getDnsServers(),
        ]));
    await pumpScreen(tester, tab: RoutingTab.dns, content: SwitchListTile);
    await tester.tap(find.text('mine-dns').first);
    await steps(tester);
    expect(find.byType(DnsServerEditScreen), findsOneWidget);
    await tester.runAsync(() async => SettingsStorage.saveDnsServers([
          for (final s in await SettingsStorage.getDnsServers())
            if (s.tag != 'mine-dns') s,
        ]));
    await steps(tester);
    tester.state<NavigatorState>(find.byType(Navigator).first).pop(
        DnsServerEditResult.saved(const DnsServerInline(
            enabled: true,
            tag: 'renamed',
            body: {'type': 'udp', 'server': '192.0.2.1'})));
    await steps(tester);
    expect(find.text('“mine-dns” was deleted. The change is not saved.'),
        findsOneWidget);
    await unmount(tester);
    final tags = [
      for (final s in (await tester.runAsync(SettingsStorage.getDnsServers))!)
        s.tag,
    ];
    expect(tags, isNot(contains('renamed')));
    expect(tags, isNot(contains('mine-dns')));
  });
}
