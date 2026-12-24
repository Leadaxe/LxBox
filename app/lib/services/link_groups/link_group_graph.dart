/// Фича 033 (задача 782 W3) — граф «кто через кого идёт» для экранов:
/// пикер члена группы («Leads back to this group»), пикер detour (группа, в
/// составе которой носитель уже есть) и ⚠ кольца, возникшего позже.
///
/// Рёбра — из хранения, как у лаунчера (`groupLoopTargets`, SPEC 201): члены
/// групп (контейнер — его узлы по пулу), позиции цепочек и detour узлов
/// ([lists]). Сборка снимает член, замыкающий кольцо, и в конфиге этого
/// ребра уже нет; хранение помнит его, поэтому кольцо видно и после сборки.
///
/// Состав Направлений в граф не входит намеренно: Направление с фильтром
/// «все узлы» берёт каждую собранную группу, и любое Направление читалось
/// бы «ведёт обратно». Кольцо через Направление рвёт сборка на стороне
/// Направления (`group_cycle_through_direction`), член остаётся. [config]
/// — только для экранов, которым нужен состав собранного конфига явно.
///
/// Обход — тот же [chainPassesThrough], что у сборки колец групп
/// (`link_group_build.dart`): разойтись в ответе «ведёт обратно» экран и
/// сборка не могут.
library;

import '../../models/config_node.dart';
import '../../models/link_group.dart';
import '../../models/node_link.dart';
import '../../models/server_list.dart';
import '../../models/source_chain.dart';
import '../builder/chain_nodes.dart' show chainPassesThrough;
import '../builder/handshake_detour.dart';
import '../builder/node_link_resolve.dart';
import '../builder/server_list_build.dart' show FolderDetourPlan;
import '../node_link_address.dart' show containerRawTags, folderMemberAddress, nodeAddressIn;
import '../tag_resolver.dart';

/// Финальные теги, на которые указывает член [m]: узел — его тег по пулу
/// (не нашёлся — тег ссылки), Направление — его тег, контейнер — его узлы
/// по пулу в порядке контейнера после фильтра имени (невалидный — ни
/// одного, как в сборке).
List<String> linkGroupMemberTargets(GroupMember m, NodeLinkTargets? pool) {
  if (m.type.isContainer) {
    return m.filterTags(pool?.containerNodes(m.link.folderId) ?? const []) ??
        const [];
  }
  if (m.type == GroupMemberType.direction || m.link.isRoot) {
    return [m.link.tag];
  }
  return [pool?.finalOf(m.link) ?? m.link.tag];
}

/// Член [m] выпал на последней сборке: среди выпавших [dropped] (параметр
/// `member` кода `group_member_dropped`) есть его имя [name]
/// ([linkGroupMemberName]) или его цели [targets].
///
/// Член-контейнер выпал, только если в группу не попал ни один его узел:
/// сборка называет его по имени, когда он не дал ни одного узла, а узлы,
/// снятые порознь (кольцо), — по тегам. Один выпавший тег узла контейнера не
/// значит, что выпал контейнер: тот же тег мог выпасть как отдельный член
/// (висячая ссылка), а через контейнер — попасть.
bool linkGroupMemberLeftOut(GroupMember m, String name, List<String> targets,
    Set<String> dropped) {
  if (dropped.contains(name)) return true;
  if (m.type.isContainer) {
    return targets.isNotEmpty && targets.every(dropped.contains);
  }
  return targets.any(dropped.contains);
}

