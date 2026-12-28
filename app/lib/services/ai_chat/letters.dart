part of 'chat_controller.dart';

/// Строка переписки в чате «L×Box».
sealed class LetterLine {
  /// Когда она появилась на этом телефоне: по этому порядку стоят рядом
  /// новости.
  DateTime get got;
  Map<String, Object?> _json();
}

/// Письмо человека.
final class MyLetter extends LetterLine {
  MyLetter._(this.id, this.text, this.got, {this.sent = false, this.note = ''});

  /// Придуман здесь: повтор с ним же второго письма не создаёт.
  final String id;

  /// Набранное; сервер переписал — то, что отправлено, а набранного уже нет.
  String text;
  @override
  final DateTime got;
  bool sent;

  /// Слова сервера о переписанном письме.
  String note;

  /// Почему сервер не принял, его словами.
  String error = '';

  /// Такое не примет никогда: следующие его не ждут.
  bool _refused = false;

  @override
  Map<String, Object?> _json() => {
        't': 'user', 'id': id, 'text': text, 'at': got.millisecondsSinceEpoch,
        if (sent) 'sent': true,
        if (note.isNotEmpty) 'note': note,
      };
}

/// Ответ человека из L×Box.
final class TeamLetter extends LetterLine {
  TeamLetter._(this.raw, this.got, {this.unseen = false});
  final Map<String, dynamic> raw;
  @override
  final DateTime got;

  static final _labels = AiSecretLabels();
  late final entry = AiMessageEntry(raw, _labels);
  String get id => '${raw['id']}';

  /// Написано в разговор с помощником, которого на телефоне уже нет: начало
  /// его первого вопроса и когда он начат.
  bool get elsewhere => raw.containsKey('about');
  String get about => '${raw['about'] ?? ''}';
  DateTime? get started => AiTalk._time(raw['started']);

  /// На экране ещё не было.
  bool unseen;

  @override
  Map<String, Object?> _json() => {
        't': 'message', ...raw, 'got': got.millisecondsSinceEpoch,
        if (unseen) 'unseen': true,
      };
}

/// Запись более новой сборки: на экране её нет, в файле цела.
final class UnknownLetter extends LetterLine {
  UnknownLetter._(this.raw, this.got);
  final Map<String, dynamic> raw;
  @override
  final DateTime got;
  @override
  Map<String, Object?> _json() => raw;
}

/// Почему писать нельзя: связь выключена у всех или заглушено это устройство.
/// Новые ответы приходят и тогда.
enum LettersClosed { off, muted }

/// Письма в чат «L×Box»: отвечает человек. От AI-чата не зависят, общие у них
/// ключ устройства и опрос.
///
/// До согласия к серверу не обращаются. Согласие держится, пока включена
/// статистика. Пишется ли, решает сервер ([closed]).
class AiLetters {
  AiLetters._(this._all);

  final AiChatController _all;

  static const kLongest = 2000;
  static const _directFor = Duration(seconds: 15);
  static const _relayFor = Duration(seconds: 25);
  static const _askFor = Duration(seconds: 5);
  static const _checkEvery = Duration(minutes: 10);

  final List<LetterLine> lines = [];

  /// Недописанное письмо.
  String draft = '';

  bool _agreed = false;

  /// Этим ключом писали: его не стирать, об ответах спрашивать.
  bool _wrote = false;

  /// Сервер ждёт ответа или разговор ещё свежий: опрос частый.
  bool _open = false;
  LettersClosed? _closed;
  DateTime? _checked;
  MyLetter? _sending;
  Map<String, Object?> _extra = const {};

  /// Растёт с каждым письмом и отказом: ответ на прежний запрос состояние не
  /// меняет.
  int _turn = 0;

  bool get agreed => _agreed;
  LettersClosed? get closed => _closed;
  bool get unseen => lines.any((l) => l is TeamLetter && l.unseen);
  bool get _asks => _agreed && _wrote;

  bool isSending(MyLetter l) => _sending != null && !l.sent && !l._refused;

  // ─── на диске ───

  static const _known = {
    'head', 'agreed', 'wrote', 'open', 'closed', 'checked', 'draft', 'entries',
  };

