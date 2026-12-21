// ignore_for_file: depend_on_referenced_packages

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/link_group.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/screens/folder_detail_screen.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/widgets/lx_code_editor.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../parser/engine_test_setup.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String tempRoot;
  _FakePathProvider(this.tempRoot);
  @override
  Future<String?> getApplicationSupportPath() async => '$tempRoot/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$tempRoot/docs';
}

/// Меню члена папки: у авто-узла нет «Move out of folder» (одиночным
/// сервером группа стала бы пустой записью), «Move to folder…» остаётся.
/// §686 — «Edit…» только у битого члена.
void main() {
  // §480 — разбор исполняет секции реестра; без них конвейера нет вовсе
  // (критерий 7 спеки 480).
  setUpAll(loadEngineSections);

  late Directory tempDir;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('folder_menu_');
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

  testWidgets('long-press: сервер — Move out есть, авто-узел — нет',
      (tester) async {
    final c = SubscriptionController();
    // dart:io вне fake-async зоны testWidgets.
    await tester.runAsync(() async {
      await c.init();
      await c.addFolder('F');
      await c.addMembersToFolder(
          0, 'vless://u1@h1.example:443?type=ws&security=tls#Alpha');
      await c.addAutoMemberToFolder(
          0, AutoSelectSpec(id: 'g', tag: 'Fast', label: 'Fast'));
    });

    await tester.pumpWidget(MaterialApp(
      home: FolderDetailScreen(entry: c.entries.single, controller: c),
    ));
    await tester.pumpAndSettle();

    Future<void> openMenu(String title) async {
      await tester.longPress(find.text(title).first);
      await tester.pumpAndSettle();
      expect(find.text('Move to folder…'), findsOneWidget);
    }

    Future<void> closeMenu() async {
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
    }

    await openMenu('Alpha');
    expect(find.text('Move out of folder'), findsOneWidget);
    // §686 — член с узлом правят в карточке (тап), «Edit…» в меню нет.
    expect(find.text('Edit…'), findsNothing);
    await closeMenu();

    await openMenu('Fast');
    expect(find.text('Move out of folder'), findsNothing);
    expect(find.text('Edit…'), findsNothing);
    await closeMenu();
  });

  // Копия после Duplicate — новая строка: подсветка и «New», как у новой
  // записи на Servers (правило владельца 21.12.2026), потом гаснет.
  testWidgets('Duplicate члена: копия подсвечена с New, через 7 с гаснет',
      (tester) async {
    final c = SubscriptionController();
    await tester.runAsync(() async {
      await c.init();
      await c.addFolder('F');
      await c.addMembersToFolder(
          0, 'vless://u1@h1.example:443?type=ws&security=tls#Alpha');
    });
    await tester.pumpWidget(MaterialApp(
      home: FolderDetailScreen(entry: c.entries.single, controller: c),
    ));
    await tester.pumpAndSettle();
    expect(find.text('New'), findsNothing);

    await tester.longPress(find.text('Alpha').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Duplicate'));
    // Запись на диск — вне fake-async зоны; кадры — для прокрутки (~320 мс).
    for (var i = 0; i < 20 && find.byType(SnackBar).evaluate().isEmpty; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump(const Duration(milliseconds: 400));

    expect((c.entries.single.list as FolderServers).members.length, 2);
    expect(find.text('Alpha #2'), findsOneWidget);
    expect(find.text('New'), findsOneWidget);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(
        tester.widget(find.ancestor(
            of: find.text('New'), matching: find.byType(ListTile))),
        same(tester.widget(find.ancestor(
            of: find.text('Alpha #2'), matching: find.byType(ListTile)))));

    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
    expect(find.text('New'), findsNothing);
  });

  // §615 — «Edit server» члена папки: поле на LxCodeEditor (как §614),
  // подсветка JSON по `{` на лету, сохранение — прежним путём. §686 — пункт
  // есть только у битого члена (узла нет).
  testWidgets('Edit server: редактор с подсветкой, Save пишет новое тело',
      (tester) async {
    final c = SubscriptionController();
    await tester.runAsync(() async {
      await c.init();
      await c.addFolder('F');
    });
    final f = c.entries.single.list as FolderServers;
    c.debugSetEntries([
      SubscriptionEntry(
          list: f.copyWith(
              members: [FolderMember(raw: 'Alpha')])),
    ]);
    await tester.pumpWidget(MaterialApp(
      home: FolderDetailScreen(entry: c.entries.single, controller: c),
    ));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Unreadable entry').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit…'));
    await tester.pumpAndSettle();

    // §624 — под `flutter test` поле — заглушка на TextField внутри
    // LxCodeEditor; отдельного TextField диалога нет.
    expect(
        find.descendant(
            of: find.byType(AlertDialog), matching: find.byType(TextField)),
        findsOneWidget);
    LxCodeEditor editor() =>
        tester.widget<LxCodeEditor>(find.byType(LxCodeEditor));
    expect(editor().controller.text, 'Alpha');

    editor().controller.text = '{"type": "direct"';
    await tester.pump();
    expect(editor().language, LxCodeLanguage.json,
        reason: 'недописанный JSON — подсветка по `{`');

    const next = 'vless://u2@h2.example:443?type=ws&security=tls#Beta';
    editor().controller.text = next;
    await tester.pump();
    expect(editor().language, LxCodeLanguage.uri);
    await tester.tap(find.text('Save'));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pumpAndSettle();
    expect((c.entries.single.list as FolderServers).members.single.raw, next);
  });

  /// Подтверждение удаления папки называет авто-узлы; папке из одних
  /// авто-узлов «Keep servers» не предлагается.
  Future<void> openDeleteDialog(WidgetTester tester,
      {required bool withServer}) async {
    final c = SubscriptionController();
    await tester.runAsync(() async {
      await c.init();
      await c.addFolder('F');
      if (withServer) {
        await c.addMembersToFolder(
            0, 'vless://u1@h1.example:443?type=ws&security=tls#Alpha');
      }
      await c.addAutoMemberToFolder(
          0, AutoSelectSpec(id: 'g', tag: 'Fast', label: 'Fast'));
      await c.addAutoMemberToFolder(
          0, AutoSelectSpec(id: 'h', tag: 'Stable', label: 'Stable'));
    });
    await tester.pumpWidget(MaterialApp(
      home: FolderDetailScreen(entry: c.entries.single, controller: c),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete folder'));
    await tester.pumpAndSettle();
    expect(
        find.textContaining('Auto nodes are deleted with the folder: Fast, Stable'),
        findsOneWidget);
  }

  testWidgets('удаление папки: авто-узлы названы, Keep servers остаётся',
      (tester) async {
    await openDeleteDialog(tester, withServer: true);
    expect(find.text('Keep servers'), findsOneWidget);
    expect(find.text('Clear folder'), findsOneWidget);
  });

  testWidgets('удаление папки из одних авто-узлов: без Keep servers',
      (tester) async {
    await openDeleteDialog(tester, withServer: false);
    expect(find.text('Keep servers'), findsNothing);
    expect(find.text('Delete folder & servers'), findsOneWidget);
  });

  /// Задача 799 — очистка из диалога удаления: серверы уходят, папка,
  /// авто-узлы и экран остаются.
  testWidgets('Clear folder в диалоге удаления: подтверждение, папка и авто-узлы остаются',
      (tester) async {
    await openDeleteDialog(tester, withServer: true);
    await tester.tap(find.text('Clear folder'));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();
    // Своё подтверждение: текст диалога удаления — про удаление папки.
    expect(find.textContaining('Delete 1 server from "F"'),
        findsOneWidget);
    await tester.tap(find.text('Delete servers'));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pumpAndSettle();
    final c = tester
        .widget<FolderDetailScreen>(find.byType(FolderDetailScreen))
        .controller;
    final f = c.entries.single.list as FolderServers;
    expect(f.members.map((m) => m.node?.isGroup), [true, true]);
    expect(find.byType(FolderDetailScreen), findsOneWidget);
  });

  /// Задача 799 — пункт меню ⋮ над списком: подтверждение считает серверы
  /// без авто-узлов; Delete servers удаляет их.
  testWidgets('Clear folder… в меню ⋮: подтверждение и удаление',
      (tester) async {
    final c = SubscriptionController();
    await tester.runAsync(() async {
      await c.init();
      await c.addFolder('F');
      await c.addMembersToFolder(0, [
        'vless://u1@h1.example:443?type=ws&security=tls#Alpha',
        'vless://u2@h2.example:443?type=ws&security=tls#Beta',
      ].join('\n'));
      await c.addAutoMemberToFolder(
          0, AutoSelectSpec(id: 'g', tag: 'Fast', label: 'Fast'));
      final id = c.entries.single.list.id;
      // Группа с узлом папки теряет член; группы со всей папкой и с
      // авто-узлом — нет (папка и авто-узел остаются).
      await SettingsStorage.setLinkGroups([
        LinkGroup(tag: 'ByNode', members: [
          GroupMember.node(NodeLink(folderId: id, tag: 'Alpha')),
        ]),
        LinkGroup(tag: 'ByFolder', members: [GroupMember.folder(id)]),
        LinkGroup(tag: 'ByAuto', members: [
          GroupMember.node(NodeLink(folderId: id, tag: 'Fast')),
        ]),
      ]);
    });
    await tester.pumpWidget(MaterialApp(
      home: FolderDetailScreen(entry: c.entries.single, controller: c),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Test actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear folder…'));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();
    expect(find.text('Clear folder?'), findsOneWidget);
    expect(find.textContaining('Delete all 2 servers from "F"'),
        findsOneWidget);
    expect(find.textContaining('ByNode'), findsOneWidget);
    expect(find.textContaining('ByFolder'), findsNothing);
    expect(find.textContaining('ByAuto'), findsNothing);
    await tester.tap(find.text('Delete servers'));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pumpAndSettle();
    final f = c.entries.single.list as FolderServers;
    expect(f.members.map((m) => m.node?.tag), ['Fast']);
  });
}
