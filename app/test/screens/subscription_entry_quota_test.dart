import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/subscription_meta.dart';
import 'package:lxbox/screens/subscriptions_screen/widgets/subscription_entry_tile.dart';

import '../parser/engine_test_setup.dart';

/// Задача 812 — лимит трафика и срок подписки видны в строке списка Servers.
void main() {
  setUpAll(loadEngineSections);
  tearDownAll(unloadEngineSections);

  const gb = 1024 * 1024 * 1024;

  Future<void> pumpTile(WidgetTester tester, SubscriptionMeta? meta) async {
    final entry = SubscriptionEntry(
      list: SubscriptionServers(
        id: 's1',
        name: 'sub',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        url: 'https://example.com/sub',
        lastNodeCount: 4,
        meta: meta,
      ),
      nodeCount: 4,
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SubscriptionEntryTile(
          entry: entry,
          subController: SubscriptionController()..debugSetEntries([entry]),
          dragIndex: 0,
          onToggle: () {},
          onLaunchUrl: (_) {},
          onLongPress: (_) {},
          onTap: (_) {},
        ),
      ),
    ));
  }

  testWidgets('лимит и срок — второй строкой, словами экрана подписки',
      (tester) async {
    final expire = DateTime.now().add(const Duration(days: 18, hours: 1));
    await pumpTile(
        tester,
        SubscriptionMeta(
          uploadBytes: 2 * gb,
          downloadBytes: 10 * gb,
          totalBytes: 50 * gb,
          expireTimestamp: expire.millisecondsSinceEpoch ~/ 1000,
        ));
    expect(find.text('12.00 GB / 50.00 GB used'), findsOneWidget);
    expect(find.text('18 days left'), findsOneWidget);
  });

  testWidgets('только срок — без расхода; срок вышел — Expired',
      (tester) async {
    await pumpTile(tester, const SubscriptionMeta(expireTimestamp: 1000));
    expect(find.byKey(const ValueKey('entry-traffic-quota')), findsNothing);
    expect(find.text('Expired'), findsOneWidget);
  });

  testWidgets('провайдер ничего не прислал — строки нет', (tester) async {
    await pumpTile(tester, null);
    expect(find.byKey(const ValueKey('entry-traffic-quota')), findsNothing);
    expect(find.byKey(const ValueKey('entry-expire')), findsNothing);
  });
}