  Future<void> _read(AiChatStore store) async {
    final j = await store.readLetters();
    if (j == null) return;
    _agreed = j['agreed'] == true;
    _wrote = j['wrote'] == true;
    _open = j['open'] == true;
    _closed = LettersClosed.values.asNameMap()[j['closed']];
    _checked = AiTalk._time(j['checked']);
    draft = switch (j['draft']) { final String s => s, _ => '' };
    _extra = aiUnknownFields(j, _known);
    if (j['entries'] case final List l) {
      for (final e in l.whereType<Map<String, dynamic>>()) {
        final got = AiTalk._time(e['got'] ?? e['at']) ?? _all.now();
        lines.add(switch (e) {
          {'t': 'user', 'id': final String id, 'text': final String text} =>
            MyLetter._(id, text, got,
                sent: e['sent'] == true, note: '${e['note'] ?? ''}'),
          {'t': 'message', 'id': String(), 'text': String()} =>
            TeamLetter._(
                {...e}..remove('got')..remove('t')..remove('unseen'), got,
                unseen: e['unseen'] == true),
          _ => UnknownLetter._(e, got),
        });
      }
    }
  }

  void _keep() {
    _write();
    _all._changed();
  }

  void _write() {
    final json = jsonEncode({
      'head': {
        'kind': 'author',
        'last': lines.lastOrNull?.got.millisecondsSinceEpoch ?? 0,
        if (unseen) 'unseen': true,
        'state': _open ? 'open' : 'finished',
      },
      'agreed': _agreed,
      if (_wrote) 'wrote': true,
      if (_open) 'open': true,
      'closed': ?_closed?.name,
      'checked': ?_checked?.millisecondsSinceEpoch,
      if (draft.isNotEmpty) 'draft': draft,
      'entries': [for (final l in lines) l._json()],
      ..._extra,
    });
    _all._onDisk('letters not saved', (s) => s.writeLetters(json));
  }

  /// Ушли с экрана или из приложения.
  void keepDraft() {
    if (_all._loaded && (draft.isNotEmpty || lines.isNotEmpty || _agreed)) {
      _write(); // зовётся и из dispose экрана: там перерисовки нет
    }
  }

  void markSeen() {
    if (!unseen) return;
    for (final l in lines) {
      if (l is TeamLetter) l.unseen = false;
    }
    _keep();
  }

  // ─── можно ли писать ───

  /// Чат открыли. Без согласия — ни одного запроса: читают новости.
  Future<void> opened() async {
    await _all.load();
    if (!_agreed) {
      // Прошлый отказ мог устареть, а спросить нельзя: снова «Написать».
      if (_closed != null) {
        _closed = null;
        _all._changed();
      }
      return;
    }
    final last = _checked;
    if (last != null &&
        _all.now().difference(last).abs() < _checkEvery) {
      return;
    }
    await _check(_all._device.token, const Duration(seconds: 15));
  }

  /// Нажали «Написать»: `true` — можно спрашивать согласие.
  Future<bool> mayWrite() async {
    await _check(null, _askFor);
    return _closed == null;
  }

  Future<void> _check(String? token, Duration atMost) async {
    final turn = _turn;
    final r = await _all._client
        .letters(_all._address, token, {'v': kAiChatProtocol, 'check': true},
            direct: atMost, relay: atMost)
        .timeout(atMost, onTimeout: () => null);
    if (_all._disposed || turn != _turn) return;
    if (r != null && r.errorCode == null) _checked = _all.now();
    // Нет ответа — писать можно: отказ придёт на письмо.
    _hearClosed(r?.body ?? const {'accepts': true}, answered: true);
    _keep();
  }

  void _hearClosed(Map<String, dynamic> j, {bool answered = false}) {
    if (j['accepts'] == false) {
      _closed =
          j['why'] == 'muted' ? LettersClosed.muted : LettersClosed.off;
    } else if (answered || j['accepts'] == true) {
      _closed = null;
    }
  }

  // ─── согласие ───

  /// Человек согласился: статистика включается, поле открыто.
  Future<void> agree() async {
    await _all._statisticsOn();
    _agreed = true;
    _keep();
  }

  /// Статистику выключают: сервер отвязывает устройство, ответы больше не
  /// придут. Переписка и недописанное остаются. `false` — нет связи, ничего не
  /// изменилось.
  Future<bool> forget() async {
    await _all.load();
    final token = _all._device.token;
    if (_wrote && token != null) {
      final r = await _all._client.letters(
          _all._address, token, {'v': kAiChatProtocol, 'forget': true});
      final e = r?.errorCode;
      if (r == null ||
          e != null && e != 'code_required' && e != 'code_revoked') {
        return false;
      }
    }
    _turn++;
    _agreed = _wrote = _open = false;
    _closed = null;
    _checked = null;
    _keep();
    // Ключ мог остаться и от отозванного чата: спрашивать больше нечем.
    if (!_all.active) await _all._save(_all._device.withoutToken());
    return true;
  }

