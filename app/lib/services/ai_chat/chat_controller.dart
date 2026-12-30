import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../../models/tunnel_status.dart';
import '../app_log.dart';
import '../l10n/locale_controller.dart';
import '../nudges/nudge_nav.dart';
import '../subscription/auto_updater.dart' show AutoUpdater;
import '../usage_stats/usage_sender.dart';
import '../version_info.dart';
import 'api_call_class.dart';
import 'app_snapshot.dart';
import 'batch_parts.dart';
import 'batch_runner.dart';
import 'chat_client.dart';
import 'chat_store.dart';
import 'data_kinds.dart';
import 'letter_details.dart';
import 'link_check.dart';
import 'link_secrets.dart';
import 'model_path.dart';
import 'model_usage.dart';
import 'own_model.dart';
import 'risky_calls.dart';
import 'secret_labels.dart';
import 'secret_sources.dart';
import 'step_answer.dart';
import 'step_guard.dart';
import '../snapshots/snapshot_service.dart' show SnapshotService;

part 'chat_poll.dart';
part 'chats.dart';
part 'letters.dart';

/// Запись на экране чата.
sealed class AiChatEntry {}

final class AiUserEntry extends AiChatEntry {
  AiUserEntry(this.text);
  final String text;
}

final class AiAnswerEntry extends AiChatEntry {
  AiAnswerEntry(this.text, this.opens, this.seq, this.labels, {this.model});

  /// Текст модели; метки ключей в нём экран заменяет именами из [labels].
  final String text;
  final List<({String label, NudgeLinkAction action})> opens;

  /// Номер шага — для жалобы на ответ.
  final int seq;
  final AiSecretLabels labels;

  /// Кто ответил — для подписи; `null` — обычный режим.
  final String? model;
  bool reported = false;
}

enum AiCardState { waiting, running, done, cancelled }

/// Карточка данных.
final class AiDataEntry extends AiChatEntry {
  AiDataEntry(this.what, this.why, this.state);
  final Set<AiDataKind> what;
  final String why;
  AiCardState state;

  /// Сервер чата примет все серверы целиком, а не краткий список.
  bool allServers = false;

  /// Прервано закрытием приложения, ждёт [AiChatController.resumeReads].
  bool interrupted = false;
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

  /// Прочитана с диска: ответы лежат отдельно, [AiAnswerFiles].
  bool fromDisk = false;

  /// Чтения прерваны закрытием приложения, ждут [AiChatController.resumeReads].
  bool interrupted = false;

  /// Пачка показана частями ([aiBatchParts]), карточка — одна из них, [id] у
  /// всех один. Сколько вызовов было до неё.
  int offset = 0;

  /// Вызовы пачки после этой части; у последней — те, до которых не дошло.
  List<AiCall> rest = const [];

  /// Ответы прошлых частей: серверу они уходят вместе, когда пачка кончится.
  List<Object?> carry = const [];
  Map<String, Object?> carryExtra = const {};

  /// Прошлая часть, за которой эта идёт без вопроса: связь проверяется один
  /// раз, после последней.
  ({bool linked, String picks, AiVpnMark mark, List<AiCall> calls})? chained;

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

  /// «Откатить всё» вернёт всё, что пачка удалит.
  bool get undoReturns => calls.every((c) => aiUndoReturns(c.method, c.path));
}

/// Пачка выключила VPN и оборвалась раньше, чем включила: включило приложение.
/// [error] — не вышло.
final class AiVpnBackEntry extends AiChatEntry {
  AiVpnBackEntry([this.error]);
  final String? error;
}

/// Человек остановил помощника.
final class AiStoppedEntry extends AiChatEntry {}

/// Чтения прервало закрытие приложения, дальше они пошли сами.
final class AiResumedEntry extends AiChatEntry {}

/// Подключили свою модель: изменения теперь только после вопроса.
final class AiAsksFirstEntry extends AiChatEntry {}

/// Снят снапшот, к которому возвращает «Откатить всё»; [until] — когда его
/// не стало, `null` — он ещё есть.
final class AiSavedEntry extends AiChatEntry {
  AiSavedEntry([this.until]);
  DateTime? until;

  /// Не стало его потому, что настройки менял другой разговор: «Откатить всё»
  /// теперь у него.
  bool elsewhere = false;
}

/// Изменения отменены: приложением, когда пропала связь, или человеком — все
/// ([all]). [note] — чего вернуть не удалось.
final class AiUndoneEntry extends AiChatEntry {
  AiUndoneEntry(
      {required this.all,
      this.last = false,
      this.note = '',
      this.deleted = false});
  final bool all;

  /// Человек откатил одну последнюю карточку.
  final bool last;
  final String note;

  /// Отменены изменения разговора, которого на телефоне уже нет.
  final bool deleted;
}

/// Сообщение, которое пришло само: от команды L×Box или от помощника.
final class AiMessageEntry extends AiChatEntry {
  AiMessageEntry(this.raw, this.labels);

  /// Как на диске: `id`, `from`, `text`, `at`, `button`.
  final Map<String, dynamic> raw;
  final AiSecretLabels labels;

  /// Подписано командой; незнакомый отправитель — тоже она.
  bool get team => raw['from'] != 'assistant';
  DateTime get at => AiTalk._time(raw['at']) ?? DateTime.now();

  final List<({String label, NudgeLinkAction action})> opens = [];

  /// Текст без разметки ссылок, как у ответов; экраны из него — в [opens].
  late final String text =
      AiTalk._withoutLinks('${raw['text']}', opens).trim();

  /// Кнопка под текстом; `null` — её нет или ссылка приложению незнакома.
  ({String label, String? url, NudgeLinkAction? action})? get button {
    final b = raw['button'];
    if (b is! Map) return null;
    final label = '${b['label'] ?? ''}'.trim();
    final url = '${b['url'] ?? ''}'.trim();
    if (label.isEmpty) return null;
    if (Uri.tryParse(url) case final u?
        when u.scheme == 'https' && u.host.isNotEmpty) {
      return (label: label, url: url, action: null);
    }
    final a = NudgeLinkAction.parse(url);
    return a != null && isResolvableNudgeAction(a)
        ? (label: label, url: null, action: a)
        : null;
  }
}

/// Чем кончилось «Сжать». Хранится только удача: остальное — ответ на нажатие.
enum AiCompressOutcome { done, short, already, busy, failed }

final class AiCompressedEntry extends AiChatEntry {
  AiCompressedEntry([this.outcome = AiCompressOutcome.done]);
  final AiCompressOutcome outcome;
}

/// Запись более новой сборки: на экране её нет, при перезаписи файла цела.
final class AiUnknownEntry extends AiChatEntry {
  AiUnknownEntry(this.raw);
  final Map<String, dynamic> raw;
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

  /// Работу прервало закрытие приложения, слова человека при этом не ждут:
  /// ждут результаты.
  interrupted,
  hourLimit,
  dayLimit,
  codeLimit,
  revoked,

  /// «Своя модель»: поставщик отказал или не ответил.
  ownModel,

  /// Прочее: текст пришёл с сервера.
  message,

  /// Связь пропала, а откатить изменения не удалось.
  undoFailed,

  /// «Откатить всё» не удалось.
  undoAllFailed,
  undoLastFailed,

  /// Связи после изменений нет, но настройки с тех пор меняли: решает человек.
  undoAsk,

  /// Как [undoAsk], но настройки с тех пор не менялись: терять нечего.
  undoAskPlain,

  /// Изменения отменены, а связи всё равно нет.
  stillOffline,
}

/// Снапшот `ai_step` и всё, что он отменит. Живёт, пока VPN не заработает на
/// этих изменениях и связь после этого не проверена.
final class _Held {
  _Held(this.since,
      [List<String>? runs,
      this.print,
      this.unchecked = false,
      this.ask = false,
      this.picks])
      : runs = runs ?? [];
  final DateTime since;

  /// Пачки этого разговора; прошлого — не помним.
  final List<String> runs;

  /// Отпечаток настроек после последней пачки; `null` — она ещё идёт.
  String? print;

  /// Связь после последней пачки ещё не проверена.
  bool unchecked;

  /// Не откатывать молча, хотя правок человека и не было: он сам снял с шага
  /// защиту, перезапустил VPN или уже откатывал.
  bool ask;

  /// Серверы, выбранные до последней пачки.
  String? picks;

  /// Пачки других разговоров, которые отменит тот же снапшот: они шли раньше.
  List<({String chat, List<String> runs})> others = [];

  /// Снапшот перешёл к другому разговору, а приложение убили между записью
  /// двух файлов: верен тот, где он позже.
  bool newerThan(_Held o) =>
      since.isAfter(o.since) ||
      since.isAtSameMomentAs(o.since) && others.length > o.others.length;
}

final class AiNoticeEntry extends AiChatEntry {
  AiNoticeEntry(this.kind,
      {this.message = '',
      this.detail = '',
      this.model = '',
      this.modelLimit = false,
      this.noConnection = false,
      this.askServer = false,
      this.retryAt,
      this.limit});
  final AiNoticeKind kind;
  final String message;

  /// Слова поставщика модели.
  final String detail;

  /// Какая модель ответила отказом.
  final String model;

  /// Исчерпан лимит модели: у другой он свой.
  final bool modelLimit;

  /// До поставщика модели запрос не дошёл: дело в связи, а не в модели.
  final bool noConnection;

  /// Оборвалось сжатие, а не сообщение.
  bool compress = false;

  /// Сервис отказал по стране: предложить спросить его через сервер L×Box.
  bool askServer;

  /// Каким путём он шёл; узнаётся после показа, до этого — `null`.
  AiModelPath? path;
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

  /// Остановлен человеком: повторяется только затем, чтобы узнать, принял ли его
  /// сервер; ответ в чат не попадает.
  bool stopped = false;

  /// Удачные ответы своей модели по отпечатку запроса: если связь с сервером
  /// оборвётся, о том же модель второй раз не спрашивают.
  final Map<String, Map<String, Object?>> answers = {};

  bool get isStart => events.length == 1 && events.single['type'] == 'start';
  bool get carriesPhoneAnswer => events.any((e) => const {
        'results',
        'data',
        'run_cancelled',
        'continue',
        'compress', // повтор вернёт тот же итог, второй раз не сожмёт
      }.contains(e['type']));
  bool get isCompress =>
      events.length == 1 && events.single['type'] == 'compress';
  bool get isContinue =>
      events.length == 1 && events.single['type'] == 'continue';
}

/// Почему разговор только читается.
enum AiReadOnly {
  /// Последнему обмену больше тридцати дней: сервер хранит столько же.
  old,

  /// Сервер его больше не знает.
  gone,

  /// Начат при другом включении чата.
  code,

  /// Файл не читается.
  broken,
}

/// Один разговор с помощником. Живёт до смерти процесса — пересоздание
/// главного экрана (восстановление бэкапа, смена пространства) его не рвёт;
/// начатое идёт дальше, даже если на экране другой. Общее у всех разговоров —
/// у [AiChatController].
class AiTalk {
  AiTalk._(this._all, {String? key})
      : _client = _all._client.another(),
        _models = _all._newModels(),
        _account = _all._device.account {
    _models.onUsed = _all._count;
    _begin();
    this.key = key ?? _conversation;
  }

  final AiChatController _all;

  /// Свои запросы и свой путь к серверу.
  final AiChatClient _client;

  /// Запросы своей модели.
  final AiModelCaller _models;

  /// Имя файла и номер в списке: не меняется, даже когда у сервера разговор
  /// начат заново.
  late final String key;

  AiStepSystem get system => _all.system;
  AiGuardTimes get times => _all.times;
  DateTime now() => _all.now();
  List<Duration> get retryDelays => _all.retryDelays;
  AiChatDeviceState get _device => _all._device;
  set _device(AiChatDeviceState s) => _all._device = s;
  Future<void> _save(AiChatDeviceState s) => _all._save(s);
  Future<AiChatStore> _store() => _all._store();
  AiChatAddress get _address => _all._address;
  Map<String, Object?> get _app => _all._app;
  AiOwnModel? get _mode => _all._mode;
  bool get ownOn => _all.ownOn;
  AiPermissions get permissions => _all.permissions;
  bool get locked => _all.locked;
  void notifyListeners() => _all._changed();

  /// Предел ответов телефона в одном шаге: у сервера потолок всего запроса.
  static const _maxStepBytes = 1536 * 1024;

  bool _busy = false;
  bool get busy => _busy;

  // ─── строка списка ───

  /// Начало первого вопроса; пусто — его ещё не было.
  String title = '';

  /// Последний обмен с сервером.
  DateTime? _last;

  /// Какому включению чата принадлежит.
  String? _account;

  /// Сервер разговора больше не знает.
  bool _gone = false;

  /// Когда записан в прошлый раз: различает разговоры с одним временем.
  int _saved = 0;

  /// Файл не читается: он остаётся как есть.
  bool _broken = false;

  /// Прочитана только голова.
  bool _asleep = false;

  /// Удалён человеком, но начатое им изменение ещё идёт.
  bool _deleted = false;

  /// С телефона ушёл: ничего больше не пишет и не показывает.
  bool _dead = false;

  /// Поля файла и его головы, которых эта сборка не знает.
  Map<String, Object?> _extra = const {};
  Map<String, Object?> _headExtra = const {};

  /// Закончен. Слово сервера главнее, слова человека открывают снова.
  bool finished = false;
  String _by = '';

  /// Закрытие, о котором сервер ещё не знает: последний номер шага.
  int? _finishSeq;

  /// Сколько раз состояние меняли на телефоне.
  int _stateTurn = 0;

  /// Закончить можно, когда никто никого не ждёт.
  bool get canFinish => _open && !_waitsAnswer;

  /// Последний шаг, который сервер знает: остановленный он мог и принять.
  int get _lastSeq => _step == null ? _seq - 1 : _seq;

