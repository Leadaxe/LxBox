// ignore_for_file: depend_on_referenced_packages

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/core_reject_verdict.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/screens/folder_detail_screen.dart';
import 'package:lxbox/screens/node_settings_screen.dart';
import 'package:lxbox/screens/subscriptions_screen/widgets/subscription_entry_subtitle.dart';
import 'package:lxbox/screens/subscription_detail_screen/widgets/node_notifications_view.dart';
import 'package:lxbox/screens/subscription_detail_screen/widgets/node_warning_row.dart';
import 'package:lxbox/screens/subscription_detail_screen/widgets/node_warnings_sheet.dart';
import 'package:lxbox/services/contract/registry_warning.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/services/template_loader.dart';
import 'package:lxbox/widgets/banner_palette.dart';
import 'package:lxbox/widgets/node_diagnostics_tab.dart';
import 'package:lxbox/models/node_warning.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../parser/engine_test_setup.dart';
import 'real_io_pump.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String tempRoot;
  _FakePathProvider(this.tempRoot);
  @override
  Future<String?> getApplicationSupportPath() async => '$tempRoot/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$tempRoot/docs';
}

/// Задача 791 ч. 3 — info-пометка у члена папки: значок `ⓘ` в строке
/// протокола, как в списке узлов подписки, тап — та же шторка; экран узла
/// члена показывает пометку так же, как экран узла корневого сервера.
///
/// Узел с info-пометкой — конфиг генератора WARP из корпуса
/// (`xray_noise_partial`). Текст пометки берётся из реестра, не пишется
/// в тесте руками.
void main() {
  setUpAll(() async {
    await loadEngineSections();
    // Шаблон — заранее, в живой зоне (см. node_settings_auto_group_test).
    await TemplateLoader.load();
  });

  late Directory tempDir;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('folder_info_mark_');
    await Directory('${tempDir.path}/docs').create();
    await Directory('${tempDir.path}/support').create();
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
  });

  tearDown(() async {
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  final generator =
      File('contract/corpus/body/xray/wireguard_noises_generator.body')
          .readAsLinesSync()
          .where((l) => !l.startsWith('#') && l.trim().isNotEmpty)
          .join('\n');
  // Реестр грузится в setUpAll — текст берётся на месте, не при сборке main.
  String infoTitle() => registryTitle('xray_noise_partial', RegistryLang.en);
  String rejectedTitle() => registryTitle('core_rejected', RegistryLang.en);

  /// Корень: одиночный сервер из конфига генератора; папка: тот же конфиг
  /// (`warp`), узел без пометок (`Alpha`) и копия конфига с вердиктом
  /// страховки (`Rejected`) — предупреждение, требующее действия.
  Future<SubscriptionController> setUpEntries(WidgetTester tester) async {
    final c = SubscriptionController();
    await tester.runAsync(() async {
      await c.init();
      await c.addFromInput(generator);
      await c.addFolder('F');
      final fi = c.entries.indexWhere((e) => e.list is FolderServers);
      await c.addMembersToFolder(fi, generator);
      await c.addMembersToFolder(
          fi, 'vless://u1@h1.example:443?type=ws&security=tls#Alpha');
    });
    final fi = c.entries.indexWhere((e) => e.list is FolderServers);
    final f = c.entries[fi].list as FolderServers;
    c.debugSetEntries([
      for (final (i, e) in c.entries.indexed)
        if (i != fi)
          e
        else
          SubscriptionEntry(
            list: f.copyWith(members: [
              // Тёзка корневого: такие имена остаются от прежних версий.
              f.members.first.copyWith(nameHint: 'warp'),
              ...f.members.skip(1),
              f.members.first.copyWith(
                nameHint: 'Rejected',
                warnings: [StoredWarning.coreRejected('boom')],
              ),
            ]),
          ),
    ]);
    return c;
  }

  int folderIndex(SubscriptionController c) =>
      c.entries.indexWhere((e) => e.list is FolderServers);

  Finder tileOf(String title) => find.ancestor(
      of: find.text(title), matching: find.byType(ListTile));

  Finder badgeIn(String title) =>
      find.descendant(of: tileOf(title), matching: find.byType(NodeInfoBadge));

  testWidgets('строка члена: ⓘ у info, шторка по тапу, ⚠ как прежде',
      (tester) async {
    final c = await setUpEntries(tester);
    expect(infoTitle(), isNotEmpty, reason: 'реестр не загружен');

    await tester.pumpWidget(MaterialApp(
      home: FolderDetailScreen(
          entry: c.entries[folderIndex(c)], controller: c),
    ));
    await tester.pumpAndSettle();

    // Узел только с info: значок в строке протокола, строки
    // предупреждения нет.
    expect(badgeIn('warp'), findsOneWidget);
    expect(
        find.descendant(
            of: tileOf('warp'), matching: find.byType(NodeWarningRow)),
        findsNothing);

    // Узел без пометок — без значка.
    expect(badgeIn('Alpha'), findsNothing);

    // Требующее действия — строкой предупреждения, как раньше; info при
    // нём — значком в её конце, не вторым значком в строке протокола.
    final rejectedRow = find.descendant(
        of: tileOf('Rejected'), matching: find.byType(NodeWarningRow));
    expect(rejectedRow, findsOneWidget);
    expect(badgeIn('Rejected'), findsOneWidget);
    expect(
        find.descendant(
            of: rejectedRow, matching: find.byType(NodeInfoBadge)),
        findsOneWidget);

    // Тап по значку — та же шторка, что у строки сервера, с текстом кода.
    await tester.tap(badgeIn('warp'));
    await tester.pumpAndSettle();
    expect(find.byType(NodeWarningsSheet), findsOneWidget);
    expect(
        find.descendant(
            of: find.byType(NodeWarningsSheet),
            matching: find.text(infoTitle())),
        findsOneWidget);
  });

  // Экран узла: у члена пометка там же и так же, как у корневого сервера —
  // в секции Notifications вкладки Diagnostics.
  for (final member in [false, true]) {
    testWidgets(
        'экран узла ${member ? 'члена папки' : 'корневого сервера'}: '
        'пометка в Notifications', (tester) async {
      tester.view.physicalSize = const Size(900, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final c = await setUpEntries(tester);
      final fi = folderIndex(c);
      final root = c.entries.indexWhere((e) => e.list is UserServer);
      await tester.pumpWidget(MaterialApp(
        home: NodeSettingsScreen(
          entry: c.entries[member ? fi : root],
          index: member ? fi : root,
          memberIndex: member ? 0 : null,
          subController: c,
          initialTab: NodeSettingsScreen.diagnosticsTabIndex,
        ),
      ));
      for (var i = 0;
          i < 300 && find.byType(TabBarView).evaluate().isEmpty;
          i++) {
        await realIoStep(tester);
      }
      await tester.pumpAndSettle();

      final view = find.byType(NodeNotificationsView);
      expect(view, findsOneWidget);
      expect(find.descendant(of: view, matching: find.text(infoTitle())),
          findsOneWidget);
    });
  }

  // Задача 791 ч. 4 — один тег у корневого сервера и у члена папки
  // (`warp`), пометки разные: у корня — вердикт страховки (error), у члена —
  // только info. Каждый экран узла показывает пометки своей записи — при
  // любом порядке корня и папки в списке источников.
  Future<SubscriptionController> sameTagEntries(
      WidgetTester tester,
      {required bool folderFirst,
      bool rootRejected = true,
      bool memberRejected = false}) async {
    final c = await setUpEntries(tester);
    final root = c.entries.indexWhere((e) => e.list is UserServer);
    final fi = folderIndex(c);
    final us = c.entries[root].list as UserServer;
    final rootEntry = SubscriptionEntry(
        list: us.copyWith(
            warnings: [if (rootRejected) StoredWarning.coreRejected('boom')]));
    // Член `warp` под тем же именем, что у корня (сервер перенесли в папку,
    // копия осталась в корне).
    final f = c.entries[fi].list as FolderServers;
    final rootTag = us.nodes.first.tag;
    final folderEntry = SubscriptionEntry(
        list: f.copyWith(members: [
      f.members.first.copyWith(
          nameHint: rootTag,
          warnings: [
            if (memberRejected) StoredWarning.coreRejected('boom'),
          ]),
      ...f.members.skip(1),
    ]));
    final rest = [
      for (final (i, e) in c.entries.indexed)
        if (i != root && i != fi) e,
    ];
    c.debugSetEntries(folderFirst
        ? [folderEntry, rootEntry, ...rest]
        : [rootEntry, folderEntry, ...rest]);
    return c;
  }

  Future<void> openNodeScreen(WidgetTester tester, SubscriptionController c,
      {required bool member}) async {
    tester.view.physicalSize = const Size(900, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final fi = folderIndex(c);
    final root = c.entries.indexWhere((e) => e.list is UserServer);
    await tester.pumpWidget(MaterialApp(
      home: NodeSettingsScreen(
        entry: c.entries[member ? fi : root],
        index: member ? fi : root,
        memberIndex: member ? 0 : null,
        subController: c,
        initialTab: NodeSettingsScreen.diagnosticsTabIndex,
      ),
    ));
    for (var i = 0;
        i < 300 && find.byType(TabBarView).evaluate().isEmpty;
        i++) {
      await realIoStep(tester);
    }
    await tester.pumpAndSettle();
  }

  Finder dot() => find.byKey(const Key('diagnostics_tab_dot'));

  Color dotColor(WidgetTester tester) =>
      ((tester.widget<Container>(dot()).decoration as BoxDecoration).color)!;

  for (final folderFirst in [false, true]) {
    final order = folderFirst ? 'папка выше корня' : 'корень выше папки';
    testWidgets('один тег, $order: экран члена — только его info',
        (tester) async {
      final c = await sameTagEntries(tester, folderFirst: folderFirst);
      final f = c.entries[folderIndex(c)].list as FolderServers;
      final us = c.entries.firstWhere((e) => e.list is UserServer).list;
      expect(f.members.first.node?.tag, us.nodes.first.tag,
          reason: 'у корня и у члена должен быть один тег');
      await openNodeScreen(tester, c, member: true);
      final view = find.byType(NodeNotificationsView);
      expect(view, findsOneWidget);
      expect(find.descendant(of: view, matching: find.text(infoTitle())),
          findsOneWidget);
      expect(find.descendant(of: view, matching: find.text(rejectedTitle())),
          findsNothing);
      final ctx = tester.element(dot());
      expect(dotColor(tester), nodeInfoMarkColor(ctx));
    });

    testWidgets('один тег, $order: экран корня — его вердикт страховки',
        (tester) async {
      final c = await sameTagEntries(tester, folderFirst: folderFirst);
      await openNodeScreen(tester, c, member: false);
      final view = find.byType(NodeNotificationsView);
      expect(view, findsOneWidget);
      expect(find.descendant(of: view, matching: find.text(rejectedTitle())),
          findsWidgets);
      final ctx = tester.element(dot());
      expect(dotColor(tester),
          warningSeverityColor(ctx, WarningSeverity.error));
    });
  }

  // Строка одиночного сервера на Servers при одном теге с членом папки:
  // пометки своей записи, при любом порядке корня и папки.
  for (final folderFirst in [false, true]) {
    final order = folderFirst ? 'папка выше корня' : 'корень выше папки';
    for (final rootHas in [true, false]) {
      testWidgets(
          'строка сервера, $order: вердикт ${rootHas ? 'у корня' : 'у члена'}'
          ' — строка корня ${rootHas ? 'с ним' : 'без него'}', (tester) async {
        final c = await sameTagEntries(tester,
            folderFirst: folderFirst,
            rootRejected: rootHas,
            memberRejected: !rootHas);
        final root = c.entries.firstWhere((e) => e.list is UserServer);
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) =>
                  buildSubscriptionEntrySubtitle(context, root, c) ??
                  const SizedBox.shrink(),
            ),
          ),
        ));
        await tester.pump();
        final notes = tester
            .widgetList<NodeWarningRow>(find.byType(NodeWarningRow))
            .expand((r) => r.warnings);
        expect(
            notes.any((w) =>
                w is RegistryWarning && w.code == kCoreRejectedCode),
            rootHas);
      });
    }
  }

  // Предупреждение сборки при одном теге: в конфиге у второй записи суффикс
  // дедупа, экран узла берёт ключ карты сборки по самому узлу — как строка
  // члена в папке, — а не display-тег (он указал бы на корень).
  for (final member in [false, true]) {
    final who = member ? 'члена папки' : 'корня';
    testWidgets('один тег, предупреждение сборки только у члена: экран $who',
        (tester) async {
      final c = await sameTagEntries(tester,
          folderFirst: false, rootRejected: false);
      final f = c.entries[folderIndex(c)].list as FolderServers;
      final us = c.entries.firstWhere((e) => e.list is UserServer).list;
      final rootNode = us.nodes.first;
      final memberNode = f.members.first.node!;
      const unavailable = RegistryWarning(
        code: 'detour_unavailable',
        params: {'target': 'X', 'count': '1', 'tags': 'warp'},
      );
      c.debugSetLastEmittedTagMap(<String, NodeSpec>{
        rootNode.tag: rootNode,
        '${memberNode.tag}-2': memberNode,
      });
      c.debugSetLastBuildWarningsByTag({
        '${memberNode.tag}-2': const [unavailable],
      });
      await openNodeScreen(tester, c, member: member);
      final view = find.byType(NodeNotificationsView);
      final title = unavailable.message();
      expect(find.descendant(of: view, matching: find.text(title)),
          member ? findsOneWidget : findsNothing);
      final ctx = tester.element(dot());
      expect(
          dotColor(tester),
          member
              ? warningSeverityColor(ctx, WarningSeverity.warning)
              : nodeInfoMarkColor(ctx));
    });
  }

  // Точка на вкладке Diagnostics — по старшей пометке узла: только info —
  // цвет значка ⓘ; warning/error — цвет уровня; без пометок — точки нет.
  // Одинаково у корня и у члена.
  for (final member in [false, true]) {
    final who = member ? 'член папки' : 'корневой сервер';
    testWidgets('точка, $who: только info — цвет значка ⓘ', (tester) async {
      final c = await setUpEntries(tester);
      await openNodeScreen(tester, c, member: member);
      expect(dot(), findsOneWidget);
      expect(dotColor(tester), nodeInfoMarkColor(tester.element(dot())));
    });

    testWidgets('точка, $who: есть предупреждение — цвет уровня',
        (tester) async {
      final c = await sameTagEntries(tester, folderFirst: false);
      if (member) {
        // Вердикт страховки — у члена `warp`, корень без него.
        final fi = folderIndex(c);
        final root = c.entries.indexWhere((e) => e.list is UserServer);
        final f = c.entries[fi].list as FolderServers;
        final us = c.entries[root].list as UserServer;
        c.debugSetEntries([
          for (final (i, e) in c.entries.indexed)
            if (i == fi)
              SubscriptionEntry(
                  list: f.copyWith(members: [
                f.members.first.copyWith(
                    warnings: [StoredWarning.coreRejected('boom')]),
                ...f.members.skip(1),
              ]))
            else if (i == root)
              SubscriptionEntry(list: us.copyWith(warnings: const []))
            else
              e,
        ]);
      }
      await openNodeScreen(tester, c, member: member);
      expect(dot(), findsOneWidget);
      expect(dotColor(tester),
          warningSeverityColor(tester.element(dot()), WarningSeverity.error));
    });

    testWidgets('точка, $who: без пометок — точки нет', (tester) async {
      final c = SubscriptionController();
      await tester.runAsync(() async {
        await c.init();
        await c.addFromInput(
            'vless://u1@h1.example:443?type=ws&security=tls#Alpha');
        await c.addFolder('F');
        final fi = c.entries.indexWhere((e) => e.list is FolderServers);
        await c.addMembersToFolder(
            fi, 'vless://u1@h1.example:443?type=ws&security=tls#Alpha');
      });
      await openNodeScreen(tester, c, member: member);
      expect(find.byType(TabBarView), findsOneWidget);
      expect(dot(), findsNothing);
    });
  }

  // Ярлык вкладки сам по себе: старший уровень решает цвет точки, info при
  // предупреждении цвет не перебивает.
  testWidgets('ярлык Diagnostics: точка по старшему уровню', (tester) async {
    const candidates = <NodeWarning>[
      UnknownFingerprintWarning('x'),
      RealityFingerprintWarning('x'),
      XhttpModeForcedPacketUpWarning(),
      UnknownObfsWarning('x'),
      MissingObfsPasswordWarning('x'),
      DetourCycleBrokenWarning('x'),
      DetourTargetMissingWarning('x'),
      DetourToGroupWarning('x'),
      UnsupportedProtocolWarning('x'),
      NaiveBuildTagWarning(),
      UnknownNodeTypeWarning('x'),
    ];
    NodeWarning of(WarningSeverity s) =>
        candidates.firstWhere((w) => w.severity == s);
    final info = of(WarningSeverity.info);
    final warning = of(WarningSeverity.warning);
    Future<Color?> colorFor(List<NodeWarning> ws) async {
      await tester.pumpWidget(MaterialApp(
        home: DefaultTabController(
          length: 1,
          child: Scaffold(
            appBar: AppBar(
              bottom: TabBar(tabs: [NodeDiagnosticsTabLabel(warnings: ws)]),
            ),
          ),
        ),
      ));
      if (dot().evaluate().isEmpty) return null;
      return dotColor(tester);
    }

    expect(await colorFor(const []), isNull);
    expect(await colorFor([info]), nodeInfoMarkColor(tester.element(dot())));
    expect(await colorFor([info, warning]),
        warningSeverityColor(tester.element(dot()), WarningSeverity.warning));
  });
}
