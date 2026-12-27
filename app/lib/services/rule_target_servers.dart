/// Задача 790 — цели правила и detour DNS помимо Направлений («Servers»).
///
/// Только цели с устойчивым тегом: одиночный корневой сервер (в том числе
/// Tailscale), сервер папки (её состав меняет только пользователь), корневая
/// цепочка хопов, группа из ссылок (фича 033) и папка или подписка, заменённая
/// группой (565F). Узлы подписок сюда не попадают: их теги плывут при
/// обновлении.
library;

import '../models/direction.dart'
    show Direction, UrltestMode, kReservedDirectionTags;
import '../models/link_group.dart';
import '../models/node_spec.dart';
import '../models/server_list.dart';
import '../models/source_chain.dart';
import '../models/source_replace.dart';
import 'builder/node_link_pool.dart';
import 'builder/source_replace_build.dart' show findReplaceTagConflicts;
import 'node_hash.dart' show sourceDisableKeys;
import 'tag_resolver.dart';

enum RuleTargetKind { server, tailscale, chain, group, replace }

/// Одна цель раздела Servers пикера цели.
class RuleTargetServer {
  const RuleTargetServer({
    required this.tag,
    required this.kind,
    this.protocol = '',
    this.count = 0,
    this.mode,
    this.replaceMode,
    this.folderId = '',
    this.folderName = '',
  });

  /// Финальный тег в конфиге — то, что пишется в `outbound` / `detour`.
  final String tag;
  final RuleTargetKind kind;

  /// Протокол узла для показа (`vless`, …) — у [RuleTargetKind.server].
  final String protocol;

  /// Число членов группы или позиций цепочки.
  final int count;

  /// Режим автовыбора — у [RuleTargetKind.group] и у
  /// [RuleTargetKind.replace] в режиме Auto.
  final UrltestMode? mode;

  /// Режим замены источника группой — у [RuleTargetKind.replace].
  final ReplaceMode? replaceMode;

  /// Папка сервера: ветка списка цели; пусто — раздел Servers. У
  /// [RuleTargetKind.replace] — сам заменённый источник.
  final String folderId;
  final String folderName;

  /// Имя для показа: у заменённого источника — имя папки или подписки, имя
  /// группы стоит рядом с видом, если отличается (паритет с лаунчером).
  String get title => kind == RuleTargetKind.replace ? folderName : tag;

  @override
  bool operator ==(Object other) =>
      other is RuleTargetServer &&
      other.tag == tag &&
      other.kind == kind &&
      other.protocol == protocol &&
      other.count == count &&
      other.mode == mode &&
      other.replaceMode == replaceMode &&
      other.folderId == folderId &&
      other.folderName == folderName;

  @override
  int get hashCode => Object.hash(
      tag, kind, protocol, count, mode, replaceMode, folderId, folderName);

  @override
  String toString() => 'RuleTargetServer($tag, ${kind.name})';
}

/// Свой сервер, который может быть целью: узел одиночного сервера или член
/// папки. [tag] — финальный тег без суффикса коллизии; [on] — идёт в конфиг.
typedef _OwnServer = ({NodeSpec node, ServerList list, String tag, bool on});

/// Свои серверы источников, выключенные тоже. Узлы автовыбора папки — не цели.
/// Одиночный сервер с префиксом записи — тоже: лаунчер на корне его не
/// применяет, финальный тег у сторон разошёлся бы (контракт 1.1.197,
/// BACKUP.md §3).
Iterable<_OwnServer> _ownServers(List<ServerList> lists) sync* {
  for (final l in lists) {
    if (l is UserServer && l.tagPrefix.isEmpty) {
      for (final n in l.nodes) {
        if (n.tag.isEmpty) continue;
        yield (node: n, list: l, tag: n.tag, on: l.enabled);
      }
    } else if (l is FolderServers) {
      for (final m in l.members) {
        final n = m.node;
        if (n == null || n.isGroup || n.tag.isEmpty) continue;
        yield (
          node: n,
          list: l,
          tag: TagResolver.displayTag(l.tagPrefix, n.tag),
          on: l.enabled && m.enabled,
        );
      }
    }
  }
}

