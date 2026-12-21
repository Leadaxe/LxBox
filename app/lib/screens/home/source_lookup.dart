import '../../controllers/subscription_controller.dart';
import '../../models/core_reject_verdict.dart';
import '../../models/node_spec.dart';
import '../../models/server_list.dart';
import '../../services/node_hash.dart';
import '../../services/tag_resolver.dart';

/// §091/§235 — какие ИСТОЧНИКИ (подписки + папки §234) «владеют» данным
/// display-тэгом, по **префиксу**.
///
/// `config-tag == нода в Clash`, но `subId` в конфиг не пишется — единственный
/// реальный mismatch (§091 spec). Восстанавливаем принадлежность чисто по
/// эмитированному префиксу: билдер кладёт тег как `'$tagPrefix $bare'`
/// (`TagResolver.displayTag`), поэтому нода принадлежит источнику ⇔
/// `tag.startsWith('$prefix ')`.
///
/// **Только источники с заданным префиксом** участвуют (юзер: «префикс не
/// задан → нет поиска»). Пустой результат = тег не начинается ни с одного
/// префикса → caller относит его к категории `'custom'` (UserServer,
/// источник без префикса, импортированный JSON). Одиночный `UserServer` НЕ
/// участвует (§091: UI не даёт ему префикс при наличии нод).
///
/// Заменил §077 reverse-map по node-спискам + collision-suffix эвристику
/// (`TagResolver.matchesAllocated`) — целый класс багов §077/§079/§080
/// исчезает структурно (UI больше не reverse-парсит тег).
///
/// **Prefix-collision (принятый tradeoff модели):** если две подписки имеют
/// одинаковый префикс — нода честно мэтчит обе. Тот же эффект, если нода
/// **чужого списка** (UserServer / подписка без своего chip'а) случайно
/// начинается с префикса реальной подписки: она будет приписана подписке, а
/// не «Custom». Достижимо только нестандартно (UI не даёт UserServer'у
/// префикс при наличии нод — только v1-миграция `proxy_source_migration` или
/// backup-импорт), и решается уникальностью префиксов. Чистого prefix-фикса
/// нет без возврата проверки членства в node-списках (ровно то, что §091
/// убрал ради устранения класса §077/§079/§080). См. §091 edge-cases.
Set<String> sourcesOfTag(
  String tag,
  List<SubscriptionEntry> entries,
) {
  final result = <String>{};
  for (final (prefix, id) in sourcePrefixIndex(entries)) {
    if (tag.startsWith(prefix)) result.add(id);
  }
  return result;
}

/// §446 — пригодные источники как пары `(искомый префикс, id источника)`.
///
/// От тега не зависит, а фильтр по источникам спрашивает принадлежность на
/// КАЖДЫЙ тег списка: при большой сборной подписке отбор (тип, enabled,
/// непустой префикс) повторялся сотни раз за проход. Порядок сохранён —
/// результат `sourcesOfTag` тот же, что у прежнего единого цикла.
List<(String, String)> sourcePrefixIndex(List<SubscriptionEntry> entries) {
  final out = <(String, String)>[];
  for (final e in entries) {
    final list = e.list;
    // §235 — источник = подписка ИЛИ папка (§234).
    if (list is! SubscriptionServers && list is! FolderServers) continue;
    if (!e.enabled) continue; // disabled источники не эмитят node'ы в config
    final prefix = list.tagPrefix;
    if (prefix.isEmpty) continue; // §091: нет префикса → нет фильтра
    out.add(('$prefix ', e.id));
  }
  return out;
}

/// §255 — владелец config-тэга: entry + (для папки) индекс члена. Для
/// навигации из detour-cycle sheet прямо в экран владельца.
class TagOwner {
  /// Индекс entry в `SubscriptionController.entries`.
  final int entryIndex;

  /// Индекс члена в `FolderServers.members` (null = не папка / одиночный).
  final int? memberIndex;

  const TagOwner(this.entryIndex, {this.memberIndex});
}

