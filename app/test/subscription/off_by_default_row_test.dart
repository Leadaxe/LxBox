import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/screens/subscription_detail_screen/widgets/subscription_node_list.dart';
import 'package:lxbox/services/parser/body_decoder.dart';
import 'package:lxbox/services/parser/parse_all.dart';
import 'package:lxbox/services/subscription/network_nodes.dart';

import '../parser/engine_test_setup.dart';

/// Выключенный узел, входящий в сеть провайдера: причина строкой и шторкой;
/// включён — строки нет (контракт 1.1.300).
void main() {
  setUpAll(loadEngineSections);

  testWidgets('строка и шторка причины', (tester) async {
    final now = DateTime.now();
    SubscriptionServers sub(Map<String, DateTime> disabled) =>
        SubscriptionServers(
          id: 's',
          name: 'Sub',
          enabled: true,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
          url: 'https://example.com/sub',
          disabledHashes: disabled,
          nodes: parseAll(decode('{"endpoints":[{"type":"tailscale","tag":"Office"}],'
              '"outbounds":[{"type":"trojan","tag":"A","server":"a.example.com",'
              '"server_port":443,"password":"p"}]}')),
        );
    Future<void> show(SubscriptionServers list) => tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: SubscriptionNodeList(
              nodes: list.nodes,
              loading: false,
              error: null,
              offByDefault: offByDefaultNodes(list),
            ),
          ),
        ));

    const row = "Off by default: joins the provider's network";
    await show(sub({'Office': now, 'A': now}));
    expect(find.text(row), findsOneWidget);
    await tester.tap(find.text(row));
    await tester.pumpAndSettle();
    expect(find.textContaining('Servers of this kind arrive turned off.'),
        findsOneWidget);
    expect(find.textContaining('Turn the server on with its switch'),
        findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    await show(sub(const {}));
    expect(find.text(row), findsNothing);
  });
}
