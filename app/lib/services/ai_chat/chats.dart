part of 'chat_controller.dart';

/// Строка списка «Чаты».
typedef AiChatLine = ({
  String id,

  /// Начало первого вопроса; пусто — его не было.
  String title,

  /// Последний обмен с сервером.
  DateTime last,

  /// Есть то, чего человек не видел.
  bool unseen,

  /// Не видел он ответа, а не просьбы об оценке.
  bool answered,

  /// Помощник работает.
  bool busy,

  /// Карточка ждёт решения человека.
  bool waits,
  AiReadOnly? readOnly,

  /// Закончен.
  bool finished,
  bool canFinish,
});

/// Почему разговор сейчас не сжать или не закончить: ещё нечего, помощник
/// занят, карточка ждёт решения, уже закончен.
enum AiCommandBlock { short, busy, answer, ended }

/// AI-чат: доступ, права, своя модель и список разговоров. Живёт до смерти
/// процесса. Всё, что касается одного разговора, относится к тому, который
/// сейчас на экране, а действие с записью — к её разговору.
class AiChatController extends ChangeNotifier {
  AiChatController({
    AiChatClient? client,
    Future<AiChatStore> Function()? store,
    Future<void> Function()? turnStatisticsOn,
    Future<bool> Function()? statisticsAreOn,
    this.letterDetails = readLetterDetails,
    AiBatchRunner Function(AiSecretLabels, Future<void> Function())? runner,
    this.system = const AiStepSystem(),
    this.times = const AiGuardTimes(),
    AiModelCaller Function()? models,
    this.now = DateTime.now,
    Random? random,
    this.pollAfterVpn = AutoUpdater.postVpnConnectedDelay,
    this.retryDelays = const [
      Duration(seconds: 2),
      Duration(seconds: 5),
      Duration(seconds: 10),
      Duration(seconds: 20),
    ],
  })  : _client = client ?? AiChatClient(),
        _store = store ?? AiChatStore.locate,
        _newModels = models ?? AiModelCaller.new,
        _checks = (models ?? AiModelCaller.new)(),
        _statisticsOn =
            turnStatisticsOn ?? (() => UsageSender.I.setShare(true)),
        statisticsAreOn =
            statisticsAreOn ?? (() async => (await UsageSender.I.state()).share),
        _newRunner = runner ??
            ((labels, collect) =>
                AiBatchRunner(labels: labels, collectSecrets: collect)) {
    _checks.onUsed = _count;
    _poll = _Poll(this, random ?? Random());
  }

  static final AiChatController I = AiChatController();

  final AiChatClient _client;
  late final _Poll _poll;

  /// Письма в чат «L×Box».
  late final letters = AiLetters._(this);
  final Future<AiChatStore> Function() _store;
  final Future<void> Function() _statisticsOn;
  final Future<bool> Function() statisticsAreOn;

  /// Телефон и сводка использования к письму.
  final Future<Map<String, Object?>> Function() letterDetails;

  /// Своя модель: у каждого разговора своя очередь запросов и отдельно
  /// «Проверить».
  final AiModelCaller Function() _newModels;
  final AiModelCaller _checks;
  final AiBatchRunner Function(AiSecretLabels, Future<void> Function())
      _newRunner;

  final AiStepSystem system;
  final AiGuardTimes times;
  final DateTime Function() now;

  /// Опрос не дошёл: повтор через столько после подключения к VPN, как у
  /// подписок.
  final Duration pollAfterVpn;

  /// Изменение могло оборвать связь (перезапуск VPN): результаты шлются сами.
  final List<Duration> retryDelays;

  AiChatDeviceState _device = const AiChatDeviceState();
  bool _loaded = false;
  bool _closed = false;
  bool _addressAsked = false;
  DateTime? _lockedUntil;
  Timer? _unlock;
  bool _disposed = false;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  bool get loaded => _loaded;
  bool get active => _device.active;
  AiPermissions get permissions => _device.permissions;
  int? get usedPct => _device.usedPct;
  AiLevel get level => _device.level;

  /// Чат открыт промокодом — обычный режим доступен.
  bool get hasPromo => _device.active && !_device.ownOnly;

  /// Настроенная своя модель, даже если сейчас включён обычный режим.
  AiOwnModel? get ownModel => _device.own;
  AiOwnModel? get ownDraft => _device.ownDraft;

  /// Отвечает своя модель.
  bool get ownOn => _mode != null;

  AiOwnModel? get _mode {
    final own = _device.own;
    return own != null && (own.on || _device.ownOnly) ? own : null;
  }

  /// Код отозван, пока человек был в чате: переписка на экране остаётся.
  bool get closed => _closed;
  bool get locked => _lockedUntil?.isAfter(DateTime.now()) ?? false;

  // ─── список разговоров ───

  /// Больше разговоров вытесняют самый старый.
  static const kMost = 50;

  final List<AiTalk> _talks = [];
  Iterable<AiTalk> get _awake => _talks.where((t) => !t._asleep).toList();

  /// Разговор на экране; до [load] его нет.
  AiTalk? _shown;
  AiTalk get _now => _shown ??= _fresh();

