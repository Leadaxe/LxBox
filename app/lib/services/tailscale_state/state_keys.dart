/// §445 — ключи узлов Tailscale для каталогов состояния (`state_directory`).
///
/// Ключ — строка индекса `tailscale_state.json`, не имя каталога:
///
/// - одиночный сервер — `<id сервера>`, второй и следующие узлы Tailscale
///   того же сервера — `<id>#2`…; переименование и смена префикса ключ не
///   меняют;
/// - член папки и узел подписки — `<id контейнера>/<сырой тег>` (тот же сырой
///   тег, что в адресе NodeLink, `node_link_address.dart`); тёзка с тем же
///   тегом в папке — `…#2`;
/// - звено родной detour-цепочки узла (`chained`, разбор `detour` в JSON) —
///   `<якорь>` + `>` + `<тег звена>`: якорь — `<id сервера>` или
///   `<id контейнера>/<сырой тег владельца>`, теги звеньев от владельца до узла через `>`; тёзка —
///   `…#2`. Ключ не зависит от тега владельца у сервера и от порядка
///   Tailscale-узлов верхнего уровня (их ключи прежние).
///
/// Ключи считаются по ВСЕМ хранимым узлам: выключенный узел, член, папка или
/// источник ключ сохраняет. Функции чистые; файлы — `state_store.dart`.
library;

import 'dart:collection';

import '../../models/node_spec.dart';
import '../../models/server_list.dart';
import '../node_link_address.dart';
import '../tag_resolver.dart';

/// §435 — имя каталога состояния из финальной формы тега: всё вне
/// `[A-Za-z0-9._-]` → `_` (пробелы, `/`, `:` префикса), пустой результат →
/// `tailscale`. Тот же allowlist, что у лаунчера (`<exec>/bin/tailscale/…`),
/// чтобы каталог был один на узел, а не дерево. §445: применяется только к
/// выдаваемому имени, личность узла держит ключ индекса.
String tailscaleStateDirName(String finalTag) {
  final cleaned =
      finalTag.replaceAll(RegExp(r'[^A-Za-z0-9._-]', unicode: true), '_');
  if (cleaned.isEmpty) return 'tailscale';
  // `.` и `..` — не имя, а сам каталог и его родитель.
  return cleaned == '.' || cleaned == '..'
      ? cleaned.replaceAll('.', '_')
      : cleaned;
}

/// Узел Tailscale источника с ключом индекса.
final class TailscaleStateNode {
  const TailscaleStateNode({
    required this.node,
    required this.key,
    required this.baseName,
    this.owner,
    this.depth = 0,
  });

  final TailscaleSpec node;

  /// Узел верхнего уровня, в родной цепочке которого лежит [node]; `null` —
  /// [node] сам узел верхнего уровня.
  final NodeSpec? owner;

  /// Глубина звена в цепочке [owner] (1 — `owner.chained`); 0 — не звено.
  final int depth;

  /// Звено detour-цепочки, а не узел верхнего уровня.
  bool get nested => owner != null;

  /// Ключ индекса (см. библиотеку).
  final String key;

  /// Имя каталога без суффикса: `tailscaleStateDirName(<префикс> <тег>)` —
  /// финальная форма без уникализации сборки. По нему выдаётся новое имя и
  /// ищется каталог 2.24.0 при миграции.
  final String baseName;
}

/// Итог обхода источников.
final class TailscaleStateScan {
  const TailscaleStateScan({
    required this.nodes,
    required this.unresolvedContainers,
    required this.explicitDirs,
  });

  /// Узлы Tailscale в порядке источников и узлов (выключенные включены).
  final List<TailscaleStateNode> nodes;

  /// id контейнеров, узлы которых сейчас не разобраны (подписка без тела,
  /// сервер с нечитаемым телом, член папки с битым текстом): их записи
  /// индекса не снимаются.
  final Set<String> unresolvedContainers;

