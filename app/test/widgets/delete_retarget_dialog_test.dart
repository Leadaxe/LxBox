import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/widgets/delete_retarget_dialog.dart';
import 'package:lxbox/widgets/outbound_picker.dart';

// Задача 783 — подтверждение удаления: выбор одной цели замены есть, только
// когда на удаляемое указывают правила, route_final или DNS; по умолчанию
// vpn-1, пункта «без цели» нет.

const _options = [
  OutboundOption(value: 'direct-out', label: 'direct'),
  OutboundOption(value: 'vpn-1', label: 'VPN'),
  OutboundOption(value: 'vpn-3', label: 'Third'),
  OutboundOption(value: 'block', label: 'block'),
];

Future<String?> _open(WidgetTester tester, DeleteRefs refs,
    {Future<void> Function()? act}) async {
  String? result = 'unset';
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => ElevatedButton(
        onPressed: () async {
          result = await showDeleteRetargetDialog(
            context,
            title: 'Delete direction?',
            lead: 'Direction "Aux" will be deleted.',
            refs: refs,
            options: _options,
          );
        },
        child: const Text('open'),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  if (act != null) await act();
  return result;
}

final _picker = find.byKey(const ValueKey('delete-retarget-picker'));

String _pickerValue(WidgetTester tester) => tester
    .widget<OutboundPicker>(_picker)
    .value;

void main() {
  testWidgets('есть что переводить — выбор, по умолчанию vpn-1',
      (tester) async {
    final r = await _open(
        tester, const DeleteRefs(rules: ['r1'], routeFinal: true),
        act: () async {
      expect(_picker, findsOneWidget);
      expect(_pickerValue(tester), 'vpn-1');
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
    });
    expect(r, 'vpn-1');
  });

  testWidgets('выбранная цель возвращается', (tester) async {
    final r = await _open(tester, const DeleteRefs(dnsServers: ['doh']),
        act: () async {
      await tester.tap(_picker);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Third').last);
      await tester.pumpAndSettle();
      expect(_pickerValue(tester), 'vpn-3');
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
    });
    expect(r, 'vpn-3');
  });

  testWidgets('переводить нечего — выбора нет', (tester) async {
    final r = await _open(tester, const DeleteRefs(groups: ['g1']),
        act: () async {
      expect(_picker, findsNothing);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
    });
    expect(r, 'vpn-1');
  });

  testWidgets('ссылок нет — выбора нет; Cancel → null', (tester) async {
    final r = await _open(tester, const DeleteRefs(), act: () async {
      expect(_picker, findsNothing);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    });
    expect(r, isNull);
  });
}