/// Теги, под которыми сервер папки — не цель: то же имя у другого своего
/// сервера, и по тегу не понять, который имели в виду. Считаются серверы,
/// идущие в конфиг, и выключенные одиночные (правило могло остаться на нём);
/// выключенный сервер папки не мешает — так стоит копия папки (Duplicate).
Set<String> _ambiguousFolderTags(Iterable<_OwnServer> own) {
  final seen = <String>{};
  return {
    for (final s in own)
      if ((s.on || s.list is UserServer) && !seen.add(s.tag)) s.tag,
  };
}

/// Финальные теги узлов папок, годных в цели: [emitted] — тег, который узлу
/// дала сборка. Тег с суффиксом коллизии и тег-тёзка другого своего сервера
/// сюда не входят — правило на них снимается как на узле подписки
/// (`findCapturedTargets`).
Set<String> folderTargetTags(
  List<ServerList> lists,
  String? Function(NodeSpec node) emitted,
) {
  final own = _ownServers(lists).toList();
  final ambiguous = _ambiguousFolderTags(own);
  return {
    for (final s in own)
      if (s.on &&
          s.list is FolderServers &&
          !ambiguous.contains(s.tag) &&
          emitted(s.node) == s.tag)
        s.tag,
  };
}

/// Финальные теги своих серверов, годных в цели (узел → тег, по identity
/// узла), в порядке источников. Правила отбора — у
/// [collectRuleTargetServers].
Map<NodeSpec, String> serverTargetTags(
  List<ServerList> lists, {
  List<LinkGroup> groups = const [],
  List<Direction> directions = const [],
}) {
  final own = _ownServers(lists).toList();
  final ambiguous = _ambiguousFolderTags(own);
  final tagOf = Map<NodeSpec, String>.identity();
  for (final s in own) {
    if (!s.on) continue;
    if (s.list is FolderServers && ambiguous.contains(s.tag)) continue;
    tagOf[s.node] = s.tag;
  }
  final out = Map<NodeSpec, String>.identity();
  // Годных серверов нет — пул (эмиссия всех узлов источников) не нужен.
  if (tagOf.isEmpty) return out;
  final seen = <String>{};
  computeNodeLinkPool(
    lists,
    directions: directions,
    linkGroupTags: [
      for (final g in groups)
        if (g.enabled) g.tag,
    ],
    onNodeEmitted: (node, finalTag) {
      if (finalTag != tagOf[node]) return;
      if (!seen.add(finalTag)) return;
      out[node] = finalTag;
    },
  );
  return out;
}

/// Финальные теги удаляемых серверов [nodes], на которые могут вести правила
/// и DNS. Выключенный сервер — под тегом, какой был бы при включении, если
/// это имя не носит другая цель ([rootTags] — теги групп и цепочек) или
/// другой свой сервер.
List<String> deletedServerTags(
  List<ServerList> lists,
  List<NodeSpec> nodes, {
  List<LinkGroup> groups = const [],
  List<Direction> directions = const [],
  Set<String> rootTags = const {},
}) {
  Map<NodeSpec, String> tagsOf(List<ServerList> l) =>
      serverTargetTags(l, groups: groups, directions: directions);
  final gone = Set<NodeSpec>.identity()..addAll(nodes);
  final own = _ownServers(lists).toList();
  final off = [
    for (final s in own)
      if (!s.on && gone.contains(s.node)) s.node,
  ];
  final tags = Map<NodeSpec, String>.identity()..addAll(tagsOf(lists));
  if (off.isNotEmpty) {
    final others = {
      ...rootTags,
      for (final s in own)
        if (!gone.contains(s.node)) s.tag,
    };
    final whenOn = tagsOf(_withTurnedOn(lists, off));
    for (final n in off) {
      if (whenOn[n] case final t? when !others.contains(t)) tags[n] = t;
    }
  }
  return {for (final n in nodes) ?tags[n]}.toList();
}

/// Теги [before], которые правка источников могла увести: свой сервер под
/// этим тегом теперь зовётся иначе. Без пула — дешёвый отсев перед
/// [serverTargetMoves].
Set<String> renamedServerTags(
  List<ServerList> before,
  List<ServerList> after, {
  Map<NodeSpec, NodeSpec> renamed = const {},
}) {
  final now = Map<NodeSpec, String>.identity();
  for (final s in _ownServers(after)) {
    now[s.node] = s.tag;
  }
  return {
    for (final s in _ownServers(before))
      if (now[renamed[s.node] ?? s.node] case final t? when t != s.tag) s.tag,
  };
}

