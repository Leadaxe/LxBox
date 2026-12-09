import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/screens/stats_screen/overview_tab.dart';
import 'package:lxbox/services/rule_hits.dart';

// §771 — вкладка Stats: пока счётчиков правил нет (первый опрос после
// включения VPN, VPN выключен), вместо них — «All rules» без строк, а не
// старая карточка распределения; она остаётся только для ядра без счётчиков.
void main() {
  Future<void> pump(WidgetTester tester, RuleHitsSnapshot? hits) =>
      tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: OverviewTab(
            loading: false,
            groups: const {},
            totalUp: 0,
            totalDown: 0,
            totalConns: 1,
            memory: 0,
            goroutines: 0,
            connectionsIn: 0,
            connectionsOut: 0,
            byRule: const {'final': 1},
            detourChain: (_) => const [],
            ruleHits: hits,
          ),
        ),
      ));

  testWidgets('no counters yet → All rules without rows', (tester) async {
    await pump(tester, null);
    expect(find.byKey(const ValueKey('rule-hits-pending')), findsOneWidget);
    expect(find.text('All rules'), findsOneWidget);
    expect(find.text('By routing rule'), findsNothing);
  });

  testWidgets('core without counters → the distribution card',
      (tester) async {
    await pump(tester, const RuleHitsSnapshot.unsupported());
    expect(find.text('By routing rule'), findsOneWidget);
    expect(find.byKey(const ValueKey('rule-hits-pending')), findsNothing);
  });
}