  // Настройки меняет один разговор за раз.
  /// Чья сейчас очередь: меняет, проверяет связь или откатывает.
  AiTalk? _changing;

  /// Кто ждёт; [_moved] завершается, когда им пора посмотреть снова.
  final List<AiTalk> _line = [];
  Completer<void> _moved = Completer();

  /// Сколько раз очередь отдавали: по нему видно, не меняли ли настройки, пока
  /// шёл запрос.
  int _turns = 0;

  void _moveLine() {
    if (_line.isEmpty) return;
    final was = _moved;
    _moved = Completer();
    was.complete();
  }

  /// У кого снапшот `ai_step`: он на приложение один.
  AiTalk? get _keeper => _talks.firstWhereOrNull((t) => t._held != null);

  void _keepAwake() {
    for (final t in _awake) {
      t._keep();
    }
  }

  AiTalk _add(AiTalk t) {
    _talks.add(t);
    return t;
  }

  /// Пустой разговор: тот, что уже есть, или новый.
  AiTalk _fresh() {
    for (final t in _talks) {
      if (!t._blank) continue;
      if (t._account != _device.account) {
        if (t.entries.isNotEmpty || t._seq > 1) continue;
        t._account = _device.account;
      }
      return t;
    }
    return _add(AiTalk._(this));
  }

  /// Кому достаётся защита изменений ушедшего разговора.
  AiTalk get _heir {
    final t = _shown;
    return t == null || t._dead || t._deleted || t._asleep || t.readOnly != null
        ? _fresh()
        : t;
  }

  /// Новые сверху.
  List<AiChatLine> get chats {
    final all = _talks.where((t) => t.listed).toList()
      ..sort(_newestFirst);
    return [
      for (final t in all)
        (
          id: t.key,
          title: t.title,
          last: t._last ?? now(),
          unseen: t._unseen,
          answered: t._unseen && !t._onlyRating,
          busy: t._busy || t._working,
          waits: t._cardWaits,
          readOnly: t.readOnly,
          finished: t.finished,
          canFinish: t.canFinish,
        ),
    ];
  }

  static final _long = DateTime.fromMillisecondsSinceEpoch(0);
  static int _newestFirst(AiTalk a, AiTalk b) {
    final c = (b._last ?? _long).compareTo(a._last ?? _long);
    return c != 0 ? c : b._saved.compareTo(a._saved);
  }

  /// Непрочитанное хоть где-то.
  bool get unseenAnywhere => _talks.any((t) => t.listed && t._unseen);

  /// Непрочитанное не в том разговоре, который на экране.
  bool get unseenElsewhere =>
      _talks.any((t) => t != _shown && t.listed && t._unseen);

  /// Номер разговора на экране в [chats]; `null` — он ещё пуст.
  String? get chatId => _shown?.listed ?? false ? _shown!.key : null;

  AiTalk? _chat(String id) =>
      _talks.firstWhereOrNull((t) => t.key == id && t.listed);

  /// Показать разговор; начатое в прежнем идёт дальше. `false` — такого нет.
  Future<bool> openChat(String id) async {
    await load();
    final t = _chat(id);
    if (t == null) return false;
    await t._wake();
    if (t._dead || t._deleted) return false; // удалили, пока читали
    _show(t);
    return true;
  }

  /// Пустой разговор на экран; прежний остаётся в списке.
  void newConversation() => _show(_fresh());

  /// Убрать разговор с телефона. Ответ, который ещё в пути, никто не увидит, а
  /// начатое изменение доделывается и проверяется; пропала связь —
  /// откатывается. `false` — такого нет.
  bool deleteChat(String id) {
    final t = _chat(id);
    if (t == null) return false;
    _forgetRecent(t);
    _closeOnServer(t);
    if (_changing != t) {
      if (t == _shown) _show(_fresh());
      t._bury();
      _changed();
      return true;
    }
    t._deleted = true; // остальное сделает _passTurn
    t._unseen = false;
    t.stop();
    if (t == _shown) _show(_fresh());
    t._keep();
    _changed();
    return true;
  }

  /// Удалённый здесь закончить и там: уйдёт с ближайшим опросом.
  void _closeOnServer(AiTalk t) {
    if (!t._pollable || t.finished && t._finishSeq == null) return;
    void add(Object? seq) {
      if (seq is! int || seq < 1 || _disposed || !_device.active) return;
      unawaited(_save(_device.copyWith(closing: [
        ..._device.closing,
        {'conversation': t._conversation, 'seq': seq},
      ])));
    }

    if (!t._asleep) return add(t._finishSeq ?? t._lastSeq);
    // Номер шага — в файле, который сейчас сотрут.
    final zone = Zone.current;
    _onDisk('the last step not read', (s) async {
      final j = await s.readChat(t.key);
      if (j?['seq'] case final int n) {
        zone.run(() => add(j!['step'] == null ? n - 1 : n));
      }
    });
  }

  // ─── показанные сообщения сервера ───

  /// Сервер отдаёт их 30 дней.
  static const _shownFor = Duration(days: 60);

