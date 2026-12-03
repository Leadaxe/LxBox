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

import '../services/safe_regex.dart';
import 'auto_select.dart';
import 'direction.dart' show UrltestMode;
import 'direction_tag_prefix.dart' show rewriteLiteralPrefix;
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
/// * `folder` / `subscription` — [link] с `id` контейнера и пустым тегом;
///   необязательный фильтр имени [filter] / [invert] (033 P11).
///
/// Фильтр есть только у контейнера: у `node` / `direction` он всегда пуст.
/// [invert] без [filter] не бывает — нормализует конструктор, иначе
/// равенство и «одинаковый член второй раз не добавляется» разошлись бы.
final class GroupMember {
  const GroupMember._(this.type, this.link, this.filter, this.invert);

  factory GroupMember(GroupMemberType type, NodeLink link,
      {String filter = '', bool invert = false}) {
    final f = type.isContainer ? filter : '';
    return GroupMember._(type, link, f, f.isNotEmpty && invert);
  }

  const GroupMember.node(this.link)
      : type = GroupMemberType.node,
        filter = '',
        invert = false;

  GroupMember.direction(String tag)
      : type = GroupMemberType.direction,
        link = NodeLink(tag: tag),
        filter = '',
        invert = false;

  factory GroupMember.folder(String folderId,
          {String filter = '', bool invert = false}) =>
      GroupMember(GroupMemberType.folder, NodeLink(folderId: folderId, tag: ''),
          filter: filter, invert: invert);

  factory GroupMember.subscription(String folderId,
          {String filter = '', bool invert = false}) =>
      GroupMember(
          GroupMemberType.subscription, NodeLink(folderId: folderId, tag: ''),
          filter: filter, invert: invert);

  final GroupMemberType type;
  final NodeLink link;

  /// Тело регулярки фильтра имени (без слешей и флагов); пусто — все узлы.
  final String filter;

  /// «Кроме совпавших».
  final bool invert;

  bool get hasFilter => filter.isNotEmpty;

  GroupMember withLink(NodeLink link) =>
      GroupMember(type, link, filter: filter, invert: invert);

  GroupMember withFilter(String filter, {bool invert = false}) =>
      GroupMember(type, link, filter: filter, invert: invert);

  /// 033 P11 — узлы контейнера [tags] (итоговые теги) после фильтра: без
  /// учёта регистра, остаётся `совпал != invert`, как
  /// `Direction.filterNodeTags`. Пустой фильтр — все [tags]. Невалидная
  /// регулярка — `null`: член выкидывается целиком, «все узлы» НЕ
  /// подставляются (в отличие от Направления). Одна функция на сборку,
  /// граф экранов, окно и строку члена.
  List<String>? filterTags(List<String> tags) {
    if (filter.isEmpty) return tags;
    final re = tryCompileRegex(filter, caseSensitive: false);
    if (re == null) return null;
    return [
      for (final t in tags)
        if (re.hasMatch(t) != invert) t,
    ];
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is GroupMember &&
          type == other.type &&
          link == other.link &&
          filter == other.filter &&
          invert == other.invert);

  @override
  int get hashCode => Object.hash(type, link, filter, invert);

  @override
  String toString() => filter.isEmpty
      ? 'GroupMember(${type.wire} $link)'
      : 'GroupMember(${type.wire} $link ${invert ? '!~' : '~'} $filter)';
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

/// Итог переписи фильтров членов группы под смену префикса источника.
typedef GroupFilterPrefixRewrite = ({
  LinkGroup group,
  bool changed,
  bool ambiguous,
});

/// Фича 033 (P11) — префикс контейнера [containerId] сменился
/// [oldPrefix] → [newPrefix]: литеральные вхождения старого префикса в
/// фильтрах членов этого контейнера переписываются тем же
/// [rewriteLiteralPrefix], что фильтры Направлений (026 P5). Вхождение
/// внутри конструкции регулярки не трогается — `ambiguous`. Члены других
/// контейнеров не трогаются: их узлы этот префикс не несут. Без изменений —
/// тот же объект.
GroupFilterPrefixRewrite rewriteGroupMemberFilterPrefix(
  LinkGroup g, {
  required String containerId,
  required String oldPrefix,
  required String newPrefix,
}) {
  // Краевые пробелы — как в [analyzeTagPrefixChange].
  oldPrefix = oldPrefix.trim();
  newPrefix = newPrefix.trim();
  if (containerId.isEmpty || oldPrefix.isEmpty || oldPrefix == newPrefix) {
    return (group: g, changed: false, ambiguous: false);
  }
  var changed = false;
  var ambiguous = false;
  final members = <GroupMember>[];
  for (final m in g.members) {
    if (!m.type.isContainer ||
        !m.hasFilter ||
        m.link.folderId != containerId) {
      members.add(m);
      continue;
    }
    final r = rewriteLiteralPrefix(m.filter, oldPrefix, newPrefix);
    ambiguous = ambiguous || r.ambiguous;
    if (r.changed) {
      changed = true;
      members.add(m.withFilter(r.pattern, invert: m.invert));
    } else {
      members.add(m);
    }
  }
  return (
    group: changed ? g.copyWith(members: members) : g,
    changed: changed,
    ambiguous: ambiguous,
  );
}
