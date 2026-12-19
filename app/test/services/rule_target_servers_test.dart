import 'package:flutter_test/flutter_test.dart';

import '../contract_paths.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/link_group.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/source_chain.dart';
import 'package:lxbox/services/lx_backup.dart'
    show lxImportKnownTargets, lxIsKnownImportTarget;
import 'package:lxbox/services/parser/uri_parsers.dart';
import 'package:lxbox/services/rule_target_servers.dart';

// Задача 790 — цели Servers пикера цели правила и detour DNS.

NodeSpec _node(String tag, {String host = '198.51.100.1'}) => parseUri(
  'vless://11111111-1111-1111-1111-111111111111@$host:443'
  '?type=tcp&security=tls#$tag',
)!;

UserServer _server(
  String id,
  NodeSpec node, {
  String prefix = '',
  bool enabled = true,
}) => UserServer(
  id: id,
  name: '',
  enabled: enabled,
  tagPrefix: prefix,
  detourPolicy: DetourPolicy.defaults,
  rawBody: '',
  nodes: [node],
);

void main() {
  setUpAll(loadTestRegistry);
  const dirs = [Direction(tag: 'vpn-1', label: 'Main')];

  test('корневые серверы, цепочки и группы — с видом и счётом', () {
    final out = collectRuleTargetServers(
      lists: [_server('s1', _node('NL'))],
      chains: [
        SourceChain(
          tag: 'chain-1',
          hops: const [
            NodeLink(tag: 'NL'),
            NodeLink(tag: 'vpn-1'),
          ],
        ),
      ],
      groups: [
        LinkGroup(
          tag: 'group-1',
          members: [
            GroupMember.direction('vpn-1'),
            GroupMember.node(const NodeLink(tag: 'NL')),
          ],
        ),
      ],
      directions: dirs,
    );
    expect(out.map((s) => s.tag), ['NL', 'chain-1', 'group-1']);
    expect(out[0].kind, RuleTargetKind.server);
    expect(out[0].protocol, 'vless');
    expect(out[1].kind, RuleTargetKind.chain);
    expect(out[1].count, 2);
    expect(out[2].kind, RuleTargetKind.group);
    expect(out[2].count, 2);
    expect(out[2].mode, isNotNull);
  });

  test('выключенные не предлагаются', () {
    final out = collectRuleTargetServers(
      lists: [_server('s1', _node('NL'), enabled: false)],
      chains: [
        SourceChain(
          tag: 'chain-1',
          enabled: false,
          hops: const [
            NodeLink(tag: 'a'),
            NodeLink(tag: 'b'),
          ],
        ),
      ],
      groups: [LinkGroup(tag: 'group-1', enabled: false, members: const [])],
      directions: dirs,
    );
    expect(out, isEmpty);
  });

  test('узел папки и сервер с префиксом записи — не цели', () {
    final out = collectRuleTargetServers(
      lists: [
        FolderServers(
          id: 'F1',
          name: 'Work',
          enabled: true,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
          members: [
            FolderMember(
              raw:
                  'vless://11111111-1111-1111-1111-111111111111'
                  '@198.51.100.9:443?type=tcp&security=tls#InFolder',
            ),
          ],
        ),
        _server('s1', _node('NL')),
        // Префикс записи — тег у лаунчера разошёлся бы: не предлагается.
        _server('s2', _node('DE', host: '198.51.100.2'), prefix: 'my'),
      ],
      directions: dirs,
    );
    expect(out.map((s) => s.tag), ['NL']);
  });

  test('тег с суффиксом коллизии не предлагается', () {
    final out = collectRuleTargetServers(
      lists: [
        _server('s1', _node('NL')),
        _server('s2', _node('NL', host: '198.51.100.2')),
        // Тёзка Направления получает суффикс сборки.
        _server('s3', _node('vpn-1', host: '198.51.100.3')),
      ],
      directions: dirs,
    );
    expect(out.map((s) => s.tag), ['NL']);
  });

  test('переименование — карта старый → новый тег; префикс выводит из Servers', () {
    final node = _node('NL');
    final renamedNode = _node('DE');
    final before = <ServerList>[_server('s1', node)];
    final afterRename = <ServerList>[_server('s1', renamedNode)];
    expect(
      rootServerTargetMoves(
        before,
        afterRename,
        renamed: {node: renamedNode},
        directions: dirs,
      ),
      {'NL': 'DE'},
    );
    // Префикс выводит сервер из Servers: переносить ссылки некуда, их
    // снимет сборка с предупреждением 784.
    final afterPrefix = <ServerList>[_server('s1', node, prefix: 'x')];
    expect(rootServerTargetMoves(before, afterPrefix, directions: dirs),
        isEmpty);
    // Без изменений — пусто.
    expect(rootServerTargetMoves(before, before, directions: dirs), isEmpty);
  });

  group('переименование выключенного сервера', () {
    late final node = _node('NL');
    late final next = _node('DE');
    Map<String, String> moves({
      List<ServerList> above = const [],
      List<ServerList> below = const [],
      bool onAfter = false,
      Set<String> rootTags = const {},
    }) => rootServerTargetMoves(
      [...above, _server('s1', node, enabled: false), ...below],
      [...above, _server('s1', next, enabled: onAfter), ...below],
      renamed: {node: next},
      directions: dirs,
      rootTags: rootTags,
    );
    UserServer other(String tag, {bool enabled = true}) => _server(
      's2',
      _node(tag, host: '198.51.100.2'),
      enabled: enabled,
    );

    test('ссылки идут за ним, в том числе если правка его включила', () {
      expect(moves(), {'NL': 'DE'});
      expect(moves(onAfter: true), {'NL': 'DE'});
      expect(moves(above: [other('FR')]), {'NL': 'DE'});
    });

    test('прежнее имя носит другой — ссылки остаются за ним', () {
      expect(moves(above: [other('NL')]), isEmpty);
      expect(moves(below: [other('NL')]), isEmpty);
      expect(moves(below: [other('NL', enabled: false)]), isEmpty);
      expect(moves(rootTags: {'NL'}), isEmpty);
    });

    test('новое имя занято — правило не уходит на чужой сервер', () {
      expect(moves(above: [other('DE')]), isEmpty);
      expect(moves(below: [other('DE')]), isEmpty);
      expect(moves(rootTags: {'DE'}), isEmpty);
    });
  });

  test('каждая цель Servers — известная цель импорта бэкапа (D-117)', () {
    final lists = <ServerList>[_server('s1', _node('NL'))];
    final chains = [
      SourceChain(
          tag: 'chain-1',
          hops: const [NodeLink(tag: 'NL'), NodeLink(tag: 'vpn-1')]),
    ];
    final groups = [
      LinkGroup(tag: 'group-1', members: [GroupMember.direction('vpn-1')]),
    ];
    final targets = collectRuleTargetServers(
        lists: lists, chains: chains, groups: groups, directions: dirs);
    expect(targets, hasLength(3));
    final known = lxImportKnownTargets(
      directions: dirs,
      chainTags: {for (final c in chains) c.tag, for (final g in groups) g.tag},
      lists: lists,
    )!;
    for (final t in targets) {
      expect(lxIsKnownImportTarget(t.tag, known), isTrue, reason: t.tag);
    }
  });

  test('цепочка, которую сборка не выпустит, не предлагается (QA 790)', () {
    final out = collectRuleTargetServers(
      lists: const [],
      chains: [
        SourceChain(tag: 'one', hops: const [NodeLink(tag: 'a')]),
        SourceChain(
            tag: 'dup', hops: const [NodeLink(tag: 'a'), NodeLink(tag: 'a')]),
        SourceChain(
            tag: 'ok', hops: const [NodeLink(tag: 'a'), NodeLink(tag: 'b')]),
      ],
      directions: dirs,
    );
    expect(out.map((s) => s.tag), ['ok']);
  });
}
