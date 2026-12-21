/// Пул ссылок на узлы для экранов (§439, NODE_LINK §5: «превью экрана строит
/// тот же пул производно, это кэш экрана, а не поле записи»).
///
/// Финальные теги узлов считаются тем же `ServerList.build`, что у сборки
/// конфига, с тем же резервом тегов Направлений и служебных outbound'ов:
/// экран показывает ссылку финальным тегом и переводит выбранный финальный
/// тег (кандидат позиции цепочки из собранного конфига) обратно в ссылку.
/// Конфиг здесь не собирается: entries никуда не кладутся, detour-ссылки не
/// разрешаются.
library;

import '../copy_names.dart';
import '../../config/consts.dart';
import '../../models/direction.dart';
import '../../models/emit_context.dart';
import '../../models/node_link.dart';
import '../../models/node_spec.dart' show NodeSpec;
import '../../models/node_warning.dart' show RegistryWarning;
import '../../models/server_list.dart';
import '../../models/singbox_entry.dart';
import '../../models/template_vars.dart';
import '../tag_resolver.dart';
import 'node_link_resolve.dart';
import 'rule_set_registry.dart';
import 'server_list_build.dart';
import 'source_replace_build.dart' show ReplacePlan;

/// Пул ссылок источников [lists]: словарь с финальными тегами узлов и
/// корневыми именами ([directions] и их `-auto`, служебные outbound'ы).
///
/// Фича 033 — [linkGroupTags]: теги включённых групп из ссылок, корневые
/// цели (detour, позиция цепочки, член группы).
///
/// [legacyDedup] — номера дедупа старой сборки (`X-1`, `X-2`… до решения
/// владельца 21.12.2026): только для миграции хранимых финальных тегов
/// 2.23.2, записанных в этой форме.
NodeLinkTargets computeNodeLinkPool(
  List<ServerList> lists, {
  List<Direction> directions = const [],
  Iterable<String> linkGroupTags = const [],
  void Function(NodeSpec node, String finalTag)? onNodeEmitted,
  bool legacyDedup = false,
}) {
  final targets = NodeLinkTargets()
    ..addRootNames([
      kDirectOutboundTag,
      kBlockOutboundTag,
      for (final d in directions) ...[d.tag, d.autoTag],
      ...linkGroupTags,
      // Фича 565 фаза B — имена свёрток: корневые цели ссылок (§74 п.5).
      ...sourceReplaceNames(lists),
    ]);
  for (final l in lists) {
    if (l is! UserServer) {
      targets.noteContainer(l.id, l.name, kind: containerKindOf(l));
    }
  }
  final ctx = _PoolCtx(targets, [
    for (final d in directions) ...[d.tag, d.autoTag],
    ...sourceReplaceNames(lists),
  ], onNodeEmitted: onNodeEmitted, legacyDedup: legacyDedup);
  for (final l in lists) {
    try {
      l.build(ctx);
    } catch (_) {
      // Превью best-effort: источник, чей узел не эмитится, просто не даёт
      // финальных тегов (ссылка на него показывается тегом как есть).
    }
  }
  return targets;
}

/// Итоговые теги узлов подписок [lists], которые попадают в сборку
/// (включённые узлы включённых подписок, после уникализации): тот же
/// [computeNodeLinkPool], что у экранов групп и цепочек. Автоматический выбор
/// имени своего сервера их обходит (NODE_LINK §3, контракт 1.1.246).
Set<String> subscriptionFinalTags(
  List<ServerList> lists, {
  List<Direction> directions = const [],
  Iterable<String> linkGroupTags = const [],
}) {
  final subNodes = Set<NodeSpec>.identity();
  for (final l in lists) {
    if (l is SubscriptionServers) subNodes.addAll(l.nodes);
  }
  final out = <String>{};
  if (subNodes.isEmpty) return out;
  computeNodeLinkPool(
    lists,
    directions: directions,
    linkGroupTags: linkGroupTags,
    onNodeEmitted: (node, finalTag) {
      if (subNodes.contains(node)) out.add(finalTag);
    },
  );
  return out;
}

