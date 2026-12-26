import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/subscription_meta.dart';
import 'package:lxbox/screens/subscription_detail_screen.dart';
import 'package:lxbox/screens/subscription_detail_screen/widgets/subscription_meta.dart'
    as header;
import 'package:lxbox/services/settings_storage.dart';

import '../parser/engine_test_setup.dart';

/// Задача 780 — экран подписки: блок сведений уезжает вместе со списком,
/// когда под ним помещается меньше 5 строк узлов.
const _announce = 'One\nTwo\nThree\nFour';

SubscriptionServers _sub() =>
    SubscriptionServers(
      id: 'sub-1',
      name: 'Sub',
      enabled: true,
      tagPrefix: '',
      detourPolicy: DetourPolicy.defaults,
      url: 'https://example.com/sub',
      meta: const SubscriptionMeta(announce: _announce),
      nodes: [
        for (var i = 0; i < 30; i++)
          VlessSpec(
            id: 'n$i',
            tag: 'N$i',
            label: 'N$i',
            server: 's$i.example.com',
            port: 443,
            rawSource: '',
            uuid: '00000000-0000-0000-0000-000000000000',
          ),
      ],
    );

void main() {
  setUpAll(loadEngineSections);
  const ppChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('lxbox_sub_header_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ppChannel, (call) async => tmp.path);
    SettingsStorage.resetCacheForTesting();
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ppChannel, null);
    SettingsStorage.resetCacheForTesting();
    await tmp.delete(recursive: true);
  });

  Future<void> resize(WidgetTester tester, double height) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(400, height);
    await tester.pumpAndSettle();
  }

  Future<SubscriptionEntry> open(WidgetTester tester, double height) async {
    addTearDown(tester.view.reset);
    await resize(tester, height);
    final sub = SubscriptionEntry(list: _sub());
    final c = SubscriptionController()..debugSetEntries([sub]);
    await tester.pumpWidget(MaterialApp(
        home: SubscriptionDetailScreen(entry: sub, controller: c)));
    await tester.pumpAndSettle();
    return sub;
  }

  final meta = find.byType(header.SubscriptionMeta, skipOffstage: false);
  final list = find.byType(CustomScrollView);
  bool pinned() => find
      .descendant(of: list, matching: meta, skipOffstage: false)
      .evaluate()
      .isEmpty;
  double y(WidgetTester tester, String node) =>
      tester.getTopLeft(find.text(node)).dy;

  testWidgets('exactly 5 rows — pinned, one pixel less — scrolls away',
      (tester) async {
    await open(tester, 900);
    expect(pinned(), isTrue);
    final top = tester.getTopLeft(list).dy;
    final row = y(tester, 'N1') - y(tester, 'N0');
    await resize(tester, top + 5 * row);
    expect(pinned(), isTrue);
    await tester.drag(list, const Offset(0, -150));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(meta).dy, 104, reason: 'закреплена');

    await resize(tester, top + 5 * row - 1);
    expect(pinned(), isFalse);
    await tester.drag(list, const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(list).dy, 104, reason: 'список под вкладками');
    expect(tester.getBottomLeft(meta).dy, lessThan(104), reason: 'уехал');
    expect(find.text('Settings'), findsOneWidget, reason: 'вкладки на месте');
  });

  testWidgets('landscape: the block does not overflow, nodes are reachable',
      (tester) async {
    await open(tester, 900);
    await resize(tester, 300);
    expect(tester.takeException(), isNull);
    expect(pinned(), isFalse);
    await tester.scrollUntilVisible(find.text('N29'), 200,
        scrollable: find.descendant(
            of: list, matching: find.byType(Scrollable)).first);
  });

  testWidgets('a block that changes its height keeps the rows in place',
      (tester) async {
    final sub = await open(tester, 560);
    expect(pinned(), isFalse);
    await tester.drag(list, const Offset(0, -500));
    await tester.pumpAndSettle();
    final node = find
        .textContaining(RegExp(r'^N\d+$'))
        .hitTestable()
        .evaluate()
        .map((e) => (e.widget as Text).data!)
        .elementAt(2);
    final before = y(tester, node);
    // Под блоком появилась пометка «detour is not applied».
    sub.overrideDetour = const NodeLink(tag: 'vpn-1');
    await tester.pumpAndSettle();
    expect(y(tester, node), moreOrLessEquals(before, epsilon: 1));
  });

  testWidgets('tabs and back: the list starts from the block again', (tester) async {
    await open(tester, 560);
    await tester.drag(list, const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(meta).dy, lessThan(104));
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nodes'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(pinned(), isFalse);
    expect(tester.getTopLeft(meta).dy, 104);
  });
}
