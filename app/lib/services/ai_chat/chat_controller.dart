import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:collection/collection.dart';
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
import 'step_guard.dart';
import '../snapshots/snapshot_service.dart' show SnapshotService;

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
  AiRunEntry(this.id, this.calls, this.lost, this.labels, this.state,
      {this.noRollback = false})
      : results = List.filled(calls.length, null);

  final String id;
  final List<AiCall> calls;

  /// Что будет потеряно — словами модели; пусто — не сказала.
  final String lost;
  final AiSecretLabels labels;
  final List<AiCallResult?> results;
  AiCardState state;

  /// Помощник просит не откатывать эту пачку, если пропадёт связь с ним.
  final bool noRollback;

  /// Изменения отменены откатом.
  bool undone = false;

  /// Единственное удаление пачки можно заменить выключением.
  bool canDisable = false;

  /// Человек выбрал «Выключить».
  bool get disabled => results.any((r) => r?.disable != null);


  bool get changes => AiBatchRunner.needsCard(calls);
  bool get dangerous => AiBatchRunner.isDangerous(calls);

  /// Все вызовы — удаления: тогда так и написано на кнопке.
  bool get deletesOnly => calls.every((c) => c.method == 'DELETE');
  bool get deletes => calls.any((c) => c.method == 'DELETE');
}

/// Снят снапшот, к которому возвращает «Откатить всё»; [until] — когда его
/// не стало, `null` — он ещё есть.
final class AiSavedEntry extends AiChatEntry {
  AiSavedEntry([this.until]);
  DateTime? until;
}

/// Изменения отменены: приложением, когда пропала связь, или человеком — все
/// ([all]). [note] — чего вернуть не удалось.
final class AiUndoneEntry extends AiChatEntry {
  AiUndoneEntry({required this.all, this.note = ''});
  final bool all;
  final String note;
}

/// Вопрос, который помощник обещал задать позже: «получилось?».
final class AiLaterEntry extends AiChatEntry {
  AiLaterEntry(this.text, this.at);
  final String text;
  final DateTime at;
}

/// «Как вам разговор?»
final class AiRatingEntry extends AiChatEntry {
  AiRatingEntry([this.good]);

  /// `null` — ещё не оценили.
  bool? good;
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

  /// Связь пропала, а откатить изменения не удалось.
  undoFailed,

  /// «Откатить всё» не удалось.
  undoAllFailed,

  /// Связи после изменений нет, но настройки с тех пор меняли: решает человек.
  undoAsk,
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
    this.system = const AiStepSystem(),
    this.times = const AiGuardTimes(),
    this.now = DateTime.now,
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

  final AiStepSystem system;
  final AiGuardTimes times;
  final DateTime Function() now;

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

  /// Писать можно и пока помощник работает: сообщение встанет в очередь и
  /// уйдёт ближайшим шагом.
  bool get canWrite => active && !locked;

  String? _status;

  /// Чем занят помощник прямо сейчас — строка сервера, не часть переписки.
  String? get status => _status;

  bool get _working => _phase != AiGuardPhase.idle || entries.any((e) =>
      e is AiDataEntry && e.state == AiCardState.running ||
      e is AiRunEntry && e.state == AiCardState.running);

  /// Идёт пачка изменений или откат — разговор бросать нельзя.
  bool get applying => _phase != AiGuardPhase.idle || entries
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

  /// В очереди есть слова человека: просьбы помощника, до которых дело не
  /// дошло, больше не выполняются.
  bool get _typed => _next.any(_isMessage);

  /// Есть что отправить. Сообщение об откате само по себе не уходит — только
  /// со следующим шагом.
  bool get _hasToSend => _next.any((e) => e['type'] != 'undone_all');

  static bool _isMessage(_Event e) => e['type'] == 'message';

  /// Просьбы последнего ответа, до которых очередь ещё не дошла. Ответы на все
  /// уходят одним шагом.
  final List<Map<String, dynamic>> _asks = [];

  bool get _cardWaits => entries.any((e) =>
      (e is AiDataEntry && e.state == AiCardState.waiting) ||
      (e is AiRunEntry && e.state == AiCardState.waiting));

  /// Вопрос, взведённый помощником.
  ({DateTime at, String text})? _later;

  /// Когда спросить оценку; один раз за разговор.
  DateTime? _rateAt;
  bool _rated = false;
  Timer? _alarm;

  // ─── откат ───

  AiGuardPhase _phase = AiGuardPhase.idle;

  /// Чем занято приложение после изменений: проверяет связь, откатывает.
  AiGuardPhase get phase => _phase;

  void _setPhase(AiGuardPhase p) {
    _phase = p;
    notifyListeners();
  }

  /// Проверка или откат кончились: отправить то, что ждало их конца.
  void _resume() {
    final go = _typed || _again;
    _again = false;
    if (go && _hasToSend && !_cardWaits && !locked) unawaited(_pump());
  }

  /// Последняя пачка изменений, после которой связь ещё не проверена;
  /// [print] — отпечаток настроек сразу после неё.
  ({String run, String? print})? _unchecked;
  Timer? _lateTimer;

  /// Снапшот до первого изменения разговора и пачки, которые он отменит.
  ({DateTime since, List<String> runs})? _undo;

  /// Когда ушли с экрана чата; `null` — человек на нём.
  DateTime? _leftAt;
  Timer? _undoTimer;
  static const _undoFor = Duration(minutes: 10);

  /// Когда снят снапшот, к которому вернёт «Откатить всё».
  DateTime? get undoSince => _undo?.since;

