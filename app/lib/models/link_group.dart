/// Фича 033 (задача 782) — группа из ссылок: ручная авто-группа в корне
/// списка источников, рядом с цепочками (контракт 1.1.191, `kind: auto` в
/// корне `sources[]`).
///
/// Член группы — ссылка С ВИДОМ ([GroupMember]): вид живёт в обёртке, а не в
/// [NodeLink], потому что у `detour`, позиций цепочки и `default` селектора
/// вида нет по контракту (NODE_LINK §5) — тип модели не даёт им его завести.
/// Ссылка внутри обёртки — тот же [NodeLink], поэтому переименование и
/// перенос узла переписывают член группы той же функцией, что detour и
/// позиции цепочек.
library;

import 'package:collection/collection.dart';

import 'auto_select.dart';
import 'direction.dart' show UrltestMode;
import 'node_link.dart';

/// Вид цели члена группы (`$defs/groupMember.type`). Ссылка разрешается
/// только среди сущностей своего вида: подмены по совпавшему имени нет.
enum GroupMemberType {
  /// Один узел: сервер, цепочка, другая группа, узел папки или подписки,
  /// встроенный `direct-out`.
  node('node'),

  /// Направление или его двойник `<tag>-auto`.
  direction('direction'),

  /// Вся папка: её включённые узлы на момент сборки.
  folder('folder'),

  /// Вся подписка: её включённые узлы на момент сборки.
  subscription('subscription');

  const GroupMemberType(this.wire);

  final String wire;

  /// Значение `type` записи → вид; незнакомое — `null`.
  static GroupMemberType? fromWire(String? wire) {
    for (final t in values) {
      if (t.wire == wire) return t;
    }
    return null;
  }

  /// Член адресует весь контейнер: [NodeLink.folderId] — его `id`, тега нет.
  bool get isContainer =>
      this == GroupMemberType.folder || this == GroupMemberType.subscription;
}

/// Член группы: вид + ссылка.
///
/// * `node` — [link] как у detour: корневой тег или пара `{id контейнера,
///   сырой тег}`;
/// * `direction` — корневой тег Направления или его `-auto`;
/// * `folder` / `subscription` — [link] с `id` контейнера и пустым тегом.
final class GroupMember {
  const GroupMember(this.type, this.link);

  const GroupMember.node(this.link) : type = GroupMemberType.node;

  GroupMember.direction(String tag)
      : type = GroupMemberType.direction,
        link = NodeLink(tag: tag);

  GroupMember.folder(String folderId)
      : type = GroupMemberType.folder,
        link = NodeLink(folderId: folderId, tag: '');

  GroupMember.subscription(String folderId)
      : type = GroupMemberType.subscription,
        link = NodeLink(folderId: folderId, tag: '');

  final GroupMemberType type;
  final NodeLink link;

  GroupMember withLink(NodeLink link) => GroupMember(type, link);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is GroupMember && type == other.type && link == other.link);

  @override
  int get hashCode => Object.hash(type, link);

  @override
  String toString() => 'GroupMember(${type.wire} $link)';
}

/// Режим новой группы — priority failover (033 P8).
const AutoSelectParams kLinkGroupDefaultParams =
    AutoSelectParams(mode: UrltestMode.failover);

/// Группа из ссылок: корневая запись `kind: auto`, всегда `urltest`.
///
/// Неизменяемая, как [SourceChain]: мутации — [copyWith], хранение — запись
/// `sources[]` (кодек `codec/link_group_record.dart`), место в списке —
/// индекс записи.
class LinkGroup {
  const LinkGroup({
    required this.tag,
    this.enabled = true,
    this.members = const [],
    this.params = kLinkGroupDefaultParams,
  });

  /// Тег outbound'а группы — он же её id; уникален среди корневых тегов.
  final String tag;

  /// Выключенная группа в конфиг не идёт.
  final bool enabled;

  /// Члены по порядку: порядок списка = порядок `outbounds` (033 P3).
  final List<GroupMember> members;

  /// Режим и параметры автовыбора (общие с двойником Направления).
  final AutoSelectParams params;

  LinkGroup copyWith({
    String? tag,
    bool? enabled,
    List<GroupMember>? members,
    AutoSelectParams? params,
  }) =>
      LinkGroup(
        tag: tag ?? this.tag,
        enabled: enabled ?? this.enabled,
        members: members ?? this.members,
        params: params ?? this.params,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LinkGroup &&
          tag == other.tag &&
          enabled == other.enabled &&
          const ListEquality<GroupMember>().equals(members, other.members) &&
          params == other.params);

  @override
  int get hashCode => Object.hash(
      tag, enabled, const ListEquality<GroupMember>().hash(members), params);

  @override
  String toString() => 'LinkGroup($tag, ${members.length} members)';
}

/// Первый свободный `group-N` среди [usedTags] (тот же приём, что
/// `nextChainTag`).
String nextLinkGroupTag(Iterable<String> usedTags) {
  final used = usedTags.toSet();
  for (var i = 1;; i++) {
    final tag = 'group-$i';
    if (!used.contains(tag)) return tag;
  }
}

/// Корневые члены вида `node` с тегом из [retarget] → новый тег (переименование
/// цепочки или группы). Направления, контейнеры и пары не трогаются: полный
/// реестр ссылок группы — `node_link_registry.dart`. Без изменений — тот же
/// объект.
LinkGroup retargetGroupRootNodeMembers(
    LinkGroup g, Map<String, String> retarget) {
  String? toOf(GroupMember m) =>
      m.type == GroupMemberType.node && m.link.isRoot
          ? retarget[m.link.tag]
          : null;
  if (!g.members.any((m) => toOf(m) != null)) return g;
  return g.copyWith(members: [
    for (final m in g.members)
      if (toOf(m) case final String to) m.withLink(NodeLink(tag: to)) else m,
  ]);
}

/// Снять корневых членов вида `node` с тегом [tag] (удалённая группа).
/// Без изменений — тот же объект.
LinkGroup dropGroupRootNodeMembers(LinkGroup g, String tag) {
  bool hit(GroupMember m) =>
      m.type == GroupMemberType.node && m.link.isRoot && m.link.tag == tag;
  if (!g.members.any(hit)) return g;
  return g.copyWith(members: [
    for (final m in g.members)
      if (!hit(m)) m,
  ]);
}

/// Фича 033 (P5) — снять членов вида `direction` с тегом Направления
/// [directionTag] или его двойника `<tag>-auto` (удалённое Направление).
/// Без изменений — тот же объект.
LinkGroup dropGroupDirectionMembers(LinkGroup g, String directionTag) {
  bool hit(GroupMember m) =>
      m.type == GroupMemberType.direction &&
      (m.link.tag == directionTag || m.link.tag == '$directionTag-auto');
  if (!g.members.any(hit)) return g;
  return g.copyWith(members: [
    for (final m in g.members)
      if (!hit(m)) m,
  ]);
}
