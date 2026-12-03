import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/screens/node_filter_picker_screen.dart';

// §702 — пикер фильтра Направления: тап эмодзи пишет его в OR-паттерн и
// меняет счётчик, повторный тап убирает, инверсия переворачивает отметки,
// ✓ возвращает паттерн и инверсию.

const _pool = ['🇩🇪 Berlin', '🇩🇪 Munich', '🇳🇱 Amsterdam', '🇺🇸 NYC'];

void main() {
  testWidgets('emoji toggle, invert and apply', (tester) async {
    NodeFilterPick? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (ctx) => TextButton(
          onPressed: () async {
            result = await Navigator.push<NodeFilterPick>(
              ctx,
              MaterialPageRoute(
                builder: (_) => const NodeFilterPickerScreen(
                    pattern: '', invert: false, pool: _pool),
              ),
            );
          },
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('4 / 4 match'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilterChip, '🇩🇪 2'));
    await tester.pump();
    expect(find.widgetWithText(TextField, '🇩🇪'), findsOneWidget);
    expect(find.text('2 / 4 match'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilterChip, '🇳🇱 1'));
    await tester.pump();
    expect(find.widgetWithText(TextField, '🇩🇪|🇳🇱'), findsOneWidget);
    expect(find.text('3 / 4 match'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilterChip, '🇩🇪 2'));
    await tester.pump();
    expect(find.widgetWithText(TextField, '🇳🇱'), findsOneWidget);
    expect(find.text('1 / 4 match'), findsOneWidget);

    await tester.tap(find.text('!'));
    await tester.pump();
    expect(find.text('3 / 4 match'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.check));
    await tester.pumpAndSettle();
    expect(result?.pattern, '🇳🇱');
    expect(result?.invert, isTrue);
  });

  testWidgets('033 P11 — выключенные узлы называются «· N off», не голое 0 / 0',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: NodeFilterPickerScreen(
        pattern: 'nl',
        invert: false,
        pool: [],
        off: ['NL a', 'nl b', 'de c'],
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('0 / 0 match · 2 off'), findsOneWidget);
    // Выключенные видны серыми с пометкой: совпавшие и нет.
    expect(find.byKey(const ValueKey('node-filter-off-NL a')), findsOneWidget);
    expect(find.byKey(const ValueKey('node-filter-off-de c')), findsOneWidget);
    expect(find.text('disabled'), findsNWidgets(3));
  });
}