  /// На какой карточке стоит «Откатить всё»: последняя с изменениями.
  bool offersUndo(AiRunEntry e) =>
      _undo?.runs.lastOrNull == e.id &&
      identical(e, entries.lastWhereOrNull(
          (x) => x is AiRunEntry && x.id == e.id)) &&
      e.state == AiCardState.done;

  bool get canUndo => _undo != null && !_busy && !_working;

  /// Экран чата открыт.
  void entered() {
    _leftAt = null;
    _undoTimer?.cancel();
    // Карточка могла дождаться человека с прошлого запуска.
    for (final e in entries) {
      if (e is AiRunEntry && e.state == AiCardState.waiting) {
        unawaited(_offerDisable(e));
      }
    }
  }

  /// Экран чата закрыт: через десять минут разговор считается законченным, и
  /// «Откатить всё» уходит.
  void left() {
    _leftAt = now();
    if (_undo == null) return;
    _keep();
    _armUndo();
  }

  void _armUndo() {
    _undoTimer?.cancel();
    final at = _leftAt;
    if (_undo == null || at == null) return;
    final wait = at.add(_undoFor).difference(now());
    if (wait.isNegative) {
      _expireUndo();
    } else {
      _undoTimer = Timer(wait, _expireUndo);
    }
  }

  void _expireUndo() {
    if (_undo == null || _leftAt == null) return;
    // Посреди работы не отбирать: срок наступит после неё.
    if (_busy || _working) {
      _undoTimer = Timer(const Duration(seconds: 30), _expireUndo);
      return;
    }
    _undo = null;
    _savedIsGone();
    _drop(SnapshotService.aiStart);
    if (_unchecked == null) _drop(SnapshotService.aiStep);
    _keep();
    notifyListeners();
  }

  /// После отката новых шагов ещё не было: пачки, написанные под отменённое
  /// состояние, выполнять нельзя.
  bool _outdated = false;
  static const _outdatedError = 'not started: the previous changes were undone, '
      'read the state again';

  /// Последний шаг проверен. Без «Откатить всё» его снапшот больше не нужен.
  void _checked() {
    _unchecked = null;
    _lateTimer?.cancel();
    if (_undo == null) _drop(SnapshotService.aiStep);
  }

  /// Разговор кончился: снапшоты чата больше не нужны.
  void _forgetUndo() {
    _undo = null;
    _savedIsGone(); // код отозван: переписка остаётся на экране
    _unchecked = null;
    _lateTimer?.cancel();
    _undoTimer?.cancel();
    _drop(SnapshotService.aiStart);
    _drop(SnapshotService.aiStep);
  }

  /// Строка «настройки сохранены» не должна обещать кнопку, которой нет.
  void _savedIsGone() {
    for (final e in entries) {
      if (e is AiSavedEntry) e.until ??= now();
    }
  }

  void _drop(String name) => unawaited(system.delete(name).then((_) {},
      onError: (Object e) =>
          AppLog.I.warning('[ai-chat] snapshot $name not deleted: $e')));

  void _begin() {
    _later = null;
    _rateAt = null;
    _rated = false;
    _arm();
    final r = Random.secure();
    const abc = 'abcdefghijklmnopqrstuvwxyz0123456789';
    _conversation =
        'c_${[for (var i = 0; i < 24; i++) abc[r.nextInt(abc.length)]].join()}';
    _useLabels(AiSecretLabels()
      ..collect({'token': _device.token})
      ..collect({'token': _device.code}));
    _consent = {};
    _seq = 1;
    _epoch++;
    _step = null;
    _next.clear();
    _asks.clear();
    _status = null;
    _client.preferDirect();
  }

  void _useLabels(AiSecretLabels labels) {
    _labels = labels;
    final collector = AiSecretCollector(_labels);
    _collect = collector.collect;
    _runner = _newRunner(_labels, _collect);
    _snapshot =
        AiAppSnapshot(labels: _labels, collectSecrets: _collect, runner: _runner);
  }

  Future<void>? _loading;

  /// Прочитать с телефона состояние и разговор, который не закончили. Сеть не
  /// трогает: зовётся и на старте приложения, чтобы сработали таймеры.
  Future<void> load() => _loading ??= () async {
        final store = await _store();
        _device = await store.read();
        _begin();
        if (_device.active) {
          final saved = await store.readConversation();
          if (saved == null) {
            _forgetUndo();
          } else {
            try {
              _restore(saved);
            } catch (e) {
              AppLog.I.warning('[ai-chat] saved conversation: ${e.runtimeType}');
              entries.clear();
              _begin();
              _forgetUndo();
            }
          }
        } else {
          _forgetUndo();
          _keep(); // код отозван: разговор с телефона уходит
        }
        _loaded = true;
        if (_undo == null && _unchecked == null) _forgetUndo();
        checkTimers();
        notifyListeners();
        _armUndo();
        if (_unchecked case final u?) {
          // Приложение закрыли, не проверив связь. Отпечатка нет — закрыли
          // посреди пачки: с тех пор человек ничего менять не мог.
          if (u.print == null) {
            _unchecked = (run: u.run, print: await system.fingerprint());
            _keep();
          }
          unawaited(_lateCheck());
        }
      }();

  /// Прочитать состояние устройства; один раз за процесс — свежий адрес
  /// сервера с GitHub (запрос идёт по действию человека: он открыл чат).
  Future<void> open() async {
    await load();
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
    _keep();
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
    _forgetUndo();
    _keep();
    notifyListeners();
    return true;
  }

  /// После отзыва: убрать переписку и показать ввод кода.
  void enterAnotherCode() {
    _closed = false;
    _unseen = false;
    entries.clear();
    _begin();
    _forgetUndo();
    _keep();
    notifyListeners();
  }