  void finish() {
    if (!canFinish) return;
    _close('person');
    _finishSeq = _lastSeq;
    _later = null; // спрашивать «получилось?» уже незачем
    _arm();
    _keep();
    notifyListeners();
    unawaited(_all._poll.now());
  }

  /// Последнее сжатие из админки, секунды: о нём говорит опрос.
  int _compressedAt = 0;

  /// Сжать можно, когда никто никого не ждёт и в очереди пусто: событие в шаге
  /// должно быть одно.
  bool get canCompress =>
      _all.active &&
      _pollable &&
      _seq > 1 &&
      !_waitsAnswer &&
      _step == null &&
      _next.isEmpty;

  AiCommandBlock? get compressBlock => canCompress ? null : _why;

  AiCommandBlock? get finishBlock => canFinish
      ? null
      : finished
          ? AiCommandBlock.ended
          : _why;

  AiCommandBlock get _why => _cardWaits
      ? AiCommandBlock.answer
      : _waitsAnswer || _step != null || _next.isNotEmpty
          ? AiCommandBlock.busy
          : AiCommandBlock.short;

  bool get compressing => _busy && (_step?.isCompress ?? false);

  /// Помощник дальше читает выжимку; переписка на экране та же.
  Future<void> compress() async {
    if (!canCompress) return;
    _dropOutcomes();
    _next.add({'type': 'compress'});
    await _pump();
  }

  void _dropOutcomes() => entries.removeWhere((e) =>
      e is AiCompressedEntry && e.outcome != AiCompressOutcome.done);

  /// Итог — перед словами, которые ждут его в очереди.
  void _sayCompressed(AiCompressOutcome o) {
    _dropOutcomes();
    var waiting = _next.where(_isMessage).length;
    var at = entries.length;
    while (at > 0 && waiting > 0) {
      if (entries[--at] is AiUserEntry) waiting--;
    }
    entries.insert(at, AiCompressedEntry(o));
  }

  static AiCompressOutcome _outcomeOf(Object? j) => switch (j) {
        {'done': true} => AiCompressOutcome.done,
        {'why': 'already'} => AiCompressOutcome.already,
        {'why': 'busy'} => AiCompressOutcome.busy,
        {'done': false} => AiCompressOutcome.short,
        _ => AiCompressOutcome.failed,
      };

  /// Потрачено своей моделью.
  AiUsed _used = kAiNothingUsed;

  /// Есть сообщение человека. Без него разговора нет ни в списке, ни на диске:
  /// одно приветствие хранить незачем.
  bool get _asked =>
      _asleep ? title.isNotEmpty : entries.any((e) => e is AiUserEntry);

  /// Разговор пуст, но в нём сказано об откате: это человек должен увидеть.
  bool get _hasNews =>
      entries.any((e) => e is AiUndoneEntry || _isUndoNotice(e));

  bool get listed => !_deleted && !_dead && (_broken || _asked || _hasNews);

  /// Годится под новый разговор.
  bool get _blank =>
      !listed && !_deleted && !_dead && !_asleep && !_gone && !_broken;

  AiReadOnly? get readOnly => _broken
      ? AiReadOnly.broken
      : _gone
          ? AiReadOnly.gone
          : !_device.active || _account != _device.account
              ? AiReadOnly.code
              : switch (_last) {
                  final l? when now().difference(l) > _keepFor =>
                    AiReadOnly.old,
                  _ => null,
                };

  /// Есть незаконченное: на запуске читается целиком.
  bool get _pending =>
      _waitsAnswer ||
      _held != null ||
      _undo != null ||
      _later != null ||
      _rateAt != null ||
      _unseen || // что именно не видели, в голове не сказано
      _deleted;

  /// Ждёт ответа сервера или решения человека.
  bool get _waitsAnswer =>
      _busy ||
      _working ||
      _cardWaits ||
      _step != null && !_step!.stopped ||
      _asks.isNotEmpty ||
      _hasToSend;

  /// Не вытесняется новым разговором.
  bool get _precious =>
      _asleep ? false : _waitsAnswer || _held != null || _undo != null;

  /// Больше ничего не отправить: что этого ждало, снимается, слова остаются.
  void _settle() {
    for (final e in entries) {
      if (e is AiDataEntry && e.state == AiCardState.waiting) {
        e.state = AiCardState.cancelled;
      }
      if (e is AiRunEntry && e.state == AiCardState.waiting) {
        e.state = AiCardState.cancelled;
      }
    }
    _step = null;
    _next.clear();
    _asks.clear();
    _again = _midBatch = _outdated = false;
    _later = null;
    _rateAt = null;
    _arm();
    entries.removeWhere((e) =>
        e is AiNoticeEntry &&
        !const {
          AiNoticeKind.message,
          AiNoticeKind.revoked,
          AiNoticeKind.ownModel,
        }.contains(e.kind));
    if (_all._changing != this) _forgetUndo();
    _keep();
  }

  /// Уйти с телефона. Защита изменений, которые ещё не проверены в деле,
  /// переходит к другому разговору: связь они могут оборвать и позже.
  void _bury([String why = 'the conversation is deleted']) {
    if (_dead) return;
    final held = _held;
    _held = null;
    if (_undo != null) {
      _clearUndo();
      if (held == null) _dropStep();
    }
    _dead = true;
    _all._talks.remove(this);
    _halt(why);
    if (held != null) _all._heir._inherit(held);
    _all._erase(key);
  }

  void _inherit(_Held h) {
    if (_held != null) return;
    h.runs.clear(); // о чужих пачках этот помощник не знает
    _held = h;
    _keep();
    _armLate();
  }

  /// Всё, что ещё идёт, оборвать и не показывать.
  void _halt(String why) {
    _logLeft(why);
    _epoch++;
    _turn++;
    _client.cancel();
    _models.cancel();
    if (!_cut.isCompleted) _cut.complete();
    _cut = Completer();
    _stopTimers();
    _all._moveLine();
  }

  // ─── очередь к настройкам ───

  /// Дождаться, пока настройки не меняет ни один другой разговор. [cut] — ждать
  /// уже незачем: ответ `false`. После `true` — обязательно [_passTurn].
  Future<bool> _takeTurn(bool Function() cut) async {
    _all._line.add(this);
    var waited = false;
    try {
      while ((_all._changing != null || _all._line.first != this) && !cut()) {
        if (!waited) {
          waited = true;
          _setPhase(AiGuardPhase.inLine);
        }
        await _all._moved.future;
      }
    } finally {
      _all._line.remove(this);
      if (waited) _setPhase(AiGuardPhase.idle);
    }
    if (cut()) {
      _all._moveLine();
      return false;
    }
    _all._changing = this;
    return true;
  }

  void _passTurn() {
    // Чат могли выключить посреди изменения: очередь уже не наша.
    if (_all._changing == this) _all._changing = null;
    _all._turns++;
    if (!_dead) {
      if (_deleted) {
        _bury();
      } else if (readOnly != null) {
        _settle(); // код отозвали, пока шло изменение
      }
    }
    _all._moveLine();
    notifyListeners();
  }

  /// Вокруг изменений разговора ничего не происходит.
  bool get _calm =>
      !_busy && !_working && !_midBatch && _all._changing == null;

  /// Чьи изменения ещё не проверены в деле, если судить о них сейчас можно.
  AiTalk? get _holder {
    final t = _all._keeper;
    return t == this || (t?._calm ?? false) ? t : null;
  }

  static const _uncheckedError =
      'not started: the connection to the assistant is not checked after the '
      'previous changes';

  /// Этот разговор меняет настройки после другого: изменения того сначала
  /// проверяются, а снапшот до них, пока они не показали себя в деле, остаётся
  /// и теперь защищает оба. Ответ — почему менять нельзя.
  Future<String?> _takeOver() async {
    while (true) {
      final t = _all._keeper;
      if (t == null || t == this) return null;
      if (t._unchecked) {
        await t._checkForOther();
        if (_dead) return _uncheckedError;
        if (t == _all._keeper && t._unchecked) return _uncheckedError;
        continue;
      }
      final h = t._held!;
      t._held = null;
      t._lateTimer?.cancel();
      if (h.runs.isNotEmpty) h.others.add((chat: t.key, runs: [...h.runs]));
      // Настройки могли уже перейти туда и обратно.
      final mine = [
        for (final o in h.others)
          if (o.chat == key) ...o.runs,
      ];
      h.others.removeWhere((o) => o.chat == key);
      h.runs
        ..clear()
        ..addAll(mine);
      _held = h;
      // Сначала новый владелец: убьют между ними — защита не потеряется.
      _keep();
      t._keep();
      return null;
    }
  }

  /// Проверка по просьбе другого разговора, он держит очередь.
  Future<void> _checkForOther() async {
    if (!entries.any(_isUndoNotice)) return _lateCheckNow();
    // Здесь ждут решения человека; но связь могла и вернуться.
    final applied = await system.applied();
    if (await _reachable() && !_dead) {
      _linkIsBack(applied: applied);
      _keep();
    }
  }

  /// Снимок «Откатить всё» теперь этого разговора: вернуть прежний значило бы
  /// стереть и его изменения. Прежние владельцы узнают об этом до того, как
  /// снимок заменён.
  Future<List<AiSavedEntry>> _releaseUndo() async {
    final lines = <AiSavedEntry>[];
    for (final t in _all._talks) {
      if (t != this && t._undo != null) lines.addAll(t._loseUndo());
    }
    if (lines.isNotEmpty) await _all._saving;
    return lines;
  }

  /// Откат в другом разговоре отменил и пачки [runs] этого.
  Future<void> _undoneElsewhere(
      List<String> runs, String note, Map<String, Object?> extra) async {
    await _wake();
    if (_dead || _broken) return;
    _markUndone(runs, note);
    _dropInterrupted();
    _undo?.runs.removeWhere(runs.contains);
    _outdated = true;
    if (readOnly == null) await _tellUndone(runs, extra);
    _unseen = true;
    _keep();
  }

  void _stopTimers() {
    _alarm?.cancel();
    _lateTimer?.cancel();
    _undoTimer?.cancel();
  }

  /// Прочитать остальное: до сих пор известна только голова.
  Future<void> _wake() => _waking ??= () async {
        if (!_asleep) return;
        final j = await (await _store()).readChat(key);
        if (_asleep && !_dead) _take(j);
      }();
  Future<void>? _waking;

  void _take(Map<String, dynamic>? j) {
    _asleep = false;
    try {
      if (j == null) throw const FormatException('not read');
      _restore(j);
    } catch (e) {
      AppLog.I.warning('[ai-chat] saved conversation $key: ${e.runtimeType}');
      entries.clear();
      _begin();
      _held = null;
      _undo = null;
      _lastStep = null;
      _broken = true;
      return;
    }
    if (readOnly != null) {
      _settle();
    } else if (_labels.hadOwnKey || j['used'] == null) {
      _keep();
    }
  }


  final List<AiChatEntry> entries = [];

  /// Недописанное сообщение: экран чата закрывали, не отправив.
  String draft = '';

  bool _isUnseen = false;

  /// Непрочитана одна просьба об оценке: это не ответ.
  bool _onlyRating = false;

  bool get _unseen => _isUnseen;
  set _unseen(bool v) {
    _isUnseen = v;
    _onlyRating = false;
  }

  /// Бот ответил или ждёт решения, а экрана чата человек с тех пор не видел.
  bool get unseen => _unseen;

  /// Экран чата на виду.
  void markSeen() {
    if (!_unseen) return;
    _unseen = false;
    _keep();
    notifyListeners();
  }

  /// Писать можно и пока помощник работает: сообщение встанет в очередь и
  /// уйдёт ближайшим шагом.
  bool get canWrite => _all.active && readOnly == null && !locked;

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

  /// «Стоп» меняет ход: начатое в прежнем не продолжается.
  int _turn = 0;
  Completer<void> _cut = Completer();
  bool _halted = false;

  /// Шлётся событие мимо разговора (оценка, жалоба): останавливать нечего.
  bool _quiet = false;

  /// Помощник занят делом или ждёт ответа на карточку.
  bool get canStop =>
      _all.active &&
      !_halted &&
      !_quiet &&
      (_busy ||
          _cardWaits ||
          entries.any((e) =>
              e is AiDataEntry && e.state == AiCardState.running ||
              e is AiRunEntry && e.state == AiCardState.running));

  /// Остановить помощника: запросы обрываются, начатое действие доделывается,
  /// следующие не начинаются. Сделанное остаётся, его ответы уйдут со
  /// следующим сообщением.
  void stop() {
    if (!canStop) return;
    _halted = true;
    _turn++;
    _step?.stopped = true;
    _cut.complete();
    _cut = Completer();
    _client.cancel();
    _models.cancel();
    _dropWaiting();
    _asks.clear();
    _next.removeWhere((e) =>
        const {'continue', 'start', 'compress'}.contains(e['type']));
    // Помощник узнает со следующим сообщением. О сжатии он и не знал.
    if (!(_step?.isCompress ?? false)) _next.add({'type': 'stopped'});
    _again = false;
    _later = null;
    _arm();
    _status = null;
    entries.add(AiStoppedEntry());
    _keep();
    _all._moveLine();
    notifyListeners();
  }