/// Задача 790 — карта «старый финальный тег → новый» целей-серверов после
/// правки источников [before] → [after] ([renamed] — узел, заменивший
/// прежний): переименование, смена префикса папки, перенос в папку, из неё и
/// между папками. Узел, переставший быть целью, в карту не попадает: его
/// ссылки снимает сборка (задача 784) или удаление с выбором замены.
///
/// Выключенный сервер тоже ведёт ссылки за собой: его теги — какими они были
/// бы при включении. Имя могло достаться другому, поэтому его ссылки остаются
/// на месте, если прежний или новый тег носит другая цель ([rootTags] — теги
/// групп и цепочек, в том числе выключенных) или прежний — другой свой сервер.
Map<String, String> serverTargetMoves(
  List<ServerList> before,
  List<ServerList> after, {
  Map<NodeSpec, NodeSpec> renamed = const {},
  List<LinkGroup> groups = const [],
  List<Direction> directions = const [],
  Set<String> rootTags = const {},
}) {
  Map<NodeSpec, String> tagsOf(List<ServerList> lists) =>
      serverTargetTags(lists, groups: groups, directions: directions);
  final was = tagsOf(before);
  final now = tagsOf(after);
  // Прежний тег взял другой одиночный сервер — ссылки остаются за ним.
  final standalone = Set<NodeSpec>.identity()
    ..addAll([
      for (final l in after)
        if (l is UserServer) ...l.nodes,
    ]);
  final taken = {
    for (final e in now.entries)
      if (standalone.contains(e.key)) e.value,
  };
  final moves = <String, String>{};
  was.forEach((node, tag) {
    final next = now[renamed[node] ?? node];
    if (next != null && next != tag && !taken.contains(tag)) {
      moves[tag] = next;
    }
  });

  final ownAfter = _ownServers(after).toList();
  final successors = Map<NodeSpec, _OwnServer>.identity();
  for (final s in ownAfter) {
    successors[s.node] = s;
  }
  final off = <(NodeSpec, NodeSpec)>[
    for (final s in _ownServers(before))
      if (successors[renamed[s.node] ?? s.node] case final n?
          when n.tag != s.tag && !(s.on && n.on))
        (s.node, n.node),
  ];
  if (off.isEmpty) return moves;
  final wasOn = tagsOf(_withTurnedOn(before, [for (final p in off) p.$1]));
  final nowOn = tagsOf(_withTurnedOn(after, [for (final p in off) p.$2]));
  for (final (node, successor) in off) {
    final tag = wasOn[node];
    final next = nowOn[successor];
    if (tag == null || next == null || next == tag) continue;
    final othersTags = {
      ...rootTags,
      for (final e in now.entries)
        if (!identical(e.key, successor)) e.value,
    };
    final namesake =
        ownAfter.any((s) => !identical(s.node, successor) && s.tag == tag);
    if (namesake || othersTags.contains(tag) || othersTags.contains(next)) {
      continue;
    }
    moves[tag] = next;
  }
  return moves;
}

/// Источники, где узлы [nodes] включены вместе со своим контейнером; соседи
/// остаются как были.
List<ServerList> _withTurnedOn(List<ServerList> lists, List<NodeSpec> nodes) {
  final wanted = Set<NodeSpec>.identity()..addAll(nodes);
  return [
    for (final l in lists)
      switch (l) {
        UserServer() when l.nodes.any(wanted.contains) =>
          l.copyWith(enabled: true),
        FolderServers() when l.members.any((m) => wanted.contains(m.node)) =>
          l.copyWith(enabled: true, members: [
            for (final m in l.members)
              if (wanted.contains(m.node))
                m.copyWith(enabled: true)
              else if (l.enabled)
                m
              else
                m.copyWith(enabled: false),
          ]),
        _ => l,
      },
  ];
}

