// ignore_for_file: depend_on_referenced_packages

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/screens/folder_detail_screen.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/template_loader.dart';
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

/// Задача 791 ч. 7 — экран папки, открытый с фокусом на члене (переход к
/// владельцу узла, шторка detour-цикла): строка члена подсвечивается, и
/// это не роняет отладочную проверку Flutter. Раньше `ListTile` стоял прямо
/// под цветной подложкой подсветки, без своей `Material`: фон и всплеск
/// нажатия рисовались под подложкой, debug-сборка ловила assert.
void main() {
  setUpAll(() async {
    await loadEngineSections();
    await TemplateLoader.load();
  });

  late Directory tempDir;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('folder_focus_row_');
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

  testWidgets('фокус на члене: подсветка видна, assert нет', (tester) async {
    final c = SubscriptionController();
    await tester.runAsync(c.init);
    c.debugSetEntries([
      SubscriptionEntry(
        list: FolderServers(
          id: 'f1',
          name: 'F',
          enabled: true,
          tagPrefix: 'F:',
          detourPolicy: const DetourPolicy(),
          members: [
            FolderMember(
                raw: 'vless://u1@1.1.1.1:443?type=tcp&security=none#Alpha'),
            FolderMember(
                raw: 'vless://u2@2.2.2.2:443?type=tcp&security=none#Beta'),
          ],
        ),
      ),
    ]);

    await tester.pumpWidget(MaterialApp(
      home: FolderDetailScreen(
          entry: c.entries.single, controller: c, focusMemberIndex: 1),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);

    // Подложка подсветки — у строки члена в фокусе, и только у неё.
    Finder highlighted() => find.byWidgetPredicate((w) =>
        w is AnimatedContainer &&
        w.decoration is BoxDecoration &&
        (w.decoration as BoxDecoration).color != null);
    expect(highlighted(), findsOneWidget);
    final tile = find.ancestor(
        of: find.text('Beta'), matching: find.byType(ListTile));
    expect(find.descendant(of: highlighted(), matching: tile),
        findsOneWidget);

    // Между подложкой и строкой — своя прозрачная Material: на ней строка
    // рисует фон и всплеск поверх подложки.
    final ownMaterial = find.descendant(
        of: highlighted(),
        matching: find.byWidgetPredicate((w) =>
            w is Material && w.type == MaterialType.transparency));
    expect(ownMaterial, findsWidgets);
    expect(find.descendant(of: ownMaterial.first, matching: tile),
        findsOneWidget);

    // Нажатие даёт всплеск на этой Material.
    final gesture =
        await tester.startGesture(tester.getCenter(find.text('Beta')));
    await tester.pump(const Duration(milliseconds: 100));
    final inkCtrl = Material.of(tester.element(find.text('Beta')));
    // Material, на которой рисуется всплеск, — внутри подложки подсветки.
    final under = tester.renderObject(highlighted());
    var ro = (inkCtrl as RenderObject).parent;
    while (ro != null && !identical(ro, under)) {
      ro = ro.parent;
    }
    expect(ro, isNotNull, reason: 'ink строки — над подложкой подсветки');
    expect((inkCtrl as dynamic).debugInkFeatures as List?, isNotEmpty,
        reason: 'всплеск нажатия на своей Material строки');
    await gesture.cancel();
    expect(tester.takeException(), isNull);

    // Подсветка гаснет по таймеру, как прежде.
    await tester.pump(const Duration(milliseconds: 2500));
    await tester.pump(const Duration(milliseconds: 300));
    expect(highlighted(), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
