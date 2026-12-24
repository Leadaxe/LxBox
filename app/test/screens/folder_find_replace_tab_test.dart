// ignore_for_file: depend_on_referenced_packages
// Задача 804 — вкладка Find & replace: правило, предпросмотр, Apply, возврат на Servers.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/import_rule.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/screens/folder_detail/find_replace_tab.dart';
import 'package:lxbox/screens/folder_detail_screen.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/widgets/import_rule_editor.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../parser/engine_test_setup.dart';
import '../services/folder_rule_helper.dart';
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

void main() {
  setUpAll(loadEngineSections);
  late Directory tempDir;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('folder_fr_tab_');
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

  /// Применить и дождаться итога на экране: он появляется после записи папки
  /// на диск, а та на загруженной машине длится сколько угодно. Предел — 20 с
  /// живого времени.
  Future<void> applyTwo(WidgetTester tester) async {
    final done = find.text('Changed 2 servers.');
    await tester.runAsync(() => tester.tap(find.text('Change 2 servers')));
    final spent = Stopwatch()..start();
    while (done.evaluate().isEmpty && spent.elapsed.inSeconds < 20) {
      await realIoStep(tester);
    }
    await tester.pumpAndSettle();
    expect(done, findsOneWidget);
  }

  testWidgets('Disable with Not from the tab', (tester) async {
    final c = SubscriptionController();
    await tester.runAsync(() async {
      await c.init();
      await c.addFolder('F');
      await c.addMembersToFolder(
          0,
          'vless://u1@h1.example:443?type=ws&security=tls#WARP-1\n'
          'vless://u2@h2.example:443?type=ws&security=tls#RU-1\n'
          'vless://u3@h3.example:443?type=ws&security=tls#RU-2');
    });
    await tester.binding.setSurfaceSize(const Size(400, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(MaterialApp(
      home: FolderDetailScreen(entry: c.entries.single, controller: c),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Find & replace'));
    await tester.pumpAndSettle();

    // Список правил пуст: применять нечего.
    expect(find.textContaining('No rules yet'), findsOneWidget);
    expect(find.text('Nothing to change'), findsOneWidget);

    // Тот же редактор правила, что у Filters подписки; действие по умолчанию
    // — Disable.
    await tester.tap(find.byTooltip('Add rule'));
    await tester.pumpAndSettle();
    expect(find.text('Conditions'), findsOneWidget);
    await tester.enterText(
        find.widgetWithText(TextField, 'Value'), 'WARP');
    await tester.tap(find.text('Not'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('2 of 3 servers'), findsOneWidget);
    expect(find.text('Change 2 servers'), findsOneWidget);

    await applyTwo(tester);
    final f = c.entries.single.list as FolderServers;
    expect({for (final m in f.members) m.node!.tag: m.enabled},
        {'WARP-1': true, 'RU-1': false, 'RU-2': false});
  });

  testWidgets('предпросмотр показывает имя, с которым сервер запишется',
      (tester) async {
    final c = SubscriptionController();
    await tester.runAsync(() async {
      await c.init();
      await c.addFolder('F');
      await c.addMembersToFolder(
          0,
          'vless://11111111-2222-3333-4444-555555555555@n1.example:443?security=tls&sni=n1.example#A-NL\n'
          'vless://11111111-2222-3333-4444-555555555555@n2.example:443?security=tls&sni=n2.example#B-NL');
    });
    await tester.binding.setSurfaceSize(const Size(400, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: FolderDetailScreen(entry: c.entries.single, controller: c),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Find & replace'));
    await tester.pumpAndSettle();
    final tab = find.byType(FolderFindReplaceTab);
    expect(tab, findsOneWidget);
    await tester.tap(find.byTooltip('Add rule'));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(ImportRuleEditorScreen))).pop(
        oneRule(
                action: ImportRuleAction.replace,
                targetField: 'tag',
                replaceWith: 'NL')
            .single);
    await tester.pumpAndSettle();
    expect(find.textContaining('→ NL'), findsNWidgets(2));
    expect(find.textContaining(RegExp(r'^tag: A.* → NL$')), findsOneWidget);
    expect(find.textContaining(RegExp(r'^tag: B.* → NL #2$')), findsOneWidget);
    await applyTwo(tester);
    final f = c.entries.single.list as FolderServers;
    expect([for (final m in f.members) m.node!.tag], ['NL', 'NL #2']);
  });
}
