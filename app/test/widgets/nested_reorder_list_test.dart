import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/widgets/nested_reorder_list.dart';
import 'package:lxbox/widgets/reorder_grab_strip.dart';

/// Длинный список внутри прокручиваемого экрана: строку уносят дальше видимой
/// части одним движением.
void main() {
  late List<int> order;
  late ScrollController scroll;

  Future<void> pump(WidgetTester tester, {bool longPress = false}) async {
    order = List.generate(40, (i) => i);
    scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (_, setState) => ListView(
            controller: scroll,
            children: [
              const SizedBox(height: 100, child: Text('head')),
              NestedReorderList(
                itemCount: order.length,
                longPress: longPress,
                onReorderItem: (from, to) =>
                    setState(() => order.insert(to, order.removeAt(from))),
                itemBuilder: (_, i) => SizedBox(
                  key: ValueKey(order[i]),
                  height: 60,
                  child: Row(children: [
                    ReorderGrabStrip(index: i),
                    Text('row ${order[i]}'),
                  ]),
                ),
              ),
              const SizedBox(height: 100, child: Text('tail')),
            ],
          ),
        ),
      ),
    ));
  }

  /// Держит строку у края экрана, пока он прокручивается.
  Future<void> dragToEdge(WidgetTester tester, int row, double y) async {
    final strip = find.descendant(
        of: find.byKey(ValueKey(row)), matching: find.byType(ReorderGrabStrip));
    final start = tester.getCenter(strip);
    final g = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 50));
    for (var i = 1; i <= 10; i++) {
      await g.moveTo(Offset(start.dx, start.dy + (y - start.dy) * i / 10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g.up();
    await tester.pumpAndSettle();
  }

  testWidgets('вниз: экран прокрутился, строка встала за видимой частью',
      (tester) async {
    await pump(tester);
    await dragToEdge(tester, 0, 595);
    expect(scroll.offset, greaterThan(300));
    // Без прокрутки дальше восьмой строки её не унести.
    expect(order.indexOf(0), greaterThan(12));
    expect(order.toSet(), hasLength(40));
  });

  testWidgets('вверх: то же с конца списка', (tester) async {
    await pump(tester);
    // Высота экрана уточняется, когда до хвоста дошли.
    for (var i = 0; i < 3; i++) {
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pump();
    }
    await dragToEdge(tester, 39, 5);
    expect(order.indexOf(39), lessThan(27));
    expect(order.toSet(), hasLength(40));
  });

  testWidgets('без края: на две строки вниз, экран стоит', (tester) async {
    await pump(tester);
    final strip = find.descendant(
        of: find.byKey(const ValueKey(1)),
        matching: find.byType(ReorderGrabStrip));
    await tester.timedDrag(
        strip, const Offset(0, 125), const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(order.take(5), [0, 2, 3, 1, 4]);
    expect(scroll.offset, 0);
  });

  testWidgets('долгое нажатие по строке берёт её, только если разрешено',
      (tester) async {
    for (final allowed in [true, false]) {
      await pump(tester, longPress: allowed);
      final g = await tester.startGesture(tester.getCenter(find.text('row 1')));
      await tester.pump(const Duration(milliseconds: 700));
      await g.moveBy(const Offset(0, 40));
      await tester.pump(const Duration(milliseconds: 100));
      await g.up();
      await tester.pumpAndSettle();
      expect(order.indexOf(1), allowed ? 2 : 1);
    }
  });
}
