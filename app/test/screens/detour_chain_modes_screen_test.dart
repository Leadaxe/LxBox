// ignore_for_file: depend_on_referenced_packages

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/ui_msg.dart';
import 'package:lxbox/screens/folder_detail_screen.dart';
import 'package:lxbox/screens/subscription_detail_screen.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../parser/engine_test_setup.dart';

/// §245 — «Add detour» на настоящих экранах подписки и папки: три варианта,
/// сводка на пункте показывает выбранный, выбор доходит до политики.
class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
}

VlessSpec _node(String tag, {NodeSpec? chained}) => VlessSpec(
      id: tag,
      tag: tag,
      label: tag,
      server: '${tag.toLowerCase()}.example.com',
      port: 443,
      rawSource: '',
      uuid: '00000000-0000-0000-0000-000000000000',
      chained: chained,
    );

void main() {
  setUpAll(loadEngineSections);

  late Directory tmp;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('detour_modes_ui_');
    PathProviderPlatform.instance = _FakePathProvider(tmp.path);
    SettingsStorage.resetCacheForTesting();
  });
  tearDown(() async {
    SettingsStorage.resetCacheForTesting();
    try {
      await tmp.delete(recursive: true);
    } on FileSystemException {
      // запись хранилища ещё шла
    }
  });

  const titles = {
    DetourChainMode.replace: 'Replace existing',
    DetourChainMode.append: 'Add to all',
    DetourChainMode.onlyMissing: 'Only where missing',
  };

  // Replace existing сначала читает Направления из хранилища.
  Future<void> until(WidgetTester tester, bool Function() cond) async {
    for (var i = 0; i < 300 && !cond(); i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump();
    }
  }

  Future<SubscriptionEntry> open(WidgetTester tester,
      {required bool folder,
      bool chained = true,
      List<NodeSpec>? nodesOverride,
      NodeLink target = const NodeLink(tag: 'Mine'),
      DetourChainMode mode = DetourChainMode.append}) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final nodes = nodesOverride ?? [
      _node('Chained', chained: chained ? _node('Provider') : null),
      _node('Bare'),
    ];
    final policy = DetourPolicy(overrideDetour: target, chainMode: mode);
    final entry = SubscriptionEntry(
      list: folder
          ? FolderServers(
              id: 'fold-1',
              name: 'Fold',
              enabled: true,
              tagPrefix: '',
              detourPolicy: policy,
              members: [for (final n in nodes) FolderMember(raw: '', node: n)],
            )
          : SubscriptionServers(
              id: 'sub-1',
              name: 'Sub',
              enabled: true,
              tagPrefix: '',
              detourPolicy: policy,
              url: 'https://example.com/sub',
              nodes: nodes,
            ),
    );
    final mine = SubscriptionEntry(
      list: UserServer(
        id: 'srv',
        name: 'Mine',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        nodes: [_node('Mine')],
      ),
    );
    final c = SubscriptionController()..debugSetEntries([entry, mine]);
    await tester.pumpWidget(MaterialApp(
      home: folder
          ? FolderDetailScreen(entry: entry, controller: c)
          : SubscriptionDetailScreen(entry: entry, controller: c),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    return entry;
  }

  for (final folder in [false, true]) {
    final where = folder ? 'папка' : 'подписка';

    testWidgets('$where: выбор каждого варианта', (tester) async {
      final entry = await open(tester, folder: folder);
      expect(find.text('Add to all → Mine'), findsOneWidget,
          reason: 'умолчание');

      for (final mode in [
        DetourChainMode.onlyMissing,
        DetourChainMode.replace,
        DetourChainMode.append,
      ]) {
        await tester.tap(find.text(titles[mode]!));
        await until(tester, () => entry.detourChainMode == mode);
        await tester.pumpAndSettle();
        expect(entry.detourChainMode, mode);
        expect(entry.overrideDetour, const NodeLink(tag: 'Mine'));
        expect(
            tester
                .widget<RadioGroup<DetourChainMode>>(
                    find.byType(RadioGroup<DetourChainMode>))
                .groupValue,
            mode);
        for (final t in titles.entries) {
          expect(find.text('${t.value} → Mine'),
              t.key == mode ? findsOneWidget : findsNothing);
        }
        // Галки регистрации — пока промежуточные провайдера в пути.
        expect(find.text('Register detour servers'),
            mode == DetourChainMode.replace ? findsNothing : findsOneWidget);
      }
    });

    testWidgets('$where без своих цепочек: один пикер, без вариантов',
        (tester) async {
      await open(tester, folder: folder, chained: false);
      expect(find.text('Detour server'), findsOneWidget);
      for (final t in titles.values) {
        expect(find.text(t), findsNothing);
      }
    });
  }

  // Главное Направление как detour: у серверов со своим промежуточным Add to
  // all и Only where missing его не опустошают, Replace existing — опустошил бы.
  for (final folder in [false, true]) {
    for (final from in [DetourChainMode.append, DetourChainMode.onlyMissing]) {
      testWidgets(
          '${folder ? 'папка' : 'подписка'}: ${from.name} → Replace existing '
          'не оставляет главное Направление без серверов', (tester) async {
        await tester.runAsync(() => SettingsStorage.setDirections(const [
              Direction(tag: 'vpn-1', label: 'Main', nodeFilter: 'Chained'),
            ]));
        final entry = await open(tester,
            folder: folder,
            nodesOverride: [_node('Chained', chained: _node('Provider'))],
            target: const NodeLink(tag: 'vpn-1'),
            mode: from);
        await tester.tap(find.text(titles[DetourChainMode.replace]!));
        await until(tester, () => find.byType(SnackBar).evaluate().isNotEmpty);
        expect(entry.detourChainMode, from, reason: 'прежний вариант остаётся');
        final refusal = const MainDirectionWithoutServers('Main').render();
        expect(find.textContaining(refusal), findsOneWidget);
      });
    }
  }
}
