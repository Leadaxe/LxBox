/// Реестр ссылок на узлы (§439 §2.5, слой 4; D-113, D-114; NODE_LINK §6).
///
/// Один на все носители: `DetourPolicy.overrideDetour` источника (подписка,
/// сервер, папка), `FolderMember.detour`, `SourceChain.hops` и состав
/// autogroup папки (`ExplicitMembers.members` члена `kind: auto`) и члены
/// корневых групп из ссылок (фича 033, вид `node` и «весь контейнер»). Операции
/// контроллеров, меняющие адрес узла, идут сюда:
///
/// - **переименование** (правка тела) и **перенос** между контейнерами —
///   [rewriteNodeLinks]: ссылки на прежний адрес указывают на новый;
/// - **удаление** узла или источника целиком — [clearNodeLinks]: detour
///   снимается, позиция уходит из цепочки, задетые называются. Помощник WARP
///   (`handshakeDetour`) не снимается: без него узел вышел бы со своей страной;
/// - смена `tag_policy` и имени контейнера адрес не меняет — сюда не
///   приходит.
///
/// Ссылка никогда не переуказывается на ДРУГОЙ узел (NODE_LINK §6 п. 3):
/// какие адреса сменились, решает [diffNodeAddresses] по самим узлам, а не по
/// похожим тегам. Функции чистые: хранение и зеркало контроллера применяет
/// вызывающий.
library;

import '../../models/auto_select.dart';
import '../../models/link_group.dart';
import '../../models/node_link.dart';
import '../../models/node_spec.dart';
import '../../models/server_list.dart';
import '../../models/source_chain.dart';
import '../node_link_address.dart';

/// Итог операции реестра.
final class NodeLinkChange {
  const NodeLinkChange({
    required this.lists,
    required this.chains,
    this.groups = const [],
    this.touchedLinkGroups = const [],
    this.linkGroupMembers = 0,
    this.detourCarriers = const [],
    this.touchedGroups = const [],
    this.groupMembers = 0,
    this.touchedChains = const [],
    this.positions = 0,
    this.handshakeCarriers = const [],
  });

  /// Источники после операции (те же объекты, где ничего не менялось).
  final List<ServerList> lists;

  /// Цепочки после операции.
  final List<SourceChain> chains;

  /// Фича 033 — корневые группы из ссылок после операции (пусто, если
  /// вызывающий их не передал).
  final List<LinkGroup> groups;

  /// Фича 033 — теги корневых групп из ссылок, у которых задет состав:
  /// подтверждение и уведомление удаления называют их.
  final List<String> touchedLinkGroups;

  /// Фича 033 — сколько членов корневых групп переписано или снято.
  final int linkGroupMembers;

  /// Носители detour-ссылки, переписанной или погашенной: detour источника и
  /// члена папки. Имя для показа — подписка и папка — имя, сервер и член
  /// папки — тег узла; пустое имя (член без разобранного узла) считается, но
  /// не показывается. Член autogroup — не detour: он в [touchedGroups].
  final List<String> detourCarriers;

  /// Теги групп autogroup, у которых задет состав.
  final List<String> touchedGroups;

  /// Сколько членов групп переписано или снято.
  final int groupMembers;

  /// Подписи цепочек, у которых задета позиция.
  final List<String> touchedChains;

  /// Сколько позиций цепочек переписано или снято.
  final int positions;

  /// Серверы WARP, чей помощник (`handshakeDetour`) переписан или — при
  /// удалении — пропал: ссылка на него ОСТАЁТСЯ висячей, сборка такой узел в
  /// конфиг не берёт. В [isEmpty] не входят: ссылки не сняты.
  final List<String> handshakeCarriers;

  bool get isEmpty =>
      detourCarriers.isEmpty &&
      groupMembers == 0 &&
      positions == 0 &&
      linkGroupMembers == 0;

  bool get chainsChanged => positions > 0;

  /// Фича 033 — группы из ссылок надо записать.
  bool get linkGroupsChanged => linkGroupMembers > 0;
}

