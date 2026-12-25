part of 'chat_controller.dart';

/// Опрос сервера: нет ли нового в незаконченных разговорах и ответов на письма
/// в «L×Box». Один на приложение, только пока оно на экране. Модель не зовёт, в лимиты не идёт.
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

  Timer? _timer;
  bool _shown = false;
  bool _going = false;

  /// Просили ещё раз, пока шёл прошлый.
  bool _again = false;

  /// Приложение только что открыли, а на письма могли ответить и спустя недели:
  /// писавшее устройство спрашивает один раз и без открытых разговоров.
  bool _hello = false;
  DateTime? _asked;
  static const _helloEvery = Duration(hours: 2);

  bool get _greets {
    final at = _asked;
    return _all.letters._asks &&
        (at == null || _all.now().difference(at).abs() >= _helloEvery);
  }

  AiPollTimes get _times => _all._device.poll ?? const AiPollTimes();
  List<int> get _next => _times.waits.isEmpty ? _waits : _times.waits;

  /// Приложение на экране или нет.
  void appShown(bool shown) {
    _hello = shown && !_shown;
    _shown = shown;
    arm();
  }

  void stop() {
    _shown = false;
    _timer?.cancel();
  }

  /// Есть о чём спросить: открытый разговор, неотправленное закрытие или ответ
  /// на письмо.
  bool get _wanted =>
      _all.letters._asks && _all.letters._open ||
      _all.active &&
      _all._talks.any((t) => t._finishSeq != null && t._pollable || t._open);

  /// Взвести на срок; прошёл — спросить сразу.
  void arm() {
    _timer?.cancel();
    if (!_shown || !_all._loaded || _all._disposed) return;
    final hello = _hello;
    _hello = false;
    if (hello && _greets) return unawaited(now(hello: true));
    if (!_wanted) return;
    final at = _times.next;
    if (at == null) return unawaited(now());
    // Часы перевели назад: дольше самого длинного срока не ждать.
    final most = Duration(seconds: _next.reduce(max) + (_times.spread ?? _spread));
    final wait = at.difference(_all.now());
    if (wait <= Duration.zero) return unawaited(now());
    _timer = Timer(wait > most ? most : wait, () => unawaited(now()));
  }

  /// Новое сообщение, слова человека или ответ помощника: снова с первого
  /// срока.
  void reset() => _wait(0);

  void _wait(int step) {
    final all = _next;
    final i = step.clamp(0, all.length - 1);
    final spread = i == all.length - 1 ? _times.spread ?? _spread : 0;
    final s = all[i] + (spread > 0 ? _random.nextInt(spread + 1) : 0);
    unawaited(_all
        ._save(_all._device.copyWith(
            poll: _times.at(_all.now().add(Duration(seconds: s)), i + 1)))
        .catchError((Object _) {}));
    arm();
  }

  /// Спросить сейчас.
  Future<void> now({bool hello = false}) async {
    _timer?.cancel();
    final token = _all._device.token;
    if (!_all._loaded || token == null || !_wanted && !hello) return;
    if (_going) {
      _again = true;
      return;
    }
    _going = true;
    var news = false;
    final step = _times.next == null ? 0 : _times.step;
    // Спросили раньше срока: сам срок прежний.
    final due = !(_times.next?.isAfter(_all.now()) ?? false);
    _asked = _all.now();
    final account = _all.active ? _all._device.account : null;
    final letters = _all.letters._turn;
    try {
      // Что изменится на телефоне, пока идёт запрос, главнее ответа на него.
      final was = {for (final t in _all._talks) t: t._stateTurn};
      final finish = [
        for (final t in _all._talks)
          if (_all.active && t._finishSeq != null && t._pollable) t,
      ].take(50).toList();
      final r = await _all._client.poll(_all._address, token, [
        for (final t in finish)
          {'conversation': t._conversation, 'seq': t._finishSeq},
      ]);
      // Чат выключили или включили заново: ответ уже не о нём.
      if (_all._disposed || _all._device.token != token) return;
      final code = r?.errorCode;
      if (r != null && (code == 'code_revoked' || code == 'code_required')) {
        _all.letters._hear(null, turn: letters);
        if (_all.active && _all._device.account == account) {
          await _all._revoked(r);
        }
        return;
      }
      if (r != null && code == null) {
        // Доступа к AI-чату нет, а письма есть: в ответе `chat` с кодом, и
        // разговоры он не меняет.
        final talks = _all.active && _all._device.account == account;
        for (final t in finish) {
          if (talks && t._stateTurn == was[t]) t._finishSeq = null;
        }
        news = await _apply(r.body, talks ? was : null);
        if (_all.letters._hear(r.body['author'], turn: letters)) news = true;
        for (final t in finish) {
          t._keepAsleep();
        }
      }
    } catch (e) {
      AppLog.I.warning('[ai-chat] poll: ${e.runtimeType}');
    } finally {
      _going = false;
      if (!_all._disposed) news || due ? _wait(news ? 0 : step) : arm();
      if (_again) {
        _again = false;
        unawaited(now());
      }
    }
  }

  /// Ответ `/v1/poll`; `true` — в нём было новое.
  Future<bool> _apply(Map<String, dynamic> j, Map<AiTalk, int>? was) async {
    if (j['next_s'] case final List l) {
      final waits = [
        for (final x in l)
          if (x is num && x > 0) max(60, x.toInt()),
      ];
      final spread = j['spread_s'];
      if (waits.isNotEmpty) {
        _all._device = _all._device.copyWith(
            poll: AiPollTimes(
                next: _times.next,
                step: _times.step,
                waits: waits,
                spread: spread is num && spread >= 0
                    ? spread.toInt()
                    : _times.spread));
      }
    }
    var news = false;
    if (j['dialogs'] case final List dialogs when was != null) {
      for (final d in dialogs.whereType<Map<String, dynamic>>()) {
        final t = _all._talks.firstWhereOrNull(
            (t) => t._conversation == d['conversation'] && t._pollable);
        if (t == null) continue; // удалён с телефона
        if (await t._hear(d, sameTurn: t._stateTurn == was[t])) news = true;
      }
    }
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

  /// Разговор [d] из ответа сервера; `true` — пришло новое. [sameTurn] — на
  /// телефоне состояние с начала запроса не меняли.
  Future<bool> _hear(Map<String, dynamic> d, {required bool sameTurn}) async {
    final messages = [
      if (d['messages'] case final List l)
        for (final m in l.whereType<Map<String, dynamic>>())
          if (m['id'] is String && m['text'] is String) m,
    ];
    final now = switch (d['state']) {
      'finished' => true,
      'open' => false,
      _ => finished,
    };
    // Слова, которые ещё не дошли до сервера, — разговор открыт.
    final change = sameTurn && now != finished && !(now && _waitsAnswer);
    final squeezed = switch (d['compressed_at']) { final num s => s.toInt(), _ => 0 };
    if (messages.isEmpty && !change && squeezed == 0) return false;
    await _wake();
    if (_dead || _broken) return false;
    if (change) {
      now ? _close('${d['by'] ?? ''}') : _reopen();
    }
    final fresh = [
      for (final m in messages)
        if (_heard.add(m['id'] as String)) m,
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
      _last = this.now();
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
