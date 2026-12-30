import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/config_node.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/node_hash.dart';
import 'package:lxbox/services/preset_nodes_view.dart';

/// §578/§643 — узлы для пресетов с обходом узлов на экранах, обслуживаемые узлы
/// строки пресета и видимость переключателя `Skip Tailscale presets`.
void main() {
  final shipped = jsonDecode(
          File('assets/wizard_template.json').readAsStringSync())
      as Map<String, dynamic>;
  final presets = [
    for (final r in (shipped['selectable_rules'] as List)
        .cast<Map<String, dynamic>>())
      SelectableRule.fromJson(r),
  ];
  final tsPreset = presets.singleWhere((p) => p.presetId == 'tailscale');
  final rule = CustomRulePreset(
      name: 'Tailscale networks', presetId: 'tailscale', orderNum: 945);

  TailscaleSpec ts(String tag) => TailscaleSpec(
        id: 'ts-$tag',
        tag: tag,
        label: tag,
        body: {'auth_key': 'tskey'},
      );

  UserServer user(NodeSpec node, {bool enabled = true, bool skip = false}) =>
      UserServer(
        id: 'u-${node.tag}',
        name: '',
        enabled: enabled,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        rawBody: node.toUri(),
        skipTailscalePresets: skip,
        nodes: [node],
      );

  FolderServers folder(List<FolderMember> members, {bool enabled = true}) =>
      FolderServers(
        id: 'f1',
        name: 'F',
        enabled: enabled,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        members: members,
      );

  SubscriptionServers sub(List<NodeSpec> nodes,
          {Map<String, DateTime> disabled = const {}}) =>
      SubscriptionServers(
        id: 's1',
        name: 'S',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        url: 'https://example.com/sub',
        disabledHashes: disabled,
        nodes: nodes,
      );

  const types = {'tailscale'};

  group('presetNodesForView', () {
    test('свой сервер, член папки, подписка — порядок источников', () {
      final nodes = presetNodesForView([
        user(ts('home-ts')),
        folder([FolderMember(raw: ts('work-ts').toUri())]),
        sub([ts('sub-ts')]),
      ], nodeTypes: types);
      expect([for (final n in nodes) n.tag], ['home-ts', 'work-ts', 'sub-ts']);
      expect(nodes.every((n) => n.body['type'] == 'tailscale'), isTrue);
    });

    test('выключенные источник, член, узел подписки не входят', () {
      final subNodes = [ts('sub-a'), ts('sub-b')];
      final idA = sourceNodeIdentities(subNodes)[subNodes.first]!;
      final nodes = presetNodesForView([
        user(ts('off-ts'), enabled: false),
        folder([FolderMember(raw: ts('m-ts').toUri(), enabled: false)]),
        folder([FolderMember(raw: ts('f-ts').toUri())], enabled: false),
        sub(subNodes, disabled: {idA: DateTime(2026)}),
      ], nodeTypes: types);
      expect([for (final n in nodes) n.tag], ['sub-b']);
    });

    test('skip_presets из записи; у подписки всегда false', () {
      final nodes = presetNodesForView([
        user(ts('home-ts'), skip: true),
        folder([
          FolderMember(raw: ts('work-ts').toUri(), skipTailscalePresets: true),
        ]),
        sub([ts('sub-ts')]),
      ], nodeTypes: types);
      expect([for (final n in nodes) n.skipTailscalePresets], [true, true, false]);
    });

    test('финальный тег последней сборки побеждает отображаемый', () {
      final node = ts('home-ts');
      final nodes = presetNodesForView([user(node)],
          nodeTypes: types, lastEmittedTagMap: {'home-ts-1': node});
      expect(nodes.single.tag, 'home-ts-1');
    });

    test('нет пресетов с обходом — пусто; null — узлы любого типа', () {
      expect(presetNodesForView([user(ts('a'))], nodeTypes: const {}),
          isEmpty);
      expect(presetNodesForView([user(ts('a'))], nodeTypes: null)
          .map((n) => n.tag), ['a']);
    });

    test('типы шаблона — сужение #filter пресетов tailscale и tunnel-ingress',
        () {
      // §656 — `tunnel-ingress` обходит wireguard / openvpn-client /
      // openconnect / masque / masque-client.
      expect(presetLoopNodeTypes(presets), {
        ...types,
        'wireguard',
        'openvpn-client',
        'openconnect',
        'masque',
        'masque-client',
      });
      expect(
          presetLoopNodeTypes([
            for (final p in presets)
              if (p.nodeLoop == null) p
          ]),
          isEmpty);
    });
  });

  group('presetServedTags', () {
    test('узлы пресета: skip_presets отсекает, прочие типы не входят', () {
      final nodes = presetNodesForView([
        user(ts('home-ts')),
        user(ts('skip-ts'), skip: true),
        user(ts('work-ts')),
      ], nodeTypes: types);
      expect(presetServedTags(rule, tsPreset, nodes), ['home-ts', 'work-ts']);
    });

    test('узлов нет — пустой список; пресет без обхода — null', () {
      expect(presetServedTags(rule, tsPreset, const []), isEmpty);
      final plain = presets.firstWhere((p) => p.nodeLoop == null);
      final plainRule = CustomRulePreset(
          name: plain.label, presetId: plain.presetId, orderNum: 1);
      expect(presetServedTags(plainRule, plain, const []), isNull);
    });
  });

  // §643 — видимость: есть пресет с обходом, чей `#filter` истинен для узла
  // при `skip_presets = false`.
  const tsBody = {'type': 'tailscale', 'tag': 'a'};
  const vlessBody = {'type': 'vless', 'tag': 'v', 'server': 'v.example'};
  const wgBody = {'type': 'wireguard', 'tag': 'w'};

  group('skipTailscalePresetsToggleVisible', () {
    test('свой сервер и член папки, #filter принимает узел — виден', () {
      expect(
          skipTailscalePresetsToggleVisible(
              list: user(ts('a')),
              isMember: false,
              nodeTag: 'a',
              nodeBody: tsBody,
              presets: presets),
          isTrue);
      expect(
          skipTailscalePresetsToggleVisible(
              list: folder([FolderMember(raw: ts('a').toUri())]),
              isMember: true,
              nodeTag: 'a',
              nodeBody: tsBody,
              presets: presets),
          isTrue);
    });

    test('подписка, узел вне #filter, шаблон без обхода — не виден', () {
      expect(
          skipTailscalePresetsToggleVisible(
              list: sub([ts('a')]),
              isMember: false,
              nodeTag: 'a',
              nodeBody: tsBody,
              presets: presets),
          isFalse);
      expect(
          skipTailscalePresetsToggleVisible(
              list: user(ts('a')),
              isMember: false,
              nodeTag: 'v',
              nodeBody: vlessBody,
              presets: presets),
          isFalse);
      expect(
          skipTailscalePresetsToggleVisible(
              list: user(ts('a')),
              isMember: false,
              nodeTag: 'a',
              nodeBody: tsBody,
              presets: [
                for (final p in presets)
                  if (p.nodeLoop == null) p
              ]),
          isFalse);
    });

    test('§656: WireGuard (его берёт tunnel-ingress) — не виден', () {
      expect(
          skipTailscalePresetsToggleVisible(
              list: user(ts('a')),
              isMember: false,
              nodeTag: 'w',
              nodeBody: wgBody,
              presets: presets),
          isFalse);
    });
  });

  // §656 — блок `Incoming connections from this tunnel`: свой сервер и член
  // папки с типом из трёх; у подписки и у tailscale — нет.
  group('tunnelIngressTogglesVisible', () {
    test('типы tunnel-ingress у своей записи — виден', () {
      for (final type in kTunnelIngressNodeTypes) {
        expect(
            tunnelIngressTogglesVisible(
                list: user(ts('a')),
                isMember: false,
                nodeBody: {'type': type}),
            isTrue,
            reason: type);
        expect(
            tunnelIngressTogglesVisible(
                list: folder([FolderMember(raw: ts('a').toUri())]),
                isMember: true,
                nodeBody: {'type': type}),
            isTrue,
            reason: type);
      }
    });

    test('подписка, tailscale, vless — не виден', () {
      expect(
          tunnelIngressTogglesVisible(
              list: sub([ts('a')]), isMember: false, nodeBody: wgBody),
          isFalse);
      expect(
          tunnelIngressTogglesVisible(
              list: user(ts('a')), isMember: false, nodeBody: tsBody),
          isFalse);
      expect(
          tunnelIngressTogglesVisible(
              list: user(ts('a')), isMember: false, nodeBody: vlessBody),
          isFalse);
    });
  });

  // §718 (доработка) — узел без маршрута в интернет не меряется.
  group('nodeHasNoInternetRoute', () {
    Map<String, dynamic> wg(List<List<String>> peers) => {
          'type': 'wireguard',
          'peers': [
            for (final ips in peers) {'allowed_ips': ips},
          ],
        };

    test('WireGuard by allowed_ips, tunnels by own_routes, others never', () {
      bool f(Map<String, dynamic> b, {bool own = false}) =>
          nodeHasNoInternetRoute(b, ownRoutes: own);
      expect(f(wg([['10.0.0.0/24'], ['192.168.1.0/24']])), isTrue);
      expect(f(wg([['10.0.0.0/24']]), own: true), isTrue);
      expect(f(wg([['10.0.0.0/24', '0.0.0.0/0']])), isFalse);
      expect(f(wg([['0.0.0.0/1'], ['128.0.0.0/1']])), isFalse);
      expect(f(wg([['::/1', '8000::/1']])), isFalse);
      // Ровно половина пространства — уже интернет; четверть — нет.
      expect(f(wg([['0.0.0.0/1']])), isFalse);
      expect(f(wg([['::/1']])), isFalse);
      expect(f(wg([['0.0.0.0/2']])), isTrue);
      // Калькулятор allowed_ips: всё, кроме 10/8, 172.16/12, 192.168/16.
      const allButPrivate = [
        '0.0.0.0/5', '8.0.0.0/7', '11.0.0.0/8', '12.0.0.0/6', '16.0.0.0/4',
        '32.0.0.0/3', '64.0.0.0/2', '128.0.0.0/3', '160.0.0.0/5',
        '168.0.0.0/6', '172.0.0.0/12', '172.32.0.0/11', '172.64.0.0/10',
        '172.128.0.0/9', '173.0.0.0/8', '174.0.0.0/7', '176.0.0.0/4',
        '192.0.0.0/9', '192.128.0.0/11', '192.160.0.0/13', '192.169.0.0/16',
        '192.170.0.0/15', '192.172.0.0/14', '192.176.0.0/12',
        '192.192.0.0/10', '193.0.0.0/8', '194.0.0.0/7', '196.0.0.0/6',
        '200.0.0.0/5', '208.0.0.0/4', '224.0.0.0/3',
      ];
      expect(f(wg([allButPrivate])), isFalse);
      expect(f(wg([['0.0.0.0/1', '128.0.0.0/2', '192.0.0.0/3']])), isFalse);
      // Несколько хостов и частных сетей, адрес без /len, мусор.
      expect(
          f(wg([
            ['10.0.0.1/32', '10.0.0.2', '10.0.0.3/32', '10.1.0.0/23'],
            ['192.168.5.0/24', 'garbage', '1.2.3.4/40'],
          ])),
          isTrue);
      expect(f(wg([['::/0']])), isFalse);
      expect(f(wg([['0.0.0.0/0']]), own: true), isFalse);
      expect(f({'type': 'openvpn-client'}, own: true), isTrue);
      expect(f({'type': 'openvpn-client'}), isFalse);
      expect(f({'type': 'openconnect'}, own: true), isTrue);
      expect(f({'type': 'vless'}, own: true), isFalse);
    });

    test('ParsedConfig takes own_routes from preferred_by route rules', () {
      final cfg = ParsedConfig.parse(jsonEncode({
        'endpoints': [
          {'type': 'openvpn-client', 'tag': 'office'},
          {'type': 'openvpn-client', 'tag': 'home'},
        ],
        'route': {
          'rules': [
            {
              'preferred_by': ['office'],
              'outbound': 'office',
            },
          ],
        },
      }));
      expect(cfg.hasNoInternetRoute('office'), isTrue);
      expect(cfg.hasNoInternetRoute('home'), isFalse);
      expect(cfg.hasNoInternetRoute('missing'), isFalse);
    });
  });
}
