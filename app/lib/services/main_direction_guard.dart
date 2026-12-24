/// Главное Направление как цель detour: сохранение, после которого каждый
/// отобранный его фильтром сервер шёл бы через него самого, отклоняется —
/// сборка вынула бы их всех из состава (правило 4 граф-санитайзера, T9 для
/// цепочек и групп из ссылок) и поставила бы в Направление `block`.
///
/// Две части:
///  - [mainDirectionLeftWithoutServers] — чистая проверка над графом
///    (кандидаты пула, detour каждого, состав групп, позиции цепочек);
///  - [mainDirectionGraph] — граф из источников тем же `ServerList.build`,
///    что у сборки (префиксы, уникализация, политики detour папки и
///    подписки, выключенные узлы), без шаблона, хранилища и ядра.
///
/// Точка входа путей сохранения — [mainDirectionDetourRefusal]: экраны
/// сервера, папки, подписки, цепочки и обработчики Debug API.
library;

import 'copy_names.dart';
import '../config/consts.dart';
import '../models/direction.dart';
import '../models/emit_context.dart';
import '../models/link_group.dart';
import '../models/node_link.dart';
import '../models/node_spec.dart' show NodeSpec;
import '../models/node_warning.dart' show RegistryWarning;
import '../models/server_list.dart';
import '../models/singbox_entry.dart';
import '../models/source_chain.dart';
import '../models/template_vars.dart';
import '../models/ui_msg.dart';
import 'builder/chain_nodes.dart' show chainPassesThrough;
import 'builder/node_link_resolve.dart';
import 'builder/rule_set_registry.dart';
import 'builder/server_list_build.dart';
import 'builder/source_replace_build.dart' show ReplacePlan;
import 'link_groups/link_group_graph.dart' show linkGroupMemberTargets;

/// Граф, по которому судится главное Направление. Теги — финальные, как в
/// конфиге.
final class MainDirectionGraph {
  const MainDirectionGraph({
    required this.candidates,
    this.detourOf = const {},
    this.membersOf = const {},
    this.hopsOf = const {},
    this.linkGroupTags = const {},
  });

  /// Пул кандидатов Направлений (до фильтра): узлы, свёртки, цепочки, группы
  /// из ссылок.
  final List<String> candidates;

  /// Собственный `detour` outbound'а или помощник WARP (финальный тег цели).
  final Map<String, String> detourOf;

  /// Состав групп: автовыбор подписки, свёртки, группы из ссылок.
  final Map<String, List<String>> membersOf;

  /// Позиции цепочек.
  final Map<String, List<String>> hopsOf;

  /// Теги групп из ссылок (кандидаты T9 наравне с цепочками).
  final Set<String> linkGroupTags;
}