  // ─── отправка ───

  Future<void> send(String raw) async {
    final text = raw.trim();
    if (text.isEmpty || !_agreed || _closed != null) return;
    lines.add(MyLetter._('a_${AiTalk._random(24)}', text, _all.now()));
    draft = '';
    await retry();
  }

  /// Письма уходят по одному, в порядке написания.
  Future<void> retry() async {
    if (!_agreed || _closed != null) return;
    if (_sending != null) return _keep();
    for (final l in lines.whereType<MyLetter>()) {
      l._refused = false;
    }
    while (_agreed && _closed == null && !_all._disposed) {
      final l = lines
          .whereType<MyLetter>()
          .firstWhereOrNull((l) => !l.sent && !l._refused);
      if (l == null) break;
      _sending = l..error = '';
      _turn++;
      _wrote = _open = true;
      _keep(); // письмо на диске раньше, чем в сети
      if (!await _deliver(l)) break;
    }
    _sending = null;
    if (!_all._disposed) _keep();
  }

  /// `false` — следующие подождут.
  Future<bool> _deliver(MyLetter l) async {
    final AiChatReply? r;
    try {
      if (_all._device.token == null) {
        await _all
            ._save(_all._device.copyWith(token: AiChatStore.newToken()));
      }
      r = await _all._client.letters(_all._address, _all._device.token, {
        'v': kAiChatProtocol, 'id': l.id, 'text': l.text, 'app': _all._app,
        ...await _all.letterDetails(),
      }, direct: _directFor, relay: _relayFor);
    } catch (e) {
      AppLog.I.warning('[ai-chat] a letter is not sent: ${e.runtimeType}');
      return false;
    }
    if (r == null) return false;
    switch (r.errorCode) {
      case null:
        l.sent = true;
        if (r.body case {'rewritten': true, 'text': final String text}) {
          l
            ..text = text
            ..note = '${r.body['note'] ?? ''}';
        }
        _all._poll.reset();
        return true;
      case 'author_blocked':
        _closed = LettersClosed.muted;
      case 'feedback_off':
        _closed = LettersClosed.off;
      case 'bad_request':
        l
          ..error = r.errorMessage
          .._refused = true;
        return true;
      default:
        l.error = r.errorMessage;
    }
    return false;
  }

  // ─── ответы ───

  /// Сообщения команды [fresh] в разговор [d], которого на телефоне уже нет:
  /// показать здесь, сказав, о каком они. Согласия писать для этого не нужно.
  bool _hearElsewhere(Map<String, dynamic> d, List<Map<String, dynamic>> fresh) {
    for (final m in fresh) {
      _add({...m, 'about': '${d['about'] ?? ''}', 'started': ?d['started']});
    }
    if (fresh.isEmpty) return false;
    _keep();
    return true;
  }

  void _add(Map<String, dynamic> m) {
    final now = _all.now();
    int? millis(Object? s) => s is num ? (s * 1000).toInt() : null;
    lines.add(TeamLetter._({
      ...m,
      'at': millis(m['at']) ?? now.millisecondsSinceEpoch,
      if (m['started'] != null) 'started': millis(m['started']),
    }, now, unseen: true));
  }

  /// Поле `author` опроса; `true` — пришло новое. Его нет — сервер переписку
  /// уже стёр, ждать нечего.
  bool _hear(Object? j, {required int turn}) {
    if (!_asks) return false;
    if (j is! Map<String, dynamic>) {
      if (turn == _turn) {
        final was = _open;
        _open = false;
        if (was) _keep();
      }
      return false;
    }
    final had = {
      for (final l in lines)
        if (l is TeamLetter) l.id,
    };
    var news = false;
    if (j['messages'] case final List l) {
      for (final m in l.whereType<Map<String, dynamic>>()) {
        if (m['id'] is! String || m['text'] is! String || !had.add(m['id'])) {
          continue;
        }
        _add(m);
        news = true;
      }
    }
    final was = (_open, _closed);
    if (turn == _turn) {
      _open = j['open'] == true;
      _hearClosed(j);
      if (j['accepts'] is bool) _checked = _all.now();
    }
    if (news || was != (_open, _closed)) _keep();
    return news;
  }
}
