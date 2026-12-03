import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/auto_select.dart';
import 'package:lxbox/models/codec/auto_group_record.dart';
import 'package:lxbox/models/codec/chain_record.dart';
import 'package:lxbox/models/codec/link_group_record.dart';
import 'package:lxbox/models/codec/node_link_record.dart';
import 'package:lxbox/models/direction.dart' show UrltestMode;
import 'package:lxbox/models/link_group.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/server_list.dart';

// Фича 033 (задача 782 W1) — кодек группы из ссылок: член с видом
// (контракт 1.1.191, `$defs/groupMember`), чтение формы без `type`, `type`
// у detour и позиций цепочки не живёт.

void main() {
  group('корневая группа: круг записи', () {
    final group = LinkGroup(
      tag: 'Failover',
      members: [
        const GroupMember.node(NodeLink(folderId: 'F1', tag: 'de-2')),
        GroupMember.folder('F1'),
        GroupMember.subscription('S1'),
        GroupMember.direction('vpn-main'),
        const GroupMember.node(NodeLink(tag: 'relay-root')),
        const GroupMember.node(NodeLink(tag: 'direct-out')),
      ],
    );

    test('все четыре вида и порядок переживают круг', () {
      final record = linkGroupToRecord(group);
      final back = linkGroupFromRecord(record).value!;
      expect(back, group);
      expect(back.members.map((m) => m.type), [
        GroupMemberType.node,
        GroupMemberType.folder,
        GroupMemberType.subscription,
        GroupMemberType.direction,
        GroupMemberType.node,
        GroupMemberType.node,
      ]);
    });

    test('запись: type у каждого члена, у контейнера нет тега', () {
      final record = linkGroupToRecord(group);
      expect(record['kind'], 'auto');
      final g = record['group'] as Map<String, dynamic>;
      expect(g['group_type'], 'urltest');
      expect(g['members'], [
        {'type': 'node', 'folder_id': 'F1', 'tag': 'de-2'},
        {'type': 'folder', 'folder_id': 'F1'},
        {'type': 'subscription', 'folder_id': 'S1'},
        {'type': 'direction', 'tag': 'vpn-main'},
        {'type': 'node', 'tag': 'relay-root'},
        {'type': 'node', 'tag': 'direct-out'},
      ]);
    });

    test('второй круг даёт те же байты', () {
      final once = jsonEncode(linkGroupToRecord(group));
      final twice = jsonEncode(linkGroupToRecord(linkGroupFromRecord(
              jsonDecode(once) as Map<String, dynamic>)
          .value!));
      expect(twice, once);
    });

    test('новая группа — priority failover', () {
      expect(const LinkGroup(tag: 'g').params.mode, UrltestMode.failover);
    });

    test('без group или без тега — отброс', () {
      expect(linkGroupFromRecord({'kind': 'auto', 'tag': 'x'}).value, isNull);
      expect(
          linkGroupFromRecord({
            'kind': 'auto',
            'group': {'group_type': 'urltest', 'members': []},
          }).value,
          isNull);
    });
  });

  group('033 P11 — фильтр имени члена-контейнера', () {
    test('filter и invert пишутся и переживают круг', () {
      final g = LinkGroup(tag: 'g', members: [
        GroupMember.subscription('S1', filter: '🇳🇱|NL', invert: true),
        GroupMember.folder('F1', filter: 'de'),
        GroupMember.folder('F1'),
      ]);
      final record = linkGroupToRecord(g);
      expect((record['group'] as Map)['members'], [
        {
          'type': 'subscription',
          'folder_id': 'S1',
          'filter': '🇳🇱|NL',
          'invert': true,
        },
        {'type': 'folder', 'folder_id': 'F1', 'filter': 'de'},
        {'type': 'folder', 'folder_id': 'F1'},
      ]);
      final read = linkGroupFromRecord(record);
      expect(read.value, g);
      expect(read.unknownKeys, isEmpty);
      final once = jsonEncode(record);
      expect(jsonEncode(linkGroupToRecord(read.value!)), once);
    });

    test('invert без filter не читается и не пишется', () {
      final m = groupMemberOf(
          groupMemberReadFromRecord(
              {'type': 'folder', 'folder_id': 'F1', 'invert': true})!,
          const {});
      expect(m, GroupMember.folder('F1'));
      expect(m.invert, isFalse);
      expect(groupMemberToRecord(GroupMember.folder('F1', invert: true)),
          {'type': 'folder', 'folder_id': 'F1'});
    });

    test('у node и direction фильтра нет', () {
      final m = groupMemberOf(
          groupMemberReadFromRecord(
              {'type': 'node', 'tag': 'x', 'filter': 'a', 'invert': true})!,
          const {});
      expect(m, const GroupMember.node(NodeLink(tag: 'x')));
      expect(
          GroupMember(GroupMemberType.direction, const NodeLink(tag: 'v'),
                  filter: 'a')
              .hasFilter,
          isFalse);
    });

    test('равенство различает фильтр и инверсию', () {
      expect(GroupMember.folder('F1', filter: 'a'),
          GroupMember.folder('F1', filter: 'a'));
      expect(GroupMember.folder('F1', filter: 'a'),
          isNot(GroupMember.folder('F1', filter: 'a', invert: true)));
      expect(GroupMember.folder('F1', filter: 'a'),
          isNot(GroupMember.folder('F1')));
      expect(
          GroupMember.folder('F1', filter: 'a').toString(),
          isNot(GroupMember.folder('F1', filter: 'a', invert: true)
              .toString()));
    });

    test('filterTags: без регистра, инверсия, невалидная — null', () {
      const tags = ['NL Amsterdam', 'de Berlin', 'nl Rotterdam'];
      expect(GroupMember.folder('F').filterTags(tags), tags);
      expect(GroupMember.folder('F', filter: 'nl').filterTags(tags),
          ['NL Amsterdam', 'nl Rotterdam']);
      expect(
          GroupMember.folder('F', filter: 'nl', invert: true).filterTags(tags),
          ['de Berlin']);
      expect(GroupMember.folder('F', filter: '(').filterTags(tags), isNull);
    });

    test('перепись префикса — только члены своего контейнера', () {
      final g = LinkGroup(tag: 'g', members: [
        GroupMember.subscription('S1', filter: '^RU: nl', invert: true),
        GroupMember.subscription('S2', filter: '^RU: nl'),
        GroupMember.subscription('S1'),
      ]);
      final r = rewriteGroupMemberFilterPrefix(g,
          containerId: 'S1', oldPrefix: 'RU:', newPrefix: 'NL:');
      expect(r.changed, isTrue);
      expect(r.group.members, [
        GroupMember.subscription('S1', filter: '^NL: nl', invert: true),
        GroupMember.subscription('S2', filter: '^RU: nl'),
        GroupMember.subscription('S1'),
      ]);
      final none = rewriteGroupMemberFilterPrefix(g,
          containerId: 'S3', oldPrefix: 'RU:', newPrefix: 'NL:');
      expect(none.changed, isFalse);
      expect(identical(none.group, g), isTrue);
    });
  });

  group('член без type (форма до 1.1.191)', () {
    const directions = {'vpn-main'};
    GroupMemberType read(Map<String, dynamic> raw,
            [Set<String> dirs = directions]) =>
        groupMemberOf(groupMemberReadFromRecord(raw)!, dirs).type;

    test('имя Направления — direction', () {
      expect(read({'tag': 'vpn-main'}), GroupMemberType.direction);
    });

    test('-auto Направления — direction', () {
      expect(read({'tag': 'vpn-main-auto'}), GroupMemberType.direction);
    });

    test('direct-out — node, даже если стоит среди Направлений', () {
      expect(read({'tag': 'direct-out'}), GroupMemberType.node);
      expect(read({'tag': 'direct-out'}, {'direct-out', 'vpn-main'}),
          GroupMemberType.node);
    });

    test('обычный узел — node', () {
      expect(read({'tag': 'relay-root'}), GroupMemberType.node);
    });

    test('пара с тегом Направления — node: Направление корневое', () {
      expect(read({'folder_id': 'F1', 'tag': 'vpn-main'}),
          GroupMemberType.node);
    });

    test('незнакомый type и контейнер без folder_id — отброс', () {
      expect(groupMemberReadFromRecord({'type': 'fold', 'tag': 'x'}), isNull);
      expect(groupMemberReadFromRecord({'type': 'folder'}), isNull);
      expect(groupMemberReadFromRecord({'type': 'node'}), isNull);
    });

    test('type строгий: direction с тегом узла читается direction', () {
      expect(read({'type': 'direction', 'tag': 'relay-root'}),
          GroupMemberType.direction);
    });
  });

  group('type у detour и позиций цепочки снимается', () {
    test('ссылка detour: type не читается и не пишется', () {
      final link = nodeLinkFromRecord(
          {'type': 'node', 'folder_id': 'F1', 'tag': 'de-1'})!;
      expect(link, const NodeLink(folderId: 'F1', tag: 'de-1'));
      expect(nodeLinkToRecord(link), {'folder_id': 'F1', 'tag': 'de-1'});
    });

    test('позиции цепочки: type снят', () {
      final chain = chainFromRecord({
        'kind': 'chain',
        'tag': 'c1',
        'hops': [
          {'type': 'node', 'tag': 'a'},
          {'type': 'direction', 'tag': 'vpn-1'},
        ],
      }).value!;
      expect(chain.hops, const [NodeLink(tag: 'a'), NodeLink(tag: 'vpn-1')]);
      expect(chainToRecord(chain)['hops'], [
        {'tag': 'a'},
        {'tag': 'vpn-1'},
      ]);
    });
  });

  group('узел автовыбора в папке', () {
    AutoSelectSpec spec(List<NodeLink> members) => AutoSelectSpec(
          id: 'x',
          tag: 'Best',
          label: 'Best',
          membership: ExplicitMembers(members),
          params: const AutoSelectParams(),
        );

    test('явный состав пишется с type: node, default — без type', () {
      final g = spec(const [
        NodeLink(folderId: 'F1', tag: 'a'),
        NodeLink(tag: 'b'),
      ]);
      final rec = autoGroupMemberToRecord(FolderMember.auto(g), g, 'F1');
      expect((rec['group'] as Map)['members'], [
        {'type': 'node', 'folder_id': 'F1', 'tag': 'a'},
        {'type': 'node', 'folder_id': 'F1', 'tag': 'b'},
      ]);
    });

    test('чтение: type снимается, член другого вида отброшен', () {
      final read = autoGroupMemberFromRecord({
        'kind': 'auto',
        'tag': 'Best',
        'group': {
          'group_type': 'urltest',
          'members': [
            {'type': 'node', 'folder_id': 'F1', 'tag': 'a'},
            {'tag': 'b'},
            {'type': 'direction', 'tag': 'vpn-1'},
          ],
        },
      }, folderId: 'F1', where: 'test');
      final g = read.member.node! as AutoSelectSpec;
      expect((g.membership as ExplicitMembers).members, const [
        NodeLink(folderId: 'F1', tag: 'a'),
        NodeLink(folderId: 'F1', tag: 'b'),
      ]);
    });
  });

  group('переписывание ссылок на группу (минимум W1)', () {
    final g = LinkGroup(tag: 'g', members: [
      const GroupMember.node(NodeLink(tag: 'other')),
      GroupMember.direction('other'),
      const GroupMember.node(NodeLink(folderId: 'F', tag: 'other')),
    ]);

    test('переименование трогает только корневые члены-узлы', () {
      final out = retargetGroupRootNodeMembers(g, {'other': 'renamed'});
      expect(out.members, [
        const GroupMember.node(NodeLink(tag: 'renamed')),
        GroupMember.direction('other'),
        const GroupMember.node(NodeLink(folderId: 'F', tag: 'other')),
      ]);
      expect(identical(retargetGroupRootNodeMembers(g, {'x': 'y'}), g), isTrue);
    });

    test('удаление снимает только корневые члены-узлы', () {
      expect(dropGroupRootNodeMembers(g, 'other').members, hasLength(2));
    });
  });
}
