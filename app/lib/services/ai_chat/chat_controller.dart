import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../app_log.dart';
import '../l10n/locale_controller.dart';
import '../nudges/nudge_nav.dart';
import '../usage_stats/usage_sender.dart';
import '../version_info.dart';
import 'api_call_class.dart';
import 'app_snapshot.dart';
import 'batch_runner.dart';
import 'chat_client.dart';
import 'chat_store.dart';
import 'data_kinds.dart';
import 'secret_labels.dart';
import 'secret_sources.dart';

/// Запись на экране чата.
sealed class AiChatEntry {}

final class AiUserEntry extends AiChatEntry {
  AiUserEntry(this.text);
  final String text;
}

final class AiAnswerEntry extends AiChatEntry {
  AiAnswerEntry(this.text, this.opens, this.seq, this.labels);

  /// Текст модели; метки ключей в нём экран заменяет именами из [labels].
  final String text;
  final List<({String label, NudgeLinkAction action})> opens;

  /// Номер шага — для жалобы на ответ.
  final int seq;
  final AiSecretLabels labels;
  bool reported = false;
}

enum AiCardState { waiting, running, done, cancelled }

/// Карточка данных.
final class AiDataEntry extends AiChatEntry {
  AiDataEntry(this.what, this.why, this.state);
  final Set<AiDataKind> what;
  final String why;
  AiCardState state;
}

/// Пачка вызовов: изменения — карточкой, чтения — служебными строками.
final class AiRunEntry extends AiChatEntry {
  AiRunEntry(this.id, this.calls, this.lost, this.labels, this.state)
      : results = List.filled(calls.length, null);

  final String id;
  final List<AiCall> calls;

  /// Что будет потеряно — словами модели; пусто — не сказала.
  final String lost;
  final AiSecretLabels labels;
  final List<AiCallResult?> results;
  AiCardState state;

  bool get changes => AiBatchRunner.needsCard(calls);
  bool get dangerous => AiBatchRunner.isDangerous(calls);

  /// Все вызовы — удаления: тогда так и написано на кнопке.
  bool get deletesOnly => calls.every((c) => c.method == 'DELETE');
  bool get deletes => calls.any((c) => c.method == 'DELETE');
}

enum AiNoticeKind {
  offline,
  upstream,
  hourLimit,
  dayLimit,
  codeLimit,
  revoked,

  /// Прочее: текст пришёл с сервера.
  message,
}

final class AiNoticeEntry extends AiChatEntry {
  AiNoticeEntry(this.kind, {this.message = '', this.retryAt, this.limit});
  final AiNoticeKind kind;
  final String message;
  final DateTime? retryAt;

  /// Сообщений в час.
  final int? limit;
}

typedef _Event = Map<String, Object?>;

/// Отправленный шаг без ответа: повтор уходит теми же байтами.
final class _Step {
  _Step(this.events, this.body);
  final List<_Event> events;
  String body;
  bool withHelp = false;

  bool get isStart => events.length == 1 && events.single['type'] == 'start';
  bool get carriesPhoneAnswer => events.any((e) => const {
        'results',
        'data',
        'run_cancelled',
        'continue',
      }.contains(e['type']));
  bool get isContinue =>
      events.length == 1 && events.single['type'] == 'continue';
}

/// AI-чат: активация, разговор, права бота. Живёт до смерти процесса —
/// пересоздание главного экрана (восстановление бэкапа, смена пространства)
/// разговор не рвёт.
class AiChatController extends ChangeNotifier {
  AiChatController({
    AiChatClient? client,
    Future<AiChatStore> Function()? store,
    Future<void> Function()? turnStatisticsOn,
    AiBatchRunner Function(AiSecretLabels, Future<void> Function())? runner,
    this.retryDelays = const [
      Duration(seconds: 2),
      Duration(seconds: 5),
      Duration(seconds: 10),
      Duration(seconds: 20),
    ],
  })  : _client = client ?? AiChatClient(),
        _store = store ?? AiChatStore.locate,
        _statisticsOn =
            turnStatisticsOn ?? (() => UsageSender.I.setShare(true)),
        _newRunner = runner ??
            ((labels, collect) =>
                AiBatchRunner(labels: labels, collectSecrets: collect));

  static final AiChatController I = AiChatController();

  final AiChatClient _client;
  final Future<AiChatStore> Function() _store;
  final Future<void> Function() _statisticsOn;
  final AiBatchRunner Function(AiSecretLabels, Future<void> Function())
      _newRunner;

