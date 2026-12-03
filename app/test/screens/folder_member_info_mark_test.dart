// ignore_for_file: depend_on_referenced_packages

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/core_reject_verdict.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/screens/folder_detail_screen.dart';
import 'package:lxbox/screens/node_settings_screen.dart';
import 'package:lxbox/screens/subscription_detail_screen/widgets/node_notifications_view.dart';
import 'package:lxbox/screens/subscription_detail_screen/widgets/node_warning_row.dart';
import 'package:lxbox/screens/subscription_detail_screen/widgets/node_warnings_sheet.dart';
import 'package:lxbox/services/contract/registry_warning.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/template_loader.dart';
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
              ...f.members,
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
}
