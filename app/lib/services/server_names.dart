import '../models/direction.dart';
import '../models/node_spec.dart';
import '../models/server_list.dart';
import 'copy_names.dart';
import 'node_link_address.dart';

/// Кто носит имя: сервер вне папок, узел папки или корневое имя
/// (Направление, цепочка, группа, свёртка, служебный тег).
enum ServerNameHolderKind { server, folder, root }

final class ServerNameHolder {
  const ServerNameHolder(this.name, this.kind, {this.folder = ''});

  /// Занятое имя — финальное: у папки с префиксом оно длиннее сырого.
  final String name;
  final ServerNameHolderKind kind;

  /// Имя папки при [ServerNameHolderKind.folder].
  final String folder;

  @override
  bool operator ==(Object other) =>
      other is ServerNameHolder &&
      other.name == name &&
      other.kind == kind &&
      other.folder == folder;

  @override
  int get hashCode => Object.hash(name, kind, folder);
}

/// Занятые имена без узлов [edited]: их имена ещё решаются.
typedef ServerNamesWithout = ServerNames Function(Set<NodeSpec> edited);

/// Занятые финальные имена (NODE_LINK §3, контракт 1.1.234): имя своего
/// сервера — корневого или в папке, выключенного тоже — одно на всех.
/// Сверяется тег с префиксом контейнера, без суффикса сборки. Узлы подписок
/// окно «Имя уже занято» не считает: их состав меняется сам. Автоматический
/// выбор имени (копия, добавление, перенос) берёт [withSubscriptionTags] —
/// с итоговыми тегами узлов подписок (контракт 1.1.246).
class ServerNames {
  ServerNames._(this._taken, [this._subs = const {}]);

  final Map<String, ServerNameHolder> _taken;

  /// Итоговые теги узлов подписок, попадающих в сборку
  /// ([subscriptionFinalTags]); пусто — не считаются.
  final Set<String> _subs;

  /// Тот же набор, где заняты ещё и итоговые теги узлов подписок [tags]
  /// (решение владельца 21.12.2026, контракт 1.1.246): копия второго узла
  /// «QX» подписки — в конфиге «QX #2» — получает «QX #3», одно имя в списке и
  /// в конфиге. Занятое через [claim] видят оба набора.
  ServerNames withSubscriptionTags(Iterable<String> tags) =>
      ServerNames._(_taken, {...tags});

  /// Тот же набор без узлов подписок: повод переименовать, как у окна.
  ServerNames get withoutSubscriptions => ServerNames._(_taken);

  /// [rootNames] — Направления, цепочки, группы и свёртки ([rootNamesOf]).
  /// [except] — узел, который имени не занимает: сам сохраняемый или ещё не
  /// получивший имя.
  factory ServerNames.of(
    Iterable<ServerList> lists, {
    Set<String> rootNames = const {},
    bool Function(ServerList list, NodeSpec node)? except,
  }) {
    final taken = <String, ServerNameHolder>{};
    for (final l in lists) {
      if (l is SubscriptionServers) continue;
      for (final n in containerNodes(l)) {
        if (n.tag.isEmpty || (except?.call(l, n) ?? false)) continue;
        final name = containerFinalForm(l, n.tag);
        taken.putIfAbsent(
            name,
            () => l is FolderServers
                ? ServerNameHolder(name, ServerNameHolderKind.folder,
                    folder: l.name)
                : ServerNameHolder(name, ServerNameHolderKind.server));
      }
    }
    for (final name in rootNames) {
      taken.putIfAbsent(
          name, () => ServerNameHolder(name, ServerNameHolderKind.root));
    }
    return ServerNames._(taken);
  }

  /// Корневые имена, кроме серверов: служебные, Направления и их `-auto`
  /// (двойник есть только у автовыбора), [tags] цепочек и групп, свёртки.
  static Set<String> rootNamesOf({
    required Iterable<Direction> directions,
    required Iterable<String> tags,
    required Iterable<ServerList> lists,
  }) =>
      {
        ...kReservedDirectionTags,
        for (final d in directions) ...[d.tag, if (d.auto != null) d.autoTag],
        ...tags,
        ...sourceReplaceNames(lists),
      }..remove('');

  Set<String> get all => _taken.keys.toSet();

  /// Кто носит имя, которое дал бы сырой тег [raw] в контейнере [at]; `null` —
  /// свободно.
  ServerNameHolder? holder(ServerList at, String raw) {
    final name = containerFinalForm(at, raw.trim());
    return _taken[name] ??
        (_subs.contains(name)
            ? ServerNameHolder(name, ServerNameHolderKind.root)
            : null);
  }

  /// [raw] или первое свободное `raw #2`, `raw #3`… (`raw #4` → `raw #5`;
  /// решение владельца 21.12.2026 — одно правило с копиями). [avoid] —
  /// финальные имена, которые вот-вот займут.
  String suggest(ServerList at, String raw, {Set<String> avoid = const {}}) {
    final base = raw.trim();
    if (holder(at, base) == null) return raw;
    return nextCopyLabel(
        base,
        (name) =>
            holder(at, name) != null ||
            avoid.contains(containerFinalForm(at, name)));
  }

  /// То же, что [suggest], и имя сразу занимается: для пачки серверов.
  String claim(ServerList at, String raw, {Set<String> avoid = const {}}) {
    final name = suggest(at, raw, avoid: avoid);
    final tag = containerFinalForm(at, name);
    _taken[tag] = ServerNameHolder(
        tag,
        at is FolderServers
            ? ServerNameHolderKind.folder
            : ServerNameHolderKind.server,
        folder: at is FolderServers ? at.name : '');
    return name;
  }
}
