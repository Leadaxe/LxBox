/// Задача 790 — цели правила и detour DNS помимо Направлений («Servers»).
///
/// Только цели с устойчивым тегом: одиночный корневой сервер (в том числе
/// Tailscale), корневая цепочка хопов и группа из ссылок (фича 033). Узлы
/// подписок и папок сюда не попадают: их теги плывут при обновлении.
library;

import '../models/direction.dart' show Direction, UrltestMode;
import '../models/link_group.dart';
import '../models/node_spec.dart';
import '../models/server_list.dart';
import '../models/source_chain.dart';
import 'builder/node_link_pool.dart';
import 'tag_resolver.dart';

enum RuleTargetKind { server, tailscale, chain, group }

/// Одна цель раздела Servers пикера цели.
class RuleTargetServer {
  const RuleTargetServer({
    required this.tag,
    required this.kind,
    this.protocol = '',
    this.count = 0,
    this.mode,
  });

  /// Финальный тег в конфиге — то, что пишется в `outbound` / `detour`.
  final String tag;
  final RuleTargetKind kind;

  /// Протокол узла (`vless`, …) — у [RuleTargetKind.server].
  final String protocol;

  /// Число членов группы или позиций цепочки.
  final int count;

  /// Режим группы — у [RuleTargetKind.group].
  final UrltestMode? mode;

  @override
  bool operator ==(Object other) =>
      other is RuleTargetServer &&
      other.tag == tag &&
      other.kind == kind &&
      other.protocol == protocol &&
      other.count == count &&
      other.mode == mode;

  @override
  int get hashCode => Object.hash(tag, kind, protocol, count, mode);

  @override
  String toString() => 'RuleTargetServer($tag, ${kind.name})';
}

/// Цели Servers в порядке: серверы и Tailscale (порядок источников),
/// цепочки, группы.
///
/// - Сервер — включённый узел включённого одиночного сервера без префикса
///   записи, эмитированный под своим тегом. Узел с суффиксом коллизии
///   (`-1`, `-2`) не предлагается: его тег зависит от порядка источников.
///   Звенья родной цепочки записи — не цели.
/// - Цепочка и группа — включённые, тег как есть (уникальность держит
///   сохранение).
/// Финальные теги узлов одиночных серверов, годных в цели Servers (узел →
/// тег, по identity узла), в порядке источников. Правила отбора — у
/// [collectRuleTargetServers].
Map<NodeSpec, String> rootServerTargetTags(
  List<ServerList> lists, {
  List<LinkGroup> groups = const [],
  List<Direction> directions = const [],
}) {
  final owner = Map<NodeSpec, UserServer>.identity();
  for (final l in lists) {
    // Префикс записи — только у L×Box: лаунчер на корне его не применяет,
    // финальный тег у сторон разошёлся бы (контракт 1.1.197, BACKUP.md §3).
    if (l is UserServer && l.enabled && l.tagPrefix.isEmpty) {
      for (final n in l.nodes) {
        owner[n] = l;
      }
    }
  }
  final out = Map<NodeSpec, String>.identity();
  // Годных серверов нет — пул (эмиссия всех узлов источников) не нужен.
  if (owner.isEmpty) return out;
  final seen = <String>{};
  computeNodeLinkPool(
    lists,
    directions: directions,
    linkGroupTags: [
      for (final g in groups)
        if (g.enabled) g.tag,
    ],
    onNodeEmitted: (node, finalTag) {
      final l = owner[node];
      if (l == null) return;
      if (finalTag != TagResolver.displayTag(l.tagPrefix, node.tag)) return;
      if (!seen.add(finalTag)) return;
      out[node] = finalTag;
    },
  );
  return out;
}

/// Задача 790 — карта «старый финальный тег → новый» целей-серверов после
/// правки источников [before] → [after] ([renamed] — узел, заменивший
/// прежний). Узел, переставший быть целью, в карту не попадает: его ссылки
/// снимает сборка (задача 784) или удаление с выбором замены.
///
/// Выключенный переименованный сервер тоже ведёт ссылки за собой: его теги —
/// какими они были бы при включении. Имя могло достаться другому, поэтому
/// ссылки остаются на месте, если прежний или новый тег носит другая цель
/// ([rootTags] — теги групп и цепочек, в том числе выключенных) или прежний
/// — другой выключенный сервер.
Map<String, String> rootServerTargetMoves(
  List<ServerList> before,
  List<ServerList> after, {
  Map<NodeSpec, NodeSpec> renamed = const {},
  List<LinkGroup> groups = const [],
  List<Direction> directions = const [],
  Set<String> rootTags = const {},
}) {
  final was = rootServerTargetTags(
    before,
    groups: groups,
    directions: directions,
  );
  final now = rootServerTargetTags(
    after,
    groups: groups,
    directions: directions,
  );
  final taken = now.values.toSet();
  final moves = <String, String>{};
  was.forEach((node, tag) {
    final next = now[renamed[node] ?? node];
    // Старый тег занят другим узлом — ссылки остаются за ним.
    if (next != null && next != tag && !taken.contains(tag)) {
      moves[tag] = next;
    }
  });

  bool isOff(ServerList l) =>
      l is UserServer &&
      !l.enabled &&
      l.nodes.any((n) => renamed.containsKey(n) || renamed.containsValue(n));
  final edited = {
    for (final l in [...before, ...after])
      if (isOff(l)) l.id,
  };
  if (edited.isEmpty) return moves;
  Map<NodeSpec, String> whenOn(List<ServerList> lists) => rootServerTargetTags(
    [
      for (final l in lists)
        l is UserServer && edited.contains(l.id) ? l.copyWith(enabled: true) : l,
    ],
    groups: groups,
    directions: directions,
  );
  final wasOn = whenOn(before);
  final nowOn = whenOn(after);
  for (final l in before) {
    if (!edited.contains(l.id)) continue;
    for (final node in l.nodes) {
      final tag = wasOn[node];
      final successor = renamed[node];
      final next = nowOn[successor];
      if (tag == null || next == null || next == tag) continue;
      final othersTags = {
        ...rootTags,
        for (final e in now.entries)
          if (!identical(e.key, successor)) e.value,
      };
      final namesake = after.any(
        (o) =>
            o is UserServer &&
            o.id != l.id &&
            o.tagPrefix.isEmpty &&
            o.nodes.any((n) => n.tag == tag),
      );
      if (namesake || othersTags.contains(tag) || othersTags.contains(next)) {
        continue;
      }
      moves[tag] = next;
    }
  }
  return moves;
}

/// Цели Servers в порядке: серверы и Tailscale (порядок источников),
/// цепочки, группы.
///
/// - Сервер — включённый узел включённого одиночного сервера без префикса
///   записи, эмитированный под своим тегом. Узел с суффиксом коллизии
///   (`-1`, `-2`) не предлагается: его тег зависит от порядка источников.
///   Звенья родной цепочки записи — не цели.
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
  rootServerTargetTags(lists, groups: groups, directions: directions).forEach((
    node,
    tag,
  ) {
    seen.add(tag);
    servers.add(
      RuleTargetServer(
        tag: tag,
        kind: node.protocol == 'tailscale'
            ? RuleTargetKind.tailscale
            : RuleTargetKind.server,
        protocol: node.protocol,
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
  ];
}
