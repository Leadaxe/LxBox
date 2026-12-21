import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/widgets/node_row.dart';
import 'package:lxbox/widgets/node_view_item.dart';

/// Обращение 262 — у Направления внутри Направления после тега видно, что
/// в нём выбрано: «vpn-3» и «→ Direct».
void main() {
  NodeViewItem item({String? selected}) => NodeViewItem(
        tag: 'vpn-3',
        displayLabel: '4warp proxy',
        active: false,
        highlighted: false,
        delay: -1,
        pingBusy: false,
        endpointState: '',
        tunnelUp: true,
        busy: false,
        urltestNow: null,
        selectedLabel: selected,
        hasDetour: false,
        protocolLabel: 'vpn-3',
      );

  Widget host(NodeViewItem i) => MaterialApp(
        home: Scaffold(
          body: NodeRow(
            item: i,
            onHighlight: () {},
            onActivate: () {},
            onPing: () {},
          ),
        ),
      );

  testWidgets('выбор показан после тега', (tester) async {
    await tester.pumpWidget(host(item(selected: 'Direct')));
    expect(find.text('vpn-3'), findsOneWidget);
    expect(find.text('→ Direct'), findsOneWidget);
  });

  testWidgets('без выбора строка как была', (tester) async {
    await tester.pumpWidget(host(item()));
    expect(find.text('vpn-3'), findsOneWidget);
    expect(find.textContaining('→'), findsNothing);
  });
}
