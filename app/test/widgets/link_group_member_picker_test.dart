import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/link_group.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/source_chain.dart';
import 'package:lxbox/services/builder/node_link_pool.dart';
import 'package:lxbox/services/link_groups/link_group_graph.dart';
import 'package:lxbox/widgets/link_group_member_picker.dart';

// Задача 782 W3 — дерево выбора члена группы (member-picker): ветки
// Directions / папка / Nodes, `direct-out` строкой на уровне веток, уже
// выбранное с галкой, ведущее обратно — приглушено и не выбирается.

SocksSpec _node(String tag) => SocksSpec(
      id: 'id-$tag',
      tag: tag,
      label: tag,
      server: 'h.example',
      port: 1080,
      rawSource: '',
    );

final _server = UserServer(
  id: 'srv',
  name: '',
  enabled: true,
  tagPrefix: '',
  detourPolicy: DetourPolicy.defaults,
  nodes: [_node('home')],
);

final _folder = FolderServers(
  id: 'F1',
  name: 'Work',
  enabled: true,
  tagPrefix: '',
  detourPolicy: DetourPolicy.defaults,
  members: [
    FolderMember(raw: '', node: _node('de-1')),
    FolderMember(raw: '', node: _node('de-2')),
  ],
);

const _directions = [
  Direction(tag: 'vpn-1', label: 'VPN', auto: DirectionAuto()),
];

LinkGroupPickTree _tree(LinkGroup self, List<LinkGroup> groups,
    {List<SourceChain> chains = const [], UserServer? server}) {
  final lists = <ServerList>[server ?? _server, _folder];
  final entries = [for (final l in lists) SubscriptionEntry(list: l)];
  final pool = computeNodeLinkPool(lists,
      directions: _directions, linkGroupTags: [for (final g in groups) g.tag]);
  return buildLinkGroupPickTree(
    group: self,
    entries: entries,
    directions: _directions,
    chains: chains,
    groups: groups,
    pool: pool,
    graph: linkGroupGraph(
        groups: groups, chains: chains, lists: lists, pool: pool),
  );
}