/// Главное Направление остаётся без серверов: фильтр отбирает хотя бы один
/// кандидат, и сборка вынула бы КАЖДЫЙ:
///  - узел, чей собственный detour ведёт в Направление по составу групп
///    (напрямую, через вложенную группу или двойник `-auto`) — правило 4
///    граф-санитайзера (`_detourReaches`): чужие detour'ы не шагаются;
///  - группа (автовыбор, свёртка), у которой так вынут каждый член — она
///    опустеет и выпадет;
///  - цепочка (и группа из ссылок, если они есть), проходящая через
///    Направление, — T9 сборки (`dropChainsThroughDirection`).
///
/// Фильтр не отбирает ничего (или главного Направления нет) — false: оно
/// было пустым и до сохранения. Служебные опции (`include_direct`,
/// `include_block`) и `include` серверами не считаются.
bool mainDirectionLeftWithoutServers(
    MainDirectionGraph g, List<Direction> directions) {
  Direction? main;
  for (final d in directions) {
    if (d.isRequired) {
      main = d;
      break;
    }
  }
  if (main == null) return false;
  final active = [
    for (final d in directions)
      if (d.enabled || d.isRequired) d,
  ];
  final filtered = {
    for (final d in active) d.tag: d.filterNodeTags(g.candidates),
  };
  final mainFiltered = filtered[main.tag]!;
  if (mainFiltered.isEmpty) return false;

  bool isGroup(String t) =>
      g.membersOf.containsKey(t) || g.linkGroupTags.contains(t);

  // Структурные рёбра: состав групп и Направлений (опции, двойник, отобранное
  // фильтром). Двойник групп не берёт (§322).
  final structural = <String, List<String>>{
    for (final e in g.membersOf.entries) e.key: e.value,
  };
  for (final d in active) {
    final f = filtered[d.tag]!;
    (structural[d.tag] ??= []).addAll([
      if (d.auto != null) d.autoTag,
      ...d.include,
      ...f,
    ]);
    if (d.auto != null) {
      (structural[d.autoTag] ??= []).addAll([
        for (final t in f)
          if (!isGroup(t)) t,
      ]);
    }
  }

  // Правило 4: цель detour [from] — сама [target] или группа, в составе
  // которой (вглубь) [target] есть.
  bool reaches(String from, String target) {
    final seen = <String>{};
    final queue = <String>[from];
    while (queue.isNotEmpty) {
      final t = queue.removeLast();
      if (t == target) return true;
      if (!seen.add(t)) continue;
      queue.addAll(structural[t] ?? const []);
    }
    return false;
  }

  // T9: без групп из ссылок — только позиции цепочек, с ними — общий граф
  // (позиции, члены групп из ссылок, detour узлов, состав Направлений), как
  // `_buildDirectionGroups`.
  final Map<String, List<String>> t9Graph;
  final Set<String> t9Candidates;
  if (g.linkGroupTags.isEmpty) {
    t9Graph = g.hopsOf;
    t9Candidates = g.hopsOf.keys.toSet();
  } else {
    t9Graph = <String, List<String>>{
      for (final e in g.detourOf.entries) e.key: [e.value],
    };
    void add(String k, Iterable<String> v) =>
        (t9Graph[k] ??= []).addAll(v);
    for (final e in g.hopsOf.entries) {
      add(e.key, e.value);
    }
    for (final t in g.linkGroupTags) {
      add(t, g.membersOf[t] ?? const []);
    }
    for (final d in active) {
      add(d.tag, [
        if (d.auto != null) d.autoTag,
        ...d.include,
        ...filtered[d.tag]!,
      ]);
      if (d.auto != null) {
        add(d.autoTag, [
          for (final t in filtered[d.tag]!)
            if (!g.linkGroupTags.contains(t)) t,
        ]);
      }
    }
    t9Candidates = {...g.hopsOf.keys, ...g.linkGroupTags};
  }

  // Член [m] вынут из группы [group]: его detour ведёт в неё, или он группа,
  // из которой так вынут каждый член (опустеет — выпадет).
  bool takenOut(String m, String group, Set<String> visiting) {
    final d = g.detourOf[m];
    if (d != null && reaches(d, group)) return true;
    final members = g.membersOf[m];
    if (members == null || g.linkGroupTags.contains(m)) return false;
    if (!visiting.add(m)) return false;
    final all = members.every((x) => takenOut(x, m, visiting));
    visiting.remove(m);
    return all;
  }

  for (final m in mainFiltered) {
    if (t9Candidates.contains(m) &&
        chainPassesThrough(m, main.tag, t9Graph)) {
      continue;
    }
    if (!takenOut(m, main.tag, <String>{})) return false;
  }
  return true;
}

/// Граф главного Направления по источникам [lists] (тем же
/// `ServerList.build`, что у сборки), цепочкам [chains] и группам из ссылок
/// [linkGroups].
MainDirectionGraph mainDirectionGraph({
  required List<ServerList> lists,
  required List<Direction> directions,
  List<SourceChain> chains = const [],
  List<LinkGroup> linkGroups = const [],
}) {
  final enabledGroups = [
    for (final g in linkGroups)
      if (g.enabled) g,
  ];
  final targets = NodeLinkTargets()
    ..addRootNames([
      kDirectOutboundTag,
      kBlockOutboundTag,
      for (final d in directions) ...[d.tag, d.autoTag],
      for (final g in enabledGroups) g.tag,
      ...sourceReplaceNames(lists),
    ]);
  for (final l in lists) {
    if (l is! UserServer) {
      targets.noteContainer(l.id, l.name, kind: containerKindOf(l));
    }
  }
  final ctx = _GraphCtx(targets, [
    for (final d in directions) ...[d.tag, d.autoTag],
    ...sourceReplaceNames(lists),
  ]);
  for (final l in lists) {
    try {
      l.build(ctx);
    } catch (_) {
      // Как в `computeNodeLinkPool`: источник без эмиссии кандидатов не даёт.
    }
  }

  final candidates = <String>[
    for (final e in ctx.selector) e.tag,
  ];
  final membersOf = <String, List<String>>{};
  final detourOf = <String, String>{};
  for (final e in ctx.entries) {
    final members = e.map['outbounds'];
    if (members is List) {
      membersOf[e.tag] = [
        for (final t in members)
          if (t is String) t,
      ];
    }
    final d = e.map['detour'];
    if (d is String && d.isNotEmpty) detourOf[e.tag] = d;
  }
  final leftOut = <String>{};
  // Отложенные detour-ссылки — второй проход сборки.
  for (final p in ctx.deferred) {
    final r = targets.resolve(p.link);
    if (p.handshake && (p.refusal != null || !r.ok)) {
      leftOut.addAll([for (final e in p.entries) e.tag]); // узла в конфиге нет
    } else if (r.ok) {
      detourOf[p.holder.tag] = r.tag!;
    } else {
      detourOf.remove(p.holder.tag); // detour_unavailable: снят
    }
  }
  if (leftOut.isNotEmpty) {
    candidates.removeWhere(leftOut.contains);
    for (final m in membersOf.values) {
      m.removeWhere(leftOut.contains);
    }
  }
  // Свёртки источников: один кандидат на источник.
  for (final plan in ctx.plans) {
    final tag = plan.replace.tag.trim();
    if (tag.isEmpty || plan.selectorMembers.isEmpty) continue;
    candidates.add(tag);
    membersOf[tag] = [
      for (final e in plan.selectorMembers)
        if (!leftOut.contains(e.tag)) e.tag,
    ];
  }
  // Цепочки: выключенная и цепочка выключенной папки не эмитятся.
  final offFolders = {
    for (final l in lists)
      if (l is FolderServers && !l.enabled) l.id,
  };
  final hopsOf = <String, List<String>>{};
  for (final c in chains) {
    if (!c.enabled || (c.inFolder && offFolders.contains(c.folderId))) {
      continue;
    }
    if (c.tag.isEmpty) continue;
    candidates.add(c.tag);
    hopsOf[c.tag] = [
      for (final h in c.hops)
        if (h.isNotEmpty)
          switch (targets.resolve(h)) {
            final r when r.ok => r.tag!,
            _ => h.tag,
          },
    ];
  }
  final linkGroupTags = <String>{};
  for (final g in enabledGroups) {
    candidates.add(g.tag);
    linkGroupTags.add(g.tag);
    membersOf[g.tag] = [
      for (final m in g.members) ...linkGroupMemberTargets(m, targets),
    ];
  }
  return MainDirectionGraph(
    candidates: candidates,
    detourOf: detourOf,
    membersOf: membersOf,
    hopsOf: hopsOf,
    linkGroupTags: linkGroupTags,
  );
}

