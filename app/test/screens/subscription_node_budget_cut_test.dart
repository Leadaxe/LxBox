import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/screens/subscription_detail_screen/widgets/subscription_meta.dart';
import 'package:lxbox/screens/subscriptions_screen/widgets/subscription_entry_tile.dart';

import '../parser/engine_test_setup.dart';

/// Бюджет узлов — обрезка подписки объяснена одним текстом: строкой на
/// экране подписки (тап — к бюджету в настройках) и подсказкой значка в
/// списке по короткому тапу.
void main() {
  setUpAll(loadEngineSections);
  tearDownAll(unloadEngineSections);

  const regular = 'Showing 448 of 594 nodes: '
      'the node budget (1000) is shared by all subscriptions';
  const manual =
      'No nodes shown: manual servers use the whole node budget (1000)';

  SubscriptionEntry subEntry({required int kept, int total = 594}) =>
      SubscriptionEntry(
        list: SubscriptionServers(
          id: 's1',
          name: 'sub',
          enabled: true,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
          url: 'https://example.com/sub',
          lastNodeCount: kept,
          totalNodeCount: total,
        ),
        nodeCount: kept,
      );

  SubscriptionController controllerWith(List<SubscriptionEntry> entries) =>
      SubscriptionController()..debugSetEntries(entries);

  group('экран подписки', () {
    Future<int Function()> pumpMeta(WidgetTester tester,
        SubscriptionEntry entry, {SubscriptionController? controller}) async {
      var taps = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SubscriptionMeta(
            entry: entry,
            onOpenUrl: (_) async {},
            controller: controller,
            onOpenNodeBudget: () => taps++,
          ),
        ),
      ));
      return () => taps;
    }

    testWidgets('обрезка: строка с пояснением, тап — к бюджету',
        (tester) async {
      final taps = await pumpMeta(tester, subEntry(kept: 448));
      expect(find.text(regular), findsOneWidget);
      await tester.tap(find.text(regular));
      expect(taps(), 1);
    });

    testWidgets('бюджет занят ручными серверами — своё пояснение',
        (tester) async {
      // Глобальный бюджет не трогаем: его слушают контроллеры соседних
      // тестов бандла CI, пересчёт оставил бы таймеры.
      final entry = subEntry(kept: 0);
      await pumpMeta(tester, entry,
          controller: _ManualBudgetFull()..debugSetEntries([entry]));
      expect(find.text(manual), findsOneWidget);
    });

    testWidgets('без обрезки — строки нет', (tester) async {
      await pumpMeta(tester, subEntry(kept: 594));
      expect(find.byKey(const ValueKey('subscription-node-budget-cut')),
          findsNothing);
    });
  });

  group('строка списка', () {
    testWidgets('короткий тап по значку — то же пояснение, подписка не '
        'открывается', (tester) async {
      final entry = subEntry(kept: 448);
      var opened = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SubscriptionEntryTile(
            entry: entry,
            subController: controllerWith([entry]),
            dragIndex: 0,
            onToggle: () {},
            onLaunchUrl: (_) {},
            onLongPress: (_) {},
            onTap: (_) => opened++,
          ),
        ),
      ));
      expect(find.text(regular), findsNothing);
      await tester.tap(find.byKey(const ValueKey('entry-node-budget-cut')));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text(regular), findsOneWidget);
      expect(opened, 0);
      await tester.pump(const Duration(seconds: 6));
    });
  });
}

/// Ручные серверы заняли весь бюджет.
class _ManualBudgetFull extends SubscriptionController {
  @override
  bool get nodeBudgetUsedByManual => true;
}
