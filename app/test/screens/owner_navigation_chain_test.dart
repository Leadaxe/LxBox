// ignore_for_file: depend_on_referenced_packages
@Timeout(Duration(seconds: 60))
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/source_chain.dart';
import 'package:lxbox/screens/chain_edit_screen.dart';
import 'package:lxbox/screens/folder_detail_screen.dart';
import 'package:lxbox/screens/home/source_lookup.dart';
import 'package:lxbox/screens/node_settings_screen.dart';
import 'package:lxbox/screens/owner_navigation.dart';
import 'package:lxbox/services/parser/uri_parsers.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../parser/engine_test_setup.dart';

// §558 — ссылка на цепочку из окна узла (View-экран, detour-cycle sheet)
// ведёт в редактор цепочки. До §558 `openTagOwner` искал владельца только
// среди `entries`, цепочки там нет — срабатывал fallback «Source not found».

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String tempRoot;
  _FakePathProvider(this.tempRoot);
  @override
  Future<String?> getApplicationSupportPath() async => '$tempRoot/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$tempRoot/docs';
}

class _PushRecorder extends NavigatorObserver {
  _PushRecorder(this.pushed);
  final List<Route<dynamic>> pushed;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      pushed.add(route);
}

Future<BuildContext> _pumpHost(WidgetTester tester) async {
  late BuildContext ctx;
  await tester.pumpWidget(MaterialApp(
    home: Builder(builder: (c) {
      ctx = c;
      return const Scaffold();
    }),
  ));
  return ctx;
}

