/// Кольца detour: пикер приглушает такую цель, API её отклоняет.
library;

import '../config/consts.dart' show kBlockOutboundTag, kDirectOutboundTag;
import '../models/direction.dart';
import '../models/link_group.dart';
import '../models/node_link.dart';
import '../models/node_spec.dart';
import '../models/server_list.dart';
import '../models/source_chain.dart';
import 'builder/handshake_detour.dart' show takesHandshakeDetour;
import 'builder/node_link_pool.dart'
    show computeNodeLinkPool, nodeLinkDisplay;
import 'builder/server_list_build.dart' show FolderDetourPlan;
import 'link_groups/link_group_graph.dart';
import 'node_link_address.dart';
import 'settings_storage.dart';

/// Фича 033 (задача 782 W3) — группа из ссылок [groupTag] как detour носителя
/// [holder] (сам узел; у политики источника — все его узлы) замыкает
/// кольцо: от группы путь (члены, раскрытые контейнеры, вложенные группы,
/// цепочки) приходит в носителя. Пикер такую группу не предлагает, а
/// сохранённый detour на неё показывается с ⚠ (кольцо возникло позже —
/// группа изменилась). Сборка в этом случае снимает член группы
/// (`group_member_dropped`).
bool detourGroupLoops(
  String groupTag, {
  required List<NodeLink> holder,
  required List<ServerList> lists,
  List<Direction> directions = const [],
  List<LinkGroup> linkGroups = const [],
  List<SourceChain> chains = const [],
}) {
  if (holder.isEmpty || !linkGroups.any((g) => g.tag == groupTag)) {
    return false;
  }
  return detourGroupLoopCheck(
    holder: holder,
    lists: lists,
    directions: directions,
    linkGroups: linkGroups,
    chains: chains,
  )(groupTag);
}

/// Проверка кольца для набора групп одним пулом и графом (пикер зовёт её
/// на каждую группу секции).
bool Function(String groupTag) detourGroupLoopCheck({
  required List<NodeLink> holder,
  required List<ServerList> lists,
  List<Direction> directions = const [],
  List<LinkGroup> linkGroups = const [],
  List<SourceChain> chains = const [],
}) {
  if (holder.isEmpty || linkGroups.isEmpty) return (_) => false;
  final pool = computeNodeLinkPool(lists,
      directions: directions,
      linkGroupTags: [
        for (final g in linkGroups)
          if (g.enabled) g.tag,
      ]);
  // Detour носителя в граф не берётся: проверяется именно он.
  final graph =
      linkGroupGraph(groups: linkGroups, chains: chains, pool: pool);
  final tags = [for (final h in holder) pool.finalOf(h) ?? h.tag];
  return (g) => linkGroupLoopsForHolder(g, tags, graph);
}

/// Ссылка, которую политика [p] даёт узлу как detour на сборке (зеркало
/// `ServerListBuild.build`): override при Replace или при «использовать
/// detour» с непустым override; иначе — нет.
NodeLink _effectiveDetour(DetourPolicy p) {
  final link = p.overrideDetour;
  if (link.isEmpty) return NodeLink.none;
  if (p.replaceDetourChain || p.useDetourServers) return link;
  return NodeLink.none;
}

/// Задача 239 (update 11.12.2026) — кольцо через узлы: путь detour от
/// кандидата (по текущим настройкам каждого источника — личный detour,
/// политика папки с exempt, override подписки или сервера) приходит в
/// одного из узлов носителя [holder]. Сборка такое кольцо роняет целиком,
/// поэтому пикер приглушает кандидата «leads back here». Выключенные
/// источники и члены в конфиг не идут — путь через них обрывается (цель
/// недоступна, `detour_unavailable`), кольца нет. Направления, группы и
/// свёртки — терминальные хопы (их выбор динамический).
///
/// Помощник WARP (`handshakeDetour`) — такое же ребро: кольцо через него
/// сборка тоже роняет.
bool Function(NodeLink candidate) detourNodeLoopCheck({
  required List<NodeLink> holder,
  required List<ServerList> lists,
}) {
  final path = detourNodeLoopPath(holder: holder, lists: lists);
  return (candidate) => path(candidate) != null;
}

/// То же с самим кольцом: узлы от кандидата до носителя включительно; `null` —
/// кольца нет.
List<NodeLink>? Function(NodeLink candidate) detourNodeLoopPath({
  required List<NodeLink> holder,
  required List<ServerList> lists,
}) {
  if (holder.isEmpty) return (_) => null;
  final next = <NodeLink, NodeLink>{};
  NodeLink orHelper(NodeLink detour, NodeSpec node, NodeLink helper) =>
      detour.isEmpty && takesHandshakeDetour(node) ? helper : detour;
  final subs = <String, SubscriptionServers>{};
  for (final l in lists) {
    if (!l.enabled) continue;
    switch (l) {
      case UserServer():
        for (final n in l.nodes) {
          final a = nodeAddressIn(l, n);
          if (a == null) continue;
          next.putIfAbsent(
              a,
              () => orHelper(_effectiveDetour(l.detourPolicy.forNode(n)), n,
                  l.handshakeDetour));
        }
      case FolderServers():
        final plan = FolderDetourPlan(l);
        final raw = containerRawTags(l);
        final nodes = l.nodes;
        final helpers = l.nodeHandshakeDetours;
        for (var i = 0; i < nodes.length; i++) {
          final a = nodeAddressIn(l, nodes[i], raw: raw);
          if (a == null) continue;
          next.putIfAbsent(
              a,
              () => orHelper(
                  _effectiveDetour(
                      plan.policyFor(i, l.detourPolicy).forNode(nodes[i])),
                  nodes[i],
                  helpers[i]));
        }
      case SubscriptionServers():
        // Узлы подписки целью пикера не бывают, а их тысячи: карту по ним
        // не строим — путь заходит в подписку только по чужой ссылке, тогда
        // сырые теги считаются лениво.
        subs[l.id] = l;
    }
  }
  final subNodes = <String, Map<String, NodeSpec>>{};
  NodeLink nextOf(NodeLink cur) {
    final known = next[cur];
    if (known != null) return known;
    final sub = cur.isRoot ? null : subs[cur.folderId];
    if (sub == null) return NodeLink.none;
    final node = subNodes.putIfAbsent(
        sub.id,
        () => {
              for (final e in containerRawTags(sub).entries) e.value: e.key,
            })[cur.tag];
    return node == null
        ? NodeLink.none
        : _effectiveDetour(sub.detourPolicy.forNode(node));
  }

  final target = holder.toSet();
  return (candidate) {
    final seen = <NodeLink>{};
    var cur = candidate;
    while (cur.isNotEmpty && seen.add(cur)) {
      if (target.contains(cur)) return seen.toList();
      cur = nextOf(cur);
    }
    return null;
  };
}

