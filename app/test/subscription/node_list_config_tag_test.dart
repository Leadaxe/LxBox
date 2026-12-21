// Повторы имён в подписке (решение владельца 21.12.2026): на экране
// подписки и в «Copy tag» — имя узла из конфига, «QX #2», как в лаунчере.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/config/consts.dart';
import 'package:lxbox/models/parser_config.dart'
    show
        WizardTemplate,
        GroupTemplates,
        DirectionTemplate,
        AutoTemplate,
        DefaultDirection;
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/screens/subscription_detail_screen/widgets/subscription_node_list.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/contract/registry.dart';
import 'package:lxbox/services/node_hash.dart';
import 'package:lxbox/services/parser/uri_parsers.dart';

import '../parser/engine_test_setup.dart';

void main() {
  setUpAll(() async {
    loadEngineSections();
    if (Directory('assets/contract/registry').existsSync()) {
      await ContractRegistry.I.loadFromDirectory('assets/contract');
    }
  });

  final template = WizardTemplate(
    groupTemplates: GroupTemplates(
      direction: DirectionTemplate(
        include: const ['direct', 'auto'],
        options: const {'interrupt_exist_connections': true},
      ),
      auto: AutoTemplate(
        options: const {'url': 'https://x', 'interval': '30s'},
      ),
      defaultDirections: [
        DefaultDirection(tag: 'vpn-1', label: 'vpn-1', defaultEnabled: true),
      ],
    ),
    vars: const [],
    varSections: const [],
    config: {
      'outbounds': [
        {'tag': 'direct-out', 'type': 'direct'},
      ],
      'route': {'rules': []},
    },
    selectableRules: const [],
    dnsOptions: const {},
    pingOptions: const {},
    speedTestOptions: const {},
  );

  String uri(int i, String name) =>
      'vless://11111111-1111-1111-1111-11111111111$i@h$i:443'
      '?type=ws&security=tls#${Uri.encodeComponent(name)}';

  testWidgets('повторы: строки и Copy tag — теги конфига', (tester) async {
    final nodes = [
      parseUri(uri(1, 'QX'))!,
      parseUri(uri(2, 'QX'))!,
      parseUri(uri(3, 'QN #4'))!,
      parseUri(uri(4, 'QN #4'))!,
    ];
    final sub = SubscriptionServers(
      id: 's1',
      name: 'Sub',
      enabled: true,
      tagPrefix: '',
      detourPolicy: DetourPolicy.defaults,
      url: 'https://example.com/sub',
      nodes: nodes,
    );
    final result = await tester.runAsync(
      () => buildConfig(
        lists: [sub],
        template: template,
        settings: const BuildSettings(
          userVars: {'clash_api': '127.0.0.1:9090'},
          enabledGroups: {'vpn-1', kAutoOutboundTag},
        ),
      ),
    );
    final tags = configTagsByNode(result!.nodeByEmittedTag);
    final identities = sourceDisableKeys(nodes);

    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SubscriptionNodeList(
            nodes: nodes,
            loading: false,
            error: null,
            configTagOf: (n) => tags[n] ?? identities[n],
          ),
        ),
      ),
    );
    for (final t in ['QX', 'QX #2', 'QN #4', 'QN #5']) {
      expect(find.text(t), findsOneWidget, reason: t);
    }

    await tester.longPress(find.text('QX #2'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy tag'));
    await tester.pumpAndSettle();
    expect(copied, 'QX #2');
  });

  test('узел вне сборки: идентичность нумерует повтор так же', () {
    final nodes = [parseUri(uri(1, 'QX'))!, parseUri(uri(2, 'QX'))!];
    expect(sourceDisableKeys(nodes)[nodes[1]], 'QX #2');
  });
}
