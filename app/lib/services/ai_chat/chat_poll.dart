part of 'chat_controller.dart';

/// Опрос сервера: нет ли нового для этого устройства. Один на приложение,
/// только пока оно на экране. Модель не зовёт, в лимиты не идёт, номеров
/// разговоров не называет.
///
/// Есть чего ждать (незаконченный разговор, ответ на письмо) — часто, по
/// `next_s`. Нечего — при запуске приложения, но не чаще раза в [_least], и
/// через `rest_s`. Не дошло — ещё один раз после подключения к VPN.
///
/// Сроки — по часам и лежат в state.json: их не сбивает ни перезапуск, ни сон
/// телефона. Ошибка и обрыв — молча, до следующего срока.
class _Poll {
  _Poll(this._all, this._random);

  final AiChatController _all;
  final Random _random;

  /// До первого ответа сервера.
  static const _waits = [600, 1800, 7200];
  static const _spread = 900;
  static const _rest = 86400;
  static const _least = Duration(hours: 2);

  Timer? _timer;
  bool _shown = false;
  bool _going = false;

  /// Просили ещё раз, пока шёл прошлый.
  bool _again = false;

  /// Приложение запущено, а об этом ещё не спросили.
  bool _launch = false;

  /// Последняя попытка без ответа; часы от неё — для сна, а не для [_least].
  DateTime? _tried;

  /// Не дошло, повтора ещё не было.
  bool _failed = false;
  Timer? _afterVpn;
  bool _retryOnShow = false;
  bool _vpn = false;

  AiPollTimes get _times => _all._device.poll ?? const AiPollTimes();
  List<int> get _next => _times.waits.isEmpty ? _waits : _times.waits;
  Duration get _restFor => Duration(seconds: _times.rest ?? _rest);

  /// Устройство сервер может знать: чатом пользовались или писали в «L×Box».
  bool get _may =>
      _all._loaded &&
      !_all._disposed &&
      _all._device.token != null &&
      (_all.active || _all._device.used || _all.letters._asks);

  /// Прочитано с диска.
  void launched() {
    _launch = _may;
    arm();
  }

  /// Приложение на экране или нет.
  void appShown(bool shown) {
    _shown = shown;
    if (shown && _retryOnShow) return _retry();
    arm();
  }

  void stop() {
    _shown = false;
    _timer?.cancel();
    _afterVpn?.cancel();
  }

  void vpnConnected() {
    _vpn = true;
    _afterVpn?.cancel();
    if (_may) _afterVpn = Timer(_all.pollAfterVpn, _retry);
  }

  void vpnStopped() {
    _vpn = false;
    _afterVpn?.cancel();
    _retryOnShow = false;
  }

  void _retry() {
    _retryOnShow = _failed && !_shown;
    if (!_failed || !_shown) return;
    _failed = false;
    unawaited(now(retry: true));
  }

  /// Есть чего ждать: открытый разговор, неотправленное закрытие или ответ на
  /// письмо.
  bool get _often =>
      _all._talks.any((t) => t._finishSeq != null && t._pollable) ||
      !_times.quiet &&
          (_all.letters._asks && _all.letters._open ||
              _all._talks.any((t) => t._open));

  /// Взвести на срок; прошёл — спросить сразу.
  void arm() {
    _timer?.cancel();
    if (!_shown || !_may || _going) return; // после ответа взведёт [now]
    final at = _all.now();
    final (due, most) = _due(at);
    final wait = due.difference(at);
    if (wait <= Duration.zero) return unawaited(now());
    // Часы перевели назад: дольше самого длинного срока не ждать.
    _timer = Timer(wait > most ? most : wait, () => unawaited(now()));
  }

  (DateTime, Duration) _due(DateTime at) {
    if (_often) {
      return (
        _times.next ?? at,
        Duration(seconds: _next.reduce(max) + (_times.spread ?? _spread)),
      );
    }
    final asked = _times.asked;
    if (_launch) return (asked?.add(_least) ?? at, _least);
    final last = _tried == null || (asked?.isAfter(_tried!) ?? false)
        ? asked
        : _tried;
    return ((last ?? at).add(_restFor), _restFor);
  }

