/// Фича 033 (задача 782 W3, P5) — какие группы из ссылок теряют член при
/// удалении: подтверждения удаления узла, источника, цепочки, Направления и
/// группы называют их (`linkGroupsReferencing`, тот же предикат, что у
/// реестра ссылок).
library;

import '../../models/link_group.dart';
import '../../models/node_link.dart';
import '../../models/server_list.dart';
import '../builder/link_group_build.dart' show linkGroupsReferencing;
import '../settings_storage.dart';
import '../tag_resolver.dart';
import 'link_group_texts.dart';

/// Член ссылается на источник [l]: у одиночного сервера — корневые члены на
/// его узлы, у папки и подписки — весь контейнер и его узлы.
bool Function(GroupMember) linkGroupHitsSource(ServerList l) {
  if (l is UserServer) {
    final tags = {
      for (final n in l.nodes)
        if (n.tag.isNotEmpty) TagResolver.displayTag(l.tagPrefix, n.tag),
    };
    return (m) =>
        m.type == GroupMemberType.node && m.link.isRoot && tags.contains(m.link.tag);
  }
  return (m) => !m.link.isRoot && m.link.folderId == l.id;
}

/// Член-узел [link] (пара члена папки или корневой тег).
bool Function(GroupMember) linkGroupHitsNode(NodeLink link) =>
    (m) => m.type == GroupMemberType.node && m.link == link;

/// Член-узел на корневой тег [tag] (цепочка, группа).
bool Function(GroupMember) linkGroupHitsRoot(String tag) => (m) =>
    m.type == GroupMemberType.node && m.link.isRoot && m.link.tag == tag;

/// Член-Направление [tag] или его `-auto`.
bool Function(GroupMember) linkGroupHitsDirection(String tag) => (m) =>
    m.type == GroupMemberType.direction &&
    (m.link.tag == tag || m.link.tag == '$tag-auto');

/// Текст подтверждения [message] с абзацем о группах, теряющих член по
/// [hit]. Групп нет — текст как есть.
Future<String> withLinkGroupLoss(
    String message, bool Function(GroupMember) hit) async {
  List<LinkGroup> groups;
  try {
    groups = await SettingsStorage.getLinkGroups();
  } catch (_) {
    groups = const [];
  }
  final note = linkGroupsLossNote(linkGroupsReferencing(groups, hit));
  return note.isEmpty ? message : '$message\n\n$note';
}