void main() {
  // Задача 791 ч. 4 — члены папки разбираются секциями реестра.
  setUpAll(loadEngineSections);

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('lxbox_558_');
    await Directory('${tempDir.path}/docs').create(recursive: true);
    await Directory('${tempDir.path}/support').create(recursive: true);
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
  });

  tearDown(() async {
    SettingsStorage.resetCacheForTesting();
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  testWidgets('тег цепочки → редактор цепочки', (tester) async {
    final sub = SubscriptionController();
    final home = HomeController();
    addTearDown(home.dispose);
    final ctx = await _pumpHost(tester);
    var notFound = false;

    // Файловый I/O в fake-async зоне testWidgets не завершается — storage
    // трогаем только в runAsync.
    await tester.runAsync(() async {
      await SettingsStorage.addChain(tag: 'via-de');
      await SettingsStorage.updateChain(const SourceChain(
          tag: 'via-de',
          hops: [NodeLink(tag: 'home'), NodeLink(tag: 'de-exit')]));
      // §731 — тест про навигацию: конфиг считаем свежим, иначе редактор
      // перед открытием пересобирает его (chain_editor_snapshot_fresh_test).
      SettingsStorage.configDirty = false;
      unawaited(openTagOwner(
        ctx,
        'via-de',
        subController: sub,
        homeController: home,
        directions: const [],
        onOwnerNotFound: () => notFound = true,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(notFound, isFalse);
    expect(find.byType(ChainEditScreen), findsOneWidget);
  });

  testWidgets('тег, которого нет нигде → fallback вызывающего',
      (tester) async {
    final sub = SubscriptionController();
    final home = HomeController();
    addTearDown(home.dispose);
    final ctx = await _pumpHost(tester);
    var notFound = false;

    await openTagOwner(
      ctx,
      'nope',
      subController: sub,
      homeController: home,
      directions: const [],
      chains: const [SourceChain(tag: 'via-de')],
      linkGroups: const [],
      onOwnerNotFound: () => notFound = true,
    );

    expect(notFound, isTrue);
    expect(find.byType(ChainEditScreen), findsNothing);
  });

  // Задача 791 ч. 4 — настоящая сборка: карта `lastEmittedTagMap` держит
  // те же объекты узлов, что лежат в записях, и каждый из двух тегов пары
  // (второй — с суффиксом дедупа) ведёт к своей записи.
  for (final folderFirst in [false, true]) {
    final order = folderFirst ? 'папка выше корня' : 'корень выше папки';
    test('$order: после сборки каждый тег пары — своя запись', () async {
      final c = SubscriptionController();
      await c.init();
      await c.addFromInput(
          'vless://u0@h0.example:443?type=ws&security=tls#Srv');
      await c.addFolder('F');
      final fi0 = c.entries.indexWhere((e) => e.list is FolderServers);
      await c.addMembersToFolder(
          fi0, 'vless://u1@h1.example:443?type=ws&security=tls#Srv');
      final root = c.entries.firstWhere((e) => e.list is UserServer);
      final rootNode = root.list.nodes.single;
      // Член под тем же именем, что у корня (сервер перенесли в папку).
      final f = c.entries.firstWhere((e) => e.list is FolderServers).list
          as FolderServers;
      final folder = SubscriptionEntry(
          list: f.copyWith(members: [
        f.members.single.copyWith(nameHint: rootNode.tag),
      ]));
      c.debugSetEntries(folderFirst ? [folder, root] : [root, folder]);
      final memberNode = (folder.list as FolderServers).members.single.node!;
      expect(memberNode.tag, rootNode.tag);

      expect(await c.generateConfig(), isNotNull);
      final map = c.lastEmittedTagMap;
      final rootTags = [
        for (final e in map.entries)
          if (identical(e.value, rootNode)) e.key,
      ];
      final memberTags = [
        for (final e in map.entries)
          if (identical(e.value, memberNode)) e.key,
      ];
      expect(rootTags, hasLength(1));
      expect(memberTags, hasLength(1));
      expect(rootTags.single, isNot(memberTags.single));

      final ri = c.entries.indexOf(root);
      final fi = c.entries.indexOf(folder);
      final r = ownerOfTag(rootTags.single, c.entries, emittedTagMap: map)!;
      final m = ownerOfTag(memberTags.single, c.entries, emittedTagMap: map)!;
      expect((r.entryIndex, r.memberIndex), (ri, null));
      expect((m.entryIndex, m.memberIndex), (fi, 0));
    });
  }

  // Задача 791 ч. 4 — одно имя у корневого сервера и у члена папки: тег
  // сборки с суффиксом дедупа ведёт к своей записи (по карте сборки), а не к
  // первой записи с этим именем.
  for (final folderFirst in [false, true]) {
    final order = folderFirst ? 'папка выше корня' : 'корень выше папки';
    for (final toMember in [false, true]) {
      final who = toMember ? 'член папки' : 'корень';
      testWidgets('$order: тег узла → $who', (tester) async {
        final rootNode = parseUri(
            'vless://u0@h0.example:443?type=ws&security=tls#Srv')!;
        final folder = FolderServers(
          id: 'F',
          name: 'F',
          enabled: true,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
          members: [
            FolderMember(
                raw: 'vless://u1@h1.example:443?type=ws&security=tls#Srv'),
          ],
        );
        final memberNode = folder.members.first.node!;
        final rootEntry = SubscriptionEntry(
          list: UserServer(
            id: 'root',
            name: 'root',
            enabled: true,
            tagPrefix: '',
            detourPolicy: DetourPolicy.defaults,
            rawBody: rootNode.rawSource,
            origin: UserSource.manual,
            nodes: [rootNode],
          ),
          nodeCount: 1,
        );
        final folderEntry = SubscriptionEntry(list: folder, nodeCount: 1);
        final sub = SubscriptionController();
        sub.debugSetEntries(
            folderFirst ? [folderEntry, rootEntry] : [rootEntry, folderEntry]);
        sub.debugSetLastEmittedTagMap({
          'Srv': folderFirst ? memberNode : rootNode,
          'Srv-2': folderFirst ? rootNode : memberNode,
        });
        final home = HomeController();
        addTearDown(home.dispose);
        // Экран владельца не строим: проверяется, куда ведёт переход.
        final pushed = <Route<dynamic>>[];
        late BuildContext ctx;
        await tester.pumpWidget(MaterialApp(
          navigatorObservers: [_PushRecorder(pushed)],
          home: Builder(builder: (c) {
            ctx = c;
            return const Scaffold();
          }),
        ));
        pushed.clear();
        final tag = (toMember == folderFirst) ? 'Srv' : 'Srv-2';
        var notFound = false;

        unawaited(openTagOwner(
          ctx,
          tag,
          subController: sub,
          homeController: home,
          directions: const [],
          chains: const [],
          linkGroups: const [],
          onOwnerNotFound: () => notFound = true,
        ));

        expect(notFound, isFalse);
        expect(pushed, hasLength(1));
        final screen = (pushed.single as MaterialPageRoute).builder(ctx);
        if (toMember) {
          expect(screen, isA<FolderDetailScreen>());
          expect((screen as FolderDetailScreen).focusMemberIndex, 0);
          expect(identical(screen.entry, folderEntry), isTrue);
        } else {
          expect(screen, isA<NodeSettingsScreen>());
          expect(identical((screen as NodeSettingsScreen).entry, rootEntry),
              isTrue);
        }
      });
    }
  }
}
