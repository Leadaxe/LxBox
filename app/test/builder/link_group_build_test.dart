import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/config/consts.dart';
import 'package:lxbox/models/auto_select.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/link_group.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/source_chain.dart';
import 'package:lxbox/models/source_replace.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/builder/link_group_build.dart';
import 'package:lxbox/services/builder/server_list_build.dart'
    show kGroupMemberDroppedCode;
import 'package:lxbox/services/parser/uri_parsers.dart';
import 'package:lxbox/services/settings_storage/node_link_registry.dart';

import '../parser/engine_test_setup.dart';

// Фича 033 (задача 782 W2) — группы из ссылок через НАСТОЯЩИЙ `buildConfig`:
// обещания P3 P4 P6 P7 P8 P9 и сборочная часть P5, плюс detour на группу
// (решение владельца 01.12.2026, паритет с лаунчером).

const _core = '1.14.4-lx.40';

void main() {
  setUpAll(loadEngineSections);

  group('P3 — порядок и раскрытие', () {
    test('порядок списка = порядок outbounds, папка раскрыта на месте',
        () async {
      final r = await _build(groups: [
        LinkGroup(tag: 'g', members: [
          const GroupMember.node(NodeLink(tag: 'R2')),
          GroupMember.folder('f1'),
          const GroupMember.node(NodeLink(tag: 'R1')),
          // Повтор узла папки — остаётся первое вхождение.
          const GroupMember.node(NodeLink(folderId: 'f1', tag: 'A')),
        ]),
      ]);
      expect(_byTag(r, 'g')!['outbounds'], ['R2', 'F: A', 'F: B', 'R1']);
      expect(_byTag(r, 'g')!['type'], 'urltest');
      expect(_codes(r, kGroupMemberDroppedCode), isEmpty);
    });

    test('подписка раскрывается в свои узлы', () async {
      final r = await _build(groups: [
        LinkGroup(tag: 'g', members: [GroupMember.subscription('s1')]),
      ]);
      expect(_byTag(r, 'g')!['outbounds'], ['S: X', 'S: Y']);
    });

    test('свёрнутая подписка раскрывается так же', () async {
      final r = await _build(
        replace: const SourceReplace(mode: ReplaceMode.auto, tag: 'Pick'),
        groups: [
          LinkGroup(tag: 'g', members: [GroupMember.subscription('s1')]),
        ],
      );
      expect(_byTag(r, 'Pick'), isNotNull);
      expect(_byTag(r, 'g')!['outbounds'], ['S: X', 'S: Y']);
    });
  });

  group('P4 — строгость вида', () {
    test('direction-ссылка на тег узла не разрешается', () async {
      final r = await _build(groups: [
        LinkGroup(tag: 'g', members: [
          GroupMember.direction('R1'),
          const GroupMember.node(NodeLink(tag: 'R2')),
        ]),
      ]);
      expect(_byTag(r, 'g')!['outbounds'], ['R2']);
      expect(_codes(r, kGroupMemberDroppedCode).single.params,
          {'tag': 'g', 'member': 'R1'});
    });

    test('node-ссылка на тег Направления не разрешается', () async {
      final r = await _build(groups: [
        LinkGroup(tag: 'g', members: [
          const GroupMember.node(NodeLink(tag: 'vpn-1')),
          const GroupMember.node(NodeLink(tag: 'R2')),
        ]),
      ]);
      expect(_byTag(r, 'g')!['outbounds'], ['R2']);
    });

    test('folder с id подписки не разрешается', () async {
      final r = await _build(groups: [
        LinkGroup(tag: 'g', members: [
          GroupMember.folder('s1'),
          const GroupMember.node(NodeLink(tag: 'R1')),
        ]),
      ]);
      expect(_byTag(r, 'g')!['outbounds'], ['R1']);
      expect(_codes(r, kGroupMemberDroppedCode), hasLength(1));
    });

    test('direct-out: type node разрешается, type direction — нет', () async {
      final r = await _build(groups: [
        LinkGroup(tag: 'g', members: [
          const GroupMember.node(NodeLink(tag: 'R1')),
          GroupMember.direction(kDirectOutboundTag),
          const GroupMember.node(NodeLink(tag: kDirectOutboundTag)),
        ]),
      ]);
      expect(_byTag(r, 'g')!['outbounds'], ['R1', kDirectOutboundTag]);
      expect(_codes(r, kGroupMemberDroppedCode).single.params['member'],
          kDirectOutboundTag);
    });

    test('член-Направление и член-двойник разрешаются', () async {
      final r = await _build(
        directions: const [
          Direction(tag: 'vpn-1', label: 'V'),
          Direction(
              tag: 'vpn-2', label: 'W', nodeFilter: '^R', auto: DirectionAuto()),
        ],
        groups: [
          LinkGroup(tag: 'g', members: [
            GroupMember.direction('vpn-2-auto'),
            GroupMember.direction('vpn-2'),
          ]),
        ],
      );
      expect(_byTag(r, 'g')!['outbounds'], ['vpn-2-auto', 'vpn-2']);
    });
  });

  group('P6 — обновление подписки', () {
    test('узла нет — член выпал, ссылка в группе цела', () async {
      final g = LinkGroup(tag: 'g', members: const [
        GroupMember.node(NodeLink(folderId: 's1', tag: 'gone')),
        GroupMember.node(NodeLink(folderId: 's1', tag: 'X')),
      ]);
      final r = await _build(groups: [g]);
      expect(_byTag(r, 'g')!['outbounds'], ['S: X']);
      expect(_codes(r, kGroupMemberDroppedCode).single.params['member'],
          'gone');
      // Сборка ссылок не трогает.
      expect(g.members, hasLength(2));
    });

    test('выключенный узел подписки не идёт в раскрытие', () async {
      final r = await _build(
        disableSubNode: 'X',
        groups: [
          LinkGroup(tag: 'g', members: [GroupMember.subscription('s1')]),
        ],
      );
      expect(_byTag(r, 'g')!['outbounds'], ['S: Y']);
    });
  });

  group('P7 — кольца', () {
    test('группа со ссылкой на Направление исключена из его состава',
        () async {
      final r = await _build(groups: [
        LinkGroup(tag: 'g', members: [
          const GroupMember.node(NodeLink(tag: 'R1')),
          GroupMember.direction('vpn-1'),
        ]),
      ]);
      expect(_byTag(r, 'g')!['outbounds'], ['R1', 'vpn-1']);
      expect(_byTag(r, 'vpn-1')!['outbounds'], isNot(contains('g')));
      final w = _codes(r, kGroupCycleThroughDirectionCode).single;
      expect(w.params, {'group': 'g', 'direction': 'vpn-1'});
      expect(w.ownerTag, 'vpn-1');
      expect(r.validation.hasFatal, isFalse);
    });

    test('группа без ссылки на Направление — кандидат его пула, не двойника',
        () async {
      final r = await _build(
        directions: const [
          Direction(tag: 'vpn-1', label: 'V', auto: DirectionAuto()),
        ],
        groups: [
          LinkGroup(tag: 'g', members: [
            const GroupMember.node(NodeLink(tag: 'R1')),
          ]),
        ],
      );
      expect(_byTag(r, 'vpn-1')!['outbounds'], contains('g'));
      expect(_byTag(r, 'vpn-1-auto')!['outbounds'], isNot(contains('g')));
    });

    test('ссылка на двойник -auto кольца не даёт', () async {
      final r = await _build(
        directions: const [
          Direction(tag: 'vpn-1', label: 'V', auto: DirectionAuto()),
        ],
        groups: [
          LinkGroup(tag: 'g', members: [GroupMember.direction('vpn-1-auto')]),
        ],
      );
      expect(_byTag(r, 'vpn-1')!['outbounds'], contains('g'));
      expect(_codes(r, kGroupCycleThroughDirectionCode), isEmpty);
    });

    test('кольцо группа ↔ группа рвётся одним членом у верхней', () async {
      final r = await _build(groups: [
        LinkGroup(tag: 'g1', members: const [
          GroupMember.node(NodeLink(tag: 'g2')),
          GroupMember.node(NodeLink(tag: 'R1')),
        ]),
        LinkGroup(tag: 'g2', members: const [
          GroupMember.node(NodeLink(tag: 'g1')),
          GroupMember.node(NodeLink(tag: 'R2')),
        ]),
      ]);
      expect(_byTag(r, 'g1')!['outbounds'], ['R1']);
      expect(_byTag(r, 'g2')!['outbounds'], ['g1', 'R2']);
      final dropped = _codes(r, kGroupMemberDroppedCode);
      expect(dropped.single.params, {'tag': 'g1', 'member': 'g2'});
      expect(r.validation.hasFatal, isFalse);
    });

    test('член-цепочка', () async {
      final r = await _build(
        chains: const [
          SourceChain(
              tag: 'ch', hops: [NodeLink(tag: 'R1'), NodeLink(tag: 'R2')]),
        ],
        groups: [
          LinkGroup(tag: 'g', members: const [
            GroupMember.node(NodeLink(tag: 'ch')),
            GroupMember.node(NodeLink(tag: 'R1')),
          ]),
        ],
      );
      expect(_byTag(r, 'g')!['outbounds'], ['ch', 'R1']);
    });
  });

  group('P9 — пустые группы', () {
    test('все члены выпали — группы в конфиге нет, фикспойнт', () async {
      final r = await _build(
        routeFinal: 'g2',
        groups: [
          LinkGroup(tag: 'g1', members: const [
            GroupMember.node(NodeLink(tag: 'nope')),
          ]),
          LinkGroup(tag: 'g2', members: const [
            GroupMember.node(NodeLink(tag: 'g1')),
          ]),
        ],
      );
      expect(_byTag(r, 'g1'), isNull);
      expect(_byTag(r, 'g2'), isNull);
      expect(_codes(r, kGroupEmptyCode).map((w) => w.params['tag']),
          ['g1', 'g2']);
      expect(r.config['route']['final'], isNot('g2'));
      expect(r.validation.hasFatal, isFalse);
    });

    test('выключенная группа не эмитится, правило на неё уведено', () async {
      final r = await _build(
        routeFinal: 'vpn-1',
        rules: [
          CustomRuleTree.flat(
              name: 'r', domains: const ['x.com'], outbound: 'g'),
        ],
        groups: [
          LinkGroup(tag: 'g', enabled: false, members: const [
            GroupMember.node(NodeLink(tag: 'R1')),
          ]),
        ],
      );
      expect(_byTag(r, 'g'), isNull);
      expect(r.validation.hasFatal, isFalse);
    });

    test('группу снял санитайзер (член — ненаписанный -auto): правило и '
        'route.final уведены, конфиг валиден', () async {
      final r = await _build(
        directions: const [
          Direction(tag: 'vpn-1', label: 'V'),
          Direction(
              tag: 'vpn-2',
              label: 'W',
              nodeFilter: '^nothing\$',
              auto: DirectionAuto()),
        ],
        routeFinal: 'g',
        rules: [
          CustomRuleTree.flat(
              name: 'r', domains: const ['x.com'], outbound: 'g'),
        ],
        groups: [
          LinkGroup(tag: 'g', members: [GroupMember.direction('vpn-2-auto')]),
        ],
      );
      expect(_byTag(r, 'g'), isNull);
      expect(r.config['route']['final'], 'vpn-1');
      expect(r.validation.hasFatal, isFalse);
    });

    test('живая группа — законная цель правила и route.final', () async {
      final r = await _build(
        routeFinal: 'g',
        groups: [
          LinkGroup(tag: 'g', members: const [
            GroupMember.node(NodeLink(tag: 'R1')),
          ]),
        ],
      );
      expect(r.config['route']['final'], 'g');
    });
  });

  group('P8 — режим', () {
    Future<Map<String, dynamic>> emitted(UrltestMode mode) async {
      final r = await _build(groups: [
        LinkGroup(
          tag: 'g',
          params: AutoSelectParams(mode: mode),
          members: const [
            GroupMember.node(NodeLink(tag: 'R1')),
            GroupMember.node(NodeLink(tag: 'R2')),
          ],
        ),
      ]);
      return _byTag(r, 'g')!;
    }

    test('failover → mode: failover без tolerance, порядок цел', () async {
      final g = await emitted(UrltestMode.failover);
      expect(g['mode'], 'failover');
      expect(g.containsKey('tolerance'), isFalse);
      expect(g['outbounds'], ['R1', 'R2']);
    });

    test('hold → mode: fastest + tolerance: false', () async {
      final g = await emitted(UrltestMode.hold);
      expect(g['mode'], 'fastest');
      expect(g['tolerance'], false);
    });

    test('balancer → mode: balancer + balancer{}', () async {
      final g = await emitted(UrltestMode.balancer);
      expect(g['mode'], 'balancer');
      expect(g['balancer'], isA<Map>());
    });

    test('fastest → без mode', () async {
      final g = await emitted(UrltestMode.fastest);
      expect(g.containsKey('mode'), isFalse);
    });
  });

  group('detour на группу (паритет с лаунчером)', () {
    test('detour узла на группу разрешается', () async {
      final r = await _build(
        detourR2: const NodeLink(tag: 'g'),
        groups: [
          LinkGroup(tag: 'g', members: const [
            GroupMember.node(NodeLink(tag: 'R1')),
          ]),
        ],
      );
      expect(_byTag(r, 'R2')!['detour'], 'g');
      expect(r.validation.hasFatal, isFalse);
    });

    test('узел с detour в свою группу выпадает из её состава', () async {
      final r = await _build(
        detourR2: const NodeLink(tag: 'g'),
        groups: [
          LinkGroup(tag: 'g', members: const [
            GroupMember.node(NodeLink(tag: 'R1')),
            GroupMember.node(NodeLink(tag: 'R2')),
          ]),
        ],
      );
      expect(_byTag(r, 'g')!['outbounds'], ['R1']);
      expect(_byTag(r, 'R2')!['detour'], 'g');
      expect(_codes(r, kGroupMemberDroppedCode).single.params,
          {'tag': 'g', 'member': 'R2'});
      expect(r.validation.hasFatal, isFalse);
    });

    test('кольцо через раскрытие папки: узел папки выпадает из состава',
        () async {
      final r = await _build(
        detourFolderA: const NodeLink(tag: 'g'),
        groups: [
          LinkGroup(tag: 'g', members: [GroupMember.folder('f1')]),
        ],
      );
      expect(_byTag(r, 'g')!['outbounds'], ['F: B']);
      expect(_byTag(r, 'F: A')!['detour'], 'g');
      expect(_codes(r, kGroupMemberDroppedCode).single.params['member'],
          'F: A');
      expect(r.validation.hasFatal, isFalse);
    });

    test('кольцо через вложенную группу рвётся у верхней, как в лаунчере',
        () async {
      // outer → inner → R2 → (detour) outer: член снимается у первой по
      // списку группы, на которой замкнулось кольцо, — здесь outer.
      final r = await _build(
        detourR2: const NodeLink(tag: 'outer'),
        groups: [
          LinkGroup(tag: 'outer', members: const [
            GroupMember.node(NodeLink(tag: 'inner')),
            GroupMember.node(NodeLink(tag: 'R1')),
          ]),
          LinkGroup(tag: 'inner', members: const [
            GroupMember.node(NodeLink(tag: 'R2')),
          ]),
        ],
      );
      expect(_byTag(r, 'outer')!['outbounds'], ['R1']);
      expect(_byTag(r, 'inner')!['outbounds'], ['R2']);
      expect(_byTag(r, 'R2')!['detour'], 'outer');
      expect(r.validation.hasFatal, isFalse);
    });

    test('выключенная группа — недоступная цель detour', () async {
      final r = await _build(
        detourR2: const NodeLink(tag: 'g'),
        groups: [
          LinkGroup(tag: 'g', enabled: false, members: const [
            GroupMember.node(NodeLink(tag: 'R1')),
          ]),
        ],
      );
      expect(_byTag(r, 'R2')!.containsKey('detour'), isFalse);
      expect(_codes(r, 'detour_unavailable'), isNotEmpty);
    });

    test('опустевшая группа — недоступная цель detour', () async {
      final r = await _build(
        detourR2: const NodeLink(tag: 'g'),
        groups: [
          LinkGroup(tag: 'g', members: const [
            GroupMember.node(NodeLink(tag: 'nope')),
          ]),
        ],
      );
      expect(_byTag(r, 'g'), isNull);
      expect(_byTag(r, 'R2')!.containsKey('detour'), isFalse);
      expect(_codes(r, 'detour_unavailable'), isNotEmpty);
      expect(r.validation.hasFatal, isFalse);
    });
  });

  group('P5 — жизнь ссылок (реестр)', () {
    List<ServerList> lists() => [_folder(), _sub(), _root('R1', 1)];

    test('переименование узла переписывает член группы', () {
      final g = LinkGroup(tag: 'g', members: const [
        GroupMember.node(NodeLink(folderId: 'f1', tag: 'A')),
        GroupMember.node(NodeLink(tag: 'R1')),
      ]);
      final r = relinkNodeLinks(
        lists(),
        const [],
        groups: [g],
        moves: {
          const NodeLink(folderId: 'f1', tag: 'A'):
              const NodeLink(folderId: 'f1', tag: 'A2'),
          const NodeLink(tag: 'R1'): const NodeLink(folderId: 'f1', tag: 'R1'),
        },
      );
      expect(r.groups.single.members, const [
        GroupMember.node(NodeLink(folderId: 'f1', tag: 'A2')),
        GroupMember.node(NodeLink(folderId: 'f1', tag: 'R1')),
      ]);
      expect(r.rewritten.touchedLinkGroups, ['g']);
    });

    test('удаление узла снимает член и называет группу', () {
      final g = LinkGroup(tag: 'g', members: [
        const GroupMember.node(NodeLink(tag: 'R1')),
        GroupMember.direction('vpn-1'),
      ]);
      final r = relinkNodeLinks(lists(), const [],
          groups: [g], gone: {const NodeLink(tag: 'R1')});
      expect(r.groups.single.members, [GroupMember.direction('vpn-1')]);
      expect(r.cleared.touchedLinkGroups, ['g']);
      expect(r.cleared.isEmpty, isFalse);
    });

    test('удаление папки снимает только член «вся папка»', () {
      final g = LinkGroup(tag: 'g', members: [
        GroupMember.folder('f1'),
        const GroupMember.node(NodeLink(folderId: 'f1', tag: 'A')),
      ]);
      final r = relinkNodeLinks(
        lists(),
        const [],
        groups: [g],
        gone: {const NodeLink(folderId: 'f1', tag: 'A')},
        goneContainers: {'f1'},
      );
      expect(r.groups.single.members,
          const [GroupMember.node(NodeLink(folderId: 'f1', tag: 'A'))]);
      expect(r.cleared.touchedLinkGroups, ['g']);
    });

    test('роспуск папки с серверами снимает член «вся папка»', () {
      final g = LinkGroup(tag: 'g', members: [GroupMember.folder('f1')]);
      final r = relinkNodeLinks(lists(), const [],
          groups: [g], removedContainers: {'f1'});
      expect(r.groups.single.members, isEmpty);
    });

    test('удаление Направления снимает член и его -auto', () {
      final g = LinkGroup(tag: 'g', members: [
        GroupMember.direction('vpn-2'),
        GroupMember.direction('vpn-2-auto'),
        GroupMember.direction('vpn-1'),
        const GroupMember.node(NodeLink(tag: 'vpn-2')),
      ]);
      final next = dropGroupDirectionMembers(g, 'vpn-2');
      expect(next.members, [
        GroupMember.direction('vpn-1'),
        const GroupMember.node(NodeLink(tag: 'vpn-2')),
      ]);
      expect(
          linkGroupsReferencing([g, next], (m) =>
              m.type == GroupMemberType.direction && m.link.tag == 'vpn-2'),
          ['g']);
    });
  });

  group('P11 — фильтр имени члена-контейнера', () {
    test('фильтр сужает контейнер на месте, итоговый тег, без регистра',
        () async {
      final r = await _build(groups: [
        LinkGroup(tag: 'g', members: [
          const GroupMember.node(NodeLink(tag: 'R1')),
          GroupMember.subscription('s1', filter: '^s: y'),
          const GroupMember.node(NodeLink(tag: 'R2')),
        ]),
      ]);
      expect(_byTag(r, 'g')!['outbounds'], ['R1', 'S: Y', 'R2']);
      expect(_codes(r, kGroupMemberDroppedCode), isEmpty);
    });

    test('инверсия оставляет несовпавшие', () async {
      final r = await _build(groups: [
        LinkGroup(tag: 'g', members: [
          GroupMember.subscription('s1', filter: 'X', invert: true),
        ]),
      ]);
      expect(_byTag(r, 'g')!['outbounds'], ['S: Y']);
    });

    test('два члена одного контейнера с разными фильтрами', () async {
      final r = await _build(groups: [
        LinkGroup(tag: 'g', members: [
          GroupMember.subscription('s1', filter: 'Y'),
          const GroupMember.node(NodeLink(tag: 'R1')),
          GroupMember.subscription('s1', filter: 'Y', invert: true),
          // Без фильтра: оба узла уже взяты выше — первое вхождение.
          GroupMember.subscription('s1'),
        ]),
      ]);
      expect(_byTag(r, 'g')!['outbounds'], ['S: Y', 'R1', 'S: X']);
      expect(_codes(r, kGroupMemberDroppedCode), isEmpty);
    });

    test('нет совпадений — член выпал с фильтром в имени, группа живёт',
        () async {
      final r = await _build(groups: [
        LinkGroup(tag: 'g', members: [
          GroupMember.subscription('s1', filter: 'zzz'),
          const GroupMember.node(NodeLink(tag: 'R1')),
        ]),
      ]);
      expect(_byTag(r, 'g')!['outbounds'], ['R1']);
      final member = _codes(r, kGroupMemberDroppedCode)
          .single
          .params['member'] as String;
      expect(member, startsWith('subscription "'));
      expect(member, endsWith('~ "zzz"'));
    });

    test('невалидный фильтр — член выпал целиком, не все узлы', () async {
      final r = await _build(groups: [
        LinkGroup(tag: 'g', members: [
          GroupMember.subscription('s1', filter: '(', invert: true),
          const GroupMember.node(NodeLink(tag: 'R1')),
        ]),
      ]);
      expect(_byTag(r, 'g')!['outbounds'], ['R1']);
      expect(
          _codes(r, kGroupMemberDroppedCode).single.params['member'] as String,
          endsWith('!~ "("'));
    });
  });
}