  void _markShown(Iterable<String> ids) {
    if (ids.isEmpty) return;
    final at = now().millisecondsSinceEpoch;
    unawaited(_save(_device.copyWith(shown: {
      for (final MapEntry(:key, :value) in (_device.shown ?? const {}).entries)
        if (at - value < _shownFor.inMilliseconds) key: value,
      for (final id in ids) id: at,
    })).catchError((Object _) {}));
  }

  /// Сборка, где они лежали в файлах разговоров.
  Future<void> _adoptShown(AiChatStore store, Iterable<String> keys) async {
    if (_device.shown != null || keys.isEmpty) return;
    final at = now().millisecondsSinceEpoch;
    final all = <String, int>{};
    for (final key in keys) {
      if ((await store.readChat(key))?['shown'] case final List l) {
        for (final id in l.whereType<String>()) {
          all[id] = at;
        }
      }
    }
    await _save(_device.copyWith(shown: all));
  }

  /// VPN подключился или остановлен.
  void vpnConnected() => _poll.vpnConnected();
  void vpnStopped() => _poll.vpnStopped();

  /// Об удалённом разговоре помощнику не напоминать.
  void _forgetRecent(AiTalk t) {
    if (!_device.recent.contains(t._conversation)) return;
    unawaited(_save(_device.copyWith(recent: [
      for (final c in _device.recent)
        if (c != t._conversation) c,
    ])));
  }

  void _show(AiTalk t) {
    final was = _shown;
    if (was == t) return;
    _shown = t;
    if (was != null && was._blank && was.draft.isEmpty && was._held == null) {
      was._bury();
    }
    t
      .._sweepAnswers()
      ..checkTimers();
    _changed();
  }

  /// Изменения удалённого разговора отменены: сказать об этом ему уже негде.
  void _tellOfDeleted(String note) {
    AppLog.I.warning('[ai-chat] the changes of a deleted conversation were '
        'undone: the connection was lost');
    final t = _shown;
    if (t == null || t._deleted || !t._asked || t._broken) return;
    t
      ..entries.add(AiUndoneEntry(all: false, note: note, deleted: true))
      .._unseen = true
      .._keep();
  }

  /// Сверх [kMost] уходят самые старые, но не тот, что на экране, не тот, где
  /// ждут ответа или человека, и не тот, у которого есть откат.
  void _trim() {
    final all = _talks.where((t) => t.listed).toList()..sort(_newestFirst);
    var extra = all.length - kMost;
    for (final t in all.reversed) {
      if (extra <= 0) return;
      if (t == _shown || t._precious) continue;
      AppLog.I.info('[ai-chat] more than $kMost conversations: '
          'the oldest one is erased');
      t._bury();
      extra--;
    }
  }

  /// Приложение на экране или нет: в фоне сервер ни о чём не спрашиваем.
  void appShown(bool shown) {
    shown ? checkTimers() : letters.keepDraft();
    _poll.appShown(shown);
  }

  /// «Закончить разговор»: новое сообщение откроет его снова.
  Future<void> finishChat(String id) async {
    final t = _chat(id);
    await t?._wake();
    t?.finish();
  }

  /// Код отозван: чат закрыт, переписка остаётся. [by] — где это узнали.
  Future<void> _revoked(AiChatReply r, {AiTalk? by}) async {
    await _save(AiChatDeviceState(
        // Ключ прежний: в разговоры ещё могут написать, а новый промокод
        // подключится с ним же.
        token: _device.token,
        used: true,
        shown: _device.shown,
        poll: _device.poll,
        permissions: _device.permissions,
        server: _device.server,
        relay: _device.relay,
        level: _device.level,
        own: _device.own,
        ownDraft: _device.ownDraft,
        services: _device.services));
    _closed = true;
    _off = true;
    for (final t in _talks.toList()) {
      if (!t._asleep) t._settle();
    }
    final where = by ?? _now;
    where.entries.add(AiNoticeEntry(
        r.errorCode == 'code_revoked'
            ? AiNoticeKind.revoked
            : AiNoticeKind.message,
        message: r.errorMessage));
    if (by == null) where._unseen = true;
    notifyListeners();
  }

  AiTalk _of(AiChatEntry e) =>
      _talks.firstWhereOrNull((t) => t.entries.contains(e)) ?? _now;

  // ─── разговор на экране ───

  List<AiChatEntry> get entries => _shown?.entries ?? [];

  /// Недописанное сообщение: экран чата закрывали, не отправив.
  String get draft => _shown?.draft ?? '';
  set draft(String s) => _now.draft = s;

  /// Бот ответил или ждёт решения, а экрана чата человек с тех пор не видел.
  bool get unseen => _shown?._unseen ?? false;
  void markSeen() => _shown?.markSeen();
  bool get busy => _shown?._busy ?? false;
  AiReadOnly? get readOnly => _shown?.readOnly;

  /// Разговор на экране закончен.
  bool get finished => _shown?.finished ?? false;
  bool get canFinish => _shown?.canFinish ?? false;
  AiCommandBlock? get finishBlock => _now.finishBlock;
  void finish() => _shown?.finish();