  /// Изменение могло оборвать связь (перезапуск VPN): результаты шлются сами.
  final List<Duration> retryDelays;

  /// Предел ответов телефона в одном шаге: у сервера потолок всего запроса.
  static const _maxStepBytes = 1536 * 1024;

  AiChatDeviceState _device = const AiChatDeviceState();
  bool _loaded = false;
  bool _closed = false;
  bool _busy = false;
  bool _addressAsked = false;
  DateTime? _lockedUntil;
  Timer? _unlock;

  final List<AiChatEntry> entries = [];

  /// Недописанное сообщение: экран чата закрывали, не отправив.
  String draft = '';

  bool _unseen = false;

  /// Бот ответил или ждёт решения, а экрана чата человек с тех пор не видел.
  bool get unseen => _unseen;

  /// Экран чата на виду.
  void markSeen() {
    if (!_unseen) return;
    _unseen = false;
    notifyListeners();
  }

  bool get loaded => _loaded;
  bool get active => _device.active;
  AiPermissions get permissions => _device.permissions;
  int? get usedPct => _device.usedPct;
  AiLevel get level => _device.level;

  /// Код отозван, пока человек был в чате: переписка на экране остаётся.
  bool get closed => _closed;
  bool get busy => _busy;
  bool get locked => _lockedUntil?.isAfter(DateTime.now()) ?? false;
  /// Писать можно и пока сервер работает по частям: сообщение прервёт работу.
  bool get canWrite =>
      active && (!_busy || _status != null) && !locked && !_working;

  String? _status;

  /// Чем занят помощник прямо сейчас — строка сервера, не часть переписки.
  String? get status => _status;

  bool get _working => entries.any((e) =>
      e is AiDataEntry && e.state == AiCardState.running ||
      e is AiRunEntry && e.state == AiCardState.running);

  /// Идёт пачка изменений — разговор бросать нельзя.
  bool get applying => entries
      .any((e) => e is AiRunEntry && e.state == AiCardState.running);

  // ─── разговор ───

  late String _conversation;
  late AiSecretLabels _labels;
  late AiBatchRunner _runner;
  late AiAppSnapshot _snapshot;
  late Future<void> Function() _collect;
  Set<AiDataKind> _consent = {};
  int _seq = 1;
  int _epoch = 0;
  _Step? _step;
  final List<_Event> _next = [];

  /// Просьбы последнего ответа, до которых очередь ещё не дошла. Ответы на все
  /// уходят одним шагом.
  final List<Map<String, dynamic>> _asks = [];

  bool get _cardWaits => entries.any((e) =>
      (e is AiDataEntry && e.state == AiCardState.waiting) ||
      (e is AiRunEntry && e.state == AiCardState.waiting));

  void _begin() {
    final r = Random.secure();
    const abc = 'abcdefghijklmnopqrstuvwxyz0123456789';
    _conversation =
        'c_${[for (var i = 0; i < 24; i++) abc[r.nextInt(abc.length)]].join()}';
    _labels = AiSecretLabels()
      ..collect({'token': _device.token})
      ..collect({'token': _device.code});
    final collector = AiSecretCollector(_labels);
    _collect = collector.collect;
    _runner = _newRunner(_labels, _collect);
    _snapshot =
        AiAppSnapshot(labels: _labels, collectSecrets: _collect, runner: _runner);
    _consent = {};
    _seq = 1;
    _epoch++;
    _step = null;
    _next.clear();
    _asks.clear();
    _status = null;
    _client.preferDirect();
  }

  /// Прочитать состояние устройства; один раз за процесс — свежий адрес
  /// сервера с GitHub (запрос идёт по действию человека: он открыл чат).
  Future<void> open() async {
    if (!_loaded) {
      _device = await (await _store()).read();
      _loaded = true;
      _begin();
      notifyListeners();
    }
    if (_addressAsked) return;
    _addressAsked = true;
    unawaited(() async {
      final a = await _client.fetchAddress();
      if (a != null &&
          (a.server ?? _device.server, a.relay ?? _device.relay) !=
              (_device.server, _device.relay)) {
        await _save(_device.copyWith(server: a.server, relay: a.relay));
      }
    }());
  }

  Future<void> _save(AiChatDeviceState s) async {
    _device = s;
    await (await _store()).write(s);
  }

