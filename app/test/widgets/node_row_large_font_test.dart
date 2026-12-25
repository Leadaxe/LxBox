import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/widgets/node_row.dart';
import 'package:lxbox/widgets/node_view_item.dart';

/// Крупный шрифт телефона не обрезает вторую строку сервера.
void main() {
  Widget host(double scale) => MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: NodeRow(
                item: const NodeViewItem(
                  tag: 'Tallinn',
                  active: false,
                  highlighted: false,
                  delay: 158,
                  pingBusy: false,
                  endpointState: '',
                  tunnelUp: true,
                  busy: false,
                  urltestNow: null,
                  hasDetour: false,
                  protocolLabel: 'VMess·tcp·TLS',
                ),
                onHighlight: () {},
                onActivate: () {},
                onPing: () {},
              ),
            ),
          ),
        ),
      );

  testWidgets('обычный шрифт: высота прежняя', (tester) async {
    await tester.pumpWidget(host(1));
    expect(tester.getSize(find.byType(NodeRow)).height, 56);
  });

  for (final scale in [1.3, 1.5, 2.0]) {
    testWidgets('шрифт $scale: обе строки внутри', (tester) async {
      await tester.pumpWidget(host(scale));
      expect(tester.takeException(), isNull);
      final row = tester.getRect(find.byType(NodeRow));
      for (final text in ['Tallinn', 'VMess·tcp·TLS']) {
        final rect = tester.getRect(find.text(text));
        expect(rect.top, greaterThanOrEqualTo(row.top));
        expect(rect.bottom, lessThanOrEqualTo(row.bottom));
      }
    });
  }
}