/// Папки и подписки, заменённые группой, которые сборка выпустит под их именем
/// (565F): источник включён, в нём есть включённый сервер, имя не занято
/// ([findReplaceTagConflicts] — то же правило, что у сборки).
List<RuleTargetServer> replaceTargets(
  List<ServerList> lists, {
  List<LinkGroup> groups = const [],
  List<Direction> directions = const [],
}) {
  final blocked = {
    for (final c in findReplaceTagConflicts(
      lists,
      directionNames: {for (final d in directions) ...[d.tag, d.autoTag]},
      systemNames: {
        ...kReservedDirectionTags,
        for (final g in groups) g.tag,
      },
    ))
      c.listId,
  };
  return [
    for (final l in lists)
      if (l.replace case final r?
          when l.enabled && r.tag.trim().isNotEmpty && !blocked.contains(l.id))
        if (_replaceMembers(l, r.mode) case final n when n > 0)
          RuleTargetServer(
            tag: r.tag.trim(),
            kind: RuleTargetKind.replace,
            count: n,
            mode: r.mode == ReplaceMode.auto ? r.autoOrDefault.mode : null,
            replaceMode: r.mode,
            folderId: l.id,
            folderName: l.name.trim().isEmpty ? r.tag.trim() : l.name.trim(),
          ),
  ];
}

/// Включённые узлы источника, которые войдут в группу [mode]: в автовыбор
/// авто-узлы источника не идут, в ручной выбор — идут.
int _replaceMembers(ServerList l, ReplaceMode mode) {
  final off = l is SubscriptionServers && l.disabledHashes.isNotEmpty
      ? l.disabledHashes
      : null;
  final ids = off == null ? null : sourceDisableKeys(l.nodes);
  return l.nodes
      .where((n) =>
          (mode != ReplaceMode.auto || !n.isGroup) &&
          (off == null || !off.containsKey(ids![n])))
      .length;
}

/// Цели Servers в порядке: серверы и Tailscale (порядок источников),
/// цепочки, группы; следом заменённые источники ([replaceTargets]) и серверы
/// папок (порядок папок и членов).
///
/// - Сервер — включённый узел включённого одиночного сервера без префикса
///   записи, эмитированный под своим тегом. Узел с номером коллизии
///   (` #2`, ` #3`) не предлагается: его тег зависит от порядка источников.
///   Звенья родной цепочки записи — не цели.
/// - Сервер папки — включённый член включённой папки с теми же условиями, чьё
///   имя не носит другой свой сервер; узел автовыбора папки — не цель.
/// - Цепочка и группа — включённые, тег как есть (уникальность держит
///   сохранение).
List<RuleTargetServer> collectRuleTargetServers({
  required List<ServerList> lists,
  List<SourceChain> chains = const [],
  List<LinkGroup> groups = const [],
  List<Direction> directions = const [],
}) {
  final seen = <String>{};
  final servers = <RuleTargetServer>[];
  final folderServers = <RuleTargetServer>[];
  final folderOf = Map<NodeSpec, FolderServers>.identity();
  for (final l in lists) {
    if (l is! FolderServers) continue;
    for (final n in l.nodes) {
      folderOf[n] = l;
    }
  }
  serverTargetTags(lists, groups: groups, directions: directions).forEach((
    node,
    tag,
  ) {
    seen.add(tag);
    final folder = folderOf[node];
    (folder == null ? servers : folderServers).add(
      RuleTargetServer(
        tag: tag,
        kind: node.protocol == 'tailscale'
            ? RuleTargetKind.tailscale
            : RuleTargetKind.server,
        protocol: node.shownProtocol,
        folderId: folder?.id ?? '',
        folderName: folder?.name ?? '',
      ),
    );
  });
  return [
    ...servers,
    // Цепочка, которую сборка заведомо не выпустит (меньше двух позиций,
    // повтор, ссылка на себя), не предлагается.
    for (final c in chains)
      if (c.enabled &&
          c.tag.isNotEmpty &&
          chainEmitError(c).isEmpty &&
          seen.add(c.tag))
        RuleTargetServer(
          tag: c.tag,
          kind: RuleTargetKind.chain,
          count: c.hops.length,
        ),
    for (final g in groups)
      if (g.enabled && g.tag.isNotEmpty && seen.add(g.tag))
        RuleTargetServer(
          tag: g.tag,
          kind: RuleTargetKind.group,
          count: g.members.length,
          mode: g.params.mode,
        ),
    for (final r in replaceTargets(lists, groups: groups, directions: directions))
      if (seen.add(r.tag)) r,
    ...folderServers,
  ];
}
