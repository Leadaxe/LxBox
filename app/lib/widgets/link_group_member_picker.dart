/// Фича 033 (задача 782 W3) — выбор члена группы из ссылок: попап-дерево
/// по образцу пикера detour ([showDetourTargetPicker]) и пикера члена
/// лаунчера (SPEC 201, `source_group_tab.go`).
///
/// Ветки: Directions (подпись Направления и «<подпись> · auto» у
/// Направления с автовыбором); по ветке на каждую папку и подписку (первая
/// строка — «узлы контейнера…»: открывает окно фильтра имени (033 P11),
/// галки у неё нет никогда; дальше его узлы, в т. ч. узлы автовыбора
/// папки и узлы свёрнутой подписки); Nodes — одиночные серверы, цепочки,
/// другие группы. `direct-out` — отдельной строкой под ветками на их уровне.
/// Ветка папки или подписки длиннее [kBigMemberListThreshold] строк
/// раскрывается первыми строками и «Show all N…» — поиском по её имени.
///
/// Уже выбранное — с галкой, повторно не кладётся; ведущее обратно в группу —
/// приглушено с причиной и не выбирается; `block` не предлагается;
/// выключенные узлы — приглушены, но выбираются. Один тап — одна ссылка,
/// дерево закрывается.
library;

import 'package:flutter/material.dart';

import '../config/consts.dart';
import '../controllers/subscription_controller.dart';
import '../models/direction.dart';
import '../models/link_group.dart';
import '../models/protocol_names.dart';
import '../models/node_link.dart';
import '../models/server_list.dart';
import '../models/source_chain.dart';
import '../services/builder/node_link_resolve.dart';
import '../services/l10n/locale_controller.dart';
import '../services/link_groups/link_group_graph.dart';
import '../services/node_link_address.dart';
import '../services/tag_resolver.dart';
import 'picker_search.dart';

/// Строка-кандидат дерева.
class LinkGroupPickRow {
  const LinkGroupPickRow({
    required this.member,
    required this.title,
    this.subtitle = '',
    this.chosen = false,
    this.leadsBack = false,
    this.muted = false,
  });

  final GroupMember member;
  final String title;
  final String subtitle;

  /// Уже в составе: галка, не кладётся.
  final bool chosen;

  /// Ведёт обратно в эту группу: приглушена, не выбирается.
  final bool leadsBack;

  /// Выключенный узел: приглушён, но выбирается.
  final bool muted;

  bool get selectable => !chosen && !leadsBack;
}

/// Ветка дерева.
class LinkGroupPickBranch {
  const LinkGroupPickBranch({
    required this.key,
    required this.title,
    required this.icon,
    required this.rows,
  });

  /// `directions`, `nodes` или `id` контейнера.
  final String key;
  final String title;
  final IconData icon;
  final List<LinkGroupPickRow> rows;
}

/// Дерево выбора: ветки и строка `direct-out` под ними.
class LinkGroupPickTree {
  const LinkGroupPickTree({required this.branches, required this.directOut});
  final List<LinkGroupPickBranch> branches;
  final LinkGroupPickRow directOut;
}

