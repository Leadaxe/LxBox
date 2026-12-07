import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/screens/home/widgets/rule_targets_snack.dart';
import 'package:lxbox/services/builder/build_config.dart'
    show CapturedTarget, DroppedRuleTarget;

// Всплывашка итога сборки на Home показывает только результат последней
// сборки: прежняя (с кнопкой Show) не висит перед очередью и закрывается
// новой; пустой итог закрывает прежнюю; уход со сцены (смена воркспейса)
// её закрывает.

void main() {
  late BuildContext ctx;
  Widget app() => MaterialApp(
        home: Scaffold(
          body: Builder(builder: (c) {
            ctx = c;
            return const SizedBox();
          }),
        ),
      );

  const stale = [
    DroppedRuleTarget(rule: 'R1', target: 'Gone1'),
    DroppedRuleTarget(rule: 'R2', target: 'Gone2'),
    DroppedRuleTarget(rule: 'R3', target: 'Gone3'),
  ];

  testWidgets('вторая сборка без битых правил — только свежий route_final',
      (tester) async {
    await tester.pumpWidget(app());
    final snack = RuleTargetsSnack();

    snack.show(ctx, rules: stale, dns: const [], missingFinal: 'Nope4');
    await tester.pumpAndSettle();
    expect(find.textContaining('Nope4'), findsOneWidget);
    expect(find.text('Show'), findsOneWidget);

    snack.show(ctx, rules: const [], dns: const [], missingFinal: 'Nope5');
    await tester.pumpAndSettle();
    expect(find.textContaining('Nope4'), findsNothing);
    expect(find.textContaining('Nope5'), findsOneWidget);
    expect(find.text('Show'), findsNothing);

    // Таймаут работает: всплывашка без ручного закрытия уходит.
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    expect(find.textContaining('Nope5'), findsNothing);
  });

  testWidgets('всплывашка с Show уходит по таймауту, не держит очередь',
      (tester) async {
    await tester.pumpWidget(app());
    RuleTargetsSnack()
        .show(ctx, rules: stale, dns: const [], missingFinal: 'Nope4');
    await tester.pumpAndSettle();
    expect(find.textContaining('Nope4'), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    expect(find.textContaining('Nope4'), findsNothing);
  });

  testWidgets('пустой итог и dismiss закрывают прежнюю', (tester) async {
    await tester.pumpWidget(app());
    final snack = RuleTargetsSnack();
    snack.show(ctx, rules: stale, dns: const [], missingFinal: 'Nope4');
    await tester.pumpAndSettle();
    snack.show(ctx, rules: const [], dns: const [], missingFinal: null);
    await tester.pumpAndSettle();
    expect(find.textContaining('Nope4'), findsNothing);

    snack.show(ctx, rules: const [], dns: const [], missingFinal: 'Nope6');
    await tester.pumpAndSettle();
    snack.dismiss();
    await tester.pumpAndSettle();
    expect(find.textContaining('Nope6'), findsNothing);
  });

  // Задача 790 — тег сервера забрал узел подписки: правило снято,
  // всплывашка называет его и открывает запись реестра по Show.
  testWidgets('перехваченная цель — строка и Show', (tester) async {
    await tester.pumpWidget(app());
    RuleTargetsSnack().show(ctx,
        rules: const [],
        dns: const [],
        missingFinal: null,
        captured: const [
          CapturedTarget(owner: 'To NL', target: 'NL', source: 'Work'),
        ]);
    await tester.pumpAndSettle();
    expect(find.textContaining('Rule "To NL" was left out: its target "NL"'),
        findsOneWidget);
    expect(find.text('Show'), findsOneWidget);
  });
}