  /// Явные `state_directory` из тел узлов: индекс им запись не заводит, а
  /// каталоги с такими путями не удаляются.
  final Set<String> explicitDirs;

  Set<String> get keys => {for (final n in nodes) n.key};
}

/// Обход всех хранимых узлов Tailscale [lists].
TailscaleStateScan scanTailscaleStateNodes(List<ServerList> lists) {
  final nodes = <TailscaleStateNode>[];
  final unresolved = <String>{};
  final explicit = <String>{};

  // Задача 824 — путь из тела чужого узла (подписка) сборка не берёт: узел
  // получает запись индекса, как узел без своего пути.
  String? explicitDir(TailscaleSpec node, {required bool foreign}) {
    if (foreign) return null;
    final v = node.body['state_directory'];
    return v is String && v.trim().isNotEmpty ? v.trim() : null;
  }

  // Звенья родной цепочки [owner]: каждое Tailscale-звено — свой узел
  // индекса (в конфиг оно уходит отдельным endpoint'ом). Счётчик тёзок —
  // на источник: два владельца с detour на один тег дают два звена.
  void addHops(NodeSpec owner, String anchor, String prefix,
      Map<String, int> counts, {bool foreign = false}) {
    var path = anchor;
    var depth = 0;
    for (var hop = owner.chained; hop != null; hop = hop.chained) {
      depth++;
      path = '$path>${hop.tag}';
      if (hop is! TailscaleSpec) continue;
      final own = explicitDir(hop, foreign: foreign);
      if (own != null) {
        explicit.add(own);
        continue;
      }
      final c = counts[path] = (counts[path] ?? 0) + 1;
      nodes.add(TailscaleStateNode(
        node: hop,
        key: c == 1 ? path : '$path#$c',
        baseName:
            tailscaleStateDirName(TagResolver.displayTag(prefix, hop.tag)),
        owner: owner,
        depth: depth,
      ));
    }
  }

  for (final l in lists) {
    switch (l) {
      case UserServer u:
        if (u.nodes.isEmpty) unresolved.add(u.id);
        var n = 0;
        final hopCounts = <String, int>{};
        for (final node in u.nodes) {
          addHops(node, u.id, u.tagPrefix, hopCounts);
          if (node is! TailscaleSpec) continue;
          n++;
          final own = explicitDir(node, foreign: false);
          if (own != null) {
            explicit.add(own);
            continue;
          }
          nodes.add(TailscaleStateNode(
            node: node,
            key: n == 1 ? u.id : '${u.id}#$n',
            baseName: tailscaleStateDirName(
                TagResolver.displayTag(u.tagPrefix, node.tag)),
          ));
        }
      case FolderServers():
      case SubscriptionServers():
        if (l is SubscriptionServers && l.nodes.isEmpty) unresolved.add(l.id);
        if (l is FolderServers && l.members.any((m) => m.node == null)) {
          unresolved.add(l.id);
        }
        final foreign = l is SubscriptionServers;
        final raw = containerRawTags(l);
        final counts = <String, int>{};
        final hopCounts = <String, int>{};
        for (final node in containerNodes(l)) {
          final tag = raw[node];
          if (node.chained != null) {
            if (tag == null || tag.isEmpty) {
              if (hasNestedTailscale(node)) unresolved.add(l.id);
            } else {
              addHops(node, '${l.id}/$tag', l.tagPrefix, hopCounts,
                  foreign: foreign);
            }
          }
          if (node is! TailscaleSpec) continue;
          if (tag == null || tag.isEmpty) {
            unresolved.add(l.id);
            continue;
          }
          final c = counts[tag] = (counts[tag] ?? 0) + 1;
          final own = explicitDir(node, foreign: foreign);
          if (own != null) {
            explicit.add(own);
            continue;
          }
          nodes.add(TailscaleStateNode(
            node: node,
            key: c == 1 ? '${l.id}/$tag' : '${l.id}/$tag#$c',
            baseName: tailscaleStateDirName(
                TagResolver.displayTag(l.tagPrefix, node.tag)),
          ));
        }
    }
  }
  return TailscaleStateScan(
    nodes: nodes,
    unresolvedContainers: unresolved,
    explicitDirs: explicit,
  );
}

