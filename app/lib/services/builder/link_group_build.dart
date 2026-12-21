/// Фича 033 (задача 782 W2) — сборка групп из ссылок: корневые записи
/// `kind: auto` → outbound'ы `urltest` с тегом группы.
///
/// Порт `resolveCanonicalGroup` / `ResolveMember` лаунчера (SPEC 201,
/// `core/config/nodelink_resolve.go`). Шаги (`group-build.ru.md`):
///
/// 1. ссылка члена разрешается строго по виду: `node` — узлы корня и
///    контейнеров, цепочки, другие группы, служебные теги шаблона, имена
///    свёрток (НЕ Направления); `direction` — Направления и их `-auto`
///    (НЕ `direct-out`); `folder` / `subscription` — контейнер своего вида;
/// 2. «весь контейнер» раскрывается на месте в его узлы, в порядке
///    контейнера; повтор тега — первое вхождение;
/// 3. член, от которого путь (члены групп, позиции цепочек, detour узлов)
///    возвращается в группу, снимается; группы — по порядку списка
///    источников, поэтому кольцо группа ↔ группа рвётся у верхней;
/// 4. пустые группы снимаются до фикспойнта, ссылки на них из других групп —
///    следом.
///
/// Кольцо через Направление рвёт сборка Направлений
/// (`dropChainsThroughDirection` с кандидатами-группами,
/// `group_cycle_through_direction`).
///
/// Ограничения узла автовыбора в папке (§322: «только свой контейнер»,
/// «группа не в urltest») здесь не действуют — группа из ссылок их снимает.
library;

import '../../config/consts.dart';
import '../../models/direction.dart';
import '../../models/link_group.dart';
import '../../models/node_warning.dart' show RegistryWarning;
import 'chain_nodes.dart' show chainPassesThrough;
import 'node_link_resolve.dart';
import 'server_list_build.dart' show kGroupMemberDroppedCode;
import 'source_replace_build.dart' show buildAutoGroup, resolveAutoVars;

/// Код реестра: группа без членов в конфиг не идёт.
const kGroupEmptyCode = 'group_empty';

/// Код реестра (контракт 1.1.191): группа, ведущая в Направление, в его
/// состав не взята. Адресат — Направление.
const kGroupCycleThroughDirectionCode = 'group_cycle_through_direction';

/// Итог сборки групп из ссылок.
final class LinkGroupBuild {
  /// Outbound'ы групп в порядке списка источников.
  final List<Map<String, dynamic>> groups = [];

  /// Теги написанных групп.
  final Set<String> emitted = {};

  /// Теги групп хранения, которых в конфиге нет (выключенные и опустевшие):
  /// правила и `route.final` на них сборка уводит.
  final Set<String> dropped = {};

  /// Коды отчёта: `group_member_dropped {tag, member}` и `group_empty {tag}`,
  /// адресат — группа ([RegistryWarning.ownerTag]).
  final List<RegistryWarning> codes = [];

  /// Состав написанных групп: тег группы → теги членов (рёбра графа колец).
  final Map<String, List<String>> members = {};
}

/// Имя члена [m] в параметре `member` кода `group_member_dropped`: тег, а у
/// члена «весь контейнер» — вид и имя контейнера [containerName] (без имени
/// — его `id`), у члена с фильтром имени — ещё и фильтр (`~ "re"`, при
/// инверсии `!~ "re"`, 033 P11): два члена одного контейнера различимы.
/// Экран группы сопоставляет строку члена с её ⚠ этой же функцией.
String linkGroupMemberName(GroupMember m, {String containerName = ''}) {
  if (!m.type.isContainer) return m.link.tag;
  final name = containerName.isNotEmpty ? containerName : m.link.folderId;
  final base = '${m.type.wire} "$name"';
  if (!m.hasFilter) return base;
  return '$base ${m.invert ? '!~' : '~'} "${m.filter}"';
}

/// Режим и параметры группы в форме двойника Направления: одна эмиссия
/// ([buildAutoGroup]) на все авто-группы.
DirectionAuto linkGroupAuto(LinkGroup g) {
  final p = g.params;
  return DirectionAuto(
    url: p.url,
    interval: p.interval,
    tolerance: p.tolerance,
    idleTimeout: p.idleTimeout,
    interruptExistConnections: p.interruptExistConnections,
    mode: p.mode,
    pool: p.pool,
    poolTolerance: p.poolTolerance,
    stickyHash: p.stickyHash,
    stickyAsRead: p.stickyAsRead,
  );
}