/// §254/§255 — какой entry владеет данным config-тэгом (для навигации из
/// detour-cycle sheet в экран владельца). В отличие от [sourcesOfTag] —
/// суперсет: ловит и `UserServer` (без префикса), и одиночный сервер, и члена
/// папки, матча по bare-тегу ноды (не только по префиксу). Возвращает
/// [TagOwner] первого совпавшего entry (+ memberIndex для папки) либо `null`
/// (тег без владельца — custom JSON).
///
/// Тег в конфиге = `TagResolver.displayTag(prefix, bare)`, плюс возможный
/// `allocateTag`-номер дедупликации ` #<digits>`. Пробуем сперва тег как есть
/// (bare-тег, легитимно кончающийся на ` #2`, выигрывает), затем со снятым
/// суффиксом.
///
/// Задача 791 ч. 4 — сперва [emittedTagMap] (обратная карта последней
/// сборки, `SubscriptionController.lastEmittedTagMap`): узел тега → запись по
/// идентичности ([ownerOfNode]). Два узла с одним именем (корень и член
/// папки) сборка различает суффиксом, и каждый тег ведёт к своей записи.
/// Поиск по имени — только запасной путь: сборки не было, тега нет в карте
/// (служебная запись, отсеянный узел) или узел карты из записей уже ушёл.
/// Там, как раньше: prefix-collision → сосед с тем же префиксом (§091),
/// неоднозначность суффикса → первая запись с этим именем.
TagOwner? ownerOfTag(
  String culpritTag,
  List<SubscriptionEntry> entries, {
  Map<String, NodeSpec> emittedTagMap = const {},
}) {
  final mapped = emittedTagMap[culpritTag];
  if (mapped != null) {
    final byNode = ownerOfNode(mapped, entries);
    if (byNode != null) return byNode;
  }
  final candidates = <String>[culpritTag];
  final m = RegExp(r'^(.*?)\s*#\d+$').firstMatch(culpritTag);
  if (m != null) candidates.add(m.group(1)!);

  for (final cand in candidates) {
    for (var ei = 0; ei < entries.length; ei++) {
      final list = entries[ei].list;
      final bare = TagResolver.stripPrefix(cand, list.tagPrefix);
      if (list is FolderServers) {
        for (var mi = 0; mi < list.members.length; mi++) {
          if (list.members[mi].node?.tag == bare) {
            return TagOwner(ei, memberIndex: mi);
          }
        }
      } else {
        for (final n in list.nodes) {
          if (n.tag == bare) return TagOwner(ei);
          // §404 — цепочка бывает многохоповой (`dialerProxy` релея на
          // следующий релей): ищем по всем звеньям, не только по первому.
          for (var hop = n.chained; hop != null; hop = hop.chained) {
            if (hop.tag == bare) return TagOwner(ei);
          }
        }
      }
    }
  }
  return null;
}

/// §498 — владелец [node] для навигации из плашки/листа страховки. Сравнение
/// по идентичности объекта (`identical`), как у [disableNodeByCoreTag];
/// хоп цепочки принадлежит владельцу (тот же обход, что у [ownerOfTag]).
bool _nodeOrHop(NodeSpec owner, NodeSpec node) {
  if (identical(owner, node)) return true;
  for (var hop = owner.chained; hop != null; hop = hop.chained) {
    if (identical(hop, node)) return true;
  }
  return false;
}

/// §505 — узел в хранилище и вердикты страховки по финальному config-тегу.
({NodeSpec node, List<StoredWarning> stored})? storedNodeOfEmittedTag(
  String emittedTag,
  List<SubscriptionEntry> entries, {
  Map<String, NodeSpec> emittedTagMap = const {},
}) {
  // Задача 791 ч. 4 — узел из карты сборки: своя запись и свой узел подписки.
  final mapped = emittedTagMap[emittedTag];
  if (mapped != null) {
    final owner = ownerOfNode(mapped, entries);
    if (owner != null) {
      return _storedOfOwnedNode(entries[owner.entryIndex].list, owner, mapped);
    }
  }
  final owner = ownerOfTag(emittedTag, entries);
  if (owner == null) return null;
  final list = entries[owner.entryIndex].list;
  switch (list) {
    case FolderServers f:
      final mi = owner.memberIndex;
      if (mi == null) return null;
      final m = f.members[mi];
      final n = m.node;
      if (n == null) return null;
      return (node: n, stored: m.warnings);
    case SubscriptionServers sub:
      final candidates = <String>[emittedTag];
      final dedup = RegExp(r'^(.*?)\s*#\d+$').firstMatch(emittedTag);
      if (dedup != null) candidates.add(dedup.group(1)!);
      for (final cand in candidates) {
        final bare = TagResolver.stripPrefix(cand, sub.tagPrefix);
        for (final n in sub.nodes) {
          if (n.tag == bare) {
            final id = sourceNodeIdentities(sub.nodes)[n];
            return (
              node: n,
              stored: id == null
                  ? const <StoredWarning>[]
                  : sub.nodeWarnings[id] ?? const <StoredWarning>[],
            );
          }
          for (var hop = n.chained; hop != null; hop = hop.chained) {
            if (hop.tag == bare) {
              final id = sourceNodeIdentities(sub.nodes)[n];
              return (
                node: n,
                stored: id == null
                    ? const <StoredWarning>[]
                    : sub.nodeWarnings[id] ?? const <StoredWarning>[],
              );
            }
          }
        }
      }
      return null;
    case UserServer us:
      if (us.nodes.isEmpty) return null;
      return (node: us.nodes.first, stored: us.warnings);
  }
}

