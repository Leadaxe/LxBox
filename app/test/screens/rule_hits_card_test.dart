import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/screens/stats_screen/rule_hits_card.dart';
import 'package:lxbox/services/rule_hits.dart';
import 'package:lxbox/services/rule_name_resolver.dart';

// §771 — карточка «By routing rule» по счётчикам ядра: правила, через которые
// шёл трафик с запуска VPN, и фильтр «Never matched».
void main() {
  setUp(() {
    RuleNameResolver.I.setRules([
      CustomRuleJson(id: 'a', name: 'Alpha', json: '{"outbound":"x"}'),
      CustomRuleJson(id: 'b', name: 'Beta', json: '{"outbound":"y"}'),
      CustomRuleJson(id: 'c', name: 'Gamma', json: '{"outbound":"z"}'),
    ]);
  });
  tearDown(RuleNameResolver.I.clear);

  Future<void> pump(WidgetTester tester, RuleHitsSnapshot s) =>
      tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: RuleHitsCard(snapshot: s)),
        ),
      ));

  testWidgets('rules with traffic are listed, zeros behind the filter',
      (tester) async {
    await pump(
      tester,
      const RuleHitsSnapshot(
        status: RuleHitsStatus.ready,
        byRule: {
          'a': RuleHits(route: 5, upload: 100, download: 2000),
          'b': RuleHits(route: 0),
          'c': RuleHits(route: 1, upload: 10, download: 10),
        },
        routeFinal: RuleHits(route: 3, upload: 1, download: 1),
      ),
    );
    expect(find.byKey(const ValueKey('rule-hits-row-Alpha')), findsOneWidget);
    expect(find.byKey(const ValueKey('rule-hits-row-Gamma')), findsOneWidget);
    expect(find.text('Beta'), findsNothing);
    expect(find.text('Never matched (1)'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('rule-hits-never-matched')));
    await tester.pump();
    expect(find.text('Beta'), findsOneWidget);
    expect(find.byKey(const ValueKey('rule-hits-row-Alpha')), findsNothing);
  });

  testWidgets('stale config shows the reconnect line', (tester) async {
    await pump(tester, const RuleHitsSnapshot.reconnect());
    expect(find.byKey(const ValueKey('rule-hits-reconnect')), findsOneWidget);
  });

  testWidgets('tap on the numbers switches to percent', (tester) async {
    await pump(
      tester,
      const RuleHitsSnapshot(
        status: RuleHitsStatus.ready,
        byRule: {
          'a': RuleHits(route: 3, upload: 50, download: 50),
          'c': RuleHits(route: 1, upload: 50, download: 50),
        },
      ),
    );
    expect(find.text('⚡3'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('rule-hits-values-Alpha')));
    await tester.pump();
    expect(find.text('⚡75%'), findsOneWidget);
    expect(find.text('50%'), findsNWidgets(2));
  });
}
