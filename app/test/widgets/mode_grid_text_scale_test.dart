import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/widgets/urltest_mode_picker.dart';

// 782 — сетка режимов при крупном шрифте: подпись в две строки не срезается
// кнопкой (сегмент выше текста на вертикальный отступ подписи).

void main() {
  testWidgets('шрифт 1.5: кнопка выше двухстрочной подписи', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    const label = 'резерв по приоритету';
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(
            textScaler: TextScaler.linear(1.5), size: Size(411, 914)),
        child: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: ModeGrid<int>(
              options: const [
                ModeGridOption(0, 'самый быстрый узел', Icons.bolt),
                ModeGridOption(1, 'пул балансировки', Icons.bolt),
                ModeGridOption(2, 'держать до отказа', Icons.bolt),
                ModeGridOption(3, label, Icons.bolt),
              ],
              selected: 0,
              onSelected: (_) {},
            ),
          ),
        ),
      ),
    ));
    final text = tester.getRect(find.text(label));
    final button = tester.getRect(find
        .ancestor(of: find.text(label), matching: find.byType(TextButton))
        .first);
    expect(text.height, greaterThan(30)); // две строки
    expect(text.top - button.top, greaterThanOrEqualTo(6));
    expect(button.bottom - text.bottom, greaterThanOrEqualTo(6));
  });
}