/// Собирает группы [groups] (порядок списка источников).
///
/// - [targets] — словарь ссылок сборки: узлы корня и контейнеров, корневые
///   имена (служебные теги, цепочки, свёртки, теги групп);
/// - [live] — теги, которые точно будут в конфиге: записи узлов после
///   отбраковок, цепочки, свёртки, служебные outbound'ы шаблона;
/// - [directionTargets] — цели вида `direction`: теги активных Направлений и
///   `-auto` тех, у кого есть автовыбор;
/// - [directionNames] — все теги Направлений и `-auto`: видом `node` они не
///   разрешаются;
/// - [edges] — рёбра графа без групп: позиции цепочек и detour узлов;
/// - [resolveVar] — `@имя` в параметрах автовыбора.
LinkGroupBuild buildLinkGroups(
  List<LinkGroup> groups, {
  required NodeLinkTargets targets,
  required Set<String> live,
  required Set<String> directionTargets,
  required Set<String> directionNames,
  Map<String, List<String>> edges = const {},
  Object? Function(String name)? resolveVar,
}) {
  final out = LinkGroupBuild();
  final enabled = [for (final g in groups) if (g.enabled) g];
  for (final g in groups) {
    if (!g.enabled) out.dropped.add(g.tag);
  }
  if (enabled.isEmpty) return out;
  final groupTags = {for (final g in enabled) g.tag};

  void memberDropped(String group, String member) =>
      out.codes.add(RegistryWarning(
        code: kGroupMemberDroppedCode,
        params: {'tag': group, 'member': member},
        ownerTag: group,
      ));

  String? one(GroupMember m) {
    final link = m.link;
    switch (m.type) {
      case GroupMemberType.node:
        if (link.isRoot) {
          // Строгость вида: имя Направления видом `node` не разрешается.
          if (directionNames.contains(link.tag)) return null;
          if (groupTags.contains(link.tag)) return link.tag;
        }
        final r = targets.resolve(link);
        final tag = r.tag;
        if (tag == null || !live.contains(tag) || targets.isDropped(tag)) {
          return null;
        }
        return tag;
      case GroupMemberType.direction:
        if (!link.isRoot || link.tag == kDirectOutboundTag) return null;
        return directionTargets.contains(link.tag) ? link.tag : null;
      case GroupMemberType.folder:
      case GroupMemberType.subscription:
        return null; // раскрывается отдельно
    }
  }

  // Шаги 1–2: резолв по виду, раскрытие контейнеров на месте, дедуп.
  final resolved = <String, List<String>>{};
  for (final g in enabled) {
    // Множество в порядке вставки: дедуп без прохода по списку.
    final tags = <String>{};
    for (final m in g.members) {
      final List<String> got;
      if (m.type.isContainer) {
        final id = m.link.folderId;
        final kind = targets.containerKind(id);
        // 033 P11 — раскрытие, затем фильтр имени; невалидная регулярка
        // (`null`) выкидывает член целиком, «все узлы» не подставляются.
        got = id.isEmpty || kind == null || (kind.isNotEmpty && kind != m.type.wire)
            ? const []
            : m.filterTags([
                  for (final t in targets.containerNodes(id))
                    if (live.contains(t)) t,
                ]) ??
                const [];
      } else {
        final t = one(m);
        got = t == null ? const [] : [t];
      }
      if (got.isEmpty) {
        memberDropped(
            g.tag,
            linkGroupMemberName(m,
                containerName: m.type.isContainer
                    ? targets.containerName(m.link.folderId)
                    : ''));
        continue;
      }
      for (final t in got) {
        if (t == g.tag) {
          memberDropped(g.tag, t); // группа сама себе член
          continue;
        }
        tags.add(t);
      }
    }
    resolved[g.tag] = tags.toList();
  }

  // Шаг 3: кольца по общему графу (члены групп, позиции цепочек, detour).
  final graph = <String, List<String>>{...edges, ...resolved};
  for (final g in enabled) {
    final tags = resolved[g.tag]!;
    for (final member in List<String>.of(tags)) {
      if (!chainPassesThrough(member, g.tag, graph)) continue;
      tags.remove(member);
      graph[g.tag] = tags;
      memberDropped(g.tag, member);
    }
  }

  // Шаг 4: пустые группы — до фикспойнта.
  final gone = <String>{};
  while (true) {
    final now = <String>{
      for (final g in enabled)
        if (!gone.contains(g.tag) && resolved[g.tag]!.isEmpty) g.tag,
    };
    if (now.isEmpty) break;
    for (final t in now) {
      gone.add(t);
      out.codes.add(RegistryWarning(
        code: kGroupEmptyCode,
        params: {'tag': t},
        ownerTag: t,
      ));
    }
    for (final g in enabled) {
      if (gone.contains(g.tag)) continue;
      final tags = resolved[g.tag]!;
      for (final t in List<String>.of(tags)) {
        if (now.contains(t)) {
          tags.remove(t);
          memberDropped(g.tag, t);
        }
      }
    }
  }

  for (final g in enabled) {
    if (gone.contains(g.tag)) {
      out.dropped.add(g.tag);
      continue;
    }
    final tags = resolved[g.tag]!;
    out.groups.add(buildAutoGroup(
      tag: g.tag,
      outbounds: tags,
      a: resolveAutoVars(linkGroupAuto(g), resolveVar),
    ));
    out.emitted.add(g.tag);
    out.members[g.tag] = tags;
  }
  return out;
}

/// Группы [groups], у которых есть член, для которого [hit] истинно, —
/// теги в порядке списка. Для подтверждений удаления: какие группы
/// потеряют ссылку.
List<String> linkGroupsReferencing(
  Iterable<LinkGroup> groups,
  bool Function(GroupMember m) hit,
) =>
    [
      for (final g in groups)
        if (g.members.any(hit)) g.tag,
    ];