void main() {
  test('ветки: Directions, папка, Nodes; direct-out отдельно', () {
    const self = LinkGroup(tag: 'g1');
    final tree = _tree(self, [self]);
    expect(tree.branches.map((b) => b.key), ['directions', 'F1', 'nodes']);
    final dirs = tree.branches.first.rows.map((r) => r.member).toList();
    expect(dirs, [GroupMember.direction('vpn-1'), GroupMember.direction('vpn-1-auto')]);
    final folder = tree.branches[1].rows.map((r) => r.member).toList();
    expect(folder, [
      GroupMember.folder('F1'),
      const GroupMember.node(NodeLink(folderId: 'F1', tag: 'de-1')),
      const GroupMember.node(NodeLink(folderId: 'F1', tag: 'de-2')),
    ]);
    expect(tree.branches.last.rows.map((r) => r.member),
        [const GroupMember.node(NodeLink(tag: 'home'))]);
    // direct-out — член `type: node`, не лист ветки.
    expect(tree.directOut.member,
        const GroupMember.node(NodeLink(tag: 'direct-out')));
    for (final b in tree.branches) {
      expect(b.rows.map((r) => r.member), isNot(contains(tree.directOut.member)));
    }
  });

  test('уже выбранное — галка; ведущее обратно — не выбирается', () {
    // g2 содержит g1: член g2 в g1 замкнул бы кольцо.
    const g1 = LinkGroup(tag: 'g1', members: [
      GroupMember.node(NodeLink(tag: 'home')),
    ]);
    const g2 = LinkGroup(tag: 'g2', members: [
      GroupMember.node(NodeLink(tag: 'g1')),
    ]);
    final tree = _tree(g1, [g1, g2]);
    final nodes = tree.branches.last.rows;
    final home = nodes.firstWhere((r) => r.title == 'home');
    expect(home.chosen, isTrue);
    expect(home.selectable, isFalse);
    final back = nodes.firstWhere((r) => r.title == 'g2');
    expect(back.leadsBack, isTrue);
    expect(back.selectable, isFalse);
  });

  test('033 P11 — у строки контейнера галки нет: её можно взять ещё раз', () {
    final g1 = LinkGroup(tag: 'g1', members: [
      GroupMember.folder('F1'),
      GroupMember.folder('F1', filter: 'de'),
    ]);
    final tree = _tree(g1, [g1]);
    final row = tree.branches[1].rows.first;
    expect(row.member, GroupMember.folder('F1'));
    expect(row.title, 'Nodes of this folder…');
    expect(row.chosen, isFalse);
    expect(row.selectable, isTrue);
  });

  testWidgets('direct-out — строка на уровне веток; тап кладёт ссылку',
      (tester) async {
    const self = LinkGroup(tag: 'g1');
    GroupMember? picked;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              picked = await showLinkGroupMemberPicker(context,
                  tree: _tree(self, [self]));
            },
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    // Ветка Directions раскрыта, ветка папки — нет.
    expect(find.text('VPN'), findsOneWidget);
    expect(find.text('de-1'), findsNothing);
    // direct-out виден без раскрытия веток.
    expect(find.text('direct-out'), findsOneWidget);
    await tester.tap(find.text('direct-out'));
    await tester.pumpAndSettle();
    expect(picked, const GroupMember.node(NodeLink(tag: 'direct-out')));
  });

  // Как у лаунчера: состав Направлений «ведёт обратно» не даёт (кольцо через
  // Направление рвёт сборка у Направления), а detour узла на эту группу —
  // даёт.
  test('Направление выбирается; узел с detour на группу — нет', () {
    const self = LinkGroup(tag: 'g1');
    final viaGroup = UserServer(
      id: 'srv',
      name: '',
      enabled: true,
      tagPrefix: '',
      detourPolicy: DetourPolicy.defaults
          .copyWith(overrideDetour: const NodeLink(tag: 'g1')),
      nodes: [_node('home')],
    );
    final tree = _tree(self, [self], server: viaGroup);
    expect(tree.branches.first.rows.every((r) => r.selectable), isTrue);
    final home = tree.branches.last.rows.firstWhere((r) => r.title == 'home');
    expect(home.leadsBack, isTrue);
  });

  // Задача 772 — длинная ветка: первые 50 строк и «Show all N…», переход —
  // поиск листа по имени источника.
  group('длинная ветка подписки', () {
    LinkGroupPickTree bigTree(int n) => LinkGroupPickTree(
          branches: [
            LinkGroupPickBranch(
              key: 'S1',
              title: 'Big sub',
              icon: Icons.cloud_outlined,
              rows: [
                for (var i = 0; i < n; i++)
                  LinkGroupPickRow(
                    member: GroupMember.node(
                        NodeLink(folderId: 'S1', tag: 'n$i')),
                    title: 'n$i',
                    subtitle: 'SOCKS',
                  ),
              ],
            ),
          ],
          directOut: const LinkGroupPickRow(
            member: GroupMember.node(NodeLink(tag: 'direct-out')),
            title: 'direct-out',
          ),
        );

    /// Открывает лист и раскрывает ветку; выбранный член — в [picked].
    Future<void> openBranch(WidgetTester tester, LinkGroupPickTree tree,
        List<GroupMember> picked) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                final m = await showLinkGroupMemberPicker(context, tree: tree);
                if (m != null) picked.add(m);
              },
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Big sub'));
      await tester.pumpAndSettle();
    }

    Finder rows() => find.byWidgetPredicate(
        (w) => w is Text && (w.data?.startsWith(RegExp(r'n\d')) ?? false),
        skipOffstage: false);

    testWidgets('50 строк — все, без кнопки', (tester) async {
      await openBranch(tester, bigTree(50), []);
      expect(rows(), findsNWidgets(50));
      expect(find.byKey(const ValueKey('member-branch-show-all-S1')),
          findsNothing);
    });

    testWidgets('51 строка — 50 и Show all 51…; поиск отдаёт того же члена',
        (tester) async {
      final picked = <GroupMember>[];
      await openBranch(tester, bigTree(51), picked);
      expect(rows(), findsNWidgets(50));
      expect(find.text('n50', skipOffstage: false), findsNothing);
      final showAll = find.byKey(const ValueKey('member-branch-show-all-S1'),
          skipOffstage: false);
      expect(showAll, findsOneWidget);
      expect(find.text('Show all 51…', skipOffstage: false), findsOneWidget);

      await tester.ensureVisible(showAll);
      await tester.pumpAndSettle();
      await tester.tap(showAll);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'Big sub'), findsOneWidget);

      final last = find.text('n50');
      await tester.scrollUntilVisible(last, 200,
          scrollable: find.byWidgetPredicate((w) =>
              w is Scrollable && w.axisDirection == AxisDirection.down));
      await tester.tap(last);
      await tester.pumpAndSettle();
      expect(picked,
          [const GroupMember.node(NodeLink(folderId: 'S1', tag: 'n50'))]);
    });
  });
}