/// Строит дерево для группы [group] (её текущий, ещё не сохранённый состав).
LinkGroupPickTree buildLinkGroupPickTree({
  required LinkGroup group,
  required List<SubscriptionEntry> entries,
  required List<Direction> directions,
  required List<SourceChain> chains,
  required List<LinkGroup> groups,
  required NodeLinkTargets? pool,
  required Map<String, List<String>> graph,
}) {
  final chosen = group.members.toSet();
  LinkGroupPickRow row(GroupMember m, String title,
      {String subtitle = '', bool muted = false}) {
    // Строка контейнера открывает окно фильтра: один контейнер можно
    // добавить несколько раз с разными фильтрами — галки у неё нет.
    final isChosen = !m.type.isContainer && chosen.contains(m);
    final back = !isChosen &&
        linkLeadsBack(linkGroupMemberTargets(m, pool), group.tag, graph);
    return LinkGroupPickRow(
      member: m,
      title: title,
      subtitle: back ? getLocalText.s("Leads back to this group") : subtitle,
      chosen: isChosen,
      leadsBack: back,
      muted: muted,
    );
  }

  final branches = <LinkGroupPickBranch>[];

  // Directions.
  final dirRows = <LinkGroupPickRow>[];
  for (final d in directions) {
    if (!d.enabled) continue;
    dirRows.add(row(GroupMember.direction(d.tag), d.displayLabel));
    if (d.auto != null) {
      dirRows.add(row(GroupMember.direction(d.autoTag),
          getLocalText.s("%s · auto", d.displayLabel)));
    }
  }
  branches.add(LinkGroupPickBranch(
      key: 'directions',
      title: getLocalText.s("Directions"),
      icon: Icons.alt_route,
      rows: dirRows));

  // Папки и подписки — по ветке на каждую, в порядке списка источников.
  final nodeRows = <LinkGroupPickRow>[];
  for (final e in entries) {
    final l = e.list;
    if (l is UserServer) {
      for (final n in l.nodes) {
        if (n.tag.isEmpty) continue;
        final tag = TagResolver.displayTag(l.tagPrefix, n.tag);
        final link = NodeLink(tag: tag);
        nodeRows.add(row(GroupMember.node(link), tag,
            subtitle: protocolCaps(n.shownProtocol),
            muted: !l.enabled || pool?.finalOf(link) == null));
      }
      continue;
    }
    final isFolder = l is FolderServers;
    final raw = containerRawTags(l);
    final rows = <LinkGroupPickRow>[
      row(
          isFolder ? GroupMember.folder(l.id) : GroupMember.subscription(l.id),
          isFolder
              ? getLocalText.s("Nodes of this folder…")
              : getLocalText.s("Nodes of this subscription…"),
          muted: !l.enabled),
    ];
    for (final n in containerNodes(l)) {
      final rawTag = raw[n];
      if (rawTag == null || rawTag.isEmpty) continue;
      final link = NodeLink(folderId: l.id, tag: rawTag);
      rows.add(row(GroupMember.node(link), pool?.finalOf(link) ?? n.tag,
          subtitle: n.isGroup
              ? getLocalText.s("Auto node")
              : protocolCaps(n.shownProtocol),
          muted: !l.enabled || pool?.finalOf(link) == null));
    }
    branches.add(LinkGroupPickBranch(
      key: l.id,
      title: e.displayName,
      icon: isFolder ? Icons.folder_outlined : Icons.cloud_outlined,
      rows: rows,
    ));
  }

  // Nodes: одиночные серверы, цепочки, другие группы.
  for (final c in chains) {
    nodeRows.add(row(GroupMember.node(NodeLink(tag: c.tag)), c.tag,
        subtitle: getLocalText.s("Hop chain"), muted: !c.enabled));
  }
  for (final g in groups) {
    if (g.tag == group.tag) continue;
    nodeRows.add(row(GroupMember.node(NodeLink(tag: g.tag)), g.tag,
        subtitle: getLocalText.s("Auto group"), muted: !g.enabled));
  }
  branches.add(LinkGroupPickBranch(
      key: 'nodes',
      title: getLocalText.s("Nodes"),
      icon: Icons.dns_outlined,
      rows: nodeRows));

  return LinkGroupPickTree(
    branches: [
      for (final b in branches)
        if (b.rows.isNotEmpty) b,
    ],
    // `direct-out` — встроенная цель шаблона: член `type: node` (контракт).
    directOut: row(
        const GroupMember.node(NodeLink(tag: kDirectOutboundTag)),
        kDirectOutboundTag,
        subtitle: getLocalText.s("Built-in")),
  );
}

/// Открывает дерево. null — отмена.
Future<GroupMember?> showLinkGroupMemberPicker(
  BuildContext context, {
  required LinkGroupPickTree tree,
}) =>
    showPickerSheet<GroupMember>(
      context: context,
      builder: (ctx) => _MemberPickerSheet(tree: tree),
    );