  /// «Сжать разговор»: доступно ли и идёт ли.
  bool get canCompress => _shown?.canCompress ?? false;
  AiCommandBlock? get compressBlock => _now.compressBlock;
  bool get compressing => _shown?.compressing ?? false;
  Future<void> compress() => _now.compress();
  bool get canWrite => _shown?.canWrite ?? false;
  String? get status => _shown?._status;
  bool get applying => _shown?.applying ?? false;
  bool get canStop => _shown?.canStop ?? false;
  void stop() => _shown?.stop();
  AiGuardPhase get phase => _shown?._phase ?? AiGuardPhase.idle;
  DateTime? get undoSince => _shown?.undoSince;
  DateTime? get undoLastSince => _shown?.undoLastSince;
  bool get canUndo => _shown?.canUndo ?? false;
  bool get canUndoEarlier => _shown?.canUndoEarlier ?? false;
  bool offersUndo(AiRunEntry e) => _of(e).offersUndo(e);
  bool offersUndoLast(AiRunEntry e) => _of(e).offersUndoLast(e);
  Future<void> undoStep() => _now.undoStep();
  Future<void> undoAll() => _now.undoAll();
  Future<void> undoLast() => _now.undoLast();
  Future<void> send(String raw) => _now.send(raw);
  Future<void> retry() => _now.retry();
  Future<void> backToRegular() => _now.backToRegular();
  Future<List<String>> linksToAsk(String text) => _now.linksToAsk(text);
  Future<void> decideLinks(List<String> links,
          {required bool send, bool always = false}) =>
      _now.decideLinks(links, send: send, always: always);
  Future<void> goViaServer(AiNoticeEntry e) => _of(e).goViaServer(e);
  void notViaServer(AiNoticeEntry e) => _of(e).notViaServer(e);
  Future<void> approveData(AiDataEntry e) => _of(e).approveData(e);
  Future<void> declineData(AiDataEntry e) => _of(e).declineData(e);
  Future<void> approveRun(AiRunEntry e) => _of(e).approveRun(e);
  Future<void> disableRun(AiRunEntry e) => _of(e).disableRun(e);
  Future<void> cancelRun(AiRunEntry e) => _of(e).cancelRun(e);
  Future<bool> report(AiAnswerEntry e) => _of(e).report(e);
  Future<bool> rate(AiRatingEntry e, {required bool good}) =>
      _of(e).rate(e, good: good);
  Future<String?> stepAnswer(AiRunEntry e, int i) => _of(e).stepAnswer(e, i);

  /// Человек вернулся в этот разговор.
  Future<void> resumeReads() async {
    await load();
    await _now.resumeReads();
  }

  /// Текст без ключа своей модели — для файла, который отправляют другим.
  String withoutOwnKey(String text) => _device.own?.hideKey(text) ?? text;

  void checkTimers() {
    for (final t in _awake) {
      t.checkTimers();
    }
  }

  // ─── откат ───

  /// Когда ушли с экрана чата; `null` — человек на нём.
  DateTime? _leftAt;

  /// Сколько экранов чата открыто: разговор стоит поверх списка.
  int _open = 0;

  /// Экран чата или список открыт.
  void entered() {
    _open++;
    _leftAt = null;
    for (final t in _awake) {
      t._entered();
    }
  }

  /// Последний из экранов закрыт: через десять минут разговор считается законченным, и
  /// «Откатить всё» уходит.
  void left() {
    if (_open > 0) _open--;
    if (_open > 0) return;
    _leftAt = now();
    for (final t in _awake) {
      if (t._undo == null) continue;
      t
        .._keep()
        .._armUndo();
    }
  }

  void _drop(String name) => unawaited(system.delete(name).then((_) {},
      onError: (Object e) =>
          AppLog.I.warning('[ai-chat] snapshot $name not deleted: $e')));

  /// Откат, каким его оставил прошлый запуск. Снимки одни на приложение: файлы
  /// двух разговоров могут оба называть их своими, если приложение убили
  /// посреди передачи.
  Future<void> _loadUndo() async {
    AiTalk? held, undo;
    final hasStep = _awake.any((t) => t._held != null) &&
        await system.has(SnapshotService.aiStep);
    final hasStart = _awake.any((t) => t._undo != null) &&
        await system.has(SnapshotService.aiStart);
    for (final t in _awake) {
      if (t._undo case final u?) {
        final other = undo?._undo;
        if (!hasStart ||
            t.readOnly != null ||
            other != null && !u.since.isAfter(other.since)) {
          t._loseUndo();
        } else {
          undo?._loseUndo();
          undo = t;
        }
      }
      if (t._held case final h?) {
        final other = held?._held;
        if (!hasStep ||
            t.readOnly != null ||
            now().difference(h.since) > AiTalk._heldFor ||
            other != null && !h.newerThan(other)) {
          t
            .._held = null
            .._keep();
        } else {
          held
            ?.._held = null
            .._keep();
          held = t;
        }
      }
    }
    if (undo == null) {
      _drop(SnapshotService.aiStart);
      _drop(SnapshotService.aiLast);
      if (held == null) _drop(SnapshotService.aiStep);
    }
  }

  // ─── на диске ───

  /// Ключи самого чата тоже уходят метками.
  String? get _ownKey => _device.own?.key ?? _device.ownDraft?.key;
  Iterable<String> get _ownKeys => [
        ?_device.own?.key,
        ?_device.ownDraft?.key,
        for (final s in _device.services) s.key,
      ];