/// Сменившиеся адреса узлов между состояниями [before] и [after].
///
/// Узел сопоставляется сам с собой по ссылке объекта (перенос члена,
/// вынос в одиночный сервер, роспуск папки узел не пересоздают) или через
/// [renamed] — «прежний узел → узел, который его заменил» (правка тела,
/// перенос сервера в папку, где член разбирается заново). Узел без пары в
/// [after] — удалён ([gone]); с другим адресом — перенесён ([moves]).
({Map<NodeLink, NodeLink> moves, Set<NodeLink> gone}) diffNodeAddresses(
  List<ServerList> before,
  List<ServerList> after, {
  Map<NodeSpec, NodeSpec> renamed = const {},
}) {
  final was = _addresses(before);
  final now = _addresses(after);
  final moves = <NodeLink, NodeLink>{};
  final gone = <NodeLink>{};
  final kept = <NodeLink>{};
  // §731 — адрес держит ПЕРВЫЙ узел с ним (тёзки в папке делят сырой тег,
  // сборка резолвит ссылку в первого: `NodeLinkTargets`, «первый сырой тег
  // побеждает»). Тёзка ниже по списку ссылок на этот адрес не держит: его
  // переименование, перенос и удаление их не касаются. Без этого правка
  // имени КОПИИ узла уводила на копию ссылки оригинала.
  final owned = <NodeLink>{};
  was.forEach((node, address) {
    final successor = renamed[node] ?? node;
    final next = now[successor];
    if (!owned.add(address)) {
      // Тёзка, оставшийся под тем же адресом, держит его дальше (см. ниже).
      if (next == address) kept.add(address);
      return;
    }
    if (next == null) {
      gone.add(address);
    } else if (next != address) {
      moves[address] = next;
    } else {
      kept.add(address);
    }
  });
  // Корневой адрес делят тёзки (два сервера с одним тегом): уцелевший тёзка
  // держит его дальше, и гасить ссылки на этот адрес нельзя.
  gone.removeAll(kept);
  return (moves: moves, gone: gone);
}

/// Итог [relinkNodeLinks]: новые носители и отчёты обеих частей.
typedef NodeLinkRelink = ({
  List<ServerList> lists,
  List<SourceChain> chains,
  List<LinkGroup> groups,
  NodeLinkChange cleared,
  NodeLinkChange rewritten,
});

/// Операция контроллера целиком: сначала гаснут ссылки на удалённые адреса
/// ([gone] и все пары на контейнеры [goneContainers]), затем переписываются
/// перенесённые ([moves]). Порядок важен: адрес удалённого узла мог занять
/// перенесённый тёзка (`X #2` → `X`), и ссылки удалённого не должны уехать на
/// него.
///
/// Фича 033 — члены корневых групп [groups]: член-узел гаснет вместе с
/// адресом, КРОМЕ узлов удалённого контейнера [goneContainers] — у группы
/// удаление папки или подписки снимает только член «весь контейнер», ссылки
/// на отдельные узлы висят и выпадают на сборке с ⚠ (`link-lifecycle`).
/// [removedContainers] — контейнеры, которых больше нет, но чьи ссылки не
/// гаснут (роспуск папки с сохранением серверов: узлы переехали в корень):
/// снимается только член «весь контейнер».
NodeLinkRelink relinkNodeLinks(
  List<ServerList> lists,
  List<SourceChain> chains, {
  List<LinkGroup> groups = const [],
  Map<NodeLink, NodeLink> moves = const {},
  Set<NodeLink> gone = const {},
  Set<String> goneContainers = const {},
  Set<String> removedContainers = const {},
}) {
  final cleared = (gone.isEmpty &&
          goneContainers.isEmpty &&
          removedContainers.isEmpty)
      ? NodeLinkChange(lists: lists, chains: chains, groups: groups)
      : clearNodeLinks(
          lists,
          chains,
          (l) =>
              gone.contains(l) ||
              (!l.isRoot && goneContainers.contains(l.folderId)),
          groups: groups,
          isGroupMemberGone: (l) =>
              gone.contains(l) &&
              (l.isRoot || !goneContainers.contains(l.folderId)),
          goneContainers: {...goneContainers, ...removedContainers},
        );
  final rewritten = rewriteNodeLinks(cleared.lists, cleared.chains, moves,
      groups: cleared.groups);
  return (
    lists: rewritten.lists,
    chains: rewritten.chains,
    groups: rewritten.groups,
    cleared: cleared,
    rewritten: rewritten,
  );
}

