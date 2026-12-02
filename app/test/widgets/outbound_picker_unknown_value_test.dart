import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/screens/custom_rule_edit/edit_controller.dart';
import 'package:lxbox/widgets/outbound_picker.dart';

// Задача 782, проверка на эмуляторе: правило из бэкапа с целью-группой
// Failover. Пикер цели групп не предлагает, но существующую цель показывает
// как есть, а не первым вариантом (`direct`), и сохранение без правки цели её
// не переписывает.
void main() {
  const options = [
    OutboundOption(value: 'direct-out', label: 'direct'),
    OutboundOption(value: 'vpn-1', label: 'VPN'),
  ];

  for (final dense in [true, false]) {
    testWidgets('цель не из вариантов — показана своим тегом (dense: $dense)',
        (tester) async {
      String? picked;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: OutboundPicker(
            value: 'Failover',
            options: options,
            dense: dense,
            onChanged: (v) => picked = v,
          ),
        ),
      ));
      expect(find.text('Failover'), findsOneWidget);
      expect(find.text('direct'), findsNothing);
      expect(picked, isNull);
    });
  }

  test('редактор: сохранение без правки цели оставляет Failover', () {
    final c = CustomRuleEditController(
      initial: CustomRuleTree.flat(
          id: 'r1', name: 'r', domains: ['a.test'], outbound: 'Failover'),
      preset: null,
      existingNames: const {},
    );
    expect(c.outbound, 'Failover');
    expect((c.snapshot() as CustomRuleTree).outbound, 'Failover');
  });
}