  void _hideAllOwnKeys() {
    for (final t in _awake) {
      t._hideOwnKeys();
    }
  }

  static String _newAccount() => 'a_${AiTalk._random(12)}';

  /// Сборка с одним разговором поле `account` стёрла: нынешнее включение — то
  /// же, что у разговоров с теми же токеном и кодом. Начатый без кода идёт
  /// дальше с любым.
  String _findAccount(Iterable<AiChatHead> heads) {
    final mine = _device.bound;
    final token = '${mine.split('.').first}.';
    AiChatHead? best;
    for (final h in heads) {
      if (h.account.isNotEmpty &&
          (h.bound == mine || h.bound == token) &&
          h.last > (best?.last ?? -1)) {
        best = h;
      }
    }
    return best?.account ?? _newAccount();
  }

  Future<void>? _loading;

  /// Прочитать с телефона состояние и разговоры. Целиком — только тот, что на
  /// экране, и незаконченные. Сеть не трогает: зовётся и на старте приложения,
  /// чтобы сработали таймеры.
  Future<void> load() => _loading ??= () async {
        final store = await _store();
        _device = await store.read();
        await letters._read(store);
        var heads = const <String, AiChatHead>{};
        try {
          await store.sweepTemporary();
          await store.adoptOld();
          heads = await store.readHeads();
        } catch (e) {
          AppLog.I.error('[ai-chat] conversations not read: ${e.runtimeType}');
        }
        if (_device.active && _device.account == null) {
          await _save(_device.copyWith(account: _findAccount(heads.values)));
        }
        await _adoptShown(store, [
          for (final MapEntry(:key, value: h) in heads.entries)
            if (!h.foreign && !h.broken) key,
        ]);
        for (final MapEntry(:key, value: h) in heads.entries) {
          if (h.foreign) continue;
          _add(AiTalk._(this, key: key))
            .._asleep = !h.broken
            .._broken = h.broken
            .._conversation = h.conversation
            .._readHead(h);
          if (h.broken) _talks.last._last ??= now();
        }
        for (final (t, h) in [for (final t in _talks) (t, heads[t.key]!)]) {
          if (h.pending || h.deleted || h.title.isEmpty) await t._wake();
        }
        if (_device.active) {
          final all = _talks.where((t) => t.listed).toList()
            ..sort(_newestFirst);
          for (final t in all) {
            await t._wake();
            if (!t.listed) continue; // голова ошиблась
            _shown = t;
            break;
          }
        }
        _shown ??= _fresh();
        await _loadUndo();
        for (final t in _awake) {
          // Изменение удалённого разговора ещё не проверено — сначала это.
          if (t._deleted && !t._unchecked ||
              t != _shown && t._blank && t._held == null) {
            t._bury();
          }
        }
        _loaded = true;
        _now._sweepAnswers();
        _trim();
        checkTimers();
        notifyListeners();
        _poll.launched();
        for (final t in _awake) {
          t._armUndo();
          if (t._held case final h?) {
            // Отпечатка нет — приложение закрыли посреди пачки: с тех пор
            // человек ничего менять не мог.
            if (h.print == null) {
              h.print = await system.fingerprint();
              t._keep();
            }
            if (h.unchecked) unawaited(t._lateCheck());
          }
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

  Future<void> _written = Future.value();

  /// Записи идут по одной: настройку меняют и посреди шага, который пишет сам.
  Future<void> _save(AiChatDeviceState s) {
    _device = s;
    final w = _written.then((_) async => (await _store()).write(s));
    _written = w.catchError((_) {});
    return w;
  }

  Future<void> _saving = Future.value();

  /// Записаны и разговоры, и настройки со счётчиком расхода.
  @visibleForTesting
  Future<void> get saved => Future.wait([_saving, _written]);

  /// Запись разговоров — по одной, в порядке вызовов; ждать её не нужно.
  /// Очередь общая, поэтому не в зоне того, кто записывает: её звено не должно
  /// ждать чужого цикла событий.
  void _onDisk(String failed, Future<void> Function(AiChatStore) act) {
    _saving = Zone.root.run(() => _saving.then((_) async {
          try {
            await act(await _store());
          } catch (e) {
            AppLog.I.warning('[ai-chat] $failed: ${e.runtimeType}');
          }
        }));
  }

  void _write(String key, String json) =>
      _onDisk('conversation not saved', (s) => s.writeChat(key, json));

  void _erase(String key) =>
      _onDisk('conversation not erased', (s) => s.eraseChat(key));

  /// Чьи ответы оставлены на диске: чужие стираются при смене разговора.
  String? _answersOf;

  void _pruneAnswers() {
    final own = _shown?._conversation;
    if (own == null || own == _answersOf) return;
    _answersOf = own;
    _onDisk('answers not swept', (s) => s.answers.keepOnly(own));
  }

  /// Своя модель спрошена ещё раз.
  void _count(String model, int tokens, String? conversation,
      {int requests = 1}) {
    if (_device.token == null || _off) return; // выключен, расход стёрт
    unawaited(_save(_device.copyWith(
        usage: _device.usage.plus(model, tokens,
            now: now(),
            from: conversation,
            current: _shown?._conversation ?? '',
            requests: requests))));
    final t = _talks.firstWhereOrNull(
        (t) => !t._asleep && t._conversation == conversation);
    if (t != null) {
      t._used = (
        requests: t._used.requests + requests,
        tokens: t._used.tokens + tokens,
      );
    }
    notifyListeners();
  }

  /// Что уже учтено из ответов сервера: разговор с номером шага → модель.
  final Map<String, Map<String, AiUsed>> _counted = {};

  /// Модель спрашивал сервер: он называет, сколько ушло на шаг всего, и повтор
  /// шага несёт то же число — прибавляется разница.
  void _countServer(String conversation, int seq, AiChatReply r) {
    if (r.ownUsed.isEmpty) return;
    // Прежние шаги не повторяются; рядом с разговором идёт «Проверить».
    if (_counted.length > 20) _counted.remove(_counted.keys.first);
    final counted = _counted.putIfAbsent('$conversation $seq', () => {});
    for (final MapEntry(key: model, value: all) in r.ownUsed.entries) {
      final was = counted[model] ?? kAiNothingUsed;
      final requests = max(0, all.requests - was.requests);
      final tokens = max(0, all.tokens - was.tokens);
      if (requests == 0 && tokens == 0) continue;
      counted[model] = all;
      _count(model, tokens, conversation, requests: requests);
    }
  }

  /// Расход своей модели: всех вместе и каждой за сегодня, и в этом разговоре.
  AiUsed get usedToday => _device.usage.totalOn(now());
  Map<String, AiUsed> get usedTodayByModel => _device.usage.modelsOn(now());
  AiUsed get usedInConversation => _shown?._used ?? kAiNothingUsed;

  // ─── доступ, права, своя модель ───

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
  /// получить. Меняется, когда чат выключили и включили снова, если человек не
  /// писал в «L×Box».
  String? get supportId {
    final t = _device.token;
    if (t == null) return null;
    final h = sha256.convert(utf8.encode(t)).toString().toUpperCase();
    return 'LX-${h.substring(0, 4)}-${h.substring(4, 8)}';
  }

  /// Промокод, введённый на этом телефоне.
  String? get accessCode => _device.code;

  /// Как код пишет сервер: группы по четыре знака через дефис.
  static String _formatted(String code) {
    final c = code.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
    return RegExp('.{1,4}').allMatches(c).map((m) => m[0]).join('-');
  }

  /// Активировать промокод. `null` — успех; иначе ответ с ошибкой, где
  /// `errorCode == null` — нет связи. Чат, уже включённый своей моделью,
  /// переходит в обычный режим, разговор остаётся.
  Future<AiChatReply?> activate(String code) async {
    final r = await _register(code);
    if (r.errorCode != null || !r.ok) return r;
    final talking = _device.active;
    await _save(_device.copyWith(
        active: true,
        account: talking ? null : _newAccount(),
        ownOnly: false,
        own: _device.own?.turned(on: false),
        code: _formatted(code),
        usedPct: r.usedPct ?? 0));
    if (talking) {
      _modeChanged();
      return null;
    }
    await _welcome();
    return null;
  }

  /// Привязать этот телефон на сервере; [code] нет — для своей модели.
  Future<AiChatReply> _register(String? code) async {
    _off = false;
    final token = _device.token ?? AiChatStore.newToken();
    // Токен — на диск до запроса: ответ мог потеряться, повтор идёт с ним же.
    if (_device.token == null) await _save(_device.copyWith(token: token));
    return await _client.activate(_address,
            code: code, token: token, app: _app) ??
        const AiChatReply(ok: false);
  }

  /// Подключить свою модель; выключенный чат этим и включается. Ответ — как у
  /// [activate].
  Future<AiChatReply?> connectOwn(AiOwnModel own) async {
    final talking = _device.active;
    final was = ownOn;
    if (!talking) {
      final r = await _register(null);
      if (r.errorCode != null || !r.ok) return r;
    }
    // Своя модель слабее: каждое изменение — после карточки. Один раз, при
    // подключении; дальше решает человек.
    final first = !talking || _device.own == null;
    final free = permissions.bypass || permissions.change;
    await _save(_device.copyWith(
        active: true,
        account: talking ? null : _newAccount(),
        ownOnly: talking ? null : true,
        permissions: first ? permissions.copyWith(bypass: false, change: false) : null,
        services: _servicesFor(own),
        own: own.turned(on: true)));
    if (talking) {
      if (first && free) _now.entries.add(AiAsksFirstEntry());
      _modeChanged(restart: !was);
    } else {
      await _welcome();
    }
    return null;
  }

  /// Введённое на экране «Своя модель». У подключённой меняется сразу, и
  /// начатый ответ доделывают прежние ключ и модель; до подключения это
  /// черновик, в чате он не работает. Пустое поле подключённый ключ не
  /// стирает, если без него нельзя, а черновик — стирает: иначе убрать его было бы нечем.
  Future<void> keepOwn(AiOwnModel typed) async {
    final own = _device.own;
    if (own == null) {
      final was = _device.ownDraft;
      if (was == null && typed.blank && typed.level == AiLevel.low ||
          _same(was, typed)) {
        return;
      }
      final saving = _save(_device.copyWith(
          services: _servicesFor(typed), ownDraft: typed.turned(on: false)));
      _hideAllOwnKeys();
      return saving;
    }
    final here = typed.provider.place == own.provider.place;
    final next = here && typed.key.isEmpty && typed.needsKey
        ? own.withProvider(typed.provider).withLevel(typed.level)
        : typed;
    if (_same(own, next)) return;
    if (!next.complete) {
      // Другой сервис ещё не дописан: отвечает прежний, введённое не теряется.
      if (here || typed.blank && savedFor(typed.provider) == null) return;
      final saving =
          _save(_device.copyWith(services: _device.servicesWith(typed)));
      _hideAllOwnKeys();
      return saving;
    }
    _device = _device.copyWith(
        services: _servicesFor(next), own: next.turned(on: own.on));
    _hideAllOwnKeys();
    notifyListeners();
    await _save(_device);
  }

  /// Стереть введённое для места [m], к которому чат не подключён.
  Future<void> forgetOwn(AiOwnModel m) {
    final place = m.provider.place;
    return _save(_device.copyWith(
        services: [
          for (final s in _device.services)
            if (s.provider.place != place) s,
        ],
        ownDraft: _device.ownDraft?.provider.place == place
            ? AiOwnModel(provider: m.provider.preset, key: '')
            : null));
  }

  /// Остальные сервисы, когда на экране или в чате теперь [m]: прежний
  /// остаётся при своём ключе.
  List<AiOwnModel> _servicesFor(AiOwnModel m) {
    final was = _device.own ?? _device.ownDraft;
    return [
      for (final s in _device.servicesWith(was))
        if (s.provider.place != m.provider.place) s,
    ];
  }

  /// Что человек уже вводил для этого места; `null` — ничего.
  AiOwnModel? savedFor(AiProvider p) => [
        ?_device.own,
        ?_device.ownDraft,
        ..._device.services,
      ].firstWhereOrNull((m) => m.provider.place == p.place);

  /// Последнее введённое для сервиса [id]: у своего адреса их бывает много.
  AiOwnModel? savedService(String id) => [
        ?_device.own,
        ?_device.ownDraft,
        ..._device.services,
      ].firstWhereOrNull((m) => m.provider.id == id);

  static bool _same(AiOwnModel? a, AiOwnModel b) =>
      a != null &&
      a.provider.same(b.provider) &&
      a.key == b.key &&
      a.viaServer == b.viaServer &&
      a.level == b.level;

  /// Другая сила — со следующего сообщения: начатый ответ доделывают прежние
  /// модели.
  Future<void> setOwnLevel(AiLevel l) async {
    final own = _device.own;
    if (own == null || own.level == l) return;
    _device = _device.copyWith(own: own.withLevel(l));
    notifyListeners();
    await _save(_device);
  }

  /// Выбрать, кто отвечает: своя модель или обычный режим. Действует и посреди
  /// шага: он уйдёт заново по новым настройкам.
  Future<void> setOwnOn(bool on) async {
    final own = _device.own;
    if (own == null || own.on == on || !on && !hasPromo) return;
    _device = _device.copyWith(own: own.turned(on: on));
    _modeChanged();
    await _save(_device);
  }

  int _checkRun = 0;

  /// Бросить «Проверить»: ушли с экрана, ключ удалён.
  void cancelCheck() {
    _checkRun++;
    _checks.cancel();
  }

  /// Удалить ключ своей модели. Есть промокод — чат идёт дальше на нём, нет —
  /// выключается. `false` — нет связи с сервером, ничего не изменилось.
  Future<bool> removeOwn() async {
    if (!hasPromo) return await turnOff();
    if (_device.own == null) return true;
    cancelCheck();
    _device = _device.withoutOwn();
    _modeChanged();
    await _save(_device);
    return true;
  }

  /// [restart] — идущие шаги не ждут ответа своей модели.
  void _modeChanged({bool restart = true}) {
    for (final t in _awake) {
      if (restart) t._models.cancel();
      t
        .._hideOwnKeys()
        .._keep();
    }
    notifyListeners();
  }

  /// «Проверить»: отвечает ли модель и вызывает ли функции. Свой одноразовый
  /// разговор, текущего не касается. Ответ с `check` — успех; иначе ошибка,
  /// где `errorCode == null` — нет связи.
  Future<AiChatReply> checkOwn(AiOwnModel own) async {
    cancelCheck(); // проверка одна: прошлая могла остаться от закрытого экрана
    final run = _checkRun;
    if (!_device.active) {
      final r = await _register(null);
      if (r.errorCode != null || !r.ok) return r;
    }
    final conversation = AiTalk._newConversationId();
    return await _now._exchange(
          jsonEncode({
            'v': kAiChatProtocol,
            'conversation': conversation,
            'seq': 1,
            'app': _app,
            'delimiter': '⟦check⟧',
            'events': [
              {'type': 'check_model'},
            ],
          }),
          mode: () => own,
          conversation: conversation,
          seq: 1,
          answers: {},
          models: _checks,
          queue: AiModelQueue(),
          checking: true,
          current: () => run == _checkRun,
        ) ??
        const AiChatReply(ok: false);
  }

  /// Две проверки для экранов чата: сервер и, со своей моделью, она сама.
  AiLinkCheck newLinkCheck() =>
      AiLinkCheck(
          probeServer: () => _client.probe(_address),
          findPath: _checks.findServerPath,
          findModelPath: _checks.findPath);

  /// Какие модели отдаёт сервис; подмена — для тестов.
  Future<AiModelList> Function(AiOwnModel own) listModels = aiListModels;

  Future<AiModelProbe> probeOwn(AiOwnModel own, String model) async {
    final r = await checkOwn(own.withProvider(own.provider.only(model)));
    return (
      reply: own.serverAsks ? r : r.withDetail(_wordsOf(r, _checks)),
      took: own.serverAsks ? null : _checks.lastTook,
      lostPath: own.serverAsks ? null : checkLostPath(r),
      askServer: _askServer(own, _checks, r),
    );
  }

  static bool _askServer(
          AiOwnModel? own, AiModelCaller models, AiChatReply r) =>
      own != null &&
      own.canViaServer &&
      !own.viaServer &&
      (models.placeRefused || r.error['region'] == true);

  /// Путь, которым «Проверить» не дошла до поставщика; `null` — дошла.
  Future<AiModelPath>? checkLostPath(AiChatReply r) => lostPathOf(r, _checks);

  /// Сервер чата знает только «ответа нет». Было ли соединение, знает телефон.
  static Future<AiModelPath>? lostPathOf(AiChatReply r, AiModelCaller models) =>
      r.error['model_status'] == 0 ? models.lostPath : null;

  /// Слова сервиса об отказе: от сервера чата, а о ключе и доступе — свои.
  static String _wordsOf(AiChatReply r, AiModelCaller models) {
    final sent = '${r.error['detail'] ?? ''}'.trim();
    return sent.isEmpty && const [401, 403].contains(r.error['model_status'])
        ? models.lastWords
        : sent;
  }

  /// Чат включён: статистика, чистый разговор, приветствие.
  Future<void> _welcome() async {
    await _statisticsOn();
    _closed = false;
    final t = _fresh();
    _show(t);
    t._unseen = false;
    notifyListeners();
    // Бот здоровается первым.
    if (t._busy || t.entries.isNotEmpty) return;
    t._next.add({'type': 'start'});
    unawaited(t._pump());
  }

  /// Выключить чат: сервер стирает переписку и освобождает код. `false` —
  /// нет связи, ничего не изменилось.
  Future<bool> turnOff() async {
    _leaving = true;
    try {
      return await _turnOff();
    } finally {
      _leaving = false;
    }
  }

  /// Чат выключают: модель больше не спрашивать, даже если сервер попросит.
  bool _leaving = false;

  /// Чат выключен: опоздавший расход считать некому.
  bool _off = false;

  Future<bool> _turnOff() async {
    cancelCheck();
    for (final t in _talks) {
      t._models.cancel(); // не дожидаясь сервера: запросы платит человек
    }
    final token = _device.token;
    if (token != null) {
      final r = await _client.deactivate(_address, token);
      if (r == null) return false;
      final e = r.errorCode;
      if (e != null && e != 'code_required' && e != 'code_revoked') return false;
    }
    // Права — снова по умолчанию: своя модель могла их выключить.
    // Ключ устройства остаётся, если им подписаны письма в «L×Box».
    await _save(AiChatDeviceState(
        token: letters._wrote ? token : null,
        poll: letters._wrote ? _device.poll : null,
        shown: _device.shown,
        server: _device.server,
        relay: _device.relay,
        level: _device.level));
    _off = true;
    _changing = null;
    for (final t in _talks.toList()) {
      t
        .._held = null
        .._undo = null
        .._bury('the chat is turned off');
    }
    for (final s in const [
      SnapshotService.aiStart,
      SnapshotService.aiLast,
      SnapshotService.aiStep,
    ]) {
      _drop(s);
    }
    _onDisk('conversations not erased', (s) => s.eraseChats());
    _unlockNow();
    _closed = false;
    _shown = null;
    _show(_fresh());
    return true;
  }

  /// После отзыва: показать ввод кода. Прежние разговоры остаются для чтения.
  void enterAnotherCode() {
    _closed = false;
    _show(_fresh());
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

  void _lockUntil(DateTime? at) {
    if (at == null) return;
    _lockedUntil = at;
    _unlock?.cancel();
    final wait = at.difference(DateTime.now()) + const Duration(seconds: 1);
    _unlock = Timer(wait.isNegative ? Duration.zero : wait, _changed);
  }

  void _unlockNow() {
    _unlock?.cancel();
    _lockedUntil = null;
  }

  /// Значение метки разговора на экране; `null` — такой нет.
  @visibleForTesting
  String? debugRestore(String label) => _now.debugRestore(label);

  @override
  void dispose() {
    _disposed = true;
    _poll.stop();
    _unlock?.cancel();
    for (final t in _talks) {
      t._stopTimers();
    }
    super.dispose();
  }
}