/// Пулы «при включении» (§439, миграция ссылок D-112): для каждого источника
/// [lists] с выключенным содержимым — сам источник, член папки, узел
/// подписки — отдельный пул с финальными тегами его узлов, как их назвала бы
/// сборка, будь он включён целиком: источники перед ним — как есть, теги
/// считает тот же `ServerList.build` (префиксы, уникализация, резерв тегов
/// Направлений и служебных outbound'ов). Узлы других источников в такой пул
/// не попадают — действительные теги даёт [computeNodeLinkPool].
///
/// Пул на источник, а не общий: включение одного источника не сдвигает
/// уникализацию другого, и неоднозначность видна вызывающему.
///
/// [legacyDedup] — как у [computeNodeLinkPool].
List<NodeLinkTargets> computeDisabledNodeLinkPools(
  List<ServerList> lists, {
  List<Direction> directions = const [],
  bool legacyDedup = false,
}) {
  final reserved = [
    for (final d in directions) ...[d.tag, d.autoTag],
  ];
  final live =
      _PoolCtx(NodeLinkTargets(), reserved, legacyDedup: legacyDedup);
  final out = <NodeLinkTargets>[];
  for (final l in lists) {
    final whole = _enabledWhole(l);
    if (whole != null) {
      final targets = NodeLinkTargets();
      _buildQuiet(
          whole, _PoolCtx(targets, live._taken, legacyDedup: legacyDedup));
      out.add(targets);
    }
    _buildQuiet(l, live);
  }
  return out;
}

/// Источник [l], включённый целиком; null — выключенного в нём нет.
ServerList? _enabledWhole(ServerList l) => switch (l) {
      SubscriptionServers s when !s.enabled || s.disabledHashes.isNotEmpty =>
        s.copyWith(enabled: true, disabledHashes: const {}),
      UserServer u when !u.enabled => u.copyWith(enabled: true),
      FolderServers f when !f.enabled || f.members.any((m) => !m.enabled) =>
        f.copyWith(enabled: true, members: [
          for (final m in f.members) m.enabled ? m : m.copyWith(enabled: true),
        ]),
      _ => null,
    };

void _buildQuiet(ServerList l, EmitContext ctx) {
  try {
    l.build(ctx);
  } catch (_) {
    // Как в [computeNodeLinkPool]: источник без эмиссии не даёт тегов.
  }
}

/// Показ ссылки [link]: финальный тег узла из пула; ссылка, которой в пуле
/// нет, — финальная форма по источнику (префикс контейнера + сырой тег) или
/// тег как есть.
String nodeLinkDisplay(
  NodeLink link,
  NodeLinkTargets? pool, {
  List<ServerList> lists = const [],
}) {
  if (link.isEmpty) return '';
  final known = pool?.finalOf(link);
  if (known != null) return known;
  if (!link.isRoot) {
    for (final l in lists) {
      if (l.id == link.folderId) {
        return TagResolver.displayTag(l.tagPrefix, link.tag);
      }
    }
  }
  return link.tag;
}

class _PoolCtx implements EmitContext {
  _PoolCtx(this.linkTargets, Iterable<String> reserved,
      {this.onNodeEmitted, this.legacyDedup = false}) {
    _taken.addAll(reserved);
  }

  /// Номера дедупа старой сборки `X-1`, `X-2`… (миграция 2.23.2).
  final bool legacyDedup;

  /// Задача 790 — финальный тег каждого эмитированного узла (цели Servers).
  final void Function(NodeSpec node, String finalTag)? onNodeEmitted;

  @override
  final NodeLinkTargets linkTargets;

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
    if (legacyDedup) {
      for (var i = 1;; i++) {
        if (_taken.add('$baseTag-$i')) return '$baseTag-$i';
      }
    }
    final c = nextCopyLabel(baseTag, _taken.contains);
    _taken.add(c);
    return c;
  }

  @override
  void addEntry(SingboxEntry entry) {}

  @override
  void addToSelectorTagList(SingboxEntry entry) {}

  @override
  void addToAutoList(SingboxEntry entry) {}

  @override
  void addReplacePlan(ReplacePlan plan) {}

  @override
  bool isReplaceBlocked(String listId) => false;

  @override
  void noteEmitted(node, String finalTag) =>
      onNodeEmitted?.call(node, finalTag);

  @override
  void noteEmittedAlias(String finalTag, node) {}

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
  void deferDetour(DeferredDetour detour) {}
}