Map<NodeSpec, NodeLink> _addresses(List<ServerList> lists) {
  final out = Map<NodeSpec, NodeLink>.identity();
  for (final l in lists) {
    final raw = l is UserServer ? null : containerRawTags(l);
    for (final n in containerNodes(l)) {
      final a = nodeAddressIn(l, n, raw: raw);
      if (a != null) out[n] = a;
    }
  }
  return out;
}

/// D-113 — ссылки на адреса-ключи [moves] переписываются на значения во всех
/// носителях [lists] и [chains]. Перепись одновременная: обмен адресов
/// (перестановка тёзок) не сливает ссылки.
NodeLinkChange rewriteNodeLinks(
  List<ServerList> lists,
  List<SourceChain> chains,
  Map<NodeLink, NodeLink> moves, {
  List<LinkGroup> groups = const [],
}) {
  if (moves.isEmpty) {
    return NodeLinkChange(lists: lists, chains: chains, groups: groups);
  }
  return _mapLinks(lists, chains, (l) => moves[l],
      dropHop: false, linkGroups: groups);
}

/// D-114 — ссылки, для которых [isGone] истинно, гаснут: detour снимается,
/// позиция уходит из цепочки (цепочка остаётся, §393 D2).
///
/// Фича 033 — у членов групп [groups] своё правило: член-узел гаснет по
/// [isGroupMemberGone] (по умолчанию — [isGone]), член «весь контейнер» —
/// когда его контейнер в [goneContainers].
NodeLinkChange clearNodeLinks(
  List<ServerList> lists,
  List<SourceChain> chains,
  bool Function(NodeLink link) isGone, {
  List<LinkGroup> groups = const [],
  bool Function(NodeLink link)? isGroupMemberGone,
  Set<String> goneContainers = const {},
}) {
  final memberGone = isGroupMemberGone ?? isGone;
  return _mapLinks(lists, chains, (l) => isGone(l) ? NodeLink.none : null,
      dropHop: true,
      linkGroups: groups,
      groupReplace: (l) => memberGone(l) ? NodeLink.none : null,
      goneContainers: goneContainers);
}