  /// Есть что отправить. Об откате, который сделал человек, помощник узнаёт
  /// сразу; об остальных — со следующим шагом.
  bool get _hasToSend => _next.any((e) => switch (e['type']) {
        'stopped' => false,
        'undone_all' => _tellUndo,
        _ => true,
      });
  bool _tellUndo = false;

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
    if (go && (_step != null || _hasToSend) && !_cardWaits && !locked) {
      unawaited(_pump());
    }
  }

  _Held? _held;
  bool get _unchecked => _held?.unchecked ?? false;

  /// Дольше не хранить: человек давно живёт с этими настройками.
  static const _heldFor = Duration(hours: 24);
  Timer? _lateTimer;

  /// Снапшот до первого изменения разговора и пачки, которые он отменит.
  ({DateTime since, List<String> runs})? _undo;

  /// Снапшот перед последней карточкой и её пачка.
  ({DateTime since, String run})? _lastStep;

  Timer? _undoTimer;
  static const _undoFor = Duration(minutes: 10);

  /// Когда снят снапшот, к которому вернёт «Откатить всё».
  DateTime? get undoSince => _undo?.since;

  /// На какой карточке стоит «Откатить всё»: последняя с изменениями.
  bool offersUndo(AiRunEntry e) =>
      _undo?.runs.lastOrNull == e.id &&
      e.state == AiCardState.done &&
      identical(e, entries.lastWhereOrNull((x) =>
          x is AiRunEntry &&
          x.id == e.id &&
          x.state != AiCardState.cancelled));

  /// Можно ли откатить только её.
  bool offersUndoLast(AiRunEntry e) => offersUndo(e) && _lastStep?.run == e.id;

  /// Когда снят снапшот, к которому вернёт «Откатить эти».
  DateTime? get undoLastSince => _lastStep?.since;

  bool get canUndo =>
      _undo != null && !_busy && !_working && _all._changing == null;

  /// Есть что отменить и кроме последнего шага.
  bool get canUndoEarlier => canUndo && _undo!.runs.isNotEmpty;

  /// Экран чата открыт.
  void _entered() {
    _undoTimer?.cancel();
    // Карточка могла дождаться человека с прошлого запуска.
    for (final e in entries) {
      if (e is AiRunEntry && e.state == AiCardState.waiting) {
        unawaited(_offerDisable(e));
      }
    }
  }

  void _armUndo() {
    _undoTimer?.cancel();
    final at = _all._leftAt;
    if (_undo == null || at == null) return;
    final wait = at.add(_undoFor).difference(now());
    if (wait.isNegative) {
      _expireUndo();
    } else {
      _undoTimer = Timer(wait, _expireUndo);
    }
  }

  void _expireUndo() {
    if (_undo == null || _all._leftAt == null) return;
    // Посреди работы не отбирать: срок наступит после неё.
    if (_busy || _working || _midBatch || _all._changing != null) {
      _undoTimer = Timer(const Duration(seconds: 30), _expireUndo);
      return;
    }
    _clearUndo();
    _dropStep();
    _keep();
    notifyListeners();
  }

  /// После отката новых шагов ещё не было: пачки, написанные под отменённое
  /// состояние, выполнять нельзя.
  bool _outdated = false;
  static const _outdatedError = 'not started: the previous changes were undone, '
      'read the state again';

  /// Связь после последнего шага есть. [applied] — VPN работал уже на его
  /// изменениях; нет — вернуться может понадобиться и позже.
  void _checked({required bool applied}) {
    _held?.unchecked = false;
    _lateTimer?.cancel();
    // Снимок один на всю пачку: вторая её часть ещё ждёт.
    if (applied && !_midBatch) _release();
  }

  /// Пачка выполнена не вся: идёт или ждёт человека следующая часть.
  bool _midBatch = false;

  /// К состоянию до последних шагов возвращаться больше незачем.
  void _release() {
    _held = null;
    if (_undo == null) _drop(SnapshotService.aiStep);
  }

  /// Разговор кончился: «Откатить всё» больше нет, переписка остаётся.
  void _forgetUndo() {
    _lateTimer?.cancel();
    _undoTimer?.cancel();
    if (_undo == null && _held == null) return;
    if (_undo != null) _clearUndo();
    _held = null;
    _dropStep();
  }

  /// `ai_step` больше никому не нужен.
  void _dropStep() {
    if (_all._keeper == null) _drop(SnapshotService.aiStep);
  }

  void _clearUndo() {
    _undo = null;
    _savedIsGone();
    _drop(SnapshotService.aiStart);
    _clearLast();
  }

  /// Снимок «Откатить всё» уже не этого разговора: сам он остаётся.
  /// Ответ — строки «настройки сохранены», которым это теперь не так.
  List<AiSavedEntry> _loseUndo() {
    _undo = null;
    _lastStep = null;
    _undoTimer?.cancel();
    final lines = [
      for (final e in entries)
        if (e is AiSavedEntry && e.until == null) e,
    ];
    _savedIsGone();
    _keep();
    return lines;
  }

  void _clearLast() {
    _lastStep = null;
    _drop(SnapshotService.aiLast);
  }

  /// Строка «настройки сохранены» не должна обещать кнопку, которой нет.
  void _savedIsGone() {
    for (final e in entries) {
      if (e is AiSavedEntry) e.until ??= now();
    }
  }

  void _drop(String name) => _all._drop(name);

  static String _newConversationId() => 'c_${_random(24)}';

  static String _random(int length) {
    final r = Random.secure();
    const abc = 'abcdefghijklmnopqrstuvwxyz0123456789';
    return [for (var i = 0; i < length; i++) abc[r.nextInt(abc.length)]].join();
  }

  /// Что стало с пачкой — в журнал, без содержимого: по нему видно, почему
  /// сервер не дождался результатов.
  static void _log(String id, String text) => AppLog.I.info(
      '[ai-chat] batch ${id.length > 40 ? id.substring(0, 40) : id}: $text');

  static String _sizeOf(List<AiCall> calls) =>
      '${calls.length} ${AiBatchRunner.needsCard(calls) ? 'calls with changes' : 'reads'}';

  /// Разговор уходит с телефона: чего помощник уже не дождётся.
  void _logLeft(String why) {
    for (final e in entries.whereType<AiRunEntry>()) {
      if (e.state == AiCardState.running) _log(e.id, 'interrupted: $why');
      if (e.state == AiCardState.waiting) _log(e.id, 'dropped at the card: $why');
    }
    for (final id in _resultsIn([..._next, ...?_step?.events])) {
      _log(id, 'the results were not delivered: $why');
    }
  }

  static Iterable<String> _resultsIn(Iterable<_Event> events) => {
        for (final e in events)
          if (e['type'] == 'results') '${e['run']}',
      };

  void _begin() {
    _later = null;
    _rateAt = null;
    _rated = false;
    _arm();
    _conversation = _newConversationId();
    _useLabels(AiSecretLabels());
    // Созданный ключ есть только в разговоре: ответы до обрыва остаются на
    // экране, и ключ переходит в новую таблицу.
    for (final e in entries.whereType<AiAnswerEntry>()) {
      e.labels.createdIn(e.text).forEach(_labels.addCreated);
    }
    _consent = {};
    _seq = 1;
    _epoch++;
    _step = null;
    _next.clear();
    _asks.clear();
    _status = null;
    _models.cancel();
    _client.onRelay = false; // новый разговор снова пробует прямой путь
  }

  void _useLabels(AiSecretLabels labels) {
    _labels = labels;
    _hideOwnKeys();
    final collector = AiSecretCollector(_labels);
    _collect = collector.collect;
    _runner = _all._newRunner(_labels, _collect);
    _snapshot =
        AiAppSnapshot(labels: _labels, collectSecrets: _collect, runner: _runner);
  }

  void _hideOwnKeys() {
    for (final k in [
      _device.token,
      _device.code,
    ]) {
      _labels.collect({'token': k});
    }
    _all._ownKeys.forEach(_labels.hideOwnKey);
  }

  /// Ответ на вопрос карточки [e]: сервис спрашивает сервер L×Box, тот же шаг
  /// уходит ещё раз.
  Future<void> goViaServer(AiNoticeEntry e) async {
    final own = _device.own;
    if (_busy || own == null) return;
    e.askServer = false;
    _device = _device.copyWith(own: own.withVia(true));
    notifyListeners();
    await _save(_device);
    await retry();
  }

  /// «Не сейчас»: остаётся обычный отказ с «Повторить».
  void notViaServer(AiNoticeEntry e) {
    e.askServer = false;
    _keep();
    notifyListeners();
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
    if (readOnly != null) return;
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
      // Просьба об оценке там, откуда человек ушёл в другой, — не новость.
      if (_all._now == this && !_unseen) {
        _unseen = true;
        _onlyRating = true;
      }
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

  /// Записать разговор на телефон. Записи идут по одной, ждать их не нужно.
  void _keep() {
    if (_dead || _asleep || _broken) return;
    _all._pruneAnswers();
    // Защита изменений хранится и в разговоре без единого слова.
    if (!_asked && !_hasNews && _held == null && !_deleted) {
      return _all._erase(key);
    }
    _all._write(key, _labels.withoutOwnKeys(jsonEncode(_toJson())));
  }

  /// Ответы пачки — на диск, чтобы раскрыть шаг и после перезапуска. Хранятся
  /// только у открытого разговора.
  void _saveAnswers(String run, String json) {
    if (_all._now != this) return;
    final clean = _labels.withoutOwnKeys(json);
    final conversation = _conversation;
    _all._onDisk('answers not saved', (store) async {
      if (_dead || _all._now != this || conversation != _conversation) return;
      await store.answers.write(conversation, run, clean);
    });
  }

  /// Файлы ответов, у которых нет своего шага, не нужны, и чужие тоже.
  void _sweepAnswers() {
    final conversation = _conversation;
    final runs = {
      for (final e in entries)
        if (e is AiRunEntry) e.id,
    };
    _all._answersOf = conversation;
    _all._onDisk('answers not swept', (store) async {
      if (_all._now != this || conversation != _conversation) return;
      await store.answers.keepOnly(conversation, runs: runs);
    });
  }

  /// Ответ приложения на вызов [i] с метками; `null` — его нет: шаг сделан
  /// прежней версией.
  Future<String?> stepAnswer(AiRunEntry e, int i) async {
    final r = e.results[i];
    if (r == null || r.skipped) return null;
    final body = r.disable == null ? r.body : r.disable!.body;
    if (body != null || !e.fromDisk) return aiAnswerFullOff(body);
    await _all._saving;
    final saved =
        await (await _store()).answers.read(_conversation, e.id);
    final x = saved?.elementAtOrNull(e.offset + i);
    if (x is! Map) return null;
    final d = x['disable'];
    return aiAnswerFullOff(d is Map ? d['body'] : x['body']);
  }

  static const _known = {
    'head', 'v', 'saved', 'conversation', 'seq', 'relay', 'labels', 'consent',
    'entries', 'asks', 'next', 'step', 'later', 'rate_at', 'rated', 'undo',
    'held', 'used', 'shown', 'unseen_rating', 'compressed_at',
  };

  Map<String, Object?> _toJson() => {
        // Первым: список читает только его.
        'head': AiChatHead(
          conversation: _conversation,
          title: title,
          last: (_last ?? now()).millisecondsSinceEpoch,
          unseen: _unseen,
          account: _account ?? '',
          bound: _account == _device.account && _device.active
              ? _device.bound
              : _bound,
          gone: _gone,
          pending: _pending,
          deleted: _deleted,
          finished: finished,
          by: _by,
          finish: _finishSeq,
          extra: _headExtra,
        ).toJson(),
        'v': 1,
        'saved': _saved = now().millisecondsSinceEpoch,
        'conversation': _conversation,
        'seq': _seq,
        if (_client.onRelay) 'relay': true,
        'labels': _labels.toJson(ownKey: _all._ownKey),
        'consent': [for (final k in _consent) k.name],
        'entries': [for (final e in entries) ?_entryJson(e)],
        'asks': _asks,
        'next': _next,
        if (_step case final s?)
          'step': {
            'events': s.events,
            'body': s.body,
            'help': s.withHelp,
            if (s.stopped) 'stopped': true,
          },
        if (_later case final l?)
          'later': {'at': l.at.millisecondsSinceEpoch, 'text': l.text},
        'rate_at': ?_rateAt?.millisecondsSinceEpoch,
        'rated': _rated,
        if (_undo case final u?)
          'undo': {
            'since': u.since.millisecondsSinceEpoch,
            'runs': u.runs,
            'left': ?_all._leftAt?.millisecondsSinceEpoch,
            if (_lastStep case final l?)
              'last': {'since': l.since.millisecondsSinceEpoch, 'run': l.run},
          },
        if (_held case final h?)
          'held': {
            'since': h.since.millisecondsSinceEpoch,
            'runs': h.runs,
            'print': ?h.print,
            'unchecked': h.unchecked,
            if (h.ask) 'ask': true,
            'picks': ?h.picks,
            if (h.others.isNotEmpty)
              'others': [
                for (final o in h.others) {'chat': o.chat, 'runs': o.runs},
              ],
          },
        'used': [_used.requests, _used.tokens],
        if (_onlyRating) 'unseen_rating': true,
        if (_compressedAt > 0) 'compressed_at': _compressedAt,
        ..._extra,
      };

  static Map<String, Object?> _callJson(AiCall c) => {
        'label': c.label,
        'method': c.method,
        'api': c.api,
        'body': ?c.body,
      };

  Map<String, Object?>? _entryJson(AiChatEntry e) => switch (e) {
        AiUserEntry() => {'t': 'user', 'text': e.text},
        AiAnswerEntry() => {
            't': 'answer',
            // У ответа до обрыва разговора своя таблица меток, её не хранят:
            // созданный ключ — меткой нынешней, самого ключа в тексте нет.
            'text': identical(e.labels, _labels)
                ? e.text
                : e.labels.present(
                    e.text,
                    (s) => s.created
                        ? _labels.labelOf(s.value) ?? '[key]'
                        : '[key]',
                    created: false),
            'opens': [
              for (final o in e.opens)
                [o.label, o.action.action, o.action.payload],
            ],
            'seq': e.seq,
            'model': ?e.model,
            'reported': e.reported,
          },
        AiDataEntry() => {
            't': 'data',
            'what': [for (final k in e.what) k.name],
            'why': e.why,
            'state': e.state.name,
            if (e.allServers) 'all_servers': true,
          },
        AiRunEntry() => !identical(e.labels, _labels)
            ? null
            : {
                't': 'run',
                'id': e.id,
                'calls': [for (final c in e.calls) _callJson(c)],
                'lost': e.lost,
                'state': e.state.name,
                if (e.noRollback) 'no_rollback': true,
                if (e.undone) 'undone': true,
                if (e.offset > 0) 'offset': e.offset,
                if (e.rest.isNotEmpty)
                  'rest': [for (final c in e.rest) _callJson(c)],
                // Нужно, только пока пачка не кончилась.
                if (e.state == AiCardState.waiting ||
                    e.state == AiCardState.running) ...{
                  if (e.carry.isNotEmpty) 'carry': e.carry,
                  if (e.carryExtra.isNotEmpty) 'carry_extra': e.carryExtra,
                },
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
        AiUndoneEntry() => {
            't': 'undone',
            'all': e.all,
            if (e.last) 'last': true,
            if (e.deleted) 'deleted': true,
            'note': e.note,
          },
        AiStoppedEntry() => {'t': 'stopped'},
        AiResumedEntry() => {'t': 'resumed'},
        AiAsksFirstEntry() => {'t': 'asks_first'},
        AiVpnBackEntry() => {'t': 'vpn_back', 'error': ?e.error},
        AiSavedEntry() => {
            't': 'saved',
            'until': ?e.until?.millisecondsSinceEpoch,
            if (e.elsewhere) 'elsewhere': true,
          },
        AiLaterEntry() => {
            't': 'later',
            'text': e.text,
            'at': e.at.millisecondsSinceEpoch,
          },
        AiRatingEntry() => {'t': 'rating', 'good': ?e.good},
        // Отказ своей модели: и после перезапуска видно, чей он и почему.
        AiNoticeEntry(kind: AiNoticeKind.ownModel) => {
            't': 'own_refused',
            'message': e.message,
            'detail': e.detail,
            if (e.model.isNotEmpty) 'model': e.model,
            if (e.modelLimit) 'limit': true,
            if (e.noConnection) 'no_connection': true,
            if (e.askServer) 'ask_server': true,
            'path': ?e.path?.toJson(),
            'retry_at': ?e.retryAt?.millisecondsSinceEpoch,
          },
        AiNoticeEntry() => null,
        AiUnknownEntry() => e.raw,
        AiMessageEntry() => e.raw,
        AiCompressedEntry() => e.outcome == AiCompressOutcome.done
            ? {'t': 'compressed'}
            : null,
      };

  static DateTime? _time(Object? ms) =>
      ms is int ? DateTime.fromMillisecondsSinceEpoch(ms) : null;

  void _restore(Map<String, dynamic> j) {
    if (j['v'] != 1) throw const FormatException('version');
    final saved = _time(j['saved'])!;
    if (j['head'] case final Map<String, dynamic> h) {
      _readHead(AiChatHead.fromJson(h));
    }
    _last ??= saved;
    _saved = saved.millisecondsSinceEpoch;
    _extra = aiUnknownFields(j, _known);
    _onlyRating = _unseen && j['unseen_rating'] == true;
    if (j['compressed_at'] case final int s) _compressedAt = s;
    _used = switch (j['used']) {
      [final int r, final int t] => (requests: r, tokens: t),
      // Прежняя сборка считала только последний разговор.
      _ => _device.usage.inConversation(j['conversation'] as String),
    };
    _conversation = j['conversation'] as String;
    _seq = j['seq'] as int;
    _client.onRelay = j['relay'] == true;
    _useLabels(AiSecretLabels.fromJson(j['labels'] as Map<String, dynamic>,
        ownKey: _all._ownKey));
    _consent = {
      for (final k in j['consent'] as List) ?AiDataKind.parse(k),
    };
    _asks.addAll((j['asks'] as List).cast<Map<String, dynamic>>());
    _next.addAll((j['next'] as List).cast<Map<String, dynamic>>());
    if (j['step'] case final Map s) {
      final step = _Step(
          (s['events'] as List).cast<Map<String, dynamic>>(),
          s['body'] as String)
        ..withHelp = s['help'] == true
        ..stopped = s['stopped'] == true;
      if (!step.isStart || step.stopped) _step = step;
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
      _all._leftAt = _time(u['left']) ?? saved; // закрыли прямо на экране чата
      if (u['last'] case final Map l) {
        _lastStep = (since: _time(l['since'])!, run: l['run'] as String);
      }
    }
    // Карточка, ждущая с прошлого запуска, могла быть написана до отката.
    _outdated = _next.any((e) =>
        e['type'] == 'undone_all' || e['rolled_back'] == true);
    if (j['held'] case final Map h) {
      _held = _Held(_time(h['since'])!, [...(h['runs'] as List).cast<String>()],
          h['print'] as String?, h['unchecked'] == true, h['ask'] == true,
          h['picks'] as String?)
        ..others = [
          if (h['others'] case final List l)
            for (final o in l.cast<Map>())
              (
                chat: o['chat'] as String,
                runs: (o['runs'] as List).cast<String>(),
              ),
        ];
    }
    _midBatch = entries.any((e) =>
        e is AiRunEntry && e.offset > 0 && e.state == AiCardState.waiting);
    if (_typed) _dropWaiting();
    // Приложение закрыли посреди шага: сообщение цело, отправит человек.
    // Сжатие повторит [resumeReads].
    if (!_cardWaits &&
        (!_compressWaits || _typed) &&
        (_step != null || _hasToSend || _asks.isNotEmpty) &&
        entries.lastWhereOrNull((e) => e is! AiMessageEntry)
            is! AiStoppedEntry &&
        !entries.any((e) =>
            e is AiNoticeEntry && e.kind == AiNoticeKind.ownModel)) {
      final words =
          _typed || (_step?.events.any(_isMessage) ?? false);
      entries.add(AiNoticeEntry(
          words ? AiNoticeKind.upstream : AiNoticeKind.interrupted));
    }
  }

  void _readHead(AiChatHead h) {
    if (h.title.isNotEmpty) title = h.title;
    if (h.last > 0) _last = DateTime.fromMillisecondsSinceEpoch(h.last);
    _unseen = h.unseen;
    if (h.account.isNotEmpty) _account = h.account;
    _bound = h.bound;
    _gone = h.gone;
    _deleted = h.deleted;
    finished = h.finished;
    _by = h.by;
    _finishSeq = h.finish;
    _headExtra = h.extra;
  }

  String _bound = '';

  static const _entryKinds = {
    'user', 'answer', 'data', 'run', 'stopped', 'resumed', 'asks_first',
    'vpn_back', 'saved', 'undone', 'later', 'rating', 'own_refused', 'message',
    'compressed',
  };

  AiChatEntry _entryFrom(Map<String, dynamic> j) {
    if (!_entryKinds.contains(j['t'])) return AiUnknownEntry(j);
    if (j['t'] == 'message') return AiMessageEntry(j, _labels);
    if (j['t'] == 'compressed') return AiCompressedEntry();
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
          model: j['model'] as String?,
        )..reported = j['reported'] == true;
      case 'data':
        return AiDataEntry(
          {for (final k in j['what'] as List) ?AiDataKind.parse(k)},
          j['why'] as String,
          state == AiCardState.running ? AiCardState.waiting : state,
        )
          ..interrupted = state == AiCardState.running
          ..allServers = j['all_servers'] == true;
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
        )
          ..undone = j['undone'] == true
          ..offset = j['offset'] as int? ?? 0
          ..rest = [
            if (j['rest'] case final List l)
              for (final c in l)
                AiCall.fromJson(c) ?? AiCall(method: '?', api: '/'),
          ]
          ..carry = (j['carry'] as List?)?.cast<Object?>() ?? const []
          ..carryExtra =
              (j['carry_extra'] as Map?)?.cast<String, Object?>() ?? const {}
          ..fromDisk = true;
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
          _log(e.id, 'interrupted: the app was closed'
              '${e.changes ? '' : ', waits for the card again'}');
          if (e.changes) {
            // Часть могла примениться: повторять нельзя, модель проверит.
            e.state = AiCardState.done;
            _next.add({
              'type': 'results',
              'run': e.id,
              'results': [
                ...e.carry,
                for (final _ in e.calls)
                  {
                    'status': 0,
                    'body': {
                      'error': 'the app was closed while the batch was running; '
                          'read the state to see what was applied',
                    },
                  },
                for (final _ in e.rest)
                  const AiCallResult.skipped().toJson(),
              ],
              ...e.carryExtra,
            });
          } else {
            e
              ..state = AiCardState.waiting
              ..interrupted = true;
          }
        }
        return e;
      case 'stopped':
        return AiStoppedEntry();
      case 'resumed':
        return AiResumedEntry();
      case 'asks_first':
        return AiAsksFirstEntry();
      case 'vpn_back':
        return AiVpnBackEntry(j['error'] as String?);
      case 'saved':
        return AiSavedEntry(_time(j['until']))
          ..elsewhere = j['elsewhere'] == true;
      case 'undone':
        return AiUndoneEntry(
            all: j['all'] == true,
            last: j['last'] == true,
            deleted: j['deleted'] == true,
            note: j['note'] as String);
      case 'later':
        return AiLaterEntry(j['text'] as String, _time(j['at'])!);
      case 'rating':
        return AiRatingEntry(j['good'] as bool?);
      case 'own_refused':
        return AiNoticeEntry(AiNoticeKind.ownModel,
            message: j['message'] as String,
            detail: j['detail'] as String,
            model: '${j['model'] ?? ''}',
            modelLimit: j['limit'] == true,
            noConnection: j['no_connection'] == true,
            askServer: j['ask_server'] == true,
            retryAt: _time(j['retry_at']))
          ..path = AiModelPath.fromJson(j['path']);
      default:
        throw FormatException('entry ${j['t']}');
    }
  }

  // ─── действия человека ───

  bool get _linksOpen => permissions.bypass || permissions.links;

  /// Ссылки сообщения, о которых надо спросить до отправки.
  Future<List<String>> linksToAsk(String text) async {
    if (_linksOpen || !text.contains('://')) return const [];
    await _collect();
    return _labels.linksToAsk(text);
  }

  /// Ответ человека о них; [always] — больше не спрашивать.
  Future<void> decideLinks(List<String> links,
      {required bool send, bool always = false}) async {
    _labels.decide(links, send: send);
    if (send && always) await _all.setPermissions(permissions.copyWith(links: true));
  }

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
          e is AiNoticeEntry &&
              const {AiNoticeKind.undoAllFailed, AiNoticeKind.undoLastFailed}
                  .contains(e.kind))
      ..add(AiUserEntry(text));
    if (title.isEmpty) title = aiChatTitle(_labels.withoutOwnKeys(text));
    _last ??= now();
    _reopen();
    _all._trim();
    _all._poll.reset();
    _next.add({'type': 'message', 'text': text});
    _all._moveLine();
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
        _log(e.id, 'the card is dropped: ${_halted ? 'Stop' : 'a new message'}');
        // Первая часть выполнена: её ответы помощник ещё не видел.
        if (e.offset > 0) _finishDeclined(e);
      }
    }
  }

  bool _again = false;

  Future<void> retry() async {
    if (_busy || locked || readOnly != null) return;
    if (_unchecked) await _lateCheck();
    await _pump();
  }

  /// После отказа своей модели: обычный режим и тот же вопрос.
  Future<void> backToRegular() async {
    if (_busy) return;
    await _all.setOwnOn(false);
    await retry();
  }

  /// Человек вернулся в чат, а чтения прервало закрытие приложения: они идут
  /// дальше сами, если разрешены без вопроса, и об этом сказано строкой.
  /// Изменения сами не повторяются никогда. За чтениями в том же ответе стоит
  /// изменение — ждём кнопки: открыть чат не значит разрешить его.
  Future<void> resumeReads() async {
    if (_compressWaits && !_typed && !_busy && !_working && !locked) {
      return retry();
    }
    if (!canWrite || _busy || _working || _unchecked || _typed) return;
    if (_asks.any(_isChange)) return;
    for (final e in entries.reversed.toList()) {
      switch (e) {
        case AiRunEntry(interrupted: true, state: AiCardState.waiting)
            when !e.changes && !AiBatchRunner.needsCard(e.rest):
          if (!await _isFree(e) || _busy || _working || _typed) return;
          e.interrupted = false;
          _log(e.id, 'goes on: the chat is open again');
          entries.insert(entries.indexOf(e), AiResumedEntry());
          return approveRun(e);
        case AiDataEntry(interrupted: true, state: AiCardState.waiting):
          if (!_granted.containsAll(e.what)) return;
          e.interrupted = false;
          entries.insert(entries.indexOf(e), AiResumedEntry());
          return _giveData(e);
        default:
      }
    }
  }

  Future<void> approveData(AiDataEntry e) async {
    if (e.state != AiCardState.waiting || _busy) return;
    _consent.addAll(e.what);
    await _giveData(e);
  }

  /// Согласие здесь не запоминается: его даёт только кнопка.
  Future<void> _giveData(AiDataEntry e) async {
    final turn = _turn = _turn + 1;
    _halted = false;
    await _sendData(e);
    if (turn == _turn || _typed) await _pump();
  }

  /// Сжатие прервали закрытием приложения или обрывом: сервер отдаст готовый
  /// итог.
  bool get _compressWaits => switch (_step) {
        final s? => s.isCompress && !s.stopped,
        _ => false,
      };

  /// Просьба из очереди, в которой есть изменение.
  static bool _isChange(Map<String, dynamic> ask) =>
      ask['calls'] is List &&
      AiBatchRunner.needsCard([
        for (final c in ask['calls'] as List)
          AiCall.fromJson(c) ?? AiCall(method: '?', api: '/'),
      ]);

  Future<void> declineData(AiDataEntry e) async {
    if (e.state != AiCardState.waiting || _busy) return;
    e.state = AiCardState.cancelled;
    _next.add(_declined(e.what));
    await _pump();
  }

  Future<void> approveRun(AiRunEntry e) async {
    if (e.state != AiCardState.waiting || _busy || _working) return;
    if (e.changes && !await _stepChecked(e)) return;
    if (e.state != AiCardState.waiting || _busy || _working || _dead) return;
    final turn = _turn = _turn + 1;
    _halted = false;
    await _execute(e);
    if (turn == _turn || _typed) await _pump();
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
        _working ||
        _dead) {
      return;
    }
    final turn = _turn = _turn + 1;
    _halted = false;
    await _execute(e, disable: true);
    if (turn == _turn || _typed) await _pump();
  }

  /// Новые изменения — только когда прошлые проверены: их снапшот иначе
  /// заменился бы состоянием, в котором связи уже нет.
  Future<bool> _stepChecked(AiRunEntry card) async {
    final keeper = _all._keeper;
    if (keeper != null && keeper._unchecked) {
      final epoch = _epoch;
      if (!await _takeTurn(() =>
          epoch != _epoch || card.state != AiCardState.waiting || _typed)) {
        return false;
      }
      try {
        if (keeper == this) {
          await _lateCheckNow();
        } else {
          _setPhase(AiGuardPhase.checking);
          await keeper._checkForOther();
        }
      } finally {
        if (keeper != this) _setPhase(AiGuardPhase.idle);
        _passTurn();
      }
      if (_dead) return false;
      if (card.state != AiCardState.waiting) {
        _resume();
        return false;
      }
    }
    if (_outdated) {
      if (card.state == AiCardState.waiting && !_busy && !_working) {
        card.state = AiCardState.cancelled;
        _finish(card, _notStarted(card.calls, 409, _outdatedError));
        await _pump();
      }
      return false;
    }
    if (!(_all._keeper?._unchecked ?? false)) return true;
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
    _all._moveLine();
    _log(e.id, 'cancelled at the card');
    if (e.offset > 0) {
      _finishDeclined(e);
    } else {
      _next.add({'type': 'run_cancelled', 'run': e.id});
    }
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
  Future<bool> rate(AiRatingEntry e, {required bool good}) async {
    if (!await _aside({'type': 'rating', 'value': good ? 'good' : 'bad'})) {
      return false;
    }
    e.good = good;
    if (good) {
      _close('rating'); // сервер закрывает сам
    } else if (_by == 'rating') {
      _reopen();
    }
    _all._poll.arm();
    _keep();
    notifyListeners();
    return true;
  }

  /// Отправить событие, на которое модель не отвечает, мимо разговора.
  Future<bool> _aside(_Event event) async {
    if (_busy || _working || _step != null || readOnly != null) return false;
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
    var before = entries.lastOrNull;
    final epoch = _epoch;
    final turn = _turn;
    bool current() => epoch == _epoch;
    bool on() => current() && turn == _turn;
    _busy = true;
    _quiet = quiet;
    _halted = false;
    entries.removeWhere((e) =>
        e is AiNoticeEntry &&
        e.kind != AiNoticeKind.message &&
        e.kind != AiNoticeKind.revoked &&
        !_isStillOffline(e) &&
        !_isUndoNotice(e));
    notifyListeners();
    try {
      while (on()) {
        if (readOnly != null) {
          _settle(); // код отозвали в другом разговоре
          return false;
        }
        if (_step == null && !quiet) {
          await _answerAsks(on);
          if (!on() || _cardWaits) break;
        }
        if (_step == null && !quiet && !_hasToSend) break;
        final step = _step ??
            (quiet
                ? _Step([aside], await _encode([aside]))
                : await _newStep());
        if (!current()) return false;
        if (!on()) {
          _next.insertAll(0, step.events.where((e) => e['type'] != 'start'));
          break;
        }
        _step = step;
        if (!quiet) _keep(); // до отправки: повтор уйдёт теми же байтами
        // До отправки: ответ должен прийти уже через эти изменения.
        // Настройки общие: ответ говорит и об изменениях другого разговора.
        final holder = _holder;
        final turns = _all._turns;
        final live = holder != null && await system.applied(wait: false);
        if (!current()) return false;
        final halt = _cut.future;
        final reply = !on()
            ? null
            : await Future.any<AiChatReply?>(
                [_post(step, on, mark: !quiet), halt.then((_) => null)]);
        if (!current()) return false;
        if (!on()) {
          step.stopped = true;
          break;
        }
        if (reply != null) _last = now();
        // Отказ своей модели ничего не говорит о связи с её поставщиком.
        if (reply != null && (!ownOn || reply.errorCode == null)) {
          final same = _all._turns == turns;
          _linkIsBack(applied: live && (holder == this || same));
          if (holder != null && holder != this && same && holder._calm) {
            holder
              .._linkIsBack(applied: live)
              .._keep();
          }
        }
        final last = reply?.items.lastOrNull;
        _status = last?['type'] == 'status'
            ? '${last!['text'] ?? ''}'.trim()
            : null;
        final used = reply?.usedPct;
        if (used != null && used != _device.usedPct) {
          await _save(_device.copyWith(usedPct: used));
        }
        if (reply == null) {
          for (final id in _resultsIn(step.events)) {
            _log(id, 'the results wait: no answer from the server');
          }
          if (step.isStart) {
            _step = null; // приветствие не важно: человек просто пишет сам
            if (_typed) continue;
            return false;
          }
          if (holder != null && _all._turns == turns) {
            await holder._suspect();
            if (holder != this) holder._armLate();
          }
          if (!current()) return false;
          if (!quiet && !entries.any(_isStillOffline)) {
            entries.add(AiNoticeEntry(AiNoticeKind.offline)
              ..compress = step.isCompress);
          }
          return false;
        }
        final error = reply.errorCode;
        if (step.isCompress &&
            !const {'code_revoked', 'code_required', 'unknown_conversation'}
                .contains(error)) {
          // Отказ номера шага не занимает, разговор прежний.
          _step = null;
          if (error == null && reply.modelRequests.isEmpty) _seq++;
          final outcome = error == null && reply.modelRequests.isEmpty
              ? _outcomeOf(reply.body['compressed'])
              : AiCompressOutcome.failed;
          // Остановленное человек уже не ждёт: сказать только, что вышло.
          if (!step.stopped || outcome == AiCompressOutcome.done) {
            _sayCompressed(outcome);
          }
          before = entries.lastOrNull; // это не ответ помощника
          notifyListeners();
          continue;
        }
        if (step.stopped &&
            (reply.modelRequests.isNotEmpty ||
                error == 'upstream' ||
                (error?.startsWith('own_model') ?? false))) {
          // Сервер шаг не закончил: его события — вместе с новым сообщением.
          _next.insertAll(
              0, step.events.where((e) => e['type'] != 'continue'));
          _step = null;
          continue;
        }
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
          if (!await _onError(error, reply, step, quiet: quiet)) {
            final next = _movedTo;
            _movedTo = null;
            if (next != null) await next._pump();
            return false;
          }
          // Сообщение ждёт: в новом разговоре вместо забытого сервером или
          // после шага, который сервер не принял.
          if (quiet) {
            unawaited(_restart());
            return false;
          }
          return await _restart();
        }
        for (final id in _resultsIn(step.events)) {
          _log(id, 'the results are delivered');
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
        if (step.stopped) {
          _status = null;
          continue; // ответ на остановленное человеку уже не нужен
        }
        if (!on()) break; // остановили, пока записывали: ответ не показывать
        if (error == 'refused') {
          entries.add(AiNoticeEntry(AiNoticeKind.message,
              message: reply.errorMessage));
          continue;
        }
        if (quiet) break;
        await _onItems(reply.items, seq, reply.model);
        if (_status != null) {
          _next.add({'type': 'continue'});
          notifyListeners();
        }
        if (reply.done && !_typed) _armAfter(reply.items);
        _all._poll.reset();
      }
      return current();
    } catch (e, st) {
      AppLog.I.error('[ai-chat] step failed: $e\n$st');
      if (current()) entries.add(AiNoticeEntry(AiNoticeKind.upstream));
      return false;
    } finally {
      if (current()) {
        _busy = false;
        _quiet = false;
        _status = null;
        if (_unchecked) _armLate();
        // Бот остановился: ответил, ждёт карточку или не смог.
        if (!quiet &&
            on() &&
            readOnly == null &&
            !identical(entries.lastOrNull, before)) {
          _unseen = true;
        }
        if (!quiet) _keep();
        notifyListeners();
        // Остановили и сразу написали, пока прежнее сворачивалось.
        if (!on() && _typed) unawaited(_pump());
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
          'stopped' => -1,
          'message' => 2,
          'undone_all' => 1,
          _ => 0,
        };
    final events = [
      // Один на шаг и только вместе с сообщением: так его принимает сервер.
      if (_typed) ..._next.where((e) => rank(e) == -1).take(1),
      for (final k in const [0, 1, 2]) ..._next.where((e) => rank(e) == k),
    ].take(_maxEvents).toList();
    final epoch = _epoch;
    _outdated = false;
    _tellUndo = false;
    final step = _Step(events, await _encode(events));
    // Из очереди — только с готовым шагом: до этого разговор могли записать.
    if (epoch == _epoch) {
      _next.removeWhere((e) =>
          events.any((x) => identical(x, e)) ||
          e['type'] == 'stopped' && events.first['type'] == 'stopped');
    }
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
      // На карточке удаления человек может выбрать «Выключить» — у всего, у чего
      // есть выключатель (`true` — только подписки, серверы и правила).
      'delete_choice': 'all',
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
        'keys': permissions.keys,
      },
      'events': [
        for (final e in events)
          e['type'] == 'message'
              ? {
                  ...e,
                  'text': _labels.maskText('${e['text']}',
                      message: true, open: _linksOpen),
                }
              : {
                  ...e,
                  // Причину называют ядро и система: в ней может быть адрес
                  // подписки.
                  for (final k in _reasonFields)
                    if (e[k] case final String s)
                      k: _labels.maskText(s, links: true),
                },
      ],
    });
  }

  static const _reasonFields = [
    'error',
    'rollback_error',
    'connection_restore_error',
  ];

  /// Очередь моделей ответа на последнее сообщение человека и её сила.
  var _queue = AiModelQueue();
  AiLevel? _queueLevel;
  _Step? _queueStep;

  void _newQueue() {
    _queue = AiModelQueue();
    _queueLevel = _device.own?.level;
  }

  Future<AiChatReply?> _post(_Step step, bool Function() current,
      {required bool mark}) {
    // Повтор того же шага после обрыва очередь не начинает.
    if (!identical(step, _queueStep) &&
        (step.isStart ||
            step.isCompress ||
            step.events.any(_isMessage))) {
      _newQueue();
    }
    _queueStep = step;
    return _exchange(
        step.body,
        mode: () => switch (_mode) {
          final own? => own.withLevel(_queueLevel ?? own.level),
          null => null,
        },
        conversation: _conversation,
        seq: _seq,
        answers: step.answers,
        models: _models,
        queue: _queue,
        patient: step.carriesPhoneAnswer,
        noModel: step.stopped,
        atLeast: step.isCompress ? _compressFor : Duration.zero,
        mark: mark,
        current: current,
      );
  }

  /// Сжатие длится больше минуты.
  static const _compressFor = Duration(minutes: 3);

  /// Сколько раз за шаг телефон спрашивает модель и сколько раз начинает
  /// заново шаг, который сервер потерял.
  static const _maxModelRounds = 60;
  static const _maxLost = 5;

  /// Отправить шаг и дождаться обычного ответа. Со своей моделью сервер
  /// вместо него просит спросить модель: ответы уходят с тем же `seq`.
  Future<AiChatReply?> _exchange(
    String body, {
    required AiOwnModel? Function() mode,
    required String conversation,
    required int seq,
    required Map<String, Map<String, Object?>> answers,
    required AiModelCaller models,
    required AiModelQueue queue,
    required bool Function() current,
    bool patient = false,
    bool checking = false,
    bool noModel = false,
    bool mark = false,
    Duration atLeast = Duration.zero,
  }) async {
    // Шаг доделывает та же модель; другую выбирают на следующий.
    var own = mode();
    List<Map<String, Object?>>? results;
    // Отказ, который сервер не дождался: после `model_lost` уходит ему сразу.
    final failed = <String, Map<String, Object?>>{};
    var asks = const <String>[];
    var lost = 0;
    for (var round = 0; round < _maxModelRounds; round++) {
      // Режим сменили, пока модель думала: шаг начинается заново.
      final now = mode();
      if ((now == null) != (own == null) ||
          now?.serverAsks != own?.serverAsks) {
        own = now;
        results = null;
      }
      final r = await _deliver(
        results == null
            ? _withOwn(body, own)
            : jsonEncode({
                'v': kAiChatProtocol,
                'conversation': conversation,
                'seq': seq,
                'app': _app,
                'delimiter': _labels.delimiter,
                'own_model': own!.forServer,
                'events': const <Object?>[],
                'model_results': results,
              }),
        patient: patient || results != null,
        talk: !checking,
        mark: mark,
        serverAsks: own?.serverAsks ?? false,
        atLeast: atLeast,
        current: current,
      );
      // Опоздавший ответ — тоже расход.
      if (r != null) _all._countServer(conversation, seq, r);
      if (r == null || !current()) return r;
      if (r.errorCode == 'model_lost') {
        if (++lost > _maxLost) break;
        for (final (i, a) in (results ?? const []).indexed) {
          if (!answers.containsKey(asks[i])) failed[asks[i]] = a;
        }
        results = null;
        continue;
      }
      if (r.modelRequests.isEmpty || noModel) return r;
      // Режим сменили или ключ удалили, пока сервер готовил запрос.
      if (own != null && mode() == null) continue;
      if (_all._leaving) return null;
      final asked = own;
      if (asked == null) break;
      asks = [
        for (final q in r.modelRequests)
          sha256.convert(utf8.encode(jsonEncode(q['body']))).toString(),
      ];
      results = await Future.wait([
        for (final (i, q) in r.modelRequests.indexed)
          () async {
            // Номер запроса у повторённого шага другой, тело то же.
            final known = answers[asks[i]] ?? failed.remove(asks[i]);
            if (known != null) return {...known, 'id': q['id']};
            final a = await models.ask(asked, q,
                retry: !checking, conversation: conversation, queue: queue);
            if (a['status'] case final int s when s >= 200 && s < 300) {
              answers[asks[i]] = a;
            }
            return a;
          }(),
      ]);
      if (!current() || _all._leaving) return null;
    }
    return const AiChatReply(errorCode: 'upstream');
  }

  /// Тот же шаг с отметкой режима; повтор даёт те же байты.
  static String _withOwn(String body, AiOwnModel? own) => own == null
      ? body
      : '${body.substring(0, body.length - 1)},'
          '"own_model":${jsonEncode(own.forServer)}}';

  /// Один запрос серверу. [patient] — в нём ответы телефона или модели:
  /// потерять их жалко, обрыв повторяется сам. Срок у всех попыток общий.
  Future<AiChatReply?> _deliver(
    String body, {
    required bool patient,
    required bool talk,
    required bool mark,
    required bool serverAsks,
    required bool Function() current,
    Duration atLeast = Duration.zero,
  }) async {
    final clock = Stopwatch()..start();
    // Сервер сам перебирает модели: до 25 секунд каждую, последнюю — до 50.
    final usual = serverAsks ? _client.stepLimit * 1.6 : _client.stepLimit;
    final limit = usual > atLeast ? usual : atLeast;
    Duration left() => limit - clock.elapsed;
    for (var i = 0;; i++) {
      final r = await _client.chat(_address, _device.token ?? '', body,
          limit: left(), repeated: patient, talk: talk, mark: mark);
      if (r != null ||
          !patient ||
          i >= retryDelays.length ||
          left() <= retryDelays[i] ||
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
        await _all._revoked(reply, by: this);
      case 'rate_limited':
        keep();
        notice(AiNoticeKind.hourLimit);
        _all._lockUntil(reply.retryAt);
      case 'budget_exhausted':
        keep();
        notice(AiNoticeKind.dayLimit);
        _all._lockUntil(reply.retryAt);
      case 'own_model_key' ||
            'own_model_limit' ||
            'own_model_missing' ||
            'own_model_failed' ||
            // Сервис отказал по стране и серверу L×Box, обоими путями.
            'region_unsupported' when code != 'region_unsupported' ||
              reply.error['region'] == true:
        keep();
        _newQueue(); // «Повторить» — снова с первой
        final wait = reply.error['retry_after_s'];
        // Спрашивал сервер — о пути телефона сказать нечего.
        final server = _mode?.serverAsks ?? false;
        final path = server ? null : AiChatController.lostPathOf(reply, _models);
        final e = AiNoticeEntry(AiNoticeKind.ownModel,
            message: reply.errorMessage,
            detail: server
                ? '${reply.error['detail'] ?? ''}'.trim()
                : AiChatController._wordsOf(reply, _models),
            model: server ? '' : _models.lastModel,
            modelLimit: code == 'own_model_limit',
            noConnection: path != null,
            askServer: AiChatController._askServer(_mode, _models, reply),
            retryAt:
                wait is num ? now().add(Duration(seconds: wait.toInt())) : null);
        entries.add(e);
        unawaited((server ? null : path ?? _models.placePath)?.then((p) {
          e.path = p;
          if (entries.contains(e)) _keep();
          notifyListeners();
        }));
      case 'region_unsupported' || 'chat_off':
        // Чат закрыт для страны или выключен владельцем: ответ сервера, а не
        // обрыв. Слова и ответы телефона уйдут со следующим сообщением.
        step.isStart ? _step = null : keep();
        notice(AiNoticeKind.message);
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
      case 'unknown_conversation' when _seq > 1:
        _moveOn([...step.events, ..._next].where(_isMessage).toList(),
            () => notice(AiNoticeKind.message));
      case 'unknown_conversation' || 'bad_request':
        final again = [
          // Шаг отвергнут — повтор дал бы то же самое; уходит только
          // написанное после него.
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

  /// Куда ушли сообщения, которых забытый сервером разговор не принял.
  AiTalk? _movedTo;

  /// Сервер разговора больше не знает: он остаётся для чтения, а [messages],
  /// которых сервер не принял, уходят в новый.
  void _moveOn(List<_Event> messages, void Function() say) {
    _gone = true;
    final held = _held;
    _held = null;
    _settle();
    say();
    if (messages.isEmpty) {
      _unseen = true;
      if (held != null) _all._heir._inherit(held);
      return;
    }
    final mine = entries.whereType<AiUserEntry>().toList();
    final moved = mine.skip(max(0, mine.length - messages.length)).toList();
    entries.removeWhere(moved.contains);
    final t = _movedTo = _all._add(AiTalk._(_all));
    if (held != null) t._inherit(held);
    t
      ..entries.addAll(moved)
      ..title = aiChatTitle(_labels.withoutOwnKeys(moved.firstOrNull?.text ?? ''))
      ..draft = draft
      .._last = now()
      .._next.addAll(messages);
    draft = '';
    if (!_asked) title = '';
    _keep();
    if (_all._now == this) _all._show(t);
    if (!_asked) _bury();
    _all._trim();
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
    String? model,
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
      entries.add(AiAnswerEntry(texts.join('\n\n'), opens, seq, _labels,
          model: model));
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
        free ? AiCardState.running : AiCardState.waiting)
      ..allServers = item['full'] == true;
    entries.add(entry);
    if (free) await _sendData(entry);
  }

  Future<void> _sendData(AiDataEntry e) async {
    final epoch = _epoch;
    e.state = AiCardState.running;
    notifyListeners();
    final room = _room;
    final data = await _snapshot.build(e.what,
        allServers: e.allServers, room: room);
    if (epoch != _epoch) return;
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
    _log(id, 'received, ${_sizeOf(calls)}');
    final refused = _runner.refuse(calls, _granted);
    if (refused != null) {
      _log(id, 'refused by the app');
      _results(id, refused);
      return;
    }
    if (_outdated && AiBatchRunner.needsCard(calls)) {
      _log(id, 'not started: the settings were undone');
      _results(id, _notStarted(calls, 409, _outdatedError));
      return;
    }
    // Прошлая пачка этого же ответа осталась без проверки связи.
    if (_unchecked && AiBatchRunner.needsCard(calls)) {
      _log(id, 'not started: the connection is not checked');
      _results(id, _notStarted(calls, 503,
          'not started: the connection to the assistant is not checked after '
          'the previous changes'));
      return;
    }
    final lost = item['lost'];
    final parts = AiBatchRunner.needsCard(calls) ? aiBatchParts(calls) : [calls];
    final entry = AiRunEntry(id, parts.first, lost is String ? lost.trim() : '',
        _labels, AiCardState.waiting,
        noRollback: item['no_rollback'] == true)
      ..rest = [for (final p in parts.skip(1)) ...p];
    await _offer(entry);
  }

  /// Показать карточку; [free] — выполнить, не спрашивая.
  Future<void> _offer(AiRunEntry entry, {bool? free}) async {
    entries.add(entry);
    if (entry.deletes) await _offerDisable(entry);
    final go = free ?? await _isFree(entry);
    // Пока сверяли ключи, человек мог написать: карточка уже снята.
    if (go && entry.state == AiCardState.waiting) {
      await _execute(entry);
    } else if (entry.state == AiCardState.waiting) {
      _log(entry.id, 'waits for the card, ${_sizeOf(entry.calls)}');
    }
  }

  Future<bool> _isFree(AiRunEntry e) async {
    final p = permissions;
    return e.changes
        ? (p.bypass || p.change) &&
            !e.dangerous &&
            !e.noRollback &&
            // Об этих двух спрашивают и при Bypass.
            !e.calls.any(aiAsksRemoteAccess) &&
            (p.keys || !await _sendsKeyAway(e.calls, newFree: p.bypass))
        : p.bypass || p.api;
  }

  /// Ключ уйдёт не туда, где он уже используется: вызов ставит его рядом с
  /// адресом, которого нет в записи его сервера. Без права
  /// на это — вопрос.
  /// Правка самого сервера (MTU, SNI, порт) вопроса не требует.
  ///
  /// [newFree] — ключ, только что созданный самим приложением и нигде ещё не
  /// стоящий, уносить нечего (так при Bypass собирают новый сервер).
  Future<bool> _sendsKeyAway(List<AiCall> calls, {bool newFree = false}) async {
    for (final c in calls) {
      final uses = _labels.usesOf(c.api, c.body);
      if (uses.isEmpty) continue;
      final String api;
      try {
        api = Uri.decodeFull(_labels.restoreApi(c.api));
      } on AiUnknownLabel {
        rethrow;
      } catch (_) {
        return true; // адрес не прочесть — решает человек
      }
      final target = aiAddressesIn(aiWithoutNames(
          '$api'
          ' ${jsonEncode(_labels.restoreBody(c.body))}'));
      for (final u in uses) {
        // Ссылку человек прислал сам — она и есть адрес.
        final home = u.secret.origin == AiSecretOrigin.message
            ? {
                ...u.secret.home,
                // Разговоры прежней версии: адрес только в самой ссылке.
                if (u.secret.home.isEmpty) ...{
                  ...aiAddressesIn(aiWithoutNames(u.secret.value)),
                  aiHostName(aiLinkHost(u.secret.value)),
                },
              }
            : await aiHomeAddresses(u.secret);
        if (home == null && newFree && u.secret.created) continue;
        if (home == null || !home.containsAll(target)) return true;
        // Хост без точки или в другом виде среди адресов не заметен.
        for (final h in u.host.split(', ')) {
          if (h.isNotEmpty && !home.contains(aiHostName(h))) return true;
        }
      }
    }
    return false;
  }

  Future<void> _execute(AiRunEntry e, {bool disable = false}) async {
    // Части одной пачки идут под одной очередью.
    if (!e.changes || _all._changing == this) {
      return await _perform(e, disable: disable);
    }
    final epoch = _epoch;
    final turn = _turn;
    e.state = AiCardState.running;
    notifyListeners();
    if (!await _takeTurn(() => epoch != _epoch || turn != _turn || _typed)) {
      // Остановили или написали раньше, чем дошла очередь.
      e.state = AiCardState.cancelled;
      if (epoch != _epoch) return;
      _log(e.id, 'dropped in the line');
      if (e.offset > 0) _finishDeclined(e);
      _keep();
      return notifyListeners();
    }
    try {
      await _perform(e, disable: disable);
    } finally {
      _passTurn();
    }
  }

  Future<void> _perform(AiRunEntry e, {bool disable = false}) async {
    final epoch = _epoch;
    final turn = _turn;
    // Написал или остановил: дальше начатого действия не идти.
    bool cut() => _typed || turn != _turn;
    final chained = e.chained;
    e.state = AiCardState.running;
    _log(e.id, 'started, ${_sizeOf(e.calls)}');
    _midBatch = e.rest.isNotEmpty;
    _keep(); // приложение могут закрыть посреди изменений
    notifyListeners();
    var extra = const <String, Object?>{};
    List<AiCallResult> r;
    var before = '';
    var live = false, linked = false;
    if (e.changes && chained == null) {
      final why = await _takeOver();
      if (epoch != _epoch) return;
      // Пока ждали очереди, откат в другом разговоре мог отменить и прошлые
      // изменения этого.
      if (_outdated) return _refuse(e, 409, _outdatedError);
      if (why != null) return _refuse(e, 503, why);
    }
    if (e.changes) {
      try {
        before = aiPicksOf(await system.fingerprint());
        // Действует ли уже прошлое — до проверки связи: ответ должен прийти
        // через VPN с этими изменениями.
        live = _held != null && await system.applied();
        // Была ли связь до изменений: не было — откат её не вернёт.
        linked =
            chained?.linked ?? !e.noRollback && await _reachable();
        before = chained?.picks ?? before;
      } catch (x, st) {
        AppLog.I.error('[ai-chat] state before the batch: $x\n$st');
        _refuse(e, 500,
            'nothing was changed: the state could not be read (${x.runtimeType})');
        return;
      }
    }
    // Чат могут выключить посреди пачки: дальше — только с этой записью.
    _Held? held;
    if (e.changes) {
      final fresh = _undo == null;
      // Снимок один — до первого действия пачки.
      final failed = chained != null && _held != null
          ? null
          : await _takeSnapshots(e.id,
              renew: live && linked && e.offset == 0);
      if (chained != null) _held?.print = null;
      if (fresh && _undo != null) {
        final at = entries.indexOf(e);
        entries.insert(at < 0 ? entries.length : at, AiSavedEntry());
        notifyListeners();
      }
      if (failed != null) {
        _refuse(e, 507,
            'nothing was changed: the state could not be saved first ($failed)');
        return;
      }
      if (!_undo!.runs.contains(e.id)) _undo!.runs.add(e.id);
      _armUndo(); // с экрана чата могли уже уйти
      if (!_held!.runs.contains(e.id)) _held!.runs.add(e.id);
      held = _held!
        ..unchecked = linked
        ..picks = before;
      // Без защиты — значит, и потом не отменять это молча.
      if (e.noRollback) held.ask = true;
      _keep();
      await _all._saving; // отметка «не проверено» — на диске раньше изменений
    }
    Object? starts; // отметка после остановки VPN
    Future<List<AiCallResult>> run() => _runner.run(
          e.calls,
          consent: _granted,
          approved: e.changes,
          disable: disable,
          stop: () => turn != _turn,
          onResult: (i, x) {
            if (e.results[i] == null && kAiStopsVpn.contains(e.calls[i].path)) {
              starts = system.vpnStarts();
            }
            e.results[i] = x;
            notifyListeners();
          },
        );
    AiVpnMark? mark;
    AiVpnBackEntry? back;
    Future<void> vpnBack() async {
      if (mark?.status == TunnelStatus.connected) {
        back = await _vpnBack(e, starts);
      }
    }

    try {
      if (held case final h?) {
        mark = await system.vpnMark();
        r = await system.watched(() async {
          final done = await run();
          await vpnBack();
          // Сразу: дальше ждём VPN, и правка за это время — уже человека.
          h.print ??= await system.fingerprint();
          _keep();
          return done;
        }, () {
          // Убьют приложение — на запуске не откатывать молча.
          h.print = _editedPrint;
          _keep();
        });
      } else {
        r = await run();
      }
    } catch (x, st) {
      AppLog.I.error('[ai-chat] batch failed: $x\n$st');
      if (back == null) await vpnBack();
      r = [
        for (final (i, done) in e.results.indexed)
          e.results[i] = done ?? AiCallResult(500, {'error': '${x.runtimeType}'}),
      ];
    }
    // Не пересобралось — изменения не действуют: дальше не идти.
    final whole = r.every((x) => x.ok && (x.rebuild?.status ?? 0) < 400) &&
        back == null &&
        epoch == _epoch;
    // Человек написал, пока часть шла: остальное — уже не то, о чём он просит.
    var next =
        whole && e.rest.isNotEmpty && !cut() ? _nextPart(e, r) : null;
    var free = next != null && await _isFree(next);
    if (cut()) {
      next = null;
      free = false;
    }
    if (held case final h?) {
      if (linked && !free) {
        extra = await _verify(
            [...?chained?.calls, ...e.calls], e.id, h, chained?.mark ?? mark,
            picks: before);
      } else if (!linked && !e.noRollback) {
        extra = const {'rolled_back': false, 'rollback_reason': 'was_offline'};
      }
    }
    e.state = AiCardState.done;
    _log(e.id, 'finished, ${r.where((x) => x.ok).length} of ${r.length} ok'
        '${epoch != _epoch ? ', the conversation is gone' : cut() ? ', then interrupted: ${turn != _turn && !_typed ? 'Stop' : 'a new message'}' : ''}');
    if (epoch != _epoch) {
      _midBatch = false;
      return notifyListeners();
    }
    if (cut()) next = null;
    final kept = extra['rollback_reason'] != 'no_connection';
    if (whole && kept && e.rest.isNotEmpty && next == null) {
      extra = {...extra, 'declined': true};
    }
    if (next != null && kept) {
      next.carryExtra = {...e.carryExtra, ...extra};
      if (free) {
        next.chained = (
          linked: linked,
          picks: before,
          mark: chained?.mark ?? mark!,
          calls: [...?chained?.calls, ...e.calls],
        );
      }
      _saveAnswers(e.id, jsonEncode(next.carry));
      e.rest = const []; // они теперь у следующей части
      await _offer(next, free: free);
      return notifyListeners();
    }
    if (back case final b?) {
      entries.add(b);
      extra = {
        ...extra,
        'connection_restored': b.error == null,
        'connection_restore_error': ?b.error,
      };
    }
    _finish(e, r, extra);
    notifyListeners();
  }

  /// Следующая часть пачки после [e], которая выполнена с ответами [r].
  AiRunEntry _nextPart(AiRunEntry e, List<AiCallResult> r) {
    final parts = aiBatchParts(e.rest);
    return AiRunEntry(
        e.id, parts.first, e.lost, e.labels, AiCardState.waiting,
        noRollback: e.noRollback)
      ..offset = e.offset + e.calls.length
      ..rest = [for (final p in parts.skip(1)) ...p]
      ..carry = [...e.carry, for (final x in r) x.toJson()];
  }

  /// Пачка кончилась на части [e]: ответы всех частей — одним событием, до
  /// остальных вызовов дело не дошло.
  void _finish(AiRunEntry e, List<AiCallResult> r,
      [Map<String, Object?> extra = const {}]) {
    _results(
        e.id,
        [...r, for (final _ in e.rest) const AiCallResult.skipped()],
        {...e.carryExtra, ...extra},
        e.carry);
    if (!_midBatch && e.offset == 0) return;
    _midBatch = false;
    // Снимок держали ради следующей части.
    if (_held != null && !_unchecked) {
      unawaited(() async {
        final applied = await system.applied();
        if (_held != null && !_unchecked && !_midBatch && !_working) {
          _checked(applied: applied);
          _keep();
        }
      }());
    }
  }

  /// Человек отказался от части [e]; прошлые выполнены.
  void _finishDeclined(AiRunEntry e) => _finish(
      e,
      [for (final _ in e.calls) const AiCallResult.skipped()],
      const {'declined': true});

  /// Пачка [e] выключила VPN и встала на ошибке, не дойдя до своего
  /// включения: выполнить его. Одна попытка. `null` — возвращать нечего или
  /// VPN уже трогал человек.
  Future<AiVpnBackEntry?> _vpnBack(AiRunEntry e, Object? starts) async {
    bool reached(int i) => !(e.results[i]?.skipped ?? true);
    // До своего включения пачка не дошла — значит, раньше была ошибка: вызова
    // или пересборки конфига.
    var stop = -1, start = -1;
    for (final (i, c) in e.calls.indexed) {
      if (kAiStopsVpn.contains(c.path) && reached(i)) {
        stop = i;
        start = -1;
      } else if (stop >= 0 && start < 0 && kAiStartsVpn.contains(c.path)) {
        start = i;
      }
    }
    if (start < 0 || reached(start)) return null;
    if (e.results[stop]?.body case {'already_stopped': true}) return null;
    if (!await system.vpnLeftOff(starts)) return null;
    final c = e.calls[start];
    final wait = Uri.parse(c.api).queryParameters.containsKey('wait');
    AppLog.I.info('[ai-chat] the batch stopped with the VPN off: starting it');
    try {
      final r = (await _runner.run([
        AiCall(
            label: c.label,
            method: c.method,
            api: wait ? c.api : '${c.api}${c.api.contains('?') ? '&' : '?'}wait=30',
            body: c.body),
      ], consent: _granted, approved: true, asBuilt: true))
          .single;
      if (r.ok) return AiVpnBackEntry();
      return AiVpnBackEntry(switch (r.body) {
        {'reason': final String s} => s,
        {'error': {'message': final String s}} => s,
        {'error': final String s} => s,
        _ => 'HTTP ${r.status}',
      });
    } catch (x) {
      return AiVpnBackEntry('${x.runtimeType}');
    }
  }

  /// Пачку не начинали.
  void _refuse(AiRunEntry e, int status, String error) {
    final r = _notStarted(e.calls, status, error);
    for (final (i, x) in r.indexed) {
      e.results[i] = x;
    }
    e.state = AiCardState.done;
    _log(e.id, 'not started ($status)');
    _finish(e, r);
    notifyListeners();
  }

  /// Отпечаток, который не совпадёт ни с одним: среди отменяемого есть правки
  /// человека.
  static const _editedPrint = 'edited';

  static List<AiCallResult> _notStarted(
          List<AiCall> calls, int status, String error) =>
      [
        for (var i = 0; i < calls.length; i++)
          i == 0
              ? AiCallResult(status, {'error': error})
              : const AiCallResult.skipped(),
      ];

  /// `null` — сняты; иначе почему нет. `ai_step` остаётся прежним, пока
  /// прошлые изменения не заработали с проверенной связью ([renew]).
  Future<String?> _takeSnapshots(String run, {required bool renew}) async {
    try {
      final h = _held;
      final old = h != null && now().difference(h.since) > _heldFor;
      // Правил между шагами: вместе с ними его правки молча не стирать.
      // Включённый или выключенный VPN — не правка, но повод спросить.
      final later = h == null ? '' : await system.fingerprint();
      final was = h?.print;
      final edited =
          h != null && (was == null || aiEdited(was, later, vpn: false));
      final touched = was != null && aiEdited(was, later, vpn: true);
      if (_undo == null) {
        final at = now();
        final before = await _releaseUndo();
        await system.take(SnapshotService.aiStart);
        _undo = (since: at, runs: []);
        for (final e in before) {
          e.elsewhere = true;
        }
        if (before.isNotEmpty) _all._keepAwake();
      }
      // Вторая часть той же карточки: снимок перед карточкой уже есть.
      if (_lastStep?.run != run) {
        _lastStep = null; // прежний снимок перезаписывается
        final at = now();
        await system.take(SnapshotService.aiLast);
        _lastStep = (since: at, run: run);
      }
      if (h == null || renew || old) {
        final at = now();
        await system.take(SnapshotService.aiStep);
        _held = _Held(at);
      } else {
        h
          ..print = edited ? _editedPrint : null
          ..ask = h.ask || touched;
      }
      return null;
    } catch (e) {
      AppLog.I.error('[ai-chat] snapshot not taken: $e');
      return '${e.runtimeType}';
    }
  }

  // ─── проверка связи и откат ───

  /// После изменений: связь есть — всё; пропала — вернуть как было.
  /// [picks] — серверы, выбранные до пачки.
  /// [calls] — вызовы пачки [run] с прошлой проверки.
  Future<Map<String, Object?>> _verify(
      List<AiCall> calls, String run, _Held h, AiVpnMark? mark,
      {required String picks}) async {
    try {
      _setPhase(AiGuardPhase.checking);
      final vpnCalled = calls.any((c) => _vpnPaths.contains(c.path));
      if (vpnCalled) await Future<void>.delayed(times.vpnGrace);
      final starting = calls.any((c) => c.path.startsWith('/action/start-vpn'));
      final vpnMoved =
          mark != null && await system.vpnSettled(mark, starting: starting);
      final settled = await system.fingerprint();
      // Пачка сорвалась раньше отпечатка: правки не замечены, но и не
      // исключены.
      if (h.print == null) h.ask = true;
      final print =
          h.print = aiPrintOf(settings: h.print ?? settled, later: settled);
      _keep();
      var applied = await system.applied();
      var link = await _checkLink();
      if (link == AiLink.ok && (vpnCalled || vpnMoved)) {
        // Первый ответ мог пройти ещё прежним путём.
        await Future<void>.delayed(times.vpnGrace);
        if (mark != null) await system.vpnSettled(mark);
        applied = await system.applied();
        link = await _checkLink();
      }
      switch (link) {
        case AiLink.ok:
          _checked(applied: applied);
          return const {};
        case AiLink.noNetwork:
          return const {}; // проверка отложена
        case AiLink.lost:
          // VPN работает по-прежнему без этих изменений: дело не в них.
          // Защита остаётся — они ещё начнут действовать.
          if (!applied &&
              !vpnCalled &&
              !vpnMoved &&
              aiPicksOf(print) == picks &&
              !calls.any(_actsAtOnce)) {
            _checked(applied: false);
            return const {};
          }
          final edited = await _editedSince(h);
          if (h.ask || edited) {
            _askUndo(edited: edited);
            return {
              'rolled_back': false,
              'rollback_reason': 'no_connection',
              'rollback_error': edited
                  ? 'the person changed the settings meanwhile and decides '
                      'whether to undo'
                  : 'the person decides whether to undo',
            };
          }
          return await _rollBack(current: run);
      }
    } catch (x, st) {
      AppLog.I.error('[ai-chat] link check: $x\n$st');
      return const {};
    } finally {
      _setPhase(AiGuardPhase.idle);
    }
  }

  /// Действует на работающий VPN сразу, а не через сохранённый конфиг.
  static bool _actsAtOnce(AiCall c) =>
      c.method != 'GET' &&
      (c.path.startsWith('/action/') && c.path != '/action/rebuild-config' ||
          c.path.startsWith('/assistant/') ||
          c.path.startsWith('/impair/') ||
          c.path.startsWith('/snapshots'));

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

  /// Менял ли человек с последней пачки то, что откат сотрёт.
  Future<bool> _editedSince(_Held h) async =>
      h.print != null &&
      aiEdited(h.print!, await system.fingerprint(), vpn: false);

  /// Откатывать ли, решает человек. [edited] — вместе с изменениями помощника
  /// пропадут и его правки.
  void _askUndo({required bool edited}) {
    entries.removeWhere(_isUndoNotice);
    _dropInterrupted();
    entries.add(AiNoticeEntry(
        edited ? AiNoticeKind.undoAsk : AiNoticeKind.undoAskPlain));
    _unseen = true;
    _keep();
  }

  /// Ответит ли помощник. Только наш сервер: пропал поставщик своей модели —
  /// изменения остаются (владелец, 23.12.2026).
  Future<bool> _reachable() => _client.ping(_address);

  /// Ждать ответа помощника. Нет сети вовсе — ждать её, но не дольше срока.
  Future<AiLink> _checkLink() async {
    var clock = Stopwatch()..start();
    var tries = 0;
    while (true) {
      if (await _reachable()) return AiLink.ok;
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

  static bool _isStillOffline(AiChatEntry e) =>
      e is AiNoticeEntry && e.kind == AiNoticeKind.stillOffline;

  /// Вместо «нет связи с сервером»: кнопка у них одна и та же.
  void _sayStillOffline() {
    entries
      ..removeWhere(
          (e) => e is AiNoticeEntry && e.kind == AiNoticeKind.offline)
      ..add(AiNoticeEntry(AiNoticeKind.stillOffline));
  }

  static bool _isUndoNotice(AiChatEntry e) =>
      e is AiNoticeEntry &&
      const {
        AiNoticeKind.undoFailed,
        AiNoticeKind.undoAllFailed,
        AiNoticeKind.undoLastFailed,
        AiNoticeKind.undoAsk,
        AiNoticeKind.undoAskPlain,
      }.contains(e.kind);

  /// Начало пачки отменено: её часть, которая ждёт человека, уже ни к чему.
  void _dropParts(List<String> runs) {
    for (final e in entries.whereType<AiRunEntry>().toList()) {
      if (e.offset == 0 ||
          e.state != AiCardState.waiting ||
          !runs.contains(e.id)) {
        continue;
      }
      e.state = AiCardState.cancelled;
      _midBatch = false;
      _finish(e, _notStarted(e.calls, 409, _outdatedError));
    }
  }

  /// Вернуть состояние `ai_step`: отменяются все шаги после него. Ответ — поля
  /// события `results` пачки [current]; об остальных помощнику сообщается
  /// здесь: неотправленные результаты дополняются, о прочих — событие.
  Future<Map<String, Object?>> _rollBack({String? current}) async {
    final h = _held!;
    _setPhase(AiGuardPhase.restoring);
    entries.removeWhere(_isUndoNotice);
    try {
      final note = await system.restore(SnapshotService.aiStep);
      _markUndone(h.runs, note ?? '',
          deleted: h.runs.isEmpty && h.others.isEmpty);
      if (_deleted) _all._tellOfDeleted(note ?? '');
      // Сказано строкой об откате; результаты уйдут со следующим сообщением.
      _dropInterrupted();
      _undo?.runs.removeWhere(h.runs.contains);
      // Состояние «Откатить всё» новее вернувшегося: в нём ещё есть изменения,
      // которые сейчас отменены.
      if (_undo case final u? when u.since.isAfter(h.since)) {
        _clearUndo();
      }
      _clearLast(); // последняя карточка отменена вместе с остальными
      _outdated = true;
      _checked(applied: true);
      _unseen = true;
      final extra = {
        'rolled_back': true,
        'rollback_reason': 'no_connection',
        'rollback_error': ?note,
      };
      try {
        await _tellUndone([...h.runs]..remove(current), extra);
      } catch (x) {
        AppLog.I.error('[ai-chat] undo not reported: $x'); // настройки вернулись
      }
      for (final o in h.others) {
        final t = _all._talks.firstWhereOrNull((t) => t.key == o.chat);
        if (t == null || t == this) continue;
        try {
          await t._undoneElsewhere(o.runs, note ?? '', extra);
        } catch (x) {
          AppLog.I.error('[ai-chat] undo not reported: $x');
        }
      }
      _keep(); // дальше ждать связи, приложение могут закрыть
      _setPhase(AiGuardPhase.checking);
      final link = await _checkLink();
      _logUndo([...h.runs, for (final o in h.others) ...o.runs],
          'the connection was lost', note, link);
      if (link == AiLink.lost) _sayStillOffline();
      return extra;
    } catch (x) {
      AppLog.I.error('[ai-chat] undo failed: ${_batches(h.runs)}, '
          'the connection was lost: $x');
      entries.add(AiNoticeEntry(AiNoticeKind.undoFailed));
      _unseen = true;
      final extra = {
        'rolled_back': false,
        'rollback_reason': 'no_connection',
        'rollback_error': '$x',
      };
      if (current == null) await _tellUndone([?h.runs.lastOrNull], extra);
      return extra;
    } finally {
      _keep();
    }
  }

  static String _batches(Iterable<String> runs) => runs.isEmpty
      ? 'batches of a deleted conversation'
      : 'batches ${[
          for (final r in runs) r.length > 40 ? r.substring(0, 40) : r,
        ].join(', ')}';

  /// Откат — одной строкой: что отменено, почему, вышло ли и есть ли связь.
  static void _logUndo(
          Iterable<String> runs, String why, String? note, AiLink link) =>
      AppLog.I.info('[ai-chat] undone: ${_batches(runs)}, $why; '
          'the settings are back${note == null ? '' : ', the VPN is not'}; '
          'the connection is checked: ${switch (link) {
        AiLink.ok => 'ok',
        AiLink.lost => 'no answer',
        AiLink.noNetwork => 'no network',
      }}');

  void _dropInterrupted() => entries.removeWhere((e) =>
      e is AiNoticeEntry && e.kind == AiNoticeKind.interrupted);

  /// Отметка на карточках пачек [runs] и строка после последней из них.
  /// [deleted] — своих пачек среди отменённых нет: защита досталась от
  /// удалённого разговора.
  void _markUndone(List<String> runs, String note, {bool deleted = false}) {
    var at = entries.length;
    for (final (i, e) in entries.indexed) {
      if (e is AiRunEntry && runs.contains(e.id)) {
        e.undone = true;
        at = i + 1;
      }
    }
    _dropParts(runs);
    entries.insert(
        at, AiUndoneEntry(all: false, note: note, deleted: deleted));
  }

  /// Помощник ответил: связь есть, откатывать нечего.
  void _linkIsBack({required bool applied}) {
    entries.removeWhere((e) =>
        e is AiNoticeEntry &&
        const {
          AiNoticeKind.stillOffline,
          AiNoticeKind.undoAsk,
          AiNoticeKind.undoAskPlain,
          AiNoticeKind.undoFailed,
        }.contains(e.kind));
    if (_held != null) _checked(applied: applied);
  }

  /// Нет ответа, а изменения заработали уже после проверки: VPN перезапустил
  /// человек. Дело может быть и не в них, поэтому решит он.
  Future<void> _suspect() async {
    final h = _held;
    if (h == null || h.unchecked || !await system.applied()) return;
    h
      ..unchecked = true
      ..ask = true;
    _keep();
  }

  void _armLate() {
    _lateTimer?.cancel();
    if (!_unchecked || entries.any(_isUndoNotice)) return;
    _lateTimer = Timer(times.lateEvery, () => unawaited(_lateCheck()));
  }

  /// Отложенная проверка: сеть вернулась позже срока или приложение запустили
  /// заново. С тех пор человек мог сам поменять настройки.
  Future<void> _lateCheck() async {
    if (_dead) return;
    // Настройки сейчас меняет другой разговор: он проверит и эти изменения.
    if (!_unchecked || _busy || _working || _all._changing != null) {
      return _armLate();
    }
    if (entries.any(_isUndoNotice)) return;
    _all._changing = this;
    try {
      await _lateCheckNow();
    } finally {
      _passTurn();
    }
    if (!_dead) _resume();
  }

  /// Очередь к настройкам — у того, кто проверяет.
  Future<void> _lateCheckNow() async {
    final h = _held;
    if (h == null || !h.unchecked || _busy || _working) return;
    if (entries.any(_isUndoNotice)) return;
    final epoch = _epoch;
    if (!await system.hasNetwork()) return _armLate();
    if (_busy || _working || epoch != _epoch || _held != h) return;
    try {
      _setPhase(AiGuardPhase.checking);
      final applied = await system.applied();
      final link = await _checkLink();
      if (epoch != _epoch || _held != h) return;
      switch (link) {
        case AiLink.ok:
          _checked(applied: applied);
          entries.removeWhere(_isUndoNotice);
          _keep();
        case AiLink.noNetwork:
          _setPhase(AiGuardPhase.idle);
          _armLate();
        case AiLink.lost:
          if (!applied && await _notToBlame(h)) {
            _checked(applied: false);
            _keep();
          } else if (h.ask ||
              h.print != null &&
                  aiEdited(h.print!, await system.fingerprint(), vpn: true)) {
            _askUndo(edited: await _editedSince(h));
          } else {
            await _rollBack();
          }
      }
    } catch (x, st) {
      AppLog.I.error('[ai-chat] late link check: $x\n$st');
    } finally {
      _setPhase(AiGuardPhase.idle);
    }
  }

  /// VPN работает по-прежнему без последних изменений: связи нет не из-за них.
  /// То же, что [_verify] решает сразу после пачки.
  Future<bool> _notToBlame(_Held h) async {
    final cards = [
      for (final e in entries)
        if (e is AiRunEntry && h.runs.contains(e.id)) e,
    ];
    final print = h.print;
    return cards.isNotEmpty &&
        {for (final e in cards) e.id}.length == h.runs.length &&
        !cards.any((e) => e.calls.any(_actsAtOnce)) &&
        print != null &&
        h.picks != null &&
        aiPicksOf(print) == h.picks &&
        (await system.vpnMark()).status == TunnelStatus.connected;
  }

  Future<void> _tellUndone(List<String> runs, Map<String, Object?> extra) async {
    bool mine(_Event e) => e['type'] == 'results' && runs.contains(e['run']);
    // Шаг без ответа уходит заново — уже с отметкой. Мог и дойти, только ответ
    // пропал: тогда сервер повторит прежний, и нужно ещё событие.
    final step = _step;
    if (step != null && !_busy && step.events.any(mine)) {
      final events = [
        for (final e in step.events) mine(e) ? {...e, ...extra} : e,
      ];
      final body = await _encode(
          [if (step.withHelp) await _help(), ...events]);
      _step = _Step(events, body)
        ..withHelp = step.withHelp
        ..stopped = step.stopped;
    }
    final told = <Object?>{};
    for (final (i, e) in _next.indexed) {
      if (!mine(e)) continue;
      _next[i] = {...e, ...extra};
      told.add(e['run']);
    }
    final rest = [for (final x in runs) if (!told.contains(x)) x];
    if (rest.isEmpty || extra['rolled_back'] != true) return;
    _next.add({
      'type': 'undone_all',
      'runs': rest,
      'reason': 'no_connection',
      'error': ?extra['rollback_error'],
    });
  }

  /// Кнопка на плашке: откатить то, что не откатилось само.
  Future<void> undoStep() async {
    final h = _held;
    if (h == null || _busy || _working || _all._changing != null) return;
    _all._changing = this;
    try {
      _setPhase(AiGuardPhase.restoring);
      // Плашка о правках молчала, а человек успел что-то поменять.
      if (entries.any((e) =>
              e is AiNoticeEntry && e.kind == AiNoticeKind.undoAskPlain) &&
          await _editedSince(h)) {
        _askUndo(edited: true);
        return;
      }
      await _rollBack();
    } finally {
      _setPhase(AiGuardPhase.idle);
      _passTurn();
    }
    if (!_dead) _resume();
  }

  /// «Откатить всё»: к состоянию до первого изменения разговора.
  Future<void> undoAll() async {
    if (_undo case final u?) {
      await _undoTo(SnapshotService.aiStart, u.since, [...u.runs]);
    }
  }

  /// Откатить только последнюю карточку: прежние изменения остаются.
  Future<void> undoLast() async {
    final l = _lastStep;
    if (l != null && _undo?.runs.lastOrNull == l.run) {
      await _undoTo(SnapshotService.aiLast, l.since, [l.run], last: true);
    }
  }

  /// Вернуть [snapshot], снятый в [since]: отменяются пачки [runs]. Помощник
  /// узнаёт сразу; связи нет — со следующим сообщением.
  Future<void> _undoTo(String snapshot, DateTime since, List<String> runs,
      {bool last = false}) async {
    if (_busy || _working || _all._changing != null) return;
    _all._changing = this;
    try {
      _setPhase(AiGuardPhase.restoring);
      entries.removeWhere(_isUndoNotice);
      final note = await system.restore(snapshot);
      _dropInterrupted();
      if (entries.any(_isStillOffline)) {
        entries.removeWhere(_isStillOffline);
        _again = true; // результаты всё ещё ждут отправки
      }
      for (final e in entries) {
        if (e is AiRunEntry && runs.contains(e.id)) e.undone = true;
      }
      _dropParts(runs);
      entries.add(AiUndoneEntry(all: !last, last: last, note: note ?? ''));
      _next.add({
        'type': 'undone_all',
        'runs': runs,
        if (last) 'scope': 'last',
        'error': ?note,
      });
      _outdated = true;
      _undo?.runs.removeWhere(runs.contains);
      if (!last || (_undo?.runs.isEmpty ?? true)) {
        _clearUndo();
      } else {
        _clearLast();
      }
      _lateTimer?.cancel();
      // `ai_step` старше: в вернувшихся настройках остались изменения, которые
      // ещё не заработали.
      final h = _held;
      final older = h != null && h.since.isBefore(since);
      if (older) {
        h
          ..runs.removeWhere(runs.contains)
          ..unchecked = false
          ..print = h.print == _editedPrint
              ? _editedPrint
              : await system.fingerprint();
      } else {
        _held = null;
        _drop(SnapshotService.aiStep);
      }
      _keep();
      _setPhase(AiGuardPhase.checking);
      final link = await _checkLink();
      _logUndo(runs, last ? 'the person, the last card' : 'the person, all',
          note, link);
      if (link == AiLink.lost) {
        if (older) {
          h
            ..unchecked = true
            ..ask = true;
          _askUndo(edited: await _editedSince(h));
        } else {
          _sayStillOffline();
        }
      } else {
        _tellUndo = _again = true;
      }
    } catch (x) {
      AppLog.I.error('[ai-chat] undo failed: ${_batches(runs)}, '
          '${last ? 'the person, the last card' : 'the person, all'}: $x');
      entries.add(AiNoticeEntry(last
          ? AiNoticeKind.undoLastFailed
          : AiNoticeKind.undoAllFailed));
    } finally {
      _keep();
      _setPhase(AiGuardPhase.idle);
      _passTurn();
    }
    if (!_dead) _resume();
  }

  /// [carry] — ответы прошлых частей этой пачки, они идут первыми.
  void _results(String id, List<AiCallResult> results,
      [Map<String, Object?> extra = const {}, List<Object?> carry = const []]) {
    var left = _room;
    final out = <Object?>[];
    final texts = <String>[];
    final entry = [
      for (final e in entries)
        if (e is AiRunEntry && e.id == id) e,
    ].lastOrNull;
    for (final (k, x) in [...carry, ...results].indexed) {
      final r = x is AiCallResult ? x : null;
      final i = k - carry.length;
      Object? j = r == null ? x : r.toJson();
      var text = jsonEncode(j);
      final size = utf8.encode(text).length;
      if (size > left) {
        final body = {
          'error': 'the batch answer is too large, read this one alone',
          'size': size,
        };
        final status = r?.status ?? (x is Map ? x['status'] : 0);
        j = {'status': status, 'body': body};
        text = jsonEncode(j);
        // Раскрытый шаг показывает то, что ушло помощнику.
        if (r != null && identical(entry?.results.elementAtOrNull(i), r)) {
          entry!.results[i] = AiCallResult(r.status, body);
        }
      } else {
        left -= size;
      }
      out.add(j);
      texts.add(text);
    }
    if (entry != null) _saveAnswers(id, '[${texts.join(',')}]');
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
}