/// Граф рёбер «тег → теги, через которые он идёт».
Map<String, List<String>> linkGroupGraph({
  ParsedConfig? config,
  List<LinkGroup> groups = const [],
  List<SourceChain> chains = const [],
  List<ServerList> lists = const [],
  NodeLinkTargets? pool,
}) {
  final out = <String, List<String>>{};
  final seen = <String, Set<String>>{};
  void edge(String from, String to) {
    if (from.isEmpty || to.isEmpty || from == to) return;
    if (!seen.putIfAbsent(from, () => {}).add(to)) return;
    out.putIfAbsent(from, () => []).add(to);
  }

  for (final e in (config?.byTag ?? const <String, ConfigNode>{}).entries) {
    final raw = e.value.raw;
    final members = raw['outbounds'];
    if (members is List) {
      for (final t in members) {
        if (t is String) edge(e.key, t);
      }
    }
    final detour = raw['detour'];
    if (detour is String) edge(e.key, detour);
    if (handshakeDetourOf(raw) case final h?) edge(e.key, h);
  }
  for (final g in groups) {
    for (final m in g.members) {
      for (final t in linkGroupMemberTargets(m, pool)) {
        edge(g.tag, t);
      }
    }
  }
  String finalOf(NodeLink l) => pool?.finalOf(l) ?? l.tag;
  for (final l in lists) {
    final policy = l.detourPolicy.overrideDetour;
    final nodes = l is UserServer
        ? [
            for (final n in l.nodes)
              if (n.tag.isNotEmpty) TagResolver.displayTag(l.tagPrefix, n.tag),
          ]
        : pool?.containerNodes(l.id) ?? const <String>[];
    if (policy.isNotEmpty) {
      final to = finalOf(policy);
      final skip = _withoutSourceDetour(l, finalOf);
      for (final n in nodes) {
        if (!skip.contains(n)) edge(n, to);
      }
    }
    // Помощник WARP: туннель узла открывается через него — то же ребро.
    if (l is UserServer && l.handshakeDetour.isNotEmpty) {
      for (final n in l.nodes) {
        if (n.tag.isEmpty || !takesHandshakeDetour(n)) continue;
        edge(TagResolver.displayTag(l.tagPrefix, n.tag),
            finalOf(l.handshakeDetour));
      }
    }
    if (l is FolderServers) {
      for (var i = 0; i < l.members.length; i++) {
        final d = l.members[i].detour;
        final at = folderMemberAddress(l, i);
        if (at == null) continue;
        if (d.isNotEmpty) edge(finalOf(at), finalOf(d));
        final h = l.members[i].handshakeDetour;
        final node = l.members[i].node;
        if (h.isNotEmpty && node != null && takesHandshakeDetour(node)) {
          edge(finalOf(at), finalOf(h));
        }
      }
    }
  }
  for (final c in chains) {
    for (final h in c.hops) {
      edge(c.tag, linkGroupMemberTargets(GroupMember.node(h), pool).single);
    }
  }
  return out;
}

/// Финальные теги узлов [l], которые через detour источника не идут: член
/// папки со своим detour (`FolderDetourPlan.policyFor`) и, в режиме «только
/// где нет», узел с родной цепочкой (`DetourPolicy.forNode`).
Set<String> _withoutSourceDetour(
    ServerList l, String Function(NodeLink) finalOf) {
  final policy = l.detourPolicy;
  if (l is! FolderServers && !policy.detourOnlyMissing) return const {};
  final plan = l is FolderServers ? FolderDetourPlan(l) : null;
  final raw = l is UserServer ? null : containerRawTags(l);
  final nodes = l.nodes;
  final out = <String>{};
  for (var i = 0; i < nodes.length; i++) {
    final own = (plan?.policyFor(i, policy) ?? policy).forNode(nodes[i]);
    if (own.overrideDetour == policy.overrideDetour) continue;
    final at = nodeAddressIn(l, nodes[i], raw: raw);
    if (at != null) out.add(finalOf(at));
  }
  return out;
}

/// Путь от [from] по рёбрам [graph] приходит в [target] (или это он сам).
bool linkReaches(String from, String target, Map<String, List<String>> graph) =>
    from == target || chainPassesThrough(from, target, graph);

/// Член с целями [targets] ведёт обратно в группу [groupTag].
bool linkLeadsBack(Iterable<String> targets, String groupTag,
        Map<String, List<String>> graph) =>
    targets.any((t) => linkReaches(t, groupTag, graph));

/// Пикер detour: группа [groupTag] замыкает кольцо для носителя, чьи
/// финальные теги — [holderTags] (сам узел; все узлы контейнера у политики
/// источника): от группы путь приходит в носителя.
bool linkGroupLoopsForHolder(String groupTag, Iterable<String> holderTags,
        Map<String, List<String>> graph) =>
    holderTags.any((h) => h.isNotEmpty && linkReaches(groupTag, h, graph));