/// Задача 791 ч. 4 — хранимый узел и вердикты записи [list], которой по
/// идентичности принадлежит узел карты сборки [mapped] (хоп цепочки → свой
/// исходный узел).
({NodeSpec node, List<StoredWarning> stored})? _storedOfOwnedNode(
  ServerList list,
  TagOwner owner,
  NodeSpec mapped, {
  Map<NodeSpec, String> Function()? identities,
  NodeSpec? root,
}) {
  switch (list) {
    case FolderServers f:
      final mi = owner.memberIndex;
      if (mi == null) return null;
      final m = f.members[mi];
      final n = m.node;
      if (n == null) return null;
      return (node: n, stored: m.warnings);
    case SubscriptionServers sub:
      final n = root ?? sourceNodeOf(mapped, sub);
      if (n == null) return null;
      final id = (identities?.call() ?? sourceNodeIdentities(sub.nodes))[n];
      return (
        node: n,
        stored: id == null
            ? const <StoredWarning>[]
            : sub.nodeWarnings[id] ?? const <StoredWarning>[],
      );
    case UserServer us:
      if (us.nodes.isEmpty) return null;
      return (node: us.nodes.first, stored: us.warnings);
  }
}

/// Задача 772 — [ownerOfTag] и [storedNodeOfEmittedTag] для многих тегов
/// одного прохода. Поодиночке оба ищут линейно по всем узлам, а хранимый
/// узел ещё и пересчитывает identity всего списка подписки — на каждый тег
/// (уведомления строк главной: теги × узлы, на 6 тыс. узлов — секунды
/// главного потока). Здесь индекс «голый тег → первый узел» и identity
/// строятся один раз на запись.
///
/// Результат тот же, что у одиночных функций: кандидаты тега в том же
/// порядке (как есть, затем без номера ` #<digits>`), записи по порядку,
/// внутри записи — первый узел, у которого голый тег совпал со своим тегом
/// или с тегом звена цепочки (у папки — только тег члена). Записи и узлы
/// внутри прохода не меняются: объект живёт один проход.
///
/// Задача 791 ч. 4 — с [emittedTagMap] тег сперва ищется по узлу карты
/// сборки, как у одиночных функций; индекс «узел → запись» по идентичности
/// тоже строится один раз на проход.
final class EmittedTagLookup {
  EmittedTagLookup(this.entries, {this.emittedTagMap = const {}});

  final List<SubscriptionEntry> entries;

  /// Обратная карта последней сборки (`lastEmittedTagMap`).
  final Map<String, NodeSpec> emittedTagMap;

  Map<NodeSpec, TagOwner>? _byNode;

  /// Узел или звено → исходный узел своей записи: то же, что [sourceNodeOf]
  /// у владельца из [_byNode], без прохода по узлам записи на каждый тег.
  final _rootByNode = Map<NodeSpec, NodeSpec>.identity();

  /// Владелец узла карты по идентичности — то же, что [ownerOfNode]: узел или
  /// звено его цепочки, первая запись выигрывает.
  TagOwner? _ownerOfMapped(NodeSpec node) {
    final index = _byNode ??= () {
      final out = Map<NodeSpec, TagOwner>.identity();
      void put(NodeSpec n, TagOwner owner) {
        out.putIfAbsent(n, () => owner);
        _rootByNode.putIfAbsent(n, () => n);
        for (var hop = n.chained; hop != null; hop = hop.chained) {
          out.putIfAbsent(hop, () => owner);
          _rootByNode.putIfAbsent(hop, () => n);
        }
      }

      for (var ei = 0; ei < entries.length; ei++) {
        final list = entries[ei].list;
        if (list is FolderServers) {
          for (var mi = 0; mi < list.members.length; mi++) {
            final n = list.members[mi].node;
            if (n != null) put(n, TagOwner(ei, memberIndex: mi));
          }
        } else {
          for (final n in list.nodes) {
            put(n, TagOwner(ei));
          }
        }
      }
      return out;
    }();
    return index[node];
  }

  final _byTag = <int, Map<String, int>>{};
  final _ids = <int, Map<NodeSpec, String>>{};