/// Отказ сохранения detour'а: одна из ссылок [targets] — главное Направление,
/// и в состоянии ПОСЛЕ сохранения ([lists], [chains], [linkGroups]) оно
/// осталось бы без серверов ([mainDirectionLeftWithoutServers]). null —
/// сохранять можно. Другие Направления не проверяются.
UiMsg? mainDirectionDetourRefusal({
  required Iterable<NodeLink> targets,
  required List<ServerList> lists,
  required List<Direction> directions,
  List<SourceChain> chains = const [],
  List<LinkGroup> linkGroups = const [],
}) {
  Direction? main;
  for (final d in directions) {
    if (d.isRequired) {
      main = d;
      break;
    }
  }
  if (main == null) return null;
  final tag = main.tag;
  if (!targets.any((l) => l.isRoot && l.tag == tag)) return null;
  final graph = mainDirectionGraph(
    lists: lists,
    directions: directions,
    chains: chains,
    linkGroups: linkGroups,
  );
  if (!mainDirectionLeftWithoutServers(graph, directions)) return null;
  return MainDirectionWithoutServers(main.displayLabel);
}

/// Контекст эмиссии без конфига: копит то, что нужно графу.
class _GraphCtx implements EmitContext {
  _GraphCtx(this.linkTargets, Iterable<String> reserved) {
    _taken.addAll(reserved);
  }

  @override
  final NodeLinkTargets linkTargets;

  final entries = <SingboxEntry>[];
  final selector = <SingboxEntry>[];
  final deferred = <DeferredDetour>[];
  final plans = <ReplacePlan>[];

  // Тот же резерв, что у `_BuildCtx` сборки.
  final _taken = <String>{kDirectOutboundTag, 'dns-out', 'block-out'};
  final _ruleSets = RuleSetRegistry();

  @override
  TemplateVars get vars => TemplateVars.empty;

  @override
  RuleSetRegistry get ruleSets => _ruleSets;

  @override
  String get coreVersion => '';

  @override
  String allocateTag(String baseTag) {
    if (_taken.add(baseTag)) return baseTag;
    final c = nextCopyLabel(baseTag, _taken.contains);
    _taken.add(c);
    return c;
  }

  @override
  void addEntry(SingboxEntry entry) => entries.add(entry);

  @override
  void addToSelectorTagList(SingboxEntry entry) => selector.add(entry);

  @override
  void addToAutoList(SingboxEntry entry) {}

  @override
  void addReplacePlan(ReplacePlan plan) => plans.add(plan);

  @override
  bool isReplaceBlocked(String listId) => false;

  @override
  void noteEmitted(NodeSpec node, String finalTag) {}

  @override
  void noteEmittedAlias(String finalTag, NodeSpec owner) {}

  @override
  void noteEmittedHop(NodeSpec hop, String finalTag) {}

  @override
  void noteGroupEmitted(group, String finalTag) {}

  @override
  void noteTls(String finalTag, layers) {}

  @override
  void warn(String line) {}

  @override
  void code(RegistryWarning w) {}

  @override
  void deferDetour(DeferredDetour detour) => deferred.add(detour);
}
