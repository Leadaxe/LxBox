// Адрес узла для показа — одно правило на все экраны: нет порта — только
// адрес, нет адреса — без хвоста.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/body_address.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/screens/subscription_detail_screen/widgets/subscription_node_list.dart';
import 'package:lxbox/screens/subscriptions_screen/clipboard_analysis.dart';
import 'package:lxbox/services/subscription/sources.dart';
import 'package:lxbox/widgets/detour_target_picker.dart';

import '../parser/engine_test_setup.dart';

void main() {
  setUpAll(loadEngineSections);

  Future<NodeSpec> parse(String text) async =>
      (await parseFromSource(InlineSource(text))).nodes.single;

  // Узел → подпись «тип, адрес» в списке узлов подписки и в выборе detour
  // (она же — у строки папки).
  final cases = <(String, String, String)>[
    (
      'vless://11111111-1111-1111-1111-111111111111@h.example:443'
          '?type=ws&security=tls#A',
      'vless  h.example:443',
      'VLESS · h.example:443',
    ),
    (
      '{"type": "openconnect", "tag": "oc", "server": "gw.example.com", '
          '"username": "u", "password": "p"}',
      'openconnect  gw.example.com',
      'OPENCONNECT · gw.example.com',
    ),
    ('{"type": "tailscale", "tag": "ts"}', 'tailscale', 'TAILSCALE'),
    (
      File('contract/corpus/body/ovpn/multi_remote.body').readAsStringSync(),
      'openvpn-client  de.example.com:1194',
      'OPENVPN · de.example.com:1194',
    ),
  ];

  test('addressText', () {
    expect(addressText('h.example', 443), 'h.example:443');
    expect(addressText('h.example', 0), 'h.example');
    expect(addressText('h.example', null), 'h.example');
    expect(addressText('', 0), '');
    expect(addressText('', 443), '');
  });

  for (final (text, row, subline) in cases) {
    testWidgets('подписи узла: $row', (tester) async {
      final node = (await tester.runAsync(() => parse(text)))!;
      expect(detourNodeSubline(node), subline);
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: SubscriptionNodeList(
            nodes: [node], loading: false, error: null))),
      );
      expect(find.text(row), findsOneWidget);
    });
  }

  testWidgets('Copy node info без исходного текста — без «:0»', (tester) async {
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
    final node = TailscaleSpec(id: 'ts', tag: 'ts', label: 'ts', rawSource: '');
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: SubscriptionNodeList(
            nodes: [node], loading: false, error: null))),
    );
    await tester.longPress(find.text('ts'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy node info'));
    await tester.pumpAndSettle();
    expect(copied, 'tailscale');
  });

  test('превью буфера: ссылка без порта — без «:0»', () {
    expect(
      analyzeClipboard('vless://u@h.example:443#A').subtitle,
      'A\nh.example:443',
    );
    expect(analyzeClipboard('tt://h.example#A').subtitle, isNot(contains(':0')));
  });
}
