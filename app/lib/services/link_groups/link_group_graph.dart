/// Фича 033 (задача 782 W3) — граф «кто через кого идёт» для экранов:
/// пикер члена группы («Leads back to this group»), пикер detour (группа, в
/// составе которой носитель уже есть) и ⚠ кольца, возникшего позже.
///
/// Рёбра — из двух мест сразу:
/// - последний собранный конфиг: `outbounds[]` селекторов и `urltest`,
///   `detour` узлов — так видны Направления, включившие группу, и detour;
/// - хранение: члены групп (контейнер — его узлы по пулу) и позиции цепочек.
///   Сборка снимает член, замыкающий кольцо, и в конфиге этого ребра уже
///   нет; хранение помнит его, поэтому кольцо видно и после сборки.
///
/// Обход — тот же [chainPassesThrough], что у сборки колец групп
/// (`link_group_build.dart`): разойтись в ответе «ведёт обратно» экран и
/// сборка не могут.
library;

import '../../models/config_node.dart';
import '../../models/link_group.dart';
import '../../models/node_link.dart';
import '../../models/source_chain.dart';
import '../builder/chain_nodes.dart' show chainPassesThrough;
import '../builder/node_link_resolve.dart';

/// Финальные теги, на которые указывает член [m]: узел — его тег по пулу
/// (не нашёлся — тег ссылки), Направление — его тег, контейнер — его узлы
/// по пулу в порядке контейнера.
List<String> linkGroupMemberTargets(GroupMember m, NodeLinkTargets? pool) {
  if (m.type.isContainer) {
    return pool?.containerNodes(m.link.folderId) ?? const [];
  }
  if (m.type == GroupMemberType.direction || m.link.isRoot) {
    return [m.link.tag];
  }
  return [pool?.finalOf(m.link) ?? m.link.tag];
}

/// Граф рёбер «тег → теги, через которые он идёт».
Map<String, List<String>> linkGroupGraph({
  ParsedConfig? config,
  List<LinkGroup> groups = const [],
  List<SourceChain> chains = const [],
  NodeLinkTargets? pool,
}) {
  final out = <String, List<String>>{};
  void edge(String from, String to) {
    if (from.isEmpty || to.isEmpty || from == to) return;
    final list = out.putIfAbsent(from, () => []);
    if (!list.contains(to)) list.add(to);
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
  }
  for (final g in groups) {
    for (final m in g.members) {
      for (final t in linkGroupMemberTargets(m, pool)) {
        edge(g.tag, t);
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

/// Ссылка [link] — корневая ссылка на группу из [groups].
LinkGroup? linkGroupOf(NodeLink link, List<LinkGroup> groups) {
  if (!link.isRoot || link.isEmpty) return null;
  for (final g in groups) {
    if (g.tag == link.tag) return g;
  }
  return null;
}
