import 'dart:async';

import 'package:flutter/foundation.dart';

import '../nudges/nudge_service.dart';
import '../nudges/nudge_state.dart';

/// Имя чата на всех языках.
const kLxboxChatName = 'L×Box';

/// Пришедшее сообщение ленты. [at] нет у прочитанных до появления чата.
typedef LxboxNews = ({Nudge message, DateTime? at, bool unseen});

/// Чат «L×Box» (802): закреплён первым в «Чатах», есть и без AI-чата.
///
/// Лента та же (`nudges.json`), очередь и часы работы VPN те же
/// ([NudgeService.pick]); вместо окна сообщение приходит сюда и получает
/// точку. Пока оно не прочитано, следующее не придёт.
class LxboxChat extends ChangeNotifier {
  LxboxChat._();
  static final LxboxChat I = LxboxChat._();

  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  NudgeFeed? _feed;
  Map<String, String> _read = const {};
  Map<String, NudgeArrival> _arrived = const {};
  bool _fetched = false;
  bool _arriving = false;
  Future<void>? _loading;

  /// Состояние с диска; сеть не трогает.
  Future<void> load() => _loading ??= reload();

  Future<void> reload() async {
    _feed ??= await NudgeService.I.cachedOrBundled();
    await _sync();
  }

  Future<void> _sync() async {
    _read = await NudgeState.I.getStringMap('read');
    _arrived = await NudgeState.I.arrived();
    notifyListeners();
  }

  /// Не пора ли прийти следующему. Зовётся при работающем VPN, когда
  /// приложение на экране. Сеть — один раз за запуск, с согласия на проверку
  /// обновлений (решает [NudgeService.fetchOrCached]).
  Future<void> tick({required int currentSessionSeconds}) async {
    if (_arriving) return;
    _arriving = true;
    try {
      await load();
      if (!_fetched) {
        _fetched = true;
        _feed = await NudgeService.I.fetchOrCached() ?? _feed;
        notifyListeners();
      }
      final feed = _feed;
      if (feed == null || unseen) return;
      final m = await NudgeService.I
          .nextToShow(feed, currentSessionSeconds: currentSessionSeconds);
      if (m == null) return;
      await NudgeService.I.markArrived(m, clock());
      await _sync();
    } finally {
      _arriving = false;
    }
  }

  /// Пришедшие: сперва прочитанные раньше, в порядке ленты, потом по времени.
  /// Поднятый `since_version` возвращает сообщение в конец, когда придёт его
  /// очередь.
  List<LxboxNews> get news {
    final old = <LxboxNews>[];
    final dated = <LxboxNews>[];
    for (final m in _feed?.messages ?? const <Nudge>[]) {
      if (!NudgeService.I.isFor(m)) continue;
      final came = _arrived[m.id];
      if (came == null) {
        if (_read.containsKey(m.id)) old.add((message: m, at: null, unseen: false));
      } else {
        dated.add((
          message: m,
          at: came.at,
          unseen: NudgeService.isUnread(m, _read) &&
              !NudgeService.isUnread(m, {m.id: came.version}),
        ));
      }
    }
    dated.sort((a, b) => a.at!.compareTo(b.at!));
    return [...old, ...dated];
  }

  bool get unseen => news.any((n) => n.unseen);

  /// Сообщение было на экране; с этого идут часы до следующего.
  Future<void> markSeen() async {
    final fresh = [for (final n in news) if (n.unseen) n.message];
    if (fresh.isEmpty) return;
    for (final m in fresh) {
      await NudgeService.I.markRead(m);
    }
    await _sync();
  }

  @visibleForTesting
  void resetForTesting() {
    clock = DateTime.now;
    _feed = null;
    _read = const {};
    _arrived = const {};
    _fetched = _arriving = false;
    _loading = null;
  }
}