/// Есть ли в [lists] хоть один узел Tailscale (включая выключенные).
/// Звенья detour-цепочки учитываются.
bool hasTailscaleNodes(List<ServerList> lists) {
  for (final l in lists) {
    for (final n in containerNodes(l)) {
      if (n is TailscaleSpec || hasNestedTailscale(n)) return true;
    }
  }
  return false;
}

/// В родной detour-цепочке [node] (`chained`) есть узел Tailscale.
bool hasNestedTailscale(NodeSpec node) {
  for (var hop = node.chained; hop != null; hop = hop.chained) {
    if (hop is TailscaleSpec) return true;
  }
  return false;
}

/// Ключ [key] принадлежит контейнеру [id].
bool tailscaleKeyInContainer(String key, String id) =>
    key == id ||
    key.startsWith('$id/') ||
    key.startsWith('$id#') ||
    key.startsWith('$id>');

/// Сменившиеся ключи узлов Tailscale между [before] и [after] операции
/// контроллера. Узел сопоставляется сам с собой по ссылке объекта или через
/// [renamed] («прежний узел → узел, который его заменил»), как в
/// `diffNodeAddresses`. Узел без пары или переставший быть Tailscale —
/// [gone]; с другим ключом — [moves]. [goneContainers] — id источников,
/// которых после операции нет: их записи снимаются целиком, включая записи
/// неразобранных узлов.
({
  Map<String, String> moves,
  Set<String> gone,
  Set<String> goneContainers,
}) diffTailscaleStateKeys(
  List<ServerList> before,
  List<ServerList> after, {
  Map<NodeSpec, NodeSpec> renamed = const {},
}) {
  // Звено цепочки сопоставляется через владельца и глубину: правка тела
  // владельца разбирает цепочку заново, объекты звеньев новые, а [renamed]
  // знает только владельцев. Звено с другим тегом — другой endpoint: его
  // личность не наследуется.
  ({
    Map<NodeSpec, String> top,
    Map<(NodeSpec, int), (String, String)> hops,
  }) keysOf(List<ServerList> lists) {
    final top = Map<NodeSpec, String>.identity();
    final hops = LinkedHashMap<(NodeSpec, int), (String, String)>(
      equals: (a, b) => identical(a.$1, b.$1) && a.$2 == b.$2,
      hashCode: (k) => Object.hash(identityHashCode(k.$1), k.$2),
    );
    for (final n in scanTailscaleStateNodes(lists).nodes) {
      final owner = n.owner;
      if (owner == null) {
        top[n.node] = n.key;
      } else {
        hops[(owner, n.depth)] = (n.key, n.node.tag);
      }
    }
    return (top: top, hops: hops);
  }

  final was = keysOf(before);
  final now = keysOf(after);
  final moves = <String, String>{};
  final gone = <String>{};
  void match(String key, String? next) {
    if (next == null) {
      gone.add(key);
    } else if (next != key) {
      moves[key] = next;
    }
  }

  was.top.forEach((node, key) => match(key, now.top[renamed[node] ?? node]));
  was.hops.forEach((k, v) {
    final (owner, depth) = k;
    final (key, tag) = v;
    final next = now.hops[(renamed[owner] ?? owner, depth)];
    match(key, next != null && next.$2 == tag ? next.$1 : null);
  });
  final afterIds = {for (final l in after) l.id};
  return (
    moves: moves,
    gone: gone,
    goneContainers: {
      for (final l in before)
        if (!afterIds.contains(l.id)) l.id,
    },
  );
}