  AiChatAddress get _address => (
        server: _device.server ?? kAiChatServer,
        relay: _device.relay ?? kAiChatRelay,
      );

  Map<String, Object?> get _app => {
        'version':
            VersionInfo.I.version.replaceAll(RegExp(r'[^0-9A-Za-z.+_-]'), '-'),
        'platform': 'android',
        'locale': LocaleController.I.effectiveTag,
      };

  /// Постоянный номер этого телефона в чате: человек присылает его, и по нему
  /// находят его разговоры. Начало хеша токена — сам токен из него не
  /// получить. Меняется, когда чат выключили и включили снова.
  String? get supportId {
    final t = _device.token;
    if (t == null) return null;
    final h = sha256.convert(utf8.encode(t)).toString().toUpperCase();
    return 'LX-${h.substring(0, 4)}-${h.substring(4, 8)}';
  }

  /// Код доступа, введённый на этом телефоне.
  String? get accessCode => _device.code;

  /// Как код пишет сервер: группы по четыре знака через дефис.
  static String _formatted(String code) {
    final c = code.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
    return RegExp('.{1,4}').allMatches(c).map((m) => m[0]).join('-');
  }

  /// Активировать код. `null` — успех; иначе ответ с ошибкой, где
  /// `errorCode == null` — нет связи.
  Future<AiChatReply?> activate(String code) async {
    final token = _device.token ?? AiChatStore.newToken();
    // Токен — на диск до запроса: ответ мог потеряться, повтор идёт с ним же.
    if (_device.token == null) await _save(_device.copyWith(token: token));
    final r = await _client.activate(_address,
        code: code, token: token, app: _app);
    if (r == null) return const AiChatReply();
    if (r.errorCode != null) return r;
    await _save(_device.copyWith(
        active: true, code: _formatted(code), usedPct: r.usedPct ?? 0));
    await _statisticsOn();
    _closed = false;
    _unseen = false;
    entries.clear();
    _begin();
    notifyListeners();
    // Бот здоровается первым.
    _next.add({'type': 'start'});
    unawaited(_pump());
    return null;
  }

  /// Выключить чат: сервер стирает переписку и освобождает код. `false` —
  /// нет связи, ничего не изменилось.
  Future<bool> turnOff() async {
    final token = _device.token;
    if (token != null) {
      final r = await _client.deactivate(_address, token);
      if (r == null) return false;
      final e = r.errorCode;
      if (e != null && e != 'code_required' && e != 'code_revoked') return false;
    }
    await _save(AiChatDeviceState(
        permissions: _device.permissions,
        server: _device.server,
        relay: _device.relay,
        level: _device.level));
    entries.clear();
    _unlockNow();
    _unseen = false;
    draft = '';
    _closed = false;
    _begin();
    notifyListeners();
    return true;
  }

  /// После отзыва: убрать переписку и показать ввод кода.
  void enterAnotherCode() {
    _closed = false;
    _unseen = false;
    entries.clear();
    _begin();
    notifyListeners();
  }

  void newConversation() {
    if (applying) return;
    entries.clear();
    _begin();
    _busy = false;
    _unseen = false;
    notifyListeners();
  }

  Future<void> setPermissions(AiPermissions p) async {
    _device = _device.copyWith(permissions: p);
    notifyListeners();
    await _save(_device);
  }

  Future<void> setLevel(AiLevel l) async {
    _device = _device.copyWith(level: l);
    notifyListeners();
    await _save(_device);
  }

  // ─── действия человека ───

  Future<void> send(String raw) async {
    final text = raw.trim();
    if (text.isEmpty || !canWrite) return;
    for (final e in entries) {
      if (e is AiDataEntry && e.state == AiCardState.waiting) {
        e.state = AiCardState.cancelled;
      }
      if (e is AiRunEntry && e.state == AiCardState.waiting) {
        e.state = AiCardState.cancelled;
      }
    }
    // Неначатые просьбы снимаются: сервер сам закроет их перед сообщением.
    _asks.clear();
    entries.add(AiUserEntry(text));
    _next.add({'type': 'message', 'text': text});
    await _pump();
  }

  Future<void> retry() async {
    if (_busy || locked) return;
    await _pump();
  }

  Future<void> approveData(AiDataEntry e) async {
    if (e.state != AiCardState.waiting || _busy) return;
    _consent.addAll(e.what);
    await _sendData(e);
    await _pump();
  }