  /// Новое сообщение, слова человека или ответ помощника: снова с первого
  /// срока.
  void reset() => _wait(0);

  void _wait(int step) {
    final all = _next;
    final i = step.clamp(0, all.length - 1);
    final spread = i == all.length - 1 ? _times.spread ?? _spread : 0;
    final s = all[i] + (spread > 0 ? _random.nextInt(spread + 1) : 0);
    _keep(_times.at(_all.now().add(Duration(seconds: s)), i + 1));
    arm();
  }

  void _keep(AiPollTimes t) => unawaited(
      _all._save(_all._device.copyWith(poll: t)).catchError((Object _) {}));

  /// Спросить сейчас. [retry] — та самая попытка после подключения к VPN.
  Future<void> now({bool retry = false}) async {
    _timer?.cancel();
    if (!_may) return;
    final token = _all._device.token!;
    if (_going) {
      _again = true;
      return;
    }
    _going = true;
    _launch = false;
    _tried = _all.now();
    var news = false;
    final step = _times.next == null ? 0 : _times.step;
    try {
      // Что изменится на телефоне, пока идёт запрос, главнее ответа на него.
      final was = {for (final t in _all._talks) t: t._stateTurn};
      final letters = _all.letters._turn;
      final closing = _all._device.closing.take(50).toList();
      final finish = [
        for (final t in _all._talks)
          if (t._finishSeq != null && t._pollable) t,
      ].take(50 - closing.length).toList();
      final r = await _all._client.poll(_all._address, token, [
        for (final t in finish)
          {'conversation': t._conversation, 'seq': t._finishSeq},
        ...closing,
      ]);
      // Чат выключили или включили заново: ответ уже не о нём.
      if (_all._disposed || _all._device.token != token) return;
      if (r == null) {
        _failed = !retry;
        // VPN уже подключён: подключения, после которого повторить, не будет.
        if (_failed && _vpn && !_often && !(_afterVpn?.isActive ?? false)) {
          _afterVpn = Timer(_all.pollAfterVpn, _retry);
        }
        return;
      }
      _failed = false;
      if (r.errorCode == 'code_revoked' && _all.active) {
        await _all._revoked(r);
        return;
      }
      // Сервер об этом ключе ничего не помнит: на телефоне всё остаётся.
      final nothing = r.errorCode == 'code_required';
      if (r.errorCode != null && !nothing) return;
      _all._device = _all._device.copyWith(
          poll: _numbers(r.body).copyWith(asked: _all.now()),
          closing: [
            for (final c in _all._device.closing)
              if (!closing.contains(c)) c,
          ]);
      for (final t in finish) {
        if (t._stateTurn == was[t]) t._finishSeq = null;
      }
      final dialogs = [
        if (r.body['dialogs'] case final List l)
          ...l.whereType<Map<String, dynamic>>(),
      ];
      for (final d in dialogs) {
        if (await _hear(d, was)) news = true;
      }
      if (_all.letters._hear(r.body['author'], turn: letters)) news = true;
      // Человек мог написать, пока шёл запрос.
      if (dialogs.isEmpty &&
          !_all.letters._open &&
          _all._talks.every((t) => t._stateTurn == (was[t] ?? -1))) {
        _all._device =
            _all._device.copyWith(poll: _times.copyWith(quiet: true));
      }
      for (final t in finish) {
        t._keepAsleep();
      }
    } catch (e) {
      AppLog.I.warning('[ai-chat] poll: ${e.runtimeType}');
    } finally {
      _going = false;
      if (!_all._disposed) {
        if (_may && _often) {
          _wait(news ? 0 : step);
        } else {
          if (_may) _keep(_times);
          arm();
        }
      }
      if (_again) {
        _again = false;
        unawaited(now());
      }
    }
  }

