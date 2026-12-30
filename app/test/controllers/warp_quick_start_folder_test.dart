// ignore_for_file: depend_on_referenced_packages

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/auto_select.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/source_replace.dart';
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

/// WARP quick start, "Nodes and folder": each full run gets its own NEW folder
/// `WARP` (` 2`, ` 3`… if taken) with the "Auto" view and exactly its kept
/// nodes; `Try again` adds into the folder of the same run.
void main() {
  setUpAll(loadEngineSections);
  tearDownAll(unloadEngineSections);

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('warp_quick_folder_');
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

  List<WarpQuickNode> nodes(
          int host, List<String> bases) =>
      [
        for (var i = 0; i < bases.length; i++)
          (
            baseTag: bases[i],
            uriFor: (String tag) =>
                'vless://u$host$i@h$host$i.example:443?type=ws&security=tls'
                '#${Uri.encodeComponent(tag)}',
            detour: null,
            handshake: null,
            inAuto: true,
          ),
      ];

  FolderServers folder(SubscriptionController c, String id) => c.entries
      .map((e) => e.list)
      .whereType<FolderServers>()
      .singleWhere((f) => f.id == id);

  List<String> tagsOf(FolderServers f) =>
      [for (final m in f.members) m.node!.tag];

  test('runs get WARP, WARP 2; Try again adds to its run; user folder intact',
      () async {
    final c = SubscriptionController();
    await c.init();
    await c.addFolder('WARP'); // the user's own folder with that name
    await c.addMembersToFolder(
        0, 'vless://u0@h0.example:443?type=ws&security=tls#Mine');

    final first = await c.addWarpQuickStartNodes(nodes(1, ['A', 'M']));
    expect(first.folderName, 'WARP 2');
    expect(first.tags, ['A', 'M']);
    final f1 = folder(c, first.folderId);
    expect(tagsOf(f1), ['A', 'M']);
    expect(f1.replace?.mode, ReplaceMode.auto);
    expect(f1.replace?.tag, 'WARP 2');

    final second = await c.addWarpQuickStartNodes(nodes(2, ['A', 'M']));
    expect(second.folderId, isNot(first.folderId));
    expect(second.folderName, 'WARP 3');
    expect(second.tags, ['A 2', 'M 2']);
    expect(tagsOf(folder(c, second.folderId)), ['A 2', 'M 2']);

    // Try again of the first run.
    final retry = await c.addWarpQuickStartNodes(nodes(3, ['A']),
        folderId: first.folderId);
    expect(retry.folderId, first.folderId);
    expect(tagsOf(folder(c, first.folderId)), ['A', 'M', 'A 3']);
    expect(tagsOf(folder(c, second.folderId)), ['A 2', 'M 2']);

    final user = c.entries.first.list as FolderServers;
    expect(user.name, 'WARP');
    expect(tagsOf(user), ['Mine']);
    expect(user.replace, isNull);

    // The run's folder is gone → Try again starts a new one.
    final gone = await c.addWarpQuickStartNodes(nodes(4, ['M']),
        folderId: 'no-such-folder');
    expect(gone.folderId, isNot(first.folderId));
    expect(gone.folderName, 'WARP 4');
  });

  WarpQuickNode node(String base,
          {String? detour, String? handshake, bool inAuto = true}) =>
      (
        baseTag: base,
        uriFor: (tag) => 'vless://u@$base.example:443?type=ws&security=tls'
            '#${Uri.encodeComponent(tag)}',
        detour: detour,
        handshake: handshake,
        inAuto: inAuto,
      );

  List<String> autoOf(FolderServers f) => [
        for (final l in ((f.members.first.node! as AutoSelectSpec).membership
                as ExplicitMembers)
            .members)
          l.tag
      ];

  test('servers left out of auto-select: Manual view, the auto node is first '
      'and takes the rest; links point inside the folder', () async {
    final c = SubscriptionController();
    await c.init();
    await c.addFolder('Mine');
    await c.addMembersToFolder(
        0, 'vless://u0@h0.example:443?type=ws&security=tls#A');
    final r = await c.addWarpQuickStartNodes([
      node('E', handshake: 'C'),
      node('A'),
      node('C', detour: 'A', inAuto: false),
    ]);
    expect(r.tags, ['E', 'A 2', 'C']);
    final f = folder(c, r.folderId);
    expect(tagsOf(f), ['WARP auto', 'E', 'A 2', 'C']);
    expect(f.replace?.mode, ReplaceMode.manual);
    expect(f.replace?.tag, 'WARP');
    expect(f.detourPolicy.registerDetourServers, isTrue);
    expect(f.pingTimeoutMs, 12000);
    expect(autoOf(f), ['E', 'A 2']);
    expect(f.members[1].handshakeDetour, NodeLink(folderId: f.id, tag: 'C'));
    expect(f.members[3].detour, NodeLink(folderId: f.id, tag: 'A 2'));

    // Try again: a server of the same run is linked by its tag in the folder;
    // one whose detour is gone is not added.
    final again = await c.addWarpQuickStartNodes([
      node('B'),
      node('D', detour: 'A 2', inAuto: false),
      node('X', detour: 'gone'),
    ], folderId: r.folderId);
    expect(again.tags, ['B', 'D', null]);
    final f2 = folder(c, r.folderId);
    expect(tagsOf(f2), ['WARP auto', 'E', 'A 2', 'C', 'B', 'D']);
    expect(autoOf(f2), ['E', 'A 2', 'B']);
    expect(f2.members.last.detour, NodeLink(folderId: f.id, tag: 'A 2'));
  });

  test('empty list: a new folder WARP with the Auto view', () async {
    final c = SubscriptionController();
    await c.init();
    final r = await c.addWarpQuickStartNodes(nodes(1, ['A', 'M']));
    expect(r.folderName, 'WARP');
    final f = folder(c, r.folderId);
    expect(tagsOf(f), ['A', 'M']);
    expect(f.replace?.mode, ReplaceMode.auto);
    expect(f.replace?.tag, 'WARP');
    expect(f.pingTimeoutMs, isNull);
  });
}