class _MemberPickerSheet extends StatelessWidget {
  const _MemberPickerSheet({required this.tree});

  final LinkGroupPickTree tree;

  /// Строка ветки для поиска: заголовок, подпись и — у ветки папки или
  /// подписки — имя источника (набрал имя подписки — видны её узлы).
  PickerItem _item(LinkGroupPickRow r, LinkGroupPickBranch? b,
          {required bool indent, IconData? leading}) =>
      PickerItem(
        search: [
          r.title,
          r.subtitle,
          if (b != null && b.key != 'directions' && b.key != 'nodes') b.title,
        ],
        build: (ctx) => _rowTile(ctx, r, indent: indent, leading: leading),
      );

  @override
  Widget build(BuildContext context) {
    final items = {
      for (final b in tree.branches)
        b.key: [for (final r in b.rows) _item(r, b, indent: true)],
    };
    final directOut =
        _item(tree.directOut, null, indent: false, leading: Icons.north_east);
    return SearchablePickerSheet(
      title: getLocalText.s("Add member"),
      maxHeightFactor: 0.75,
      sections: [
        for (final b in tree.branches)
          PickerSection(title: b.title, items: items[b.key]!),
        PickerSection(items: [directOut]),
      ],
      idle: [
        for (final b in tree.branches)
          ExpansionTile(
            key: ValueKey('member-branch-${b.key}'),
            leading: Icon(b.icon, size: 20),
            title: Text(b.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            initiallyExpanded: b.key == 'directions',
            children: _long(b)
                ? [
                    for (final i in items[b.key]!
                        .take(kBigMemberListThreshold))
                      i.build(context),
                    _showAll(b),
                  ]
                : [for (final i in items[b.key]!) i.build(context)],
          ),
        // `direct-out` — на уровне веток, не листом последней.
        directOut.build(context),
        const SizedBox(height: 8),
      ],
    );
  }

  /// Ветка папки или подписки длиннее порога: раскрытие строит первые
  /// [kBigMemberListThreshold] строк и строку «Show all», остальное — в
  /// поиске по имени источника (плоский ленивый список). У Directions и
  /// Nodes имени ветки в строке поиска нет — их не режем.
  bool _long(LinkGroupPickBranch b) =>
      b.key != 'directions' &&
      b.key != 'nodes' &&
      b.rows.length > kBigMemberListThreshold;

  Widget _showAll(LinkGroupPickBranch b) => Builder(
        builder: (ctx) => ListTile(
          key: ValueKey('member-branch-show-all-${b.key}'),
          contentPadding: const EdgeInsets.only(left: 32, right: 16),
          title: Text(getLocalText.s("Show all %d…", b.rows.length),
              style: TextStyle(color: Theme.of(ctx).colorScheme.primary)),
          onTap: () => SearchablePickerSheet.searchFor(ctx, b.title),
        ),
      );

  Widget _rowTile(BuildContext context, LinkGroupPickRow r,
      {required bool indent, IconData? leading}) {
    final cs = Theme.of(context).colorScheme;
    final dim = r.leadsBack || r.muted;
    final color = dim ? cs.onSurfaceVariant.withValues(alpha: 0.6) : null;
    return ListTile(
      key: ValueKey('member-pick-${r.member}'),
      contentPadding: EdgeInsets.only(left: indent ? 32 : 16, right: 16),
      leading: leading == null ? null : Icon(leading, size: 20, color: color),
      title: Text(r.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: color)),
      subtitle: r.subtitle.isEmpty
          ? null
          : Text(r.subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 12,
                  color: r.leadsBack ? cs.error : cs.onSurfaceVariant)),
      trailing:
          r.chosen ? Icon(Icons.check, size: 18, color: cs.primary) : null,
      enabled: r.selectable,
      onTap: r.selectable ? () => Navigator.pop(context, r.member) : null,
    );
  }
}