  static final _dedupSuffix = RegExp(r'^(.*?)\s*#\d+$');

  /// Голый тег → индекс первого узла (члена папки) записи [ei].
  Map<String, int> _index(int ei) => _byTag[ei] ??= () {
        final out = <String, int>{};
        final list = entries[ei].list;
        if (list is FolderServers) {
          for (var mi = 0; mi < list.members.length; mi++) {
            final tag = list.members[mi].node?.tag;
            if (tag != null) out.putIfAbsent(tag, () => mi);
          }
        } else {
          final nodes = list.nodes;
          for (var k = 0; k < nodes.length; k++) {
            out.putIfAbsent(nodes[k].tag, () => k);
            for (var hop = nodes[k].chained; hop != null; hop = hop.chained) {
              out.putIfAbsent(hop.tag, () => k);
            }
          }
        }
        return out;
      }();

  List<String> _candidates(String tag) {
    final m = _dedupSuffix.firstMatch(tag);
    return m == null ? [tag] : [tag, m.group(1)!];
  }

  /// То же, что [ownerOfTag].
  TagOwner? ownerOf(String culpritTag) {
    final mapped = emittedTagMap[culpritTag];
    if (mapped != null) {
      final byNode = _ownerOfMapped(mapped);
      if (byNode != null) return byNode;
    }
    for (final cand in _candidates(culpritTag)) {
      for (var ei = 0; ei < entries.length; ei++) {
        final list = entries[ei].list;
        final at = _index(ei)[TagResolver.stripPrefix(cand, list.tagPrefix)];
        if (at == null) continue;
        return list is FolderServers
            ? TagOwner(ei, memberIndex: at)
            : TagOwner(ei);
      }
    }
    return null;
  }

  /// То же, что [storedNodeOfEmittedTag].
  ({NodeSpec node, List<StoredWarning> stored})? storedNodeOf(
      String emittedTag) {
    final mapped = emittedTagMap[emittedTag];
    if (mapped != null) {
      final byNode = _ownerOfMapped(mapped);
      if (byNode != null) {
        final list = entries[byNode.entryIndex].list;
        return _storedOfOwnedNode(list, byNode, mapped,
            root: _rootByNode[mapped],
            identities: list is SubscriptionServers
                ? () => _ids[byNode.entryIndex] ??=
                    sourceNodeIdentities(list.nodes)
                : null);
      }
    }
    final owner = ownerOf(emittedTag);
    if (owner == null) return null;
    final list = entries[owner.entryIndex].list;
    switch (list) {
      case FolderServers f:
        final mi = owner.memberIndex;
        if (mi == null) return null;
        final m = f.members[mi];
        final n = m.node;
        if (n == null) return null;
        return (node: n, stored: m.warnings);
      case SubscriptionServers sub:
        final index = _index(owner.entryIndex);
        for (final cand in _candidates(emittedTag)) {
          final k = index[TagResolver.stripPrefix(cand, sub.tagPrefix)];
          if (k == null) continue;
          final n = sub.nodes[k];
          final id = (_ids[owner.entryIndex] ??=
              sourceNodeIdentities(sub.nodes))[n];
          return (
            node: n,
            stored: id == null
                ? const <StoredWarning>[]
                : sub.nodeWarnings[id] ?? const <StoredWarning>[],
          );
        }
        return null;
      case UserServer us:
        if (us.nodes.isEmpty) return null;
        return (node: us.nodes.first, stored: us.warnings);
    }
  }
}

TagOwner? ownerOfNode(NodeSpec node, List<SubscriptionEntry> entries) {
  for (var ei = 0; ei < entries.length; ei++) {
    final list = entries[ei].list;
    switch (list) {
      case FolderServers():
        for (var mi = 0; mi < list.members.length; mi++) {
          final n = list.members[mi].node;
          if (n != null && _nodeOrHop(n, node)) {
            return TagOwner(ei, memberIndex: mi);
          }
        }
      case SubscriptionServers():
      case UserServer():
        if (list.nodes.any((n) => _nodeOrHop(n, node))) {
          return TagOwner(ei);
        }
    }
  }
  return null;
}

/// Исходный узел записи, которой принадлежит [node]: хоп цепочки → владелец.
NodeSpec? sourceNodeOf(NodeSpec node, ServerList list) {
  switch (list) {
    case FolderServers():
      for (final m in list.members) {
        final n = m.node;
        if (n != null && _nodeOrHop(n, node)) return n;
      }
    case SubscriptionServers():
    case UserServer():
      for (final n in list.nodes) {
        if (_nodeOrHop(n, node)) return n;
      }
  }
  return null;
}
