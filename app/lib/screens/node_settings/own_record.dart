import '../../controllers/subscription_controller.dart';
import '../../models/node_spec.dart';
import '../../models/server_list.dart';

/// Запись открытого сервера: одиночный или член папки. Место в списке меняют
/// и мимо экрана (AI-чат, Debug API, синхронизация), поэтому номер здесь
/// всегда текущий, а не тот, с которым экран открыли.
///
/// Записи не стало — [index] или [memberIndex] равен -1: методы контроллера
/// такую правку отклоняют.
class OwnRecord {
  OwnRecord(this._controller, this._entry, int? memberIndex)
      : _member = memberIndex {
    _remember();
  }

  final SubscriptionController _controller;
  SubscriptionEntry _entry;
  int? _member;

  /// Каким список был в прошлый раз: по нему отличают свою запись от соседей.
  ServerList? _seen;
  NodeSpec? _node;
  String _raw = '';

  SubscriptionEntry get entry {
    _follow();
    return _entry;
  }

  int get index {
    _follow();
    return _controller.entries.indexOf(_entry);
  }

  /// `null` — одиночный сервер.
  int? get memberIndex {
    _follow();
    return _member;
  }

  /// Сама запись: сменился объект — сменилось и содержимое.
  Object? get state {
    final list = entry.list;
    final m = _member;
    if (m == null) return list;
    return list is FolderServers && m >= 0 && m < list.members.length
        ? list.members[m]
        : null;
  }

  void _remember() {
    final list = _entry.list;
    _seen = list;
    final m = _member;
    if (m == null) {
      _node = list.nodes.firstOrNull;
      _raw = list is UserServer ? list.rawBody : '';
    } else if (list is FolderServers && m >= 0 && m < list.members.length) {
      _node = list.members[m].node;
      _raw = list.members[m].raw;
    }
  }

  void _follow() {
    final list = _entry.list;
    final here = _controller.entries.contains(_entry);
    if (here && identical(list, _seen) && _member != -1) return;
    final m = _member;
    if (here && m == null) return _remember();
    if (here && m != null && list is FolderServers) {
      final at = _inFolder(list, m);
      if (at >= 0) {
        _member = at;
        return _remember();
      }
    }
    if (_elsewhere()) return _remember();
    if (m != null) _member = -1;
    _seen = list;
  }

  /// Своя запись в той же папке после её изменения.
  int _inFolder(FolderServers now, int was) {
    final before = switch (_seen) {
      final FolderServers f => f.members,
      _ => const <FolderMember>[],
    };
    if (was >= 0 && was < before.length) {
      final same = now.members.indexWhere((m) => identical(m, before[was]));
      if (same >= 0) return same;
    }
    // Запись поправили: соседи остались прежними объектами, своя — новый.
    bool fresh(FolderMember m) => !before.any((b) => identical(b, m));
    final byNode = now.members.indexWhere((m) => fresh(m) && _isSame(m));
    if (byNode >= 0) return byNode;
    return now.members.length == before.length &&
            was >= 0 &&
            was < now.members.length &&
            fresh(now.members[was])
        ? was
        : -1;
  }

  /// Перенесли в другую папку, в папку или из неё.
  bool _elsewhere() {
    for (final e in _controller.entries) {
      switch (e.list) {
        case FolderServers(:final members):
          final at = members.indexWhere(_isSame);
          if (at < 0) continue;
          _entry = e;
          _member = at;
          return true;
        case UserServer(:final nodes, :final rawBody):
          if (!_matches(nodes.firstOrNull, rawBody)) continue;
          _entry = e;
          _member = null;
          return true;
        default:
      }
    }
    return false;
  }

  bool _isSame(FolderMember m) => _matches(m.node, m.raw);

  /// Перенос держит имя и адрес; имена серверов не повторяются. Нечитаемую
  /// запись узнают по тексту.
  bool _matches(NodeSpec? node, String raw) {
    final own = _node;
    if (own == null) return node == null && _raw.isNotEmpty && raw == _raw;
    return identical(node, own) ||
        node != null &&
            node.tag == own.tag &&
            node.protocol == own.protocol &&
            node.server == own.server &&
            node.port == own.port;
  }
}