  void newConversation() {
    if (applying) return;
    entries.clear();
    _begin();
    _forgetUndo();
    _keep();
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

  // ─── вопросы по времени ───

  static const _rateAfter = Duration(minutes: 30);

  /// Помощник закончил ход: взвести его вопрос или, если его нет, оценку.
  void _armAfter(List<Map<String, dynamic>> items) {
    final l = items.lastWhereOrNull((i) => i['type'] == 'later');
    final text = '${l?['text'] ?? ''}'.trim();
    final after = l?['after_s'];
    if (text.isNotEmpty && after is num) {
      _later = (
        at: now().add(Duration(seconds: after.toInt().clamp(60, 7200))),
        text: text,
      );
      _rateAt = null;
    } else {
      _rateLater();
    }
    _arm();
  }

  /// Разговор из одного приветствия не оценивают.
  void _rateLater() => _rateAt =
      _rated || !entries.any((e) => e is AiUserEntry)
          ? null
          : now().add(_rateAfter);

  void _arm() {
    _alarm?.cancel();
    final at = _later?.at ?? _rateAt;
    if (at == null) return;
    final wait = at.difference(now());
    _alarm = Timer(wait.isNegative ? Duration.zero : wait, checkTimers);
  }

  /// Показать то, чему пришло время. Таймер мог проспать вместе с телефоном,
  /// поэтому зовётся и на старте, и при возврате в приложение.
  void checkTimers() {
    final later = _later;
    if (later != null) {
      if (!later.at.isAfter(now())) {
        entries.add(AiLaterEntry(later.text, later.at));
        _later = null;
        _rateLater();
        _unseen = true;
      }
    } else if (_rateAt case final at? when !at.isAfter(now())) {
      entries.add(AiRatingEntry());
      _rateAt = null;
      _rated = true;
      _unseen = true;
    } else {
      return _arm();
    }
    _keep();
    _arm();
    notifyListeners();
  }

  // ─── хранение разговора ───

  /// Сервер хранит разговор столько же.
  static const _keepFor = Duration(days: 30);

  Future<void> _saving = Future.value();

  @visibleForTesting
  Future<void> get saved => _saving;

  /// Записать разговор на телефон. Записи идут по одной, ждать их не нужно.
  void _keep() {
    final json = entries.isEmpty && _step == null ? null : jsonEncode(_toJson());
    _saving = _saving.then((_) async {
      try {
        await (await _store()).writeConversation(json);
      } catch (e) {
        AppLog.I.warning('[ai-chat] conversation not saved: ${e.runtimeType}');
      }
    });
  }

  Map<String, Object?> _toJson() => {
        'v': 1,
        'saved': now().millisecondsSinceEpoch,
        'conversation': _conversation,
        'seq': _seq,
        'labels': _labels.toJson(),
        'consent': [for (final k in _consent) k.name],
        'entries': [for (final e in entries) ?_entryJson(e)],
        'asks': _asks,
        'next': _next,
        if (_step case final s?)
          'step': {'events': s.events, 'body': s.body, 'help': s.withHelp},
        if (_later case final l?)
          'later': {'at': l.at.millisecondsSinceEpoch, 'text': l.text},
        'rate_at': ?_rateAt?.millisecondsSinceEpoch,
        'rated': _rated,
        if (_undo case final u?)
          'undo': {
            'since': u.since.millisecondsSinceEpoch,
            'runs': u.runs,
            'left': ?_leftAt?.millisecondsSinceEpoch,
          },
        if (_unchecked case final u?)
          'unchecked': {'run': u.run, 'print': ?u.print},
      };

  Map<String, Object?>? _entryJson(AiChatEntry e) => switch (e) {
        AiUserEntry() => {'t': 'user', 'text': e.text},
        AiAnswerEntry() => {
            't': 'answer',
            // У ответа до обрыва разговора своя таблица меток, её не хранят.
            'text': identical(e.labels, _labels)
                ? e.text
                : e.labels.present(e.text, (_) => '[key]'),
            'opens': [
              for (final o in e.opens)
                [o.label, o.action.action, o.action.payload],
            ],
            'seq': e.seq,
            'reported': e.reported,
          },
        AiDataEntry() => {
            't': 'data',
            'what': [for (final k in e.what) k.name],
            'why': e.why,
            'state': e.state.name,
          },
        AiRunEntry() => !identical(e.labels, _labels)
            ? null
            : {
                't': 'run',
                'id': e.id,
                'calls': [
                  for (final c in e.calls)
                    {
                      'label': c.label,
                      'method': c.method,
                      'api': c.api,
                      'body': ?c.body,
                    },
                ],
                'lost': e.lost,
                'state': e.state.name,
                if (e.noRollback) 'no_rollback': true,
                if (e.undone) 'undone': true,
                // На экране от тела ответа нужен только текст ошибки.
                'results': [
                  for (final r in e.results)
                    r == null
                        ? null
                        : r.disable != null
                            ? {'disable': r.disable!.status}
                            : [r.status, if (!r.skipped && !r.ok) r.body],
                ],
              },
        AiUndoneEntry() => {'t': 'undone', 'all': e.all, 'note': e.note},
        AiSavedEntry() => {
            't': 'saved',
            'until': ?e.until?.millisecondsSinceEpoch,
          },
        AiLaterEntry() => {
            't': 'later',
            'text': e.text,
            'at': e.at.millisecondsSinceEpoch,
          },
        AiRatingEntry() => {'t': 'rating', 'good': ?e.good},
        AiNoticeEntry() => null,
      };

  static DateTime? _time(Object? ms) =>
      ms is int ? DateTime.fromMillisecondsSinceEpoch(ms) : null;

  void _restore(Map<String, dynamic> j) {
    final saved = _time(j['saved']);
    if (saved == null || now().difference(saved) > _keepFor) return;
    _conversation = j['conversation'] as String;
    _seq = j['seq'] as int;
    _useLabels(AiSecretLabels.fromJson(j['labels'] as Map<String, dynamic>));
    _consent = {
      for (final k in j['consent'] as List) ?AiDataKind.parse(k),
    };
    _asks.addAll((j['asks'] as List).cast<Map<String, dynamic>>());
    _next.addAll((j['next'] as List).cast<Map<String, dynamic>>());
    if (j['step'] case final Map s) {
      final step = _Step(
          (s['events'] as List).cast<Map<String, dynamic>>(),
          s['body'] as String)
        ..withHelp = s['help'] == true;
      if (!step.isStart) _step = step;
    }
    for (final e in (j['entries'] as List).cast<Map<String, dynamic>>()) {
      entries.add(_entryFrom(e));
    }
    if (j['later'] case final Map l) {
      _later = (at: _time(l['at'])!, text: l['text'] as String);
    }
    _rateAt = _time(j['rate_at']);
    _rated = j['rated'] == true;
    if (j['undo'] case final Map u) {
      _undo = (since: _time(u['since'])!, runs: (u['runs'] as List).cast());
      _leftAt = _time(u['left']) ?? saved; // закрыли прямо на экране чата
    }
    // Карточка, ждущая с прошлого запуска, могла быть написана до отката.
    _outdated = _next.any((e) =>
        e['type'] == 'undone_all' || e['rolled_back'] == true);
    if (j['unchecked'] case final Map u) {
      _unchecked = (run: u['run'] as String, print: u['print'] as String?);
    }
    if (_typed) _dropWaiting();
    // Приложение закрыли посреди шага: сообщение цело, отправит человек.
    if (!_cardWaits &&
        (_step != null || _hasToSend || _asks.isNotEmpty)) {
      entries.add(AiNoticeEntry(AiNoticeKind.upstream));
    }
  }

  AiChatEntry _entryFrom(Map<String, dynamic> j) {
    // Чего не успели сделать, спросим снова.
    final state = AiCardState.values.byName('${j['state'] ?? 'done'}');
    switch (j['t']) {
      case 'user':
        return AiUserEntry(j['text'] as String);
      case 'answer':
        return AiAnswerEntry(
          j['text'] as String,
          [
            for (final o in (j['opens'] as List).cast<List>())
              (
                label: o[0] as String,
                action: NudgeLinkAction(o[1] as String, o[2] as String),
              ),
          ],
          j['seq'] as int,
          _labels,
        )..reported = j['reported'] == true;
      case 'data':
        return AiDataEntry(
          {for (final k in j['what'] as List) ?AiDataKind.parse(k)},
          j['why'] as String,
          state == AiCardState.running ? AiCardState.waiting : state,
        );
      case 'run':
        final e = AiRunEntry(
          j['id'] as String,
          [
            for (final c in j['calls'] as List)
              AiCall.fromJson(c) ?? AiCall(method: '?', api: '/'),
          ],
          j['lost'] as String,
          _labels,
          state,
          noRollback: j['no_rollback'] == true,
        )..undone = j['undone'] == true;
        for (final (i, r) in (j['results'] as List).indexed) {
          if (r is Map) {
            e.results[i] = AiCallResult.disabled(
                (status: r['disable'] as int, body: null));
          }
          if (r is List) {
            e.results[i] = r[0] == 0
                ? const AiCallResult.skipped()
                : AiCallResult(r[0] as int, r.elementAtOrNull(1));
          }
        }
        if (state == AiCardState.running) {
          if (e.changes) {
            // Часть могла примениться: повторять нельзя, модель проверит.
            e.state = AiCardState.done;
            _next.add({
              'type': 'results',
              'run': e.id,
              'results': [
                for (final _ in e.calls)
                  {
                    'status': 0,
                    'body': {
                      'error': 'the app was closed while the batch was running; '
                          'read the state to see what was applied',
                    },
                  },
              ],
            });
          } else {
            e.state = AiCardState.waiting;
          }
        }
        return e;
      case 'saved':
        return AiSavedEntry(_time(j['until']));
      case 'undone':
        return AiUndoneEntry(
            all: j['all'] == true, note: j['note'] as String);
      case 'later':
        return AiLaterEntry(j['text'] as String, _time(j['at'])!);
      case 'rating':
        return AiRatingEntry(j['good'] as bool?);
      default:
        throw FormatException('entry ${j['t']}');
    }
  }

  // ─── действия человека ───

  Future<void> send(String raw) async {
    final text = raw.trim();
    if (text.isEmpty || !canWrite) return;
    _dropWaiting();
    // Неначатые просьбы снимаются: сервер сам закроет их перед сообщением.
    _asks.clear();
    // Человек ответил сам: ни вопрос, ни оценка раньше следующего ответа.
    _later = null;
    _rateAt = null;
    _arm();
    entries
      ..removeWhere((e) =>
          e is AiNoticeEntry && e.kind == AiNoticeKind.undoAllFailed)
      ..add(AiUserEntry(text));
    _next.add({'type': 'message', 'text': text});
    if (_busy || _working) {
      // Уйдёт, когда закончится начатое: шаг подхватит очередь сам.
      _keep();
      notifyListeners();
      return;
    }
    await _pump();
  }

  /// Снять карточки, которые ждут человека: он ответил словами.
  void _dropWaiting() {
    for (final e in entries) {
      if (e is AiDataEntry && e.state == AiCardState.waiting) {
        e.state = AiCardState.cancelled;
      }
      if (e is AiRunEntry && e.state == AiCardState.waiting) {
        e.state = AiCardState.cancelled;
      }
    }
  }

  bool _again = false;

  Future<void> retry() async {
    if (_busy || locked) return;
    if (_unchecked != null) await _lateCheck();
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
    if (e.state != AiCardState.waiting || _busy || _working) return;
    if (e.changes && !await _stepChecked(e)) return;
    if (e.state != AiCardState.waiting || _busy || _working) return;
    await _execute(e);
    await _pump();
  }

  /// Вместо удаления выключить; остальные вызовы пачки идут, как шли бы.
  Future<void> disableRun(AiRunEntry e) async {
    if (e.state != AiCardState.waiting || _busy || _working) return;
    if (!await _stepChecked(e)) return;
    // Пока карточка висела, вещь могли удалить или выключить: тогда кнопка
    // уходит, а решать снова человеку.
    await _offerDisable(e);
    if (!e.canDisable ||
        e.state != AiCardState.waiting ||
        _busy ||
        _working) {
      return;
    }
    await _execute(e, disable: true);
    await _pump();
  }

  /// Новые изменения — только когда прошлые проверены: их снапшот иначе
  /// заменился бы состоянием, в котором связи уже нет.
  Future<bool> _stepChecked(AiRunEntry card) async {
    if (_unchecked != null) await _lateCheck();
    if (_outdated) {
      if (card.state == AiCardState.waiting && !_busy && !_working) {
        card.state = AiCardState.cancelled;
        _results(card.id, _notStarted(card.calls, 409, _outdatedError));
        await _pump();
      }
      return false;
    }
    if (_unchecked == null) return true;
    if (!entries.any((e) =>
        _isUndoNotice(e) ||
        e is AiNoticeEntry && e.kind == AiNoticeKind.offline)) {
      entries.add(AiNoticeEntry(AiNoticeKind.offline));
      notifyListeners();
    }
    return false;
  }

  Future<void> _offerDisable(AiRunEntry e) async {
    final deletes = [for (final c in e.calls) if (c.method == 'DELETE') c];
    final can =
        deletes.length == 1 && await _runner.canDisable(deletes.single);
    if (can == e.canDisable) return;
    e.canDisable = can;
    notifyListeners();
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
    if (!identical(e.labels, _labels)) return false;
    if (!await _aside({'type': 'report', 'seq': e.seq})) return false;
    e.reported = true;
    _keep();
    notifyListeners();
    return true;
  }

  /// Оценить разговор. `false` — не отправлено.
  Future<bool> rate(AiRatingEntry e, {required bool good, String note = ''}) async {
    if (!await _aside({
      'type': 'rating',
      'value': good ? 'good' : 'bad',
      if (note.trim().isNotEmpty)
        'note': _labels.maskText(note.trim(), message: true),
    })) {
      return false;
    }
    e.good = good;
    _keep();
    notifyListeners();
    return true;
  }

  /// Отправить событие, на которое модель не отвечает, мимо разговора.
  Future<bool> _aside(_Event event) async {
    if (_busy || _working || _step != null) return false;
    final waiting = _next.length;
    final epoch = _epoch;
    final ok = await _pump(aside: event);
    if (epoch == _epoch) {
      _next.removeWhere((x) => identical(x, event));
      _keep();
      // Человек написал, пока оно уходило.
      if (_next.length > waiting) unawaited(_pump());
    }
    return ok;
  }

  // ─── обмен с сервером ───

  /// Слать, пока есть что: ответ модели сам порождает следующий шаг. `false`
  /// — остановились на ошибке. [aside] — одно событие мимо очереди: ни
  /// сообщение, которое ждёт повтора, ни просьбы с ним не уходят.
  Future<bool> _pump({_Event? aside}) async {
    if (_busy) return false;
    if (_working) {
      _again = true; // идёт проверка связи или откат: отправим после них
      return false;
    }
    final quiet = aside != null;
    final before = entries.lastOrNull;
    final epoch = _epoch;
    bool current() => epoch == _epoch;
    _busy = true;
    entries.removeWhere((e) =>
        e is AiNoticeEntry &&
        e.kind != AiNoticeKind.message &&
        e.kind != AiNoticeKind.revoked &&
        !_isUndoNotice(e));
    notifyListeners();
    try {
      while (current()) {
        if (_step == null && !quiet) {
          await _answerAsks(current);
          if (!current() || _cardWaits) break;
        }
        if (_step == null && !quiet && !_hasToSend) break;
        final step = _step ??
            (quiet
                ? _Step([aside], await _encode([aside]))
                : await _newStep());
        if (!current()) return false;
        _step = step;
        if (!quiet) _keep(); // до отправки: повтор уйдёт теми же байтами
        final reply = await _post(step, current);
        if (!current()) return false;
        if (reply != null) _linkIsBack();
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
            if (_typed) continue;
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
          // Сообщение ждёт: в новом разговоре вместо забытого сервером или
          // после шага, который сервер не принял.
          if (quiet) {
            unawaited(_restart());
            return false;
          }
          return await _restart();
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
        if (quiet) break;
        await _onItems(reply.items, seq);
        if (_status != null) {
          _next.add({'type': 'continue'});
          notifyListeners();
        }
        if (reply.done && !_typed) _armAfter(reply.items);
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
        if (_unchecked != null) _armLate();
        // Бот остановился: ответил, ждёт карточку или не смог.
        if (!quiet && !identical(entries.lastOrNull, before)) _unseen = true;
        if (!quiet) _keep();
        notifyListeners();
      }
    }
  }

  Future<bool> _restart() {
    _busy = false;
    return _pump();
  }

  /// Больше событий в одном шаге сервер не примет; одно место — справке.
  static const _maxEvents = 19;

  Future<_Step> _newStep() async {
    // Сообщение человека прерывает работу сервера: продолжать её незачем.
    if (_typed) {
      _next.removeWhere(
          (e) => const {'continue', 'start'}.contains(e['type']));
    }
    // Ответы телефона — раньше слов: написать могли, пока он ещё работал.
    int rank(_Event e) => switch (e['type']) {
          'message' => 2,
          'undone_all' => 1,
          _ => 0,
        };
    final events = [
      for (final k in const [0, 1, 2]) ..._next.where((e) => rank(e) == k),
    ].take(_maxEvents).toList();
    final epoch = _epoch;
    _outdated = false;
    final step = _Step(events, await _encode(events));
    // Из очереди — только с готовым шагом: до этого разговор могли записать.
    if (epoch == _epoch) _next.removeWhere((e) => events.any((x) => identical(x, e)));
    return step;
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
      // Помощник может попросить спросить человека позже.
      'follow_ups': true,
      // На карточке удаления человек может выбрать «Выключить».
      'delete_choice': true,
      // Изменения откатываются, если пропала связь; `no_rollback`, `wait`,
      // `/snapshots` тоже есть.
      'snapshots': true,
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
      'screens': nudgeRouteTargets(),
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
        _forgetUndo();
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
          return _typed;
        } else {
          keep();
          if (!quiet) notice(AiNoticeKind.upstream);
        }
      case 'unknown_conversation' || 'bad_request':
        final again = [
          // Первый же шаг отвергнут — повтор дал бы то же самое; уходит только
          // написанное после него.
          if (_seq != 1 && code != 'bad_request')
            ...step.events.where(_isMessage),
          ..._next.where(_isMessage),
        ];
        _begin();
        notice(AiNoticeKind.message);
        if (again.isEmpty) {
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
        return !quiet && _typed;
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
      if (_typed) {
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
    if (_outdated && AiBatchRunner.needsCard(calls)) {
      _results(id, _notStarted(calls, 409, _outdatedError));
      return;
    }
    // Прошлая пачка этого же ответа осталась без проверки связи.
    if (_unchecked != null && AiBatchRunner.needsCard(calls)) {
      _results(id, _notStarted(calls, 503,
          'not started: the connection to the assistant is not checked after '
          'the previous changes'));
      return;
    }
    final lost = item['lost'];
    final entry = AiRunEntry(id, calls, lost is String ? lost.trim() : '',
        _labels, AiCardState.waiting,
        noRollback: item['no_rollback'] == true);
    entries.add(entry);
    if (entry.deletes) await _offerDisable(entry);
    final p = permissions;
    final free = entry.changes
        ? (p.bypass || p.change) &&
            !entry.dangerous &&
            !entry.noRollback &&
            !await _sendsKeyAway(calls)
        : p.bypass || p.api;
    // Пока сверяли ключи, человек мог написать: карточка уже снята.
    if (free && entry.state == AiCardState.waiting) await _execute(entry);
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

  Future<void> _execute(AiRunEntry e, {bool disable = false}) async {
    final epoch = _epoch;
    e.state = AiCardState.running;
    _keep(); // приложение могут закрыть посреди изменений
    notifyListeners();
    var extra = const <String, Object?>{};
    List<AiCallResult> r;
    // Была ли связь до изменений: не было — откат её не вернёт.
    final linked = e.changes && !e.noRollback && await _client.ping(_address);
    if (e.changes) {
      final fresh = _undo == null;
      final failed = await _takeSnapshots();
      if (fresh && _undo != null) {
        final at = entries.indexOf(e);
        entries.insert(at < 0 ? entries.length : at, AiSavedEntry());
        notifyListeners();
      }
      if (failed != null) {
        r = _notStarted(e.calls, 507,
            'nothing was changed: the state could not be saved first ($failed)');
        for (final (i, x) in r.indexed) {
          e.results[i] = x;
        }
        e.state = AiCardState.done;
        _results(e.id, r);
        notifyListeners();
        return;
      }
      _undo!.runs.add(e.id);
      _armUndo(); // с экрана чата могли уже уйти
      if (linked) _unchecked = (run: e.id, print: null);
      _keep();
      await _saving; // отметка «не проверено» — на диске раньше изменений
    }
    Future<List<AiCallResult>> run() => _runner.run(
          e.calls,
          consent: _granted,
          approved: e.changes,
          disable: disable,
          onResult: (i, x) {
            e.results[i] = x;
            notifyListeners();
          },
        );
    var edited = false;
    var after = '';
    AiVpnMark? mark;
    try {
      if (linked) {
        mark = await system.vpnMark();
        r = await system.watched(() async {
          final done = await run();
          // Сразу: дальше ждём VPN, и правка за это время — уже человека.
          after = await system.fingerprint();
          if (!edited) _unchecked = (run: e.id, print: after);
          _keep();
          return done;
        }, () {
          edited = true;
          // Убьют приложение — на запуске не откатывать молча.
          _unchecked = (run: e.id, print: _editedPrint);
          _keep();
        });
      } else {
        r = await run();
      }
    } catch (x, st) {
      AppLog.I.error('[ai-chat] batch failed: $x\n$st');
      r = [
        for (final (i, done) in e.results.indexed)
          e.results[i] = done ?? AiCallResult(500, {'error': '${x.runtimeType}'}),
      ];
    }
    if (e.changes) {
      if (linked) {
        extra = await _verify(e, mark, after: after, edited: edited);
      } else if (!e.noRollback) {
        extra = const {'rolled_back': false, 'rollback_reason': 'was_offline'};
      }
    }
    e.state = AiCardState.done;
    if (epoch == _epoch) _results(e.id, r, extra);
    notifyListeners();
  }

  /// Отпечаток, который не совпадёт ни с одним: человек правил настройки
  /// посреди пачки.
  static const _editedPrint = 'edited';

  static List<AiCallResult> _notStarted(
          List<AiCall> calls, int status, String error) =>
      [
        for (var i = 0; i < calls.length; i++)
          i == 0
              ? AiCallResult(status, {'error': error})
              : const AiCallResult.skipped(),
      ];

  /// `null` — сняты оба; иначе почему нет.
  Future<String?> _takeSnapshots() async {
    try {
      if (_undo == null) {
        final at = now();
        await system.take(SnapshotService.aiStart);
        _undo = (since: at, runs: []);
      }
      await system.take(SnapshotService.aiStep);
      return null;
    } catch (e) {
      AppLog.I.error('[ai-chat] snapshot not taken: $e');
      return '${e.runtimeType}';
    }
  }

  // ─── проверка связи и откат ───

  /// После изменений: связь есть — всё; пропала — вернуть как было.
  Future<Map<String, Object?>> _verify(AiRunEntry e, AiVpnMark? mark,
      {required String after, required bool edited}) async {
    try {
      _setPhase(AiGuardPhase.checking);
      final vpnCalled = e.calls.any((c) => _vpnPaths.contains(c.path));
      if (vpnCalled) await Future<void>.delayed(times.vpnGrace);
      final starting = e.calls.any((c) => c.path.startsWith('/action/start-vpn'));
      final vpnMoved =
          mark != null && await system.vpnSettled(mark, starting: starting);
      final print = edited
          ? _editedPrint
          : aiPrintOf(settings: after, later: await system.fingerprint());
      _unchecked = (run: e.id, print: print);
      _keep();
      var link = await _checkLink();
      if (link == AiLink.ok && (vpnCalled || vpnMoved)) {
        // Первый ответ мог пройти ещё прежним путём.
        await Future<void>.delayed(times.vpnGrace);
        if (mark != null) await system.vpnSettled(mark);
        link = await _checkLink();
      }
      switch (link) {
        case AiLink.ok:
          _checked();
          return const {};
        case AiLink.noNetwork:
          return const {}; // проверка отложена
        case AiLink.lost:
          if (edited ||
              aiEdited(print, await system.fingerprint(), vpn: false)) {
            _askUndo();
            return const {
              'rolled_back': false,
              'rollback_reason': 'no_connection',
              'rollback_error': 'the person changed the settings meanwhile and '
                  'decides whether to undo',
            };
          }
          return await _rollBack(e.id);
      }
    } catch (x, st) {
      AppLog.I.error('[ai-chat] link check: $x\n$st');
      return const {};
    } finally {
      _setPhase(AiGuardPhase.idle);
    }
  }

  /// Вызовы, после которых связь идёт уже другим путём.
  static const _vpnPaths = {
    '/action/start-vpn',
    '/action/start-vpn-headless',
    '/action/stop-vpn',
    '/action/force-stop-vpn',
    '/action/reconnect',
    '/action/reload-vpn',
    '/assistant/connection',
  };

  /// Настройки с тех пор меняли: решает человек.
  void _askUndo() {
    entries.removeWhere(_isUndoNotice);
    entries.add(AiNoticeEntry(AiNoticeKind.undoAsk));
    _unseen = true;
    _keep();
  }

  /// Ждать ответа помощника. Нет сети вовсе — ждать её, но не дольше срока.
  Future<AiLink> _checkLink() async {
    var clock = Stopwatch()..start();
    var tries = 0;
    while (true) {
      if (await _client.ping(_address)) return AiLink.ok;
      if (!await system.hasNetwork()) {
        _setPhase(AiGuardPhase.waitingNetwork);
        var waited = Duration.zero;
        while (!await system.hasNetwork()) {
          if (waited >= times.networkFor) return AiLink.noNetwork;
          await Future<void>.delayed(times.networkEvery);
          waited += times.networkEvery;
        }
        _setPhase(AiGuardPhase.checking);
        clock = Stopwatch()..start();
        tries = 0;
        continue;
      }
      // Уснувшее приложение могло проспать срок на одной попытке.
      if (++tries >= 3 && clock.elapsed >= times.pingFor) return AiLink.lost;
      await Future<void>.delayed(times.pingEvery);
    }
  }

  AiRunEntry? _runOf(String id) => entries.lastWhereOrNull(
      (e) => e is AiRunEntry && e.id == id) as AiRunEntry?;

  static bool _isUndoNotice(AiChatEntry e) =>
      e is AiNoticeEntry &&
      const {
        AiNoticeKind.undoFailed,
        AiNoticeKind.undoAllFailed,
        AiNoticeKind.undoAsk,
      }.contains(e.kind);

  /// Вернуть состояние до пачки [run]. Ответ — поля события `results`.
  Future<Map<String, Object?>> _rollBack(String run) async {
    _setPhase(AiGuardPhase.restoring);
    entries.removeWhere(_isUndoNotice);
    try {
      final note = await system.restore(SnapshotService.aiStep);
      final e = _runOf(run);
      e?.undone = true;
      final at = e == null ? entries.length : entries.indexOf(e) + 1;
      entries.insert(at, AiUndoneEntry(all: false, note: note ?? ''));
      _undo?.runs.remove(run);
      _outdated = true;
      _checked();
      _unseen = true;
      return {
        'rolled_back': true,
        'rollback_reason': 'no_connection',
        'rollback_error': ?note,
      };
    } catch (x) {
      AppLog.I.error('[ai-chat] rollback failed: $x');
      entries.add(AiNoticeEntry(AiNoticeKind.undoFailed));
      _unseen = true;
      return {
        'rolled_back': false,
        'rollback_reason': 'no_connection',
        'rollback_error': '$x',
      };
    } finally {
      _keep();
    }
  }

  /// Помощник ответил: связь есть, откатывать нечего.
  void _linkIsBack() {
    if (_unchecked == null) return;
    _checked();
    entries.removeWhere((e) =>
        e is AiNoticeEntry &&
        (e.kind == AiNoticeKind.undoAsk || e.kind == AiNoticeKind.undoFailed));
  }

  void _armLate() {
    _lateTimer?.cancel();
    if (_unchecked == null || entries.any(_isUndoNotice)) return;
    _lateTimer = Timer(times.lateEvery, () => unawaited(_lateCheck()));
  }

  /// Отложенная проверка: сеть вернулась позже срока или приложение запустили
  /// заново. С тех пор человек мог сам поменять настройки.
  Future<void> _lateCheck() async {
    final u = _unchecked;
    if (u == null || _busy || _working) return _armLate();
    if (entries.any(_isUndoNotice)) return;
    final epoch = _epoch;
    if (!await system.hasNetwork()) return _armLate();
    if (_busy || _working || epoch != _epoch) return;
    try {
      _setPhase(AiGuardPhase.checking);
      switch (await _checkLink()) {
        case AiLink.ok:
          _linkIsBack();
          _keep();
        case AiLink.noNetwork:
          _setPhase(AiGuardPhase.idle);
          _armLate();
        case AiLink.lost:
          if (u.print != null &&
              aiEdited(u.print!, await system.fingerprint(), vpn: true)) {
            _askUndo();
          } else {
            await _rollBackLate(u.run);
          }
      }
    } catch (x, st) {
      AppLog.I.error('[ai-chat] late link check: $x\n$st');
    } finally {
      _setPhase(AiGuardPhase.idle);
    }
    _resume();
  }

  /// Откат после того, как результаты пачки уже записаны: неотправленные
  /// дополняются, об остальных помощник узнаёт отдельным событием.
  Future<void> _rollBackLate(String run) async {
    final extra = await _rollBack(run);
    bool mine(_Event e) => e['type'] == 'results' && e['run'] == run;
    final waiting = _next.lastWhereOrNull(mine);
    // Шаг без ответа уходит заново — уже с отметкой. Мог и дойти, только ответ
    // пропал: тогда сервер повторит прежний, и нужно ещё событие.
    final step = _step;
    final inStep = step?.events.lastWhereOrNull(mine);
    if (step != null && inStep != null) {
      final events = [
        for (final e in step.events)
          identical(e, inStep) ? {...e, ...extra} : e,
      ];
      final body = await _encode(
          [if (step.withHelp) await _help(), ...events]);
      _step = _Step(events, body)..withHelp = step.withHelp;
    }
    if (waiting != null) {
      _next[_next.indexOf(waiting)] = {...waiting, ...extra};
    } else if (extra['rolled_back'] == true) {
      _next.add({
        'type': 'undone_all',
        'runs': [run],
        'reason': 'no_connection',
        'error': ?extra['rollback_error'],
      });
    }
    _keep();
  }

  /// Кнопка на плашке: откатить то, что не откатилось само.
  Future<void> undoStep() async {
    final u = _unchecked;
    if (u == null || _busy || _working) return;
    try {
      _setPhase(AiGuardPhase.restoring);
      await _rollBackLate(u.run);
    } finally {
      _setPhase(AiGuardPhase.idle);
    }
    _resume();
  }

  /// «Откатить всё»: к состоянию до первого изменения разговора.
  Future<void> undoAll() async {
    final u = _undo;
    if (u == null || _busy || _working) return;
    try {
      _setPhase(AiGuardPhase.restoring);
      entries.removeWhere(_isUndoNotice);
      final note = await system.restore(SnapshotService.aiStart);
      for (final e in entries) {
        if (e is AiRunEntry && u.runs.contains(e.id)) e.undone = true;
      }
      entries.add(AiUndoneEntry(all: true, note: note ?? ''));
      _next.add({'type': 'undone_all', 'runs': u.runs, 'error': ?note});
      _outdated = true;
      _undo = null;
      _savedIsGone();
      _unchecked = null;
      _lateTimer?.cancel();
      _drop(SnapshotService.aiStart);
      _drop(SnapshotService.aiStep);
    } catch (x) {
      AppLog.I.error('[ai-chat] undo all failed: $x');
      entries.add(AiNoticeEntry(AiNoticeKind.undoAllFailed));
    } finally {
      _keep();
      _setPhase(AiGuardPhase.idle);
    }
    _resume();
  }

  void _results(String id, List<AiCallResult> results,
      [Map<String, Object?> extra = const {}]) {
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
    _next.add({'type': 'results', 'run': id, 'results': out, ...extra});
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
    _alarm?.cancel();
    _lateTimer?.cancel();
    _undoTimer?.cancel();
    super.dispose();
  }
}