/// Почему [link] нельзя поставить detour узлам [holder] источников [lists];
/// `null` — можно. Текст — для API: весь круг по именам и что с ним делать
/// (решение владельца 24.12.2026).
Future<String?> detourLoopRefusal({
  required List<NodeLink> holder,
  required NodeLink link,
  required List<ServerList> lists,
}) async {
  if (link.isEmpty || holder.isEmpty) return null;
  final directions = await SettingsStorage.getDirections();
  final groups = await SettingsStorage.getLinkGroups();
  final pool = computeNodeLinkPool(lists, directions: directions);
  String name(NodeLink l) => '"${nodeLinkDisplay(l, pool, lists: lists)}"';

  final ring = detourNodeLoopPath(holder: holder, lists: lists)(link);
  if (ring != null) {
    final self = name(ring.last);
    if (ring.length == 1) {
      return 'Not saved: $self cannot go through itself. '
          'Pick another detour, or null for none.';
    }
    final names = [self, for (final l in ring) name(l)];
    final last = names[names.length - 2];
    return ring.length == 2
        ? 'Not saved: this would make a loop. $self goes through $last, and '
            '$last already goes through $self, so neither could connect. '
            'Pick another detour for $self, or remove the detour from $last '
            'first.'
        : 'Not saved: this would make a loop, ${names.join(' → ')}, so none of '
            'them could connect. Pick another detour for $self, or remove the '
            'detour from $last first.';
  }
  if (link.isRoot &&
      detourGroupLoops(link.tag,
          holder: holder,
          lists: lists,
          directions: directions,
          linkGroups: groups,
          chains: await SettingsStorage.getChains())) {
    final self = name(holder.first);
    return 'Not saved: this would make a loop. $self goes through the group '
        '"${link.tag}", and that group leads back to $self, so it could not '
        'connect. Pick another detour, or take $self out of "${link.tag}" '
        'first.';
  }
  return null;
}

/// Почему помощник WARP [link] (`handshake_detour`) сборке не годится; `null` —
/// годится. Он удалён, выключен, ведёт обратно к узлу [holder], это цепочка, в
/// его составе есть блокирующий выход или прямой, который выбрал бы автовыбор.
/// Direct в Направлении годится: его выбирает человек. Узел с негодным
/// остаётся вне VPN. Текст — для API; экрану хватает самого факта.
String? handshakeHelperFault(
  NodeLink link, {
  required List<NodeLink> holder,
  required List<ServerList> lists,
  List<Direction> directions = const [],
  List<LinkGroup> linkGroups = const [],
  List<SourceChain> chains = const [],
}) {
  if (link.isEmpty) return null;
  if (chains.any((c) => c.tag == link.tag && c.folderId == link.folderId)) {
    return 'it is a chain';
  }
  if (link.isRoot &&
      _hasServiceExit(link.tag, directions, linkGroups, <String>{})) {
    return 'it can block (include_block) or go directly by itself, and only '
        'servers are allowed there';
  }
  final pool = computeNodeLinkPool(
    lists,
    directions: [
      for (final d in directions)
        if (d.enabled || d.isRequired) d,
    ],
    linkGroupTags: [
      for (final g in linkGroups)
        if (g.enabled) g.tag,
    ],
  );
  final found = pool.resolve(link);
  if (!found.ok) return found.reason;
  final loops = detourNodeLoopCheck(holder: holder, lists: lists)(link) ||
      detourGroupLoops(link.tag,
          holder: holder,
          lists: lists,
          directions: directions,
          linkGroups: linkGroups,
          chains: chains);
  return loops ? 'it leads back to this server' : null;
}

/// То же правило, что у сборки (`sanitizeOutboundGraph`), по настройкам: в
/// составе [tag] вглубь есть Block или Direct, который берут без человека.
bool _hasServiceExit(String tag, List<Direction> directions,
    List<LinkGroup> linkGroups, Set<String> seen) {
  if (tag == kDirectOutboundTag || tag == kBlockOutboundTag) return true;
  if (!seen.add(tag)) return false;
  bool deeper(String t) => _hasServiceExit(t, directions, linkGroups, seen);
  for (final d in directions) {
    if (d.tag != tag) continue;
    return d.includeBlock || d.include.any(deeper);
  }
  for (final g in linkGroups) {
    if (g.tag != tag) continue;
    return g.members.any((m) => m.link.isRoot && deeper(m.link.tag));
  }
  return false;
}