  /// Числа из ответа; чего в нём нет, остаётся прежним.
  AiPollTimes _numbers(Map<String, dynamic> j) {
    final waits = [
      if (j['next_s'] case final List l)
        for (final x in l)
          if (x is num && x > 0) max(60, x.toInt()),
    ];
    int? number(String k, int least) => switch (j[k]) {
          final num n when n >= least => n.toInt(),
          _ => null,
        };
    return _times.copyWith(
        waits: waits.isEmpty ? null : waits,
        spread: waits.isEmpty ? null : number('spread_s', 0),
        rest: max(_least.inSeconds, number('rest_s', 1) ?? _rest),
        quiet: false);
  }

  /// Разговор [d] из ответа; `true` — в нём было новое.
  Future<bool> _hear(Map<String, dynamic> d, Map<AiTalk, int> was) async {
    final t = _all._talks.firstWhereOrNull(
        (t) => t._conversation == d['conversation'] && t.listed && !t._broken);
    final shown = _all._device.shown ?? const <String, int>{};
    final fresh = [
      if (d['messages'] case final List l)
        for (final m in l.whereType<Map<String, dynamic>>())
          if (m['id'] is String &&
              m['text'] is String &&
              !shown.containsKey(m['id']))
            m,
    ];
    final news = t == null
        ? _all.letters._hearElsewhere(d, fresh)
        : await t._hear(d, fresh, sameTurn: t._stateTurn == was[t]);
    _all._markShown([for (final m in fresh) m['id'] as String]);
    return news;
  }
}

/// Состояние разговора «открыт или закончен» и сообщения из опроса.
extension _TalkPoll on AiTalk {
  /// Сервер о нём ещё помнит.
  bool get _pollable =>
      listed && !_deleted && (_asleep || _asked) && readOnly == null;

  bool get _open => _pollable && !finished;

  /// Слова человека открывают разговор, закрытие, которое не ушло, —
  /// выбросить.
  void _reopen() {
    finished = false;
    _by = '';
    _finishSeq = null;
    _stateTurn++;
  }

  void _close(String by) {
    finished = true;
    _by = by;
    _stateTurn++;
  }

  /// Спящий разговор на диск не пишется: сначала прочитать.
  void _keepAsleep() {
    if (_asleep) {
      unawaited(_wake().then((_) => _keep()));
    } else {
      _keep();
    }
  }

  /// Разговор [d] из ответа сервера, [messages] в нём ещё не показаны; `true` —
  /// пришло новое. [sameTurn] — на телефоне состояние с начала запроса не
  /// меняли. Разговор только для чтения показывает сообщения и таким остаётся.
  Future<bool> _hear(
      Map<String, dynamic> d, List<Map<String, dynamic>> messages,
      {required bool sameTurn}) async {
    final now = switch (d['state']) {
      'finished' => true,
      'open' => false,
      _ => finished,
    };
    // Слова, которые ещё не дошли до сервера, — разговор открыт.
    final change =
        sameTurn && _pollable && now != finished && !(now && _waitsAnswer);
    final squeezed = switch (d['compressed_at']) { final num s => s.toInt(), _ => 0 };
    if (messages.isEmpty && !change && squeezed == 0) return false;
    await _wake();
    if (_dead || _broken) return false;
    if (change) {
      now ? _close('${d['by'] ?? ''}') : _reopen();
    }
    // Разговор записан, а номера в общий список не успели.
    final had = {
      for (final e in entries)
        if (e is AiMessageEntry) e.raw['id'],
    };
    final fresh = [
      for (final m in messages)
        if (had.add(m['id'])) m,
    ];
    for (final m in fresh) {
      entries.add(AiMessageEntry({'t': 'message', ...m, 'at': _millis(m['at'])}, _labels));
    }
    final compressed = squeezed > _compressedAt;
    if (compressed) {
      _compressedAt = squeezed;
      _sayCompressed(AiCompressOutcome.done);
    }
    if (fresh.isNotEmpty) {
      if (readOnly != AiReadOnly.old) _last = this.now();
      _unseen = true;
    }
    if (change || compressed || fresh.isNotEmpty) {
      _keep();
      notifyListeners();
    }
    return fresh.isNotEmpty;
  }

  int _millis(Object? seconds) =>
      seconds is num ? (seconds * 1000).toInt() : now().millisecondsSinceEpoch;
}
