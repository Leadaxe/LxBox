/// §445 — ключи узлов Tailscale для каталогов состояния (`state_directory`).
///
/// Ключ — строка индекса `tailscale_state.json`, не имя каталога:
///
/// - одиночный сервер — `<id сервера>`, второй и следующие узлы Tailscale
///   того же сервера — `<id>#2`…; переименование и смена префикса ключ не
///   меняют;
/// - член папки и узел подписки — `<id контейнера>/<сырой тег>` (тот же сырой
///   тег, что в адресе NodeLink, `node_link_address.dart`); тёзка с тем же
///   тегом в папке — `…#2`.
///
/// - вложенный detour — отдельный ключ с id источника, адресом носителя
///   и сырым тегом хопа; старые ключи корневых узлов не меняются.
///
/// Ключи считаются по ВСЕМ хранимым узлам: выключенный узел, член, папка или
/// источник ключ сохраняет. Функции чистые; файлы — `state_store.dart`.
library;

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
  return cleaned.isEmpty ? 'tailscale' : cleaned;
}

/// Узел Tailscale источника с ключом индекса.
final class TailscaleStateNode {
  const TailscaleStateNode({
    required this.node,
    required this.key,
    required this.baseName,
  });

  final TailscaleSpec node;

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

/// Tailscale hops of a native detour chain, excluding its carrier.
Iterable<TailscaleSpec> _tailscaleHops(NodeSpec carrier) sync* {
  for (var hop = carrier.chained; hop != null; hop = hop.chained) {
    if (hop is TailscaleSpec) yield hop;
  }
}

/// Обход всех хранимых узлов Tailscale [lists].
TailscaleStateScan scanTailscaleStateNodes(List<ServerList> lists) {
  final nodes = <TailscaleStateNode>[];
  final unresolved = <String>{};
  final explicit = <String>{};

  void add(TailscaleSpec node, String key, String prefix) {
    final path = node.body['state_directory'];
    if (path is String && path.trim().isNotEmpty) {
      explicit.add(path.trim());
      return;
    }
    nodes.add(TailscaleStateNode(
      node: node,
      key: key,
      baseName: tailscaleStateDirName(TagResolver.displayTag(prefix, node.tag)),
    ));
  }

  // The namespace is disjoint from the existing id and id/raw-tag keys.
  // Encode the raw tags so slashes and namesake suffixes cannot collide.
  void addHops(ServerList list, NodeSpec carrier, String carrierKey) {
    if (carrier.chained == null) return;
    final counts = <String, int>{};
    for (final hop in _tailscaleHops(carrier)) {
      final tag = Uri.encodeComponent(hop.tag);
      final n = counts[tag] = (counts[tag] ?? 0) + 1;
      add(hop, '${list.id}#detour/$carrierKey/$tag/$n', list.tagPrefix);
    }
  }

  for (final l in lists) {
    switch (l) {
      case UserServer u:
        if (u.nodes.isEmpty) unresolved.add(u.id);
        var n = 0;
        for (var i = 0; i < u.nodes.length; i++) {
          final node = u.nodes[i];
          addHops(u, node, '${i + 1}');
          if (node is! TailscaleSpec) continue;
          n++;
          add(node, n == 1 ? u.id : '${u.id}#$n', u.tagPrefix);
        }
      case FolderServers():
      case SubscriptionServers():
        if (l is SubscriptionServers && l.nodes.isEmpty) unresolved.add(l.id);
        if (l is FolderServers && l.members.any((m) => m.node == null)) {
          unresolved.add(l.id);
        }
        final raw = containerRawTags(l);
        final counts = <String, int>{};
        final carrierCounts = <String, int>{};
        for (final node in containerNodes(l)) {
          final tag = raw[node];
          if (tag == null || tag.isEmpty) {
            if (node is TailscaleSpec ||
                (node.chained != null && _tailscaleHops(node).isNotEmpty)) {
              unresolved.add(l.id);
            }
            continue;
          }
          if (node.chained != null && _tailscaleHops(node).isNotEmpty) {
            final carrier = carrierCounts[tag] = (carrierCounts[tag] ?? 0) + 1;
            addHops(l, node, '${Uri.encodeComponent(tag)}/$carrier');
          }
          if (node is! TailscaleSpec) continue;
          final c = counts[tag] = (counts[tag] ?? 0) + 1;
          add(node, c == 1 ? '${l.id}/$tag' : '${l.id}/$tag#$c', l.tagPrefix);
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
bool hasTailscaleNodes(List<ServerList> lists) {
  for (final l in lists) {
    for (final n in containerNodes(l)) {
      if (n is TailscaleSpec ||
          (n.chained != null && _tailscaleHops(n).isNotEmpty)) {
        return true;
      }
    }
  }
  return false;
}

/// Ключ [key] принадлежит контейнеру [id].
bool tailscaleKeyInContainer(String key, String id) =>
    key == id || key.startsWith('$id/') || key.startsWith('$id#');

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
  Map<NodeSpec, String> keysOf(List<ServerList> lists) {
    final out = Map<NodeSpec, String>.identity();
    for (final n in scanTailscaleStateNodes(lists).nodes) {
      out[n.node] = n.key;
    }
    return out;
  }

  final was = keysOf(before);
  final now = keysOf(after);
  // A carrier can be re-parsed when a member is edited or moved. Re-link
  // its unchanged nested hop tags as well, rather than deleting their state.
  final hopRenames = Map<NodeSpec, NodeSpec>.identity();
  for (final e in renamed.entries) {
    final remaining = _tailscaleHops(e.value).toList();
    for (final old in _tailscaleHops(e.key)) {
      final i = remaining.indexWhere((hop) => hop.tag == old.tag);
      if (i != -1) hopRenames[old] = remaining.removeAt(i);
    }
  }
  final moves = <String, String>{};
  final gone = <String>{};
  was.forEach((node, key) {
    final next = now[renamed[node] ?? hopRenames[node] ?? node];
    if (next == null) {
      gone.add(key);
    } else if (next != key) {
      moves[key] = next;
    }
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
