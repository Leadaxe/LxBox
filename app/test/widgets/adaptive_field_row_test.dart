import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/widgets/adaptive_field_row.dart';

// 782 — подписи пары полей при крупном шрифте не обрезаются: поля встают
// столбцом, текст подписи целиком.

Future<void> _pump(WidgetTester tester, double scale, List<String> labels) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.625; // 411 × 914 dp
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: AdaptiveFieldRow(
              labels: labels,
              children: [
                for (final l in labels)
                  Expanded(
                    child: TextField(
                      controller: TextEditingController(text: '0'),
                      decoration: InputDecoration(
                          labelText: l,
                          border: const OutlineInputBorder(),
                          isDense: true),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

// В тестах шрифт FlutterTest: глифы квадратные, реальную ширину подписи он не
// моделирует — тест проверяет решение «ряд / столбец», ширину на настоящем
// шрифте проверяет эмулятор.
void main() {
  testWidgets('короткие подписи — в ряд', (tester) async {
    await _pump(tester, 1.0, const ['Size', 'Tol']);
    final a = tester.getRect(find.byType(TextField).first);
    final b = tester.getRect(find.byType(TextField).last);
    expect(a.top, b.top);
    expect(b.left, greaterThan(a.right));
  });

  testWidgets('подпись не помещается в долю ширины — столбцом во всю ширину',
      (tester) async {
    await _pump(tester, 1.5, const ['Size', 'Pool tolerance (ms)']);
    final a = tester.getRect(find.byType(TextField).first);
    final b = tester.getRect(find.byType(TextField).last);
    expect(b.top, greaterThan(a.bottom));
    expect(a.width, b.width);
    expect(a.width, greaterThan(370));
  });
}