Future<BuildResult> _build({
  List<LinkGroup> groups = const [],
  List<SourceChain> chains = const [],
  List<Direction> directions = const [Direction(tag: 'vpn-1', label: 'V')],
  String routeFinal = '',
  List<CustomRule> rules = const [],
  String? disableSubNode,
  NodeLink? detourR2,
  NodeLink? detourFolderA,
  SourceReplace? replace,
}) =>
    buildConfig(
      lists: [
        _root('R1', 1),
        _root('R2', 2, detour: detourR2),
        _folder(detourA: detourFolderA),
        _sub(disabled: disableSubNode, replace: replace),
      ],
      template: _template(),
      settings: BuildSettings(
        directions: directions,
        chains: chains,
        linkGroups: groups,
        routeFinal: routeFinal,
        customRules: rules,
        coreVersion: _core,
      ),
    );

List<dynamic> _codes(BuildResult r, String code) =>
    [for (final w in r.buildCodes) if (w.code == code) w];

Map<String, dynamic>? _byTag(BuildResult r, String tag) {
  for (final key in const ['outbounds', 'endpoints']) {
    for (final o in (r.config[key] as List? ?? const [])) {
      final m = (o as Map).cast<String, dynamic>();
      if (m['tag'] == tag) return m;
    }
  }
  return null;
}

