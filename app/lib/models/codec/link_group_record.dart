/// Фича 033 (задача 782) — кодек группы из ссылок: [LinkGroup] ↔ корневая
/// запись `sources[]` вида `auto` (контракт 1.1.191, `$defs/autoGroup` +
/// `$defs/groupMember`). Хранение и LX Backup пишут одну форму.
///
/// ```json
/// { "kind": "auto", "tag": "Failover", "enabled": true,
///   "group": {
///     "group_type": "urltest",
///     "members": [ { "type": "node", "folder_id": "01J…", "tag": "de-1" },
///                  { "type": "direction", "tag": "vpn-1" },
///                  { "type": "folder", "folder_id": "01J…" } ],
///     "strategy": { "mode": "failover", "url": "…", … } } }
/// ```
///
/// Писатель пишет `type` у каждого члена; у члена «весь контейнер» тега нет.
/// Читатель терпим к форме до 1.1.191: член без `type` — `node`, а корневое
/// имя Направления или его `-auto` — `direction`; `direct-out` без `type` —
/// встроенная цель, `node` (в контракте это системный тег шаблона, хотя в
/// L×Box он стоит среди Направлений, TASKS_LXBOX §195). Член с незнакомым
/// `type` или без адреса своего вида отбрасывается с нотой.
library;

import '../../config/consts.dart' show kDirectOutboundTag;
import '../auto_select.dart';
import '../direction.dart' show kDirectionAutoSuffix;
import '../link_group.dart';
import '../node_link.dart';
import 'auto_group_record.dart'
    show autoSelectParamsFromStrategy, autoSelectParamsToStrategy;
import 'node_link_record.dart';
import 'record_read.dart';

/// `kind` корневой группы — тот же, что у члена-группы папки.
const String kSourceKindLinkGroup = 'auto';

/// Род группы из ссылок: всегда `urltest` (033 P8).
const String kLinkGroupType = 'urltest';

const Set<String> _groupRecordKeys = {'kind', 'tag', 'enabled', 'group'};
const Set<String> _groupBodyKeys = {'group_type', 'members', 'strategy'};

/// Ключи члена группы (`$defs/groupMember`). `filter` / `invert` — фильтр
/// имени члена-контейнера (033 P11).
const Set<String> kGroupMemberKeys = {
  'type',
  'folder_id',
  'tag',
  'filter',
  'invert',
};

// ─── член ───────────────────────────────────────────────────────────────────

/// Член → `{type, folder_id?, tag?, filter?, invert?}`. Пустой `folder_id`
/// не пишется, у члена «весь контейнер» не пишется тег; `filter` — только
/// непустой, `invert` — только при нём и только `true`.
Map<String, dynamic> groupMemberToRecord(GroupMember m) => {
      'type': m.type.wire,
      if (m.link.folderId.isNotEmpty) 'folder_id': m.link.folderId,
      if (!m.type.isContainer) 'tag': m.link.tag,
      if (m.hasFilter) 'filter': m.filter,
      if (m.hasFilter && m.invert) 'invert': true,
    };

/// Член как прочитан: [type] `null` — в записи `type` не было (форма до
/// 1.1.191), вид решает [classifyUntypedMember] по Направлениям приёмника.
/// [filter] / [invert] — фильтр имени члена-контейнера (033 P11), у прочих
/// видов пуст.
typedef GroupMemberRead = ({
  GroupMemberType? type,
  NodeLink link,
  String filter,
  bool invert,
});

/// Запись члена → [GroupMemberRead]; не член — `null` с причиной в [why].
///
/// `type` строгий: незнакомое значение не угадывается. У `node` и
/// `direction` обязателен тег, у `folder`/`subscription` — `folder_id`.
GroupMemberRead? groupMemberReadFromRecord(Object? raw, {List<String>? why}) {
  if (raw is! Map) {
    why?.add('not an object');
    return null;
  }
  final link = nodeLinkFromRecord(raw)!;
  final rawType = raw['type'];
  if (rawType == null) {
    if (link.isEmpty) {
      why?.add('no tag');
      return null;
    }
    return (type: null, link: link, filter: '', invert: false);
  }
  final type = GroupMemberType.fromWire(rawType is String ? rawType : null);
  if (type == null) {
    why?.add('type "$rawType" is unknown');
    return null;
  }
  switch (type) {
    case GroupMemberType.folder || GroupMemberType.subscription:
      if (link.folderId.isEmpty) {
        why?.add('${type.wire} without folder_id');
        return null;
      }
      final rawFilter = raw['filter'];
      final filter = rawFilter is String ? rawFilter : '';
      return (
        type: type,
        link: NodeLink(folderId: link.folderId, tag: ''),
        filter: filter,
        invert: filter.isNotEmpty && raw['invert'] == true,
      );
    case GroupMemberType.direction:
      if (link.isEmpty) {
        why?.add('direction without tag');
        return null;
      }
      // Направление — корневое имя: адреса контейнера у него нет.
      return (
        type: type,
        link: NodeLink(tag: link.tag),
        filter: '',
        invert: false,
      );
    case GroupMemberType.node:
      if (link.isEmpty) {
        why?.add('node without tag');
        return null;
      }
      return (type: type, link: link, filter: '', invert: false);
  }
}