/// Общий обход носителей. [replace] даёт новую ссылку или `null` (не
/// трогать); [dropHop] — пустая замена позиции удаляет позицию.
NodeLinkChange _mapLinks(
  List<ServerList> lists,
  List<SourceChain> chains,
  NodeLink? Function(NodeLink link) replace, {
  required bool dropHop,
  List<LinkGroup> linkGroups = const [],
  NodeLink? Function(NodeLink link)? groupReplace,
  Set<String> goneContainers = const {},
}) {
  final carriers = <String>[];
  final handshakes = <String>[];
  final groups = <String>[];
  var groupMembers = 0;
  NodeLink? swap(NodeLink l) {
    if (l.isEmpty) return null;
    final next = replace(l);
    return next == null || next == l ? null : next;
  }

  // Помощник WARP: перепись — как у detour; погашенный адрес только
  // называется, ссылка остаётся (`null` — не менять).
  NodeLink? swapHandshake(NodeLink l, String Function() owner) {
    final next = swap(l);
    if (next == null) return null;
    handshakes.add(owner());
    return next.isEmpty ? null : next;
  }

  final outLists = <ServerList>[];
  for (final l in lists) {
    var next = l;
    final override = swap(l.detourPolicy.overrideDetour);
    if (override != null) {
      final p = l.detourPolicy.copyWith(overrideDetour: override);
      next = switch (l) {
        SubscriptionServers s => s.copyWith(detourPolicy: p),
        UserServer u => u.copyWith(detourPolicy: p),
        FolderServers f => f.copyWith(detourPolicy: p),
      };
      carriers.add(nodeLinkSourceName(l));
    }
    if (next is UserServer) {
      final h =
          swapHandshake(next.handshakeDetour, () => nodeLinkSourceName(l));
      if (h != null) next = next.copyWith(handshakeDetour: h);
    }
    if (next is FolderServers) {
      final folderId = next.id;
      var changed = false;
      final members = <FolderMember>[];
      for (final m in next.members) {
        var member = m;
        final d = swap(m.detour);
        if (d != null) {
          member = member.copyWith(detour: d);
          carriers.add(m.node?.tag ?? '');
        }
        final h = swapHandshake(m.handshakeDetour, () => m.node?.tag ?? '');
        if (h != null) member = member.copyWith(handshakeDetour: h);
        final group = _mapGroupMembers(member, folderId, swap, dropHop);
        if (group != null) {
          member = group.member;
          groups.add(m.node?.tag ?? '');
          groupMembers += group.hits;
        }
        if (!identical(member, m)) changed = true;
        members.add(member);
      }
      if (changed) next = next.copyWith(members: members);
    }
    outLists.add(next);
  }

  var positions = 0;
  final touched = <String>[];
  final outChains = <SourceChain>[];
  for (final c in chains) {
    var hit = false;
    final hops = <NodeLink>[];
    for (final h in c.hops) {
      final next = swap(h);
      if (next == null) {
        hops.add(h);
        continue;
      }
      hit = true;
      positions++;
      if (!(dropHop && next.isEmpty)) hops.add(next);
    }
    if (!hit) {
      outChains.add(c);
      continue;
    }
    touched.add(c.tag);
    outChains.add(c.copyWith(hops: hops));
  }

  // Фича 033 — члены корневых групп: вид `node` — та же ссылка, что detour
  // (перепись и гашение); «весь контейнер» гаснет с контейнером; вид
  // `direction` узлов не адресует и здесь не трогается.
  final linkGroupTags = <String>[];
  var linkGroupMembers = 0;
  final outGroups = <LinkGroup>[];
  final gr = groupReplace ?? replace;
  for (final g in linkGroups) {
    var hits = 0;
    final members = <GroupMember>[];
    for (final m in g.members) {
      if (m.type.isContainer) {
        if (dropHop && goneContainers.contains(m.link.folderId)) {
          hits++;
          continue;
        }
        members.add(m);
        continue;
      }
      if (m.type != GroupMemberType.node || m.link.isEmpty) {
        members.add(m);
        continue;
      }
      final next = gr(m.link);
      if (next == null || next == m.link) {
        members.add(m);
        continue;
      }
      hits++;
      if (!(dropHop && next.isEmpty)) members.add(m.withLink(next));
    }
    if (hits == 0) {
      outGroups.add(g);
      continue;
    }
    linkGroupMembers += hits;
    linkGroupTags.add(g.tag);
    outGroups.add(g.copyWith(members: members));
  }

  return NodeLinkChange(
    lists: outLists,
    chains: outChains,
    groups: outGroups,
    touchedLinkGroups: linkGroupTags,
    linkGroupMembers: linkGroupMembers,
    detourCarriers: carriers,
    touchedGroups: groups,
    groupMembers: groupMembers,
    touchedChains: touched,
    positions: positions,
    handshakeCarriers: handshakes,
  );
}

/// Состав autogroup члена [m] папки [folderId] через [swap]: член без
/// `folder_id` — член этой же папки (NODE_LINK §5.1 № 8), переписанный пишется
/// парой. [drop] — погашенный член уходит из состава. `null` — состав не
/// задет; иначе новый член-группа и сколько членов состава задето.
({FolderMember member, int hits})? _mapGroupMembers(
  FolderMember m,
  String folderId,
  NodeLink? Function(NodeLink link) swap,
  bool drop,
) {
  final g = m.node;
  if (g is! AutoSelectSpec) return null;
  final membership = g.membership;
  if (membership is! ExplicitMembers) return null;
  var hits = 0;
  final links = <NodeLink>[];
  for (final l in membership.members) {
    final address = l.isRoot ? NodeLink(folderId: folderId, tag: l.tag) : l;
    final next = swap(address);
    if (next == null) {
      links.add(l);
      continue;
    }
    hits++;
    if (!(drop && next.isEmpty)) links.add(next);
  }
  if (hits == 0) return null;
  return (
    member: FolderMember.auto(
      g.copyWith(membership: ExplicitMembers(links)),
      enabled: m.enabled,
    ),
    hits: hits,
  );
}

/// Имя источника [l] для текстов о задетых ссылках (носитель detour).
String nodeLinkSourceName(ServerList l) => switch (l) {
      UserServer u => u.nodes.isNotEmpty
          ? containerFinalForm(u, u.nodes.first.tag)
          : u.name,
      SubscriptionServers s when s.name.isEmpty =>
        Uri.tryParse(s.url)?.host ?? s.url,
      _ => l.name,
    };