  Future<void> declineData(AiDataEntry e) async {
    if (e.state != AiCardState.waiting || _busy) return;
    e.state = AiCardState.cancelled;
    _next.add(_declined(e.what));
    await _pump();
  }

  Future<void> approveRun(AiRunEntry e) async {
    if (e.state != AiCardState.waiting || _busy) return;
    await _execute(e);
    await _pump();
  }

  Future<void> cancelRun(AiRunEntry e) async {
    if (e.state != AiCardState.waiting || _busy) return;
    e.state = AiCardState.cancelled;
    _next.add({'type': 'run_cancelled', 'run': e.id});
    await _pump();
  }

  /// Пожаловаться на ответ. `false` — не отправлено.
  Future<bool> report(AiAnswerEntry e) async {
    if (e.reported) return true;
    if (_busy || _step != null || !identical(e.labels, _labels)) return false;
    // Сообщение, которое сервер не принял, ждёт своего повтора: жалоба уходит
    // без него.
    final waiting = List.of(_next);
    _next
      ..clear()
      ..add({'type': 'report', 'seq': e.seq});
    final epoch = _epoch;
    final ok = await _pump(quiet: true);
    if (epoch == _epoch) {
      _next.removeWhere((x) => x['type'] == 'report');
      _next.insertAll(0, waiting);
    }
    if (ok) e.reported = true;
    notifyListeners();
    return ok;
  }

  // ─── обмен с сервером ───

  /// Слать, пока есть что: ответ модели сам порождает следующий шаг. `false`
  /// — остановились на ошибке.
  Future<bool> _pump({bool quiet = false}) async {
    if (_busy) return false;
    final before = entries.lastOrNull;
    final epoch = _epoch;
    bool current() => epoch == _epoch;
    _busy = true;
    entries.removeWhere((e) =>
        e is AiNoticeEntry &&
        e.kind != AiNoticeKind.message &&
        e.kind != AiNoticeKind.revoked);
    notifyListeners();
    try {
      while (current()) {
        // Жалоба (quiet) идёт мимо очереди просьб.
        if (_step == null && !quiet) {
          await _answerAsks(current);
          if (!current() || _cardWaits) break;
        }
        if (_step == null && _next.isEmpty) break;
        final step = _step ??= await _newStep();
        final reply = await _post(step, current);
        if (!current()) return false;
        final last = reply?.items.lastOrNull;
        _status = last?['type'] == 'status'
            ? '${last!['text'] ?? ''}'.trim()
            : null;
        final used = reply?.usedPct;
        if (used != null && used != _device.usedPct) {
          await _save(_device.copyWith(usedPct: used));
        }
        if (reply == null) {
          if (step.isStart) {
            _step = null; // приветствие не важно: человек просто пишет сам
            return false;
          }
          if (!quiet) entries.add(AiNoticeEntry(AiNoticeKind.offline));
          return false;
        }
        final error = reply.errorCode;
        if (error == 'need_help' && !step.withHelp) {
          step.withHelp = true;
          step.body = await _encode([await _help(), ...step.events]);
          continue;
        }
        if (error == 'bad_request' && step.isContinue) {
          _step = null; // работа на сервере уже закончена, продолжать нечего
          continue;
        }
        if (error != null && error != 'refused') {
          if (!await _onError(error, reply, step, quiet: quiet)) return false;
          // Новый разговор вместо забытого сервером: сообщение уходит снова.
          return await _restart(quiet: quiet);
        }
        final seq = _seq++;
        _step = null;
        // Разговор с сообщением человека — в список прошлых для следующих.
        if (step.events.any((e) => e['type'] == 'message') &&
            !_device.recent.contains(_conversation)) {
          await _save(_device.copyWith(
              recent: [_conversation, ..._device.recent]
                  .take(AiChatDeviceState.kRecent)
                  .toList()));
        }
        if (error == 'refused') {
          entries.add(AiNoticeEntry(AiNoticeKind.message,
              message: reply.errorMessage));
          continue;
        }
        await _onItems(reply.items, seq);
        if (_status != null) {
          _next.add({'type': 'continue'});
          notifyListeners();
        }
      }
      return current();
    } catch (e, st) {
      AppLog.I.error('[ai-chat] step failed: $e\n$st');
      if (current()) entries.add(AiNoticeEntry(AiNoticeKind.upstream));
      return false;
    } finally {
      if (current()) {
        _busy = false;
        _status = null;
        // Бот остановился: ответил, ждёт карточку или не смог.
        if (!quiet && !identical(entries.lastOrNull, before)) _unseen = true;
        notifyListeners();
      }
    }
  }

