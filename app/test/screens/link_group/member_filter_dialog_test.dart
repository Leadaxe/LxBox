import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/link_group.dart';
import 'package:lxbox/screens/link_group/member_filter_dialog.dart';

// 033 P11 — окно «Nodes from»: выключенные узлы контейнера считаются
// «· N off» и видны в списке серыми с пометкой (решение владельца 03.12).

void main() {
  testWidgets('выключенный контейнер: счёт «· N off» и серые строки',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: GroupMemberFilterDialog(
          member: GroupMember.subscription('S1', filter: 'nl'),
          containerName: 'Liberty',
          pool: const [],
          off: const ['NL a', 'de b', 'nl c'],
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Nodes from Liberty'), findsOneWidget);
    expect(find.text('No nodes match · 2 off'), findsOneWidget);
    expect(find.byKey(const ValueKey('member-filter-off-NL a')), findsOneWidget);
    expect(find.byKey(const ValueKey('member-filter-off-nl c')), findsOneWidget);
    expect(find.byKey(const ValueKey('member-filter-off-de b')), findsNothing);
  });
}
