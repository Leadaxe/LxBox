// ignore_for_file: depend_on_referenced_packages
// Задача 804 — Apply Find & replace: одна запись папки, ссылки за новым именем.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/import_rule.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/folder_find_replace.dart';
import 'package:lxbox/services/settings_storage.dart';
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

const _a =
    'vless://11111111-2222-3333-4444-555555555555@a.tribukvy.ltd:443?security=tls&sni=a.tribukvy.ltd#Exit';
const _b =
    'vless://11111111-2222-3333-4444-555555555555@b.example.net:443?security=tls&sni=b.example.net#Entry';

void main() {
  setUpAll(loadEngineSections);
  late Directory tempDir;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('folder_fr_');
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

  Future<(SubscriptionController, String)> folderWithDetour() async {
    final c = SubscriptionController();
    await c.init();
    await c.addFolder('F');
    expect(await c.addMembersToFolder(0, '$_a\n$_b'), isNull);
    final f = c.entries.single.list as FolderServers;
    final entry = f.members.indexWhere((m) => m.node!.tag == 'Entry');
    expect(
        await c.setMemberDetour(
            0, entry, NodeLink(folderId: f.id, tag: 'Exit')),
        isNull);
    return (c, f.id);
  }

  test('domain replace keeps the detour that points at the server', () async {
    final (c, id) = await folderWithDetour();
    final plan = await c.applyFolderEdit(
        0,
        const FolderEditQuery(
          value: 'tribukvy.ltd',
          action: FolderEditAction.replace,
          find: 'tribukvy.ltd',
          replaceWith: 'limonix.pw',
        ));
    expect(plan!.changes, 1);
    final f = c.entries.single.list as FolderServers;
    final exit = f.members.firstWhere((m) => m.node!.tag == 'Exit');
    expect(exit.raw, contains('a.limonix.pw'));
    expect(exit.raw, startsWith('vless://'));
    final entry = f.members.firstWhere((m) => m.node!.tag == 'Entry');
    expect(entry.detour, NodeLink(folderId: id, tag: 'Exit'));
  });

  test('tag rename moves the detour to the new name', () async {
    final (c, id) = await folderWithDetour();
    await c.applyFolderEdit(
        0,
        const FolderEditQuery(
          field: 'tag',
          op: ImportRuleOperator.equals,
          value: 'Exit',
          action: FolderEditAction.replace,
          targetField: 'tag',
          replaceWith: 'Exit-NL',
        ));
    final f = c.entries.single.list as FolderServers;
    expect(f.members.map((m) => m.node!.tag), contains('Exit-NL'));
    final entry = f.members.firstWhere((m) => m.node!.tag == 'Entry');
    expect(entry.detour, NodeLink(folderId: id, tag: 'Exit-NL'));
  });

  test('disable with Not turns off the other servers only', () async {
    final (c, _) = await folderWithDetour();
    final plan = await c.applyFolderEdit(
        0,
        const FolderEditQuery(
          field: 'tag',
          value: 'Exit',
          negate: true,
          action: FolderEditAction.disable,
        ));
    expect(plan!.changes, 1);
    final f = c.entries.single.list as FolderServers;
    expect({for (final m in f.members) m.node!.tag: m.enabled},
        {'Exit': true, 'Entry': false});
  });
}