  Future<bool> _restart({required bool quiet}) {
    _busy = false;
    return _pump(quiet: quiet);
  }

  Future<_Step> _newStep() async {
    // Сообщение человека прерывает работу сервера: продолжать её незачем.
    if (_next.any((e) => e['type'] == 'message')) {
      _next.removeWhere((e) => e['type'] == 'continue');
    }
    final events = List.of(_next);
    _next.clear();
    return _Step(events, await _encode(events));
  }

  Future<String> _encode(List<_Event> events) async {
    await _collect();
    return jsonEncode({
      'v': kAiChatProtocol,
      'conversation': _conversation,
      'seq': _seq,
      'app': _app,
      'delimiter': _labels.delimiter,
      // Ответ может нести несколько просьб `request` и `run`.
      'several_asks': true,
      // Долгий шаг сервер отдаёт частями со строкой состояния.
      'progress_steps': true,
      // Подсказка модели, о чём её всё равно спросят; решает приложение.
      'level': _device.level.name,
      'recent': [
        for (final c in _device.recent)
          if (c != _conversation) c,
      ].take(5).toList(),
      'permissions': {
        'all': permissions.bypass,
        'logs': permissions.logs,
        'config': permissions.config,
        'change': permissions.change,
        'api': permissions.api,
      },
      'events': [
        for (final e in events)
          e['type'] == 'message'
              ? {
                  ...e,
                  'text': _labels.maskText('${e['text']}', message: true),
                }
              : e,
      ],
    });
  }

  Future<AiChatReply?> _post(_Step step, bool Function() current) async {
    for (var i = 0;; i++) {
      final r = await _client.chat(_address, _device.token ?? '', step.body);
      if (r != null ||
          !step.carriesPhoneAnswer ||
          i >= retryDelays.length ||
          !current()) {
        return r;
      }
      await Future<void>.delayed(retryDelays[i]);
      if (!current()) return null;
    }
  }

  /// Справка API этой сборки — сервер её ещё не знает.
  Future<_Event> _help() async {
    final help = await _runner.read('/help?format=json');
    return {
      'type': 'help',
      'routes': [
        if (help is Map)
          for (final Map<String, dynamic> e
              in (help['endpoints'] as List).cast<Map<String, dynamic>>())
            for (final m in '${e['method']}'.split('|'))
              {
                ...e,
                'method': m,
                'class':
                    classifyAiCall(m, '${e['path']}'.split('?').first).name,
              }..remove('auth'),
      ],
      'screens': kNudgeRouteScreens.toList(),
    };
  }

  /// `true` — начат новый разговор и есть что отправить снова.
  Future<bool> _onError(
    String code,
    AiChatReply reply,
    _Step step, {
    required bool quiet,
  }) async {
    void notice(AiNoticeKind k) => entries.add(AiNoticeEntry(k,
        message: reply.errorMessage,
        retryAt: reply.retryAt,
        limit: switch (reply.error['limit']) { final int n => n, _ => null }));

    /// Сервер шаг не принял: его события уйдут вместе со следующим
    /// сообщением под тем же номером.
    void keep() {
      _next.insertAll(0, step.events);
      _step = null;
    }

    switch (code) {
      case 'code_revoked' || 'code_required':
        await _save(AiChatDeviceState(
            permissions: _device.permissions,
        server: _device.server,
        relay: _device.relay,
        level: _device.level));
        _closed = true;
        entries.add(AiNoticeEntry(
            code == 'code_revoked'
                ? AiNoticeKind.revoked
                : AiNoticeKind.message,
            message: reply.errorMessage));
      case 'rate_limited':
        keep();
        notice(AiNoticeKind.hourLimit);
        _lockUntil(reply.retryAt);
      case 'budget_exhausted':
        keep();
        notice(AiNoticeKind.dayLimit);
        _lockUntil(reply.retryAt);
      case 'code_limit':
        keep();
        notice(AiNoticeKind.codeLimit);
      case 'upstream':
        if (step.isStart) {
          _step = null;
        } else {
          keep();
          if (!quiet) notice(AiNoticeKind.upstream);
        }
      case 'unknown_conversation' || 'bad_request':
        final again = [
          for (final e in [...step.events, ..._next])
            if (e['type'] == 'message') e,
        ];
        final first = _seq == 1;
        _begin();
        notice(AiNoticeKind.message);
        // Первый же шаг отвергнут — повтор дал бы то же самое.
        if (first || code == 'bad_request' || again.isEmpty) {
          _busy = false;
          notifyListeners();
          return false;
        }
        _next.addAll(again);
        return true;
      default:
        // too_large, unsupported_version и незнакомые.
        _step = null;
        notice(AiNoticeKind.message);
    }
    return false;
  }