NodeSpec _node(String tag, int i) => parseUri('vless://u$i@h$i.example:443'
    '?type=ws&security=tls#${Uri.encodeComponent(tag)}')!;

UserServer _root(String tag, int i, {NodeLink? detour}) => UserServer(
      id: 'src-$tag',
      name: '',
      enabled: true,
      tagPrefix: '',
      detourPolicy: detour == null
          ? DetourPolicy.defaults
          : DetourPolicy(overrideDetour: detour),
      origin: UserSource.paste,
      nodes: [_node(tag, i)],
    );

FolderServers _folder({NodeLink? detourA}) => FolderServers(
      id: 'f1',
      name: 'F',
      enabled: true,
      tagPrefix: 'F:',
      detourPolicy: DetourPolicy.defaults,
      members: [
        FolderMember(
          raw: 'vless://ua@ha.example:443?type=ws&security=tls#A',
          detour: detourA ?? NodeLink.none,
        ),
        FolderMember(raw: 'vless://ub@hb.example:443?type=ws&security=tls#B'),
      ],
    );

SubscriptionServers _sub({String? disabled, SourceReplace? replace}) {
  final nodes = [_node('X', 7), _node('Y', 8)];
  return SubscriptionServers(
    id: 's1',
    name: 'S',
    enabled: true,
    tagPrefix: 'S:',
    detourPolicy: DetourPolicy.defaults,
    url: 'https://example-1.com/sub',
    replace: replace,
    disabledHashes: {?disabled: DateTime.utc(2026, 12, 1)},
    nodes: nodes,
  );
}

WizardTemplate _template() => WizardTemplate(
      groupTemplates: GroupTemplates(),
      vars: const [],
      varSections: const [],
      config: {
        'outbounds': [
          {'tag': kDirectOutboundTag, 'type': 'direct'},
          {'tag': kBlockOutboundTag, 'type': 'block'},
        ],
        'route': {'rules': <dynamic>[]},
      },
      selectableRules: const [],
      dnsOptions: const {},
      pingOptions: const {},
      speedTestOptions: const {},
    );
