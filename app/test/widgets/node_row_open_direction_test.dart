import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/widgets/node_row.dart';
import 'package:lxbox/widgets/node_view_item.dart';

/// Обращение 263 — «Open direction» в меню долгого нажатия: пункт есть
/// только у строки-Направления (передан колбэк), у обычного узла его нет.
void main() {
  NodeViewItem item({bool tunnelUp = true}) => NodeViewItem(
    tag: 'vpn-2',
    displayLabel: 'VPN warp',
    active: false,
    highlighted: false,
    delay: null,
    pingBusy: false,
    tunnelUp: tunnelUp,
    busy: false,
    urltestNow: null,
    hasDetour: false,
    outboundType: 'selector',
    protocolLabel: null,
  );

  Widget host(NodeViewItem i, {VoidCallback? onOpen,
          VoidCallback? onCopy,
          VoidCallback? onHighlight}) =>
      MaterialApp(
    home: Scaffold(
      body: NodeRow(
        item: i,
        onHighlight: onHighlight ?? () {},
        onActivate: () {},
        onPing: () {},
        onOpenDirection: onOpen,
        onCopyUri: onCopy,
      ),
    ),
  );

  testWidgets('строка-Направление: пункт зовёт колбэк', (tester) async {
    var taps = 0;
    await tester.pumpWidget(host(item(), onOpen: () => taps++));
    await tester.longPress(find.byType(NodeRow));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open direction'));
    await tester.pumpAndSettle();
    expect(taps, 1);
  });

  testWidgets('обычный узел: пункта нет', (tester) async {
    await tester.pumpWidget(host(item()));
    await tester.longPress(find.byType(NodeRow));
    await tester.pumpAndSettle();
    expect(find.text('Open direction'), findsNothing);
    expect(find.text('Ping'), findsOneWidget);
  });

  testWidgets('без туннеля пункт неактивен', (tester) async {
    var taps = 0;
    await tester.pumpWidget(host(item(tunnelUp: false), onOpen: () => taps++));
    await tester.longPress(find.byType(NodeRow));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open direction'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(taps, 0);
  });

  testWidgets('строка-Направление без ссылки: нет Copy URI и лишнего разделителя',
      (tester) async {
    await tester.pumpWidget(host(item(), onOpen: () {}));
    await tester.longPress(find.byType(NodeRow));
    await tester.pumpAndSettle();
    expect(find.text('Copy URI'), findsNothing);
    expect(find.byType(PopupMenuDivider), findsNothing);
  });

  testWidgets('обычный узел со ссылкой: Copy URI есть', (tester) async {
    await tester.pumpWidget(host(item(), onCopy: () {}));
    await tester.longPress(find.byType(NodeRow));
    await tester.pumpAndSettle();
    expect(find.text('Copy URI'), findsOneWidget);
  });

  testWidgets('двойное нажатие: подсветка сразу, второе открывает Направление',
      (tester) async {
    var lit = 0, opened = 0;
    await tester.pumpWidget(
        host(item(), onOpen: () => opened++, onHighlight: () => lit++));
    await tester.tap(find.text('VPN warp'));
    expect((lit, opened), (1, 0), reason: 'первое нажатие не ждёт второго');
    await tester.pump(const Duration(milliseconds: 150));
    await tester.tap(find.text('VPN warp'));
    expect((lit, opened), (1, 1));
  });

  testWidgets('два медленных нажатия Направление не открывают', (tester) async {
    var lit = 0, opened = 0;
    await tester.pumpWidget(
        host(item(), onOpen: () => opened++, onHighlight: () => lit++));
    await tester.tap(find.text('VPN warp'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('VPN warp'));
    expect((lit, opened), (2, 0));
  });

  testWidgets('обычный узел и туннель выключен: оба нажатия — подсветка',
      (tester) async {
    var lit = 0, opened = 0;
    await tester.pumpWidget(host(item(), onHighlight: () => lit++));
    await tester.tap(find.text('VPN warp'));
    await tester.tap(find.text('VPN warp'));
    expect(lit, 2);
    await tester.pumpWidget(host(item(tunnelUp: false),
        onOpen: () => opened++, onHighlight: () => lit++));
    await tester.tap(find.text('VPN warp'));
    await tester.tap(find.text('VPN warp'));
    expect((lit, opened), (4, 0));
  });
}