  void _lockUntil(DateTime? at) {
    if (at == null) return;
    _lockedUntil = at;
    _unlock?.cancel();
    final wait = at.difference(DateTime.now()) + const Duration(seconds: 1);
    _unlock = Timer(wait.isNegative ? Duration.zero : wait, notifyListeners);
  }

  void _unlockNow() {
    _unlock?.cancel();
    _lockedUntil = null;
  }

  // ─── ответ модели ───

  static final _linkRe = RegExp(r'\[([^\[\]\n]+)\]\(([a-z]+:[^()\s]+)\)');

  /// Ссылки Markdown в тексте: экран приложения — кнопкой под ответом, в
  /// тексте его название; у сайта виден адрес, чтобы не спрятать чужой.
  static String _withoutLinks(
    String text,
    List<({String label, NudgeLinkAction action})> screens,
  ) =>
      text.replaceAllMapped(_linkRe, (m) {
        final label = m[1]!;
        final url = m[2]!;
        if (!url.startsWith('lxbox:')) return label == url ? url : '$label ($url)';
        // Модель пишет и `lxbox://route:dns`, и `lxbox://dns`.
        final a = NudgeLinkAction.parse(url) ??
            NudgeLinkAction('route', url.replaceFirst(RegExp(r'^lxbox:/*'), ''));
        if (a.action == 'route' && isResolvableNudgeAction(a)) {
          screens.add((label: label, action: a));
        }
        return label;
      });

  Future<void> _onItems(
    List<Map<String, dynamic>> items,
    int seq,
  ) async {
    final texts = <String>[];
    final opens = <({String label, NudgeLinkAction action})>[];
    final links = <({String label, NudgeLinkAction action})>[];
    for (final i in items) {
      switch (i['type']) {
        case 'text':
          final t = _withoutLinks('${i['text'] ?? ''}', links).trim();
          if (t.isNotEmpty) texts.add(t);
        case 'open':
          final a = NudgeLinkAction.parse('${i['link']}');
          final label = '${i['label'] ?? ''}'.trim();
          if (a != null &&
              a.action == 'route' &&
              label.isNotEmpty &&
              isResolvableNudgeAction(a)) {
            opens.add((label: label, action: a));
          }
        case 'request' || 'run':
          _asks.add(i);
      }
    }
    for (final l in links) {
      if (opens.every((o) => o.action.payload != l.action.payload)) {
        opens.add(l);
      }
    }
    if (texts.isNotEmpty || opens.isNotEmpty) {
      entries.add(AiAnswerEntry(texts.join('\n\n'), opens, seq, _labels));
      notifyListeners();
    }
  }

  /// Выполнить просьбы по порядку до первой, которой нужен ответ человека.
  Future<void> _answerAsks(bool Function() current) async {
    while (current() && _asks.isNotEmpty && !_cardWaits) {
      // Человек уже написал следующее: сервер сам закроет эти просьбы.
      if (_next.any((e) => e['type'] == 'message')) {
        _asks.clear();
        return;
      }
      final ask = _asks.removeAt(0);
      if (ask['type'] == 'request') {
        await _onRequest(ask);
      } else {
        await _onRun(ask);
      }
    }
  }

  /// Сколько ещё места в шаге: ответы на несколько просьб делят его.
  int get _room =>
      max(0, _maxStepBytes - utf8.encode(jsonEncode(_next)).length);

  /// Виды данных, которые уходят без вопроса, вместе с уже разрешёнными.
  Set<AiDataKind> get _granted {
    final p = permissions;
    return {
      ..._consent,
      for (final k in AiDataKind.values)
        if (p.bypass ||
            switch (k) {
              AiDataKind.logs => p.logs,
              AiDataKind.config => p.config,
              _ => p.api,
            })
          k,
    };
  }

