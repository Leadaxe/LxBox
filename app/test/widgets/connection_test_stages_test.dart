import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/diagnostics/connection_test.dart';
import 'package:lxbox/widgets/connection_test_stages.dart';

/// §774 — общий виджет этапов (вынесен из URL Check): дерево route → group →
/// dial, корневая причина раскрыта с ошибкой, ручное раскрытие сбрасывается
/// новым трейсом.
void main() {
  ConnectionTestTrace trace({int root = 0}) => ConnectionTestTrace()
    ..applyStage(const TestStage(
        id: 1, kind: 'route', subject: 'proxy', result: StageResult.ok))
    ..applyStage(const TestStage(
        id: 2,
        parent: 1,
        kind: 'group',
        subject: 'auto',
        startMs: 1,
        result: StageResult.ok))
    ..applyStage(TestStage(
        id: 3,
        parent: 2,
        kind: 'dial',
        subject: 'node-a',
        startMs: 2,
        result: root == 3 ? StageResult.failed : StageResult.ok,
        error: root == 3 ? 'connection refused' : ''))
    ..result = TestResult(rootCause: root);

  Future<void> pump(WidgetTester t, ConnectionTestTrace tr) => t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ConnectionTestStages(trace: tr, running: false),
            ),
          ),
        ),
      );

  testWidgets('этапы в порядке дерева', (t) async {
    await pump(t, trace());
    expect(find.textContaining('route'), findsOneWidget);
    expect(find.textContaining('group'), findsOneWidget);
    expect(find.textContaining('dial'), findsOneWidget);
    final y = [
      for (final k in ['route', 'group', 'dial'])
        t.getTopLeft(find.textContaining(k)).dy,
    ];
    expect(y[0] < y[1] && y[1] < y[2], isTrue);
    expect(find.text('connection refused'), findsNothing);
  });

  testWidgets('корневая причина раскрыта с ошибкой', (t) async {
    await pump(t, trace(root: 3));
    expect(find.text('connection refused'), findsOneWidget);
  });

  testWidgets('раскрытие по тапу сбрасывается новым трейсом', (t) async {
    await pump(t, trace());
    await t.tap(find.textContaining('route'));
    await t.pump();
    expect(find.byIcon(Icons.expand_less), findsOneWidget);
    await pump(t, trace());
    expect(find.byIcon(Icons.expand_less), findsNothing);
  });
}