/// Вид члена без `type` (контракт 1.1.191): корневое имя Направления из
/// [directionTags] или его `-auto` — `direction`; `direct-out` — `node`
/// раньше Направлений; иначе `node`.
GroupMemberType classifyUntypedMember(
    NodeLink link, Set<String> directionTags) {
  if (!link.isRoot || link.tag == kDirectOutboundTag) {
    return GroupMemberType.node;
  }
  final tag = link.tag;
  if (directionTags.contains(tag)) return GroupMemberType.direction;
  if (tag.endsWith(kDirectionAutoSuffix) &&
      directionTags.contains(
          tag.substring(0, tag.length - kDirectionAutoSuffix.length))) {
    return GroupMemberType.direction;
  }
  return GroupMemberType.node;
}

/// [GroupMemberRead] → член: вид записи или вывод [classifyUntypedMember].
GroupMember groupMemberOf(GroupMemberRead read, Set<String> directionTags) =>
    GroupMember(
        read.type ?? classifyUntypedMember(read.link, directionTags),
        read.link,
        filter: read.filter,
        invert: read.invert);

// ─── группа ─────────────────────────────────────────────────────────────────

/// Группа → корневая запись `sources[]`.
Map<String, dynamic> linkGroupToRecord(LinkGroup g) => {
      'kind': kSourceKindLinkGroup,
      'tag': g.tag,
      'enabled': g.enabled,
      'group': {
        'group_type': kLinkGroupType,
        'members': [for (final m in g.members) groupMemberToRecord(m)],
        'strategy': autoSelectParamsToStrategy(g.params),
      },
    };

/// Итог чтения записи группы: члены как прочитаны (вид без `type` решает
/// вызывающий, [groupMemberOf]) и прочие поля.
typedef LinkGroupRead = ({
  String tag,
  bool enabled,
  List<GroupMemberRead> members,
  AutoSelectParams params,
});

/// Корневая запись `kind: auto` → поля группы. Без тега группа не адресуема,
/// без `group` применять нечего — отброс с причиной.
RecordRead<LinkGroupRead> linkGroupReadFromRecord(
  Map<String, dynamic> j, {
  List<String>? notes,
}) {
  final kind = j['kind'];
  if (kind != kSourceKindLinkGroup) {
    return RecordRead.drop('record kind "$kind" is not a root auto group');
  }
  final rawTag = j['tag'];
  final tag = rawTag is String ? rawTag.trim() : '';
  if (tag.isEmpty) return const RecordRead.drop('auto group without tag');
  final rawGroup = j['group'];
  if (rawGroup is! Map) {
    return RecordRead.drop('auto group "$tag" without group');
  }
  final where = 'auto group "$tag"';
  final unknown = <String>[
    for (final k in j.keys)
      if (!_groupRecordKeys.contains(k)) k,
    for (final k in rawGroup.keys)
      if (!_groupBodyKeys.contains(k)) 'group.$k',
  ];
  final type = rawGroup['group_type'];
  if (type != null && type != kLinkGroupType) {
    notes?.add('$where: group_type "$type" is read as $kLinkGroupType');
  }
  final members = <GroupMemberRead>[];
  final rawMembers = rawGroup['members'];
  if (rawMembers is List) {
    for (var i = 0; i < rawMembers.length; i++) {
      final why = <String>[];
      final m = groupMemberReadFromRecord(rawMembers[i], why: why);
      if (m == null) {
        notes?.add('$where: group.members[$i] dropped: ${why.join(', ')}');
        continue;
      }
      if (rawMembers[i] case final Map raw) {
        for (final k in raw.keys) {
          if (!kGroupMemberKeys.contains(k)) unknown.add('group.members[$i].$k');
        }
      }
      members.add(m);
    }
  }
  final enabled = j['enabled'];
  return RecordRead.ok(
    (
      tag: tag,
      enabled: enabled is bool ? enabled : true,
      members: members,
      params: autoSelectParamsFromStrategy(rawGroup['strategy']),
    ),
    unknownKeys: unknown..sort(),
  );
}

/// Корневая запись `kind: auto` → [LinkGroup]; члены без `type` — по
/// [directionTags] приёмника ([classifyUntypedMember]).
RecordRead<LinkGroup> linkGroupFromRecord(
  Map<String, dynamic> j, {
  Set<String> directionTags = const {},
  List<String>? notes,
}) {
  final read = linkGroupReadFromRecord(j, notes: notes);
  final g = read.value;
  if (g == null) return RecordRead.drop(read.dropped!);
  return RecordRead.ok(
    LinkGroup(
      tag: g.tag,
      enabled: g.enabled,
      members: [for (final m in g.members) groupMemberOf(m, directionTags)],
      params: g.params,
    ),
    unknownKeys: read.unknownKeys,
  );
}