  _Event _declined(Set<AiDataKind> what) => {
        'type': 'data_declined',
        'what': [for (final k in what) k.name],
      };

  Future<void> _onRequest(Map<String, dynamic> item) async {
    final what = {
      if (item['what'] case final List l)
        for (final x in l) ?AiDataKind.parse(x),
    };
    if (what.isEmpty) {
      _next.add(_declined(what));
      return;
    }
    final free = _granted.containsAll(what);
    final entry = AiDataEntry(what, _labels.maskText('${item['why'] ?? ''}'),
        free ? AiCardState.running : AiCardState.waiting);
    entries.add(entry);
    if (free) await _sendData(entry);
  }

  Future<void> _sendData(AiDataEntry e) async {
    final epoch = _epoch;
    e.state = AiCardState.running;
    notifyListeners();
    final data = await _snapshot.build(e.what);
    if (epoch != _epoch) return;
    final room = _room;
    for (final k in data.keys.toList()) {
      final size = utf8.encode(jsonEncode(data[k])).length;
      if (size > room ~/ data.length) {
        data[k] = {
          'error': 'too large, read the parts through the API',
          'size': size,
        };
      }
    }
    _next.add({'type': 'data', ...data});
    e.state = AiCardState.done;
    notifyListeners();
  }

  Future<void> _onRun(Map<String, dynamic> item) async {
    final id = '${item['id']}';
    final calls = [
      if (item['calls'] case final List l)
        for (final c in l)
          AiCall.fromJson(c) ?? AiCall(method: '?', api: '/'),
    ];
    if (calls.isEmpty) return;
    final refused = _runner.refuse(calls, _granted);
    if (refused != null) {
      _results(id, refused);
      return;
    }
    final lost = item['lost'];
    final entry = AiRunEntry(id, calls, lost is String ? lost.trim() : '',
        _labels, AiCardState.waiting);
    entries.add(entry);
    final p = permissions;
    final free = entry.changes
        ? (p.bypass || p.change) &&
            !entry.dangerous &&
            !await _sendsKeyAway(calls)
        : p.bypass || p.api;
    if (free) await _execute(entry);
  }

  /// Ключ уйдёт не туда, где он уже используется: вызов ставит его рядом с
  /// адресом, которого нет в записи его сервера. Об этом спрашивают всегда.
  /// Правка самого сервера (MTU, SNI, порт) вопроса не требует.
  Future<bool> _sendsKeyAway(List<AiCall> calls) async {
    for (final c in calls) {
      final uses = _labels.usesOf(c.api, c.body);
      if (uses.isEmpty) continue;
      final target = aiAddressesIn('${Uri.decodeFull(_labels.restoreApi(c.api))}'
          ' ${jsonEncode(_labels.restoreBody(c.body))}');
      for (final u in uses) {
        // Ссылку человек прислал сам — она и есть адрес.
        final home = u.secret.origin == AiSecretOrigin.message
            ? aiAddressesIn(u.secret.value)
            : await aiHomeAddresses(u.secret);
        if (home == null || !home.containsAll(target)) return true;
      }
    }
    return false;
  }

  Future<void> _execute(AiRunEntry e) async {
    final epoch = _epoch;
    e.state = AiCardState.running;
    notifyListeners();
    final r = await _runner.run(
      e.calls,
      consent: _granted,
      approved: e.changes,
      onResult: (i, x) {
        e.results[i] = x;
        notifyListeners();
      },
    );
    e.state = AiCardState.done;
    if (epoch == _epoch) _results(e.id, r);
    notifyListeners();
  }

  void _results(String id, List<AiCallResult> results) {
    var left = _room;
    final out = <Object?>[];
    for (final r in results) {
      final j = r.toJson();
      final size = utf8.encode(jsonEncode(j)).length;
      if (size > left) {
        out.add({
          'status': r.status,
          'body': {
            'error': 'the batch answer is too large, read this one alone',
            'size': size,
          },
        });
        continue;
      }
      left -= size;
      out.add(j);
    }
    _next.add({'type': 'results', 'run': id, 'results': out});
  }

  /// Значение метки текущего разговора; `null` — такой нет.
  @visibleForTesting
  String? debugRestore(String label) {
    try {
      return '${_labels.restoreBody(label)}';
    } on AiUnknownLabel {
      return null;
    }
  }

  @override
  void dispose() {
    _unlock?.cancel();
    super.dispose();
  }
}
