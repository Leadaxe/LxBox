import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/widgets/tun_exclude_notes.dart';
import 'package:lxbox/widgets/var_values_model.dart';

/// §691 — знак под «Bypass the tunnel» у строк, которые сборка пропустит.
void main() {
  Future<VarValuesModel> pump(WidgetTester tester, String exclude,
      {String ipv6 = 'false'}) async {
    final model = VarValuesModel({
      'tun_route_exclude': exclude,
      'tun_address': '172.16.0.1/30',
      'tun_address6': 'fdfe:dcba:9876::1/126',
      'ipv6_enabled': ipv6,
    });
    await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: TunExcludeNotes(model: model))));
    return model;
  }

  final sign = find.byIcon(Icons.warning_amber);
  const covers = "Not applied: it includes the tunnel's own address 172.16.0.1";

  testWidgets('знак только у строк, которые не применяются', (tester) async {
    await pump(tester, '192.168.0.0/16\n172.16.0.0/12\n\n192.168.0.0');
    expect(sign, findsNWidgets(2));
    expect(find.text('172.16.0.0/12'), findsOneWidget);
    expect(find.text(covers), findsOneWidget);
    expect(find.text('Not applied: not an address range, e.g. 192.168.0.0/16'),
        findsOneWidget);
  });

  testWidgets('следует за правкой поля и адреса TUN', (tester) async {
    final model = await pump(tester, '10.0.0.0/8');
    expect(sign, findsNothing);
    model.set('tun_route_exclude', '172.16.0.0/12');
    await tester.pump();
    expect(find.text(covers), findsOneWidget);
    model.set('tun_address', '10.9.0.1/30');
    await tester.pump();
    expect(sign, findsNothing);
  });

  testWidgets('адрес IPv6 — только при включённом IPv6', (tester) async {
    final model = await pump(tester, 'fd00::/8');
    expect(sign, findsNothing);
    model.set('ipv6_enabled', 'true');
    await tester.pump();
    expect(sign, findsOneWidget);
  });
}
