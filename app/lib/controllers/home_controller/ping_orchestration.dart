part of '../home_controller.dart';

/// Ping / URLTest оркестрация (§040 resolve-chain, §070 cache-gen,
/// §078 explicit order). Вынесено `part`'ом из `home_controller.dart` — та же
/// библиотека и тот же `HomeController`, поведение (concurrency, epoch-cancel,
/// _emit timing, per-group url/timeout snapshot) идентично. Общие с контроллером
/// поля/хелперы объявлены абстрактно; реализацию даёт `HomeController`.
mixin _PingMixin on ChangeNotifier {
  // --- surface, предоставляемая HomeController / другими частями ---
  HomeState get _state;
  CcChannel get _cc;
  Timer? get _autoPingTimer;
  set _autoPingTimer(Timer? value);
  void _emit(HomeState next);
  void _addDebug(DebugSource source, String message);
  Future<void> reloadProxies();

  /// §355 — пересчёт графа detour-зависимостей после свежих замеров.
  /// Реализация — HomeController; ping-пути дёргают после записи delay.
  void _recomputeDependencyHealth();

  /// Single-node URLTest через CommandClient `urlTestOutbound` (§122, unary RPC).
  /// Использует per-group resolved url/timeout (§040) — контекст = `selectedGroup`.
  /// ИНВАРИАНТ результата (§4.6): `error` — единственный признак провала;
  /// `delay==0 && error==''` = успех 0мс (`CcDelayResult.lastDelayValue`).
  Future<void> runNodeUrltest(String nodeTag) async {
    if (!_state.tunnelUp) return;
    // §201 — block дропает трафик: urltest всегда ERR, мерить нечего.
    if (_state.activeModel[nodeTag]?.type == 'block') return; // §311 — срез ядра
    // §718 — узел без маршрута в интернет: URL-тест всегда ERR, строка «no route».
    if (_state.activeModel.hasNoInternetRoute(nodeTag)) return;
    _autoPingRetryTags.remove(nodeTag); // замер человека главнее повтора
    _singlePings[nodeTag] = (_singlePings[nodeTag] ?? 0) + 1;
    final pingBusy = Map<String, String>.from(_state.pingBusy)..[nodeTag] = '…';
    _emit(_state.copyWith(pingBusy: pingBusy));
    final group = _state.selectedGroup;
    final url = pingUrlFor(group);
    final timeoutMs = pingTimeoutFor(group);
    // §349 — Направление снимаем ДО await (как massPingDirection в §325): замер,
    // снятый URL'ом Направления A, не должен уехать в карту Направления B, если юзер
    // переключился за время висящего пинга (до 10с таймаута).
    final directionKey = _state.delayDirectionKey;
    try {
      final r = await _cc.urlTestOutbound(nodeTag, link: url, timeoutMs: timeoutMs);
      final ms = r.lastDelayValue; // ok → delay (вкл. 0мс); fail → -1
      final nextDelay = _delaysWith({nodeTag: ms}, direction: directionKey);
      final nextBusy = _singlePingDone(nodeTag);
      if (r.ok) {
        _emit(_state.copyWith(delayByDirection: nextDelay, pingBusy: nextBusy));
        _addDebug(DebugSource.app, 'URLTest $nodeTag → $url: ${ms}ms');
      } else {
        final msg = ProbeErrorMsg(nodeTag, _probeHost(url), RawMsg(r.error));
        _emit(_state.copyWith(
            delayByDirection: nextDelay, pingBusy: nextBusy, lastError: msg));
        _addDebug(DebugSource.app, msg.renderEn());
        _rescueGroupsSelecting(nodeTag);
      }
    } catch (e) {
      final nextDelay = _delaysWith({nodeTag: -1}, direction: directionKey);
      final nextBusy = _singlePingDone(nodeTag);
      final msg = _formatProbeError(nodeTag, url, e);
      _emit(_state.copyWith(
          delayByDirection: nextDelay, pingBusy: nextBusy, lastError: msg));
      _addDebug(DebugSource.app, msg.renderEn());
      _rescueGroupsSelecting(nodeTag);
    }
    // §355 — одиночный замер мог убить/оживить корень беды.
    _recomputeDependencyHealth();
  }

  /// Одиночные пинги в полёте: узел → сколько. Прогон списка их «PING…» не
  /// снимает, даже если узел входит и в него: надпись держится до ответа.
  final _singlePings = <String, int>{};

  Map<String, String> get _singlePingBusy =>
      {for (final tag in _singlePings.keys) tag: '…'};

  /// Одиночный пинг [tag] ответил: индикаторы без него, если он был последним.
  Map<String, String> _singlePingDone(String tag) {
    final left = (_singlePings[tag] ?? 1) - 1;
    if (left > 0) {
      _singlePings[tag] = left;
    } else {
      _singlePings.remove(tag);
    }
    return {..._state.pingBusy, tag: left > 0 ? '…' : ''};
  }

  /// §325 — записать замеры в карту одного Направления, не трогая остальные.
  /// `null`-значение = удалить ключ (используется при старте mass-ping, где
  /// старое число на время прогона уступает место индикатору `pingBusy`).
  /// [direction] по умолчанию — текущее Направление; mass-ping передаёт снимок,
  /// сделанный на старте прогона (переключение Направления в середине не должно
  /// уводить результаты в чужую карту).
  Map<String, Map<String, int>> _delaysWith(
    Map<String, int?> updates, {
    String? direction,
  }) {
    final key = direction ?? _state.delayDirectionKey;
    final next = Map<String, Map<String, int>>.from(_state.delayByDirection);
    final delays = Map<String, int>.from(next[key] ?? const <String, int>{});
    updates.forEach((tag, ms) {
      if (ms == null) {
        delays.remove(tag);
      } else {
        delays[tag] = ms;
      }
    });
    next[key] = delays;
    return next;
  }

  /// §308 — фейл единичного пинга узла, который сейчас ВЫБРАН какой-то
  /// urltest-группой = эта группа маршрутизирует трафик в мёртвый узел.
  /// Форсим групповой URLTest (тест всех членов + переселект в ядре), чтобы
  /// группа слезла с него сразу, а не на interval-тике ядра (дефолт шаблона
  /// 15m; тик к тому же стоит при screen-off). Для прочих узлов — no-op:
  /// группа не на них, а force-прогон будит suspended-эндпоинты (SPEC 020),
  /// впустую гонять его нельзя. Mass-ping сюда не ходит — его хвост
  /// (`_runAllUrltestGroups`) и так прогоняет все urltest-группы.
  /// Шторм от повторных фейлов гасит ядро: `checking`-CAS делает повторный
  /// прогон при уже идущем тихим no-op.
  void _rescueGroupsSelecting(String nodeTag) {
    if (!_state.tunnelUp) return;
    for (final g in _state.urltestGroups) {
      if (g.selected == nodeTag) {
        _addDebug(DebugSource.app,
            'Ping failed for "$nodeTag" — selected by ${g.tag} → group URLTest');
        unawaited(runGroupUrltest(g.tag));
      }
    }
  }

  /// Человекочитаемое сообщение для UI banner / debug log на ошибку
  /// ping/URLTest операции. Формат: `<target> → <host> — <reason>`.
  /// Reason формируется через [formatUserError] — общий §041 helper.
  ///
  ///   "direct-out → ya.ru — timeout 5.8s"
  ///   "vpn-2 → ya.ru — HTTP 503"
  ///   "direct-out → ya.ru — connection refused"
  static ProbeErrorMsg _formatProbeError(String target, String url, Object e) {
    return ProbeErrorMsg(target, _probeHost(url), formatUserError(e));
  }

  /// Host из ping-URL для `<target> → <host>`-метки; '' если URL невалиден.
  static String _probeHost(String url) {
    if (url.isEmpty) return '';
    try {
      return Uri.parse(url).host;
    } catch (_) {
      return '';
    }
  }

  bool _massPingRunning = false;
  bool get massPingRunning => _massPingRunning;
  int _massPingEpoch = 0;

  // §040: ping/test settings now persisted в SettingsStorage `ping_options`.
  // Resolve chain: per-group override → global storage → template default.
  // _templatePing* кешируются на старте через [reloadPingOptions].
  Map<String, dynamic> _pingOptions = const {};
  String _templatePingUrl = '';
  int _templatePingTimeoutMs = 10000;

  /// Глобальный URL (storage > template fallback). Backward-compat getter —
  /// не setter'ом, мутации только через [SettingsStorage.setGlobalPingUrl] +
  /// [reloadPingOptions].
  String get pingUrl {
    final saved = _pingOptions['url'];
    if (saved is String && saved.isNotEmpty) return saved;
    return _templatePingUrl;
  }

  /// Глобальный timeout ms (storage > template fallback).
  int get pingTimeout {
    final saved = _pingOptions['timeout_ms'];
    if (saved is num && saved > 0) return saved.toInt();
    return _templatePingTimeoutMs;
  }

  /// Resolved URL для конкретной группы: override этой группы > global > template.
  /// `groupTag` пустой/null → equivalent to global [pingUrl].
  String pingUrlFor(String? groupTag) {
    if (groupTag != null && groupTag.isNotEmpty) {
      final groups = _pingOptions['groups'];
      if (groups is Map<String, dynamic>) {
        final override = groups[groupTag];
        if (override is Map<String, dynamic>) {
          final url = override['url'];
          if (url is String && url.isNotEmpty) return url;
        }
      }
    }
    return pingUrl;
  }

  /// Resolved timeout (ms) для группы. См. [pingUrlFor].
  int pingTimeoutFor(String? groupTag) {
    if (groupTag != null && groupTag.isNotEmpty) {
      final groups = _pingOptions['groups'];
      if (groups is Map<String, dynamic>) {
        final override = groups[groupTag];
        if (override is Map<String, dynamic>) {
          final t = override['timeout_ms'];
          if (t is num && t > 0) return t.toInt();
        }
      }
    }
    return pingTimeout;
  }

  /// Перечитывает `ping_options` из SettingsStorage + template defaults.
  /// Зовётся из [init] и из UI dialog'а после save (а также из Debug API
  /// после CRUD). Не уведомляет listeners — values используются on-demand.
  Future<void> reloadPingOptions() async {
    try {
      // §279 — typed PingOptionsModel (defaultTimeoutMs == 0 → «не задан»).
      final opts = (await TemplateLoader.load()).pingOptionsModel;
      _templatePingUrl = opts.defaultUrl;
      _templatePingTimeoutMs =
          opts.defaultTimeoutMs > 0 ? opts.defaultTimeoutMs : 10000;
    } catch (e) {
      _addDebug(DebugSource.app, 'Template load (ping options): $e');
    }
    _pingOptions = await SettingsStorage.getPingOptions();
  }

  /// §713 — параллельность mass ping читается из storage на каждом старте
  /// прогона (`SettingsStorage.getPingConcurrency`, дефолт 10): App Settings
  /// пишет её без доступа к контроллеру, кэш `_pingOptions` тут не годится.

  /// §286 — интервал батч-флаша mass-ping результатов в UI. ~120мс = ~8 ребилдов
  /// в секунду вместо ребилда на каждую из ~150 нод. Достаточно плавно для глаза,
  /// но не грузит главный поток бёрстом notifyListeners.
  static const _massPingFlushMs = 120;

  /// Задача 772 — интервал флаша растёт с числом узлов: каждый флаш — полная
  /// перестройка главной, и на тысяче узлов 8 перестроек в секунду держали
  /// главный поток окна занятым весь прогон (~4 мин). До ~240 узлов — прежние
  /// 120 мс, на тысяче и больше — 500 мс.
  static int _massPingFlushMsFor(int nodes) =>
      (nodes ~/ 2).clamp(_massPingFlushMs, 500);

  /// Запланировать автопинг через 5 сек после connect, если включено в
  /// App Settings (`auto_ping_on_start`, default true). Пингуем только
  /// активную группу (`runMassUrltest` использует `_state.nodes` — ноды
  /// выбранного selector'а). Отменяется при disconnect.
  static const _autoPingDelay = Duration(seconds: 5);
  Future<void> _scheduleAutoPing() async {
    _autoPingTimer?.cancel();
    _cancelAutoPingRetry();
    final enabled =
        await SettingsStorage.getVar('auto_ping_on_start', 'true');
    if (enabled != 'true') return;
    // §141 P1.2c — read-after-await: туннель мог упасть, пока ждали getVar
    // (disconnect-ветка `_handleStatusEvent` уже отменила старый таймер и
    // обнулила _autoPingTimer). Без этого гейта мы пере-создаём таймер на
    // мёртвую сессию — callback его потом отбросит по tunnelUp-проверке, но
    // лишний висящий Timer чище не создавать вовсе.
    if (!_state.tunnelUp) return;
    _autoPingTimer = Timer(_autoPingDelay, () {
      if (!_state.tunnelUp || _state.nodes.isEmpty) return;
      // Человек уже запустил пинг сам: повторный вызов его бы остановил.
      if (_massPingRunning) return;
      unawaited(runMassUrltest(auto: true));
    });
  }

  /// Узлы, у которых ядро само поднимает туннель. Замер такого узла до
  /// подъёма отказывает сразу, поэтому автопинг успевает раньше него.
  static const _selfConnectingTypes = {
    kMasqueClientType,
    'openvpn-client',
    'openconnect',
    'ikev2-client',
    'sstp-client',
  };

  /// Пауза между концом автопинга и повтором.
  @visibleForTesting
  Duration autoPingRetryDelay = const Duration(seconds: 10);

  Timer? _autoPingRetryTimer;

  /// Узлы, которым ещё положен повтор. Отмена подменяет множество: повтор,
  /// который уже идёт, узнаёт об этом по [identical].
  Set<String> _autoPingRetryTags = {};

  @visibleForTesting
  bool get autoPingRetryScheduledForTesting =>
      _autoPingRetryTimer?.isActive ?? false;

  void _cancelAutoPingRetry() {
    _autoPingRetryTimer?.cancel();
    _autoPingRetryTimer = null;
    _autoPingRetryTags = {};
  }

  /// Один повтор замера после автопинга — узлам [_selfConnectingTypes], что не
  /// ответили: туннель за паузу обычно поднимается, а `ERR` висел бы до
  /// следующего пинга. Число меняется только удачным замером, индикатора нет.
  /// Группы второй раз не проверяются. Сворачивание приложения повтор не
  /// отменяет, как и сам начатый пинг (§307).
  void _scheduleAutoPingRetry(
    List<String> nodes, {
    required String direction,
    required String url,
    required int timeoutMs,
  }) {
    _cancelAutoPingRetry();
    final delays = _state.delayByDirection[direction] ?? const {};
    final tags = {
      for (final t in nodes)
        if (delays[t] == -1 &&
            _selfConnectingTypes.contains(_state.activeModel[t]?.type))
          t,
    };
    if (tags.isEmpty || !_state.tunnelUp) return;
    _autoPingRetryTags = tags;
    _autoPingRetryTimer = Timer(
      autoPingRetryDelay,
      () => unawaited(_retryAutoPing(tags, direction, url, timeoutMs)),
    );
  }

  Future<void> _retryAutoPing(
      Set<String> tags, String direction, String url, int timeoutMs) async {
    bool alive() => identical(tags, _autoPingRetryTags);
    final concurrency = await SettingsStorage.getPingConcurrency();
    if (!alive() || tags.isEmpty || !_state.tunnelUp) return;
    _addDebug(DebugSource.app, 'Auto-ping retry (${tags.length} nodes)');
    final ready = <String, int>{};
    void flush() {
      // Узел, который человек тем временем измерил сам, из [tags] выбыл.
      ready.removeWhere((tag, _) => !tags.contains(tag));
      if (!alive() || !_state.tunnelUp || ready.isEmpty) return;
      _emit(_state.copyWith(
        delayByDirection: _delaysWith(ready, direction: direction),
        pingBatchGen: _state.pingBatchGen + 1,
      ));
      ready.clear();
      _recomputeDependencyHealth();
    }

    final flushTimer = Timer.periodic(
        Duration(milliseconds: _massPingFlushMsFor(tags.length)),
        (_) => flush());
    try {
      await _testNodes(tags.toList(),
          alive: alive,
          concurrency: concurrency,
          url: url,
          timeoutMs: timeoutMs, onResult: (tag, ms) {
        if (ms >= 0) ready[tag] = ms;
      });
    } finally {
      flushTimer.cancel();
      flush();
    }
  }

  /// §367 — «автопинг запланирован»: замер отложен на 5с, ждать их в тестах
  /// нечестно (реальное время) и хрупко. Состояния не добавляет — читает сам
  /// таймер.
  @visibleForTesting
  bool get autoPingScheduledForTesting => _autoPingTimer?.isActive ?? false;

  /// Форсит URLTest на группе через групповой RPC `urlTestGroup` (§308):
  /// ядро force-тестит ВСЕХ членов конфиг-URL'ом группы и само делает
  /// переселект на живой узел (+interrupt зависших соединений группы).
  /// Fire-and-forget — RPC возвращается сразу, новый `selected` приедет
  /// groups-стримом (`_applyGroups`), делеи членов лягут в history ядра;
  /// поэтому ни `reloadProxies()` (пере-применение УСТАРЕВШЕГО снапшота),
  /// ни bump `pingBatchGen` (sort-источник `lastDelay` этот путь не
  /// наполняет) после вызова не нужны.
  ///
  /// До §308 тут по ошибке звался per-node `urlTestOutbound(groupTag)` —
  /// один замер СКВОЗЬ текущий выбор группы, без переселекта: мёртвый выбор
  /// висел до interval-тика ядра («Auto держит нерабочий сервер»).
  Future<void> runGroupUrltest(String groupTag) async {
    if (!_state.tunnelUp) return;
    final ok = await _cc.urlTestGroup(groupTag);
    if (ok) {
      _addDebug(DebugSource.app,
          'Group URLTest started: $groupTag (core tests all members + reselect)');
    } else {
      final msg =
          ProbeErrorMsg(groupTag, '', RawMsg('group URLTest RPC failed'));
      _addDebug(DebugSource.app, msg.renderEn());
      _emit(_state.copyWith(lastError: msg));
    }
  }

  /// Mass URLTest на всех нодах активной группы — параллельные
  /// `urlTestOutbound` с concurrency cap (`ping_options.concurrency`, §713). Не путать с
  /// [runGroupUrltest] (§308: единый групповой RPC, тест+переселект в ядре).
  /// Использует per-group resolved url/timeout (§040). Повторный вызов во
  /// время running — cancel.
  ///
  /// §078: [order] — optional explicit порядок тэгов для пинга. Если не
  /// передан, iterates `_state.nodes` (raw config-order, backward-compat).
  /// UI обычно передаёт `displayList` из home_screen → ping идёт в порядке
  /// отображения (sort + manual + pinned + filter уже применены caller'ом),
  /// что юзер ожидает визуально.
  /// [auto] — это автопинг: после него возможен один повтор
  /// ([_scheduleAutoPingRetry]). Пинг человека повтор отменяет.
  Future<void> runMassUrltest({List<String>? order, bool auto = false}) async {
    if (!_state.tunnelUp) return;

    if (_massPingRunning) {
      cancelMassPing();
      return;
    }

    // §201 — block-ноду не пингуем: она дропает любой коннект, urltest всегда
    // вернёт ERR. Исключаем из набора (и из single-node, и из mass-ping).
    final nodes = List<String>.from(order ?? _state.nodes)
        .where((t) => _state.activeModel[t]?.type != 'block') // §311
        .where((t) => !_state.activeModel.hasNoInternetRoute(t)) // §718
        .toList();
    if (nodes.isEmpty) return;

    _cancelAutoPingRetry();
    _massPingRunning = true;
    _massPingEpoch++;
    final epoch = _massPingEpoch;

    // §040: для всех нод текущей mass-ping сессии используем per-group
    // resolved url/timeout — снимок на старте сессии, чтобы все ноды
    // получили одинаковый test endpoint (юзер не сменит group в середине).
    final massPingGroup = _state.selectedGroup;
    final massPingUrl = pingUrlFor(massPingGroup);
    final massPingTimeout = pingTimeoutFor(massPingGroup);
    // §325 — Направление-получатель результатов фиксируем тем же снимком: юзер может
    // переключить Направление посреди прогона, и тогда замеры, сделанные URL'ом и
    // таймаутом Направления A, не должны осесть в Направлении B.
    final massPingDirection = massPingGroup ?? HomeState.scratchDirection;

    // §325 — сброс идёт ТОЛЬКО по этому Направлению и только по нодам этого прогона.
    // Раньше чистилась одна общая карта целиком, а заполнялась лишь нодами
    // текущего Направления: замеры всех прочих Направлений пропадали («тест-пинг
    // сбрасывает данные глобально, а тестит только текущее Направление» — 4PDA
    // #1289/#1290/#1376/#1381/#1382). Замеры пингуемых нод убираем, потому что
    // на время прогона их место занимает индикатор `pingBusy: '…'`; результат
    // ляжет точечно во flush ниже.
    final busyMap = {..._singlePingBusy, for (final tag in nodes) tag: '…'};
    final clearedDelay = _delaysWith(
      {for (final tag in nodes) tag: null},
      direction: massPingDirection,
    );
    _emit(_state.copyWith(delayByDirection: clearedDelay, pingBusy: busyMap));
    final concurrency = await SettingsStorage.getPingConcurrency();
    if (_massPingEpoch != epoch) return;
    _addDebug(DebugSource.app, 'Mass ping started (${nodes.length} nodes, concurrency=$concurrency)');

    // §286 — батчинг: воркеры пишут результат НЕ через _emit-на-ноду (это давало
    // ~150 полных ребилдов HomeScreen пачкой при 148 нодах — главный источник
    // «подлагивает»), а в аккумуляторы; периодический flush (_massPingFlushMs)
    // сливает накопленное ОДНИМ _emit. Финальный flush — после Future.wait.
    final pendingDelay = <String, int>{};
    final pendingBusy = <String, String>{};
    void flush() {
      if (_massPingEpoch != epoch) return;
      if (pendingDelay.isEmpty && pendingBusy.isEmpty) return;
      final nextDelay = _delaysWith(pendingDelay, direction: massPingDirection);
      final nextBusy = Map<String, String>.from(_state.pingBusy)
        ..addAll(pendingBusy)
        ..addAll(_singlePingBusy);
      pendingDelay.clear();
      pendingBusy.clear();
      _emit(_state.copyWith(delayByDirection: nextDelay, pingBusy: nextBusy));
      // §355 — batch свежих замеров применён: пересчёт корней беды (гейт по
      // изменению результата внутри — лишние вызовы дёшевы).
      _recomputeDependencyHealth();
    }

    final flushTimer =
        Timer.periodic(Duration(milliseconds: _massPingFlushMsFor(nodes.length)), (_) {
      if (_massPingEpoch != epoch) return;
      flush();
    });

    try {
      await _testNodes(nodes,
          alive: () => _massPingEpoch == epoch,
          concurrency: concurrency,
          url: massPingUrl,
          timeoutMs: massPingTimeout, onResult: (tag, ms) {
        pendingDelay[tag] = ms;
        pendingBusy[tag] = '';
      });
    } finally {
      flushTimer.cancel();
      flush(); // финальный слив накопленного (epoch-guarded внутри)
    }

    if (_massPingEpoch == epoch) {
      _massPingRunning = false;
      _addDebug(DebugSource.app, 'Mass ping finished');
      // Статистика использования (953): доля серверов без ответа по этой,
      // законченной, проверке Направления.
      try {
        final d = _state.delayByDirection[massPingDirection] ?? const {};
        final code = usageSilentShareCode([
          for (final t in nodes) ?d[t],
        ]);
        if (code != null) usageState('silent', code);
      } catch (_) {}
      // §070: bump cache gen — single re-sort после batch.
      // (notifyListeners выполнится внутри _emit.)
      _emit(_state.copyWith(pingBatchGen: _state.pingBatchGen + 1));

      // §308 — форсим ГРУППОВОЙ URLTest на всех urltest-группах (auto и
      // т.п.): свежая mass-ping-история выбор группы НЕ меняет (ядро
      // пересчитывает его только собственным прогоном), поэтому ядро
      // тестит членов заново и делает переселект. Дубль-пробы — цена
      // переселекта на текущем ядре. §677 — только Fastest (см. ниже).
      unawaited(_runAllUrltestGroups(epoch));
      if (auto) {
        _scheduleAutoPingRetry(nodes,
            direction: massPingDirection,
            url: massPingUrl,
            timeoutMs: massPingTimeout);
      }
    }
  }

  /// Замерить [nodes] в [concurrency] потоков: задержка в мс, −1 — не ответил.
  /// Прерывается остановкой VPN и когда [alive] — `false` (сменилась эпоха
  /// прогона, в том числе от [cancelMassPing]); поздний ответ отбрасывается.
  Future<void> _testNodes(
    List<String> nodes, {
    required bool Function() alive,
    required int concurrency,
    required String url,
    required int timeoutMs,
    required void Function(String tag, int ms) onResult,
  }) async {
    var index = 0;
    Future<void> worker() async {
      while (true) {
        final i = index++;
        if (i >= nodes.length) break;
        if (!alive() || !_state.tunnelUp) break;
        final tag = nodes[i];
        try {
          final r = await _cc.urlTestOutbound(tag,
              link: url, timeoutMs: timeoutMs, massRun: true);
          if (!alive()) break;
          // §4.6 — ok → delay (вкл. 0мс); fail (error непустой) → -1.
          onResult(tag, r.lastDelayValue);
        } catch (_) {
          if (!alive()) break;
          onResult(tag, -1);
        }
      }
    }

    await Future.wait(
        [for (var i = 0; i < concurrency.clamp(1, nodes.length); i++) worker()]);
  }

  /// Замер для `POST /nodes/test`: любые узлы работающего ядра, не дольше
  /// [limit]. Возвращает то, что успели; `null` — уже идёт другой замер.
  ///
  /// В отличие от [runMassUrltest] автовыбор групп после него не запускается:
  /// вызов только читает и сервер под человеком не меняет. Узлы, что видны в
  /// списке, получают свои числа, как от кнопки.
  Future<Map<String, int>?> testNodes(List<String> nodes,
      {required Duration limit}) async {
    if (_massPingRunning) return null;
    if (!_state.tunnelUp || nodes.isEmpty) return const {};
    _massPingRunning = true;
    final epoch = ++_massPingEpoch;
    final direction = _state.delayDirectionKey;
    final shown = _state.nodes.toSet();
    _autoPingRetryTags.removeAll(nodes); // их число сейчас обновится само
    final out = <String, int>{};
    final clock = Stopwatch()..start();
    _emit(_state.copyWith(pingBusy: {
      ..._singlePingBusy,
      for (final tag in nodes)
        if (shown.contains(tag)) tag: '…',
    }));
    try {
      final concurrency = await SettingsStorage.getPingConcurrency();
      _addDebug(DebugSource.app,
          'Node test started (${nodes.length} nodes, concurrency=$concurrency)');
      final left = limit - clock.elapsed;
      await _testNodes(nodes,
              alive: () => _massPingEpoch == epoch,
              concurrency: concurrency,
              url: pingUrl,
              timeoutMs: pingTimeout,
              onResult: (tag, ms) => out[tag] = ms)
          .timeout(left.isNegative ? Duration.zero : left, onTimeout: () {});
      return {...out};
    } finally {
      // Эпоха другая — замер отменил человек или VPN остановлен: там уже убрано.
      if (_massPingEpoch == epoch) {
        _massPingRunning = false;
        _massPingEpoch++; // опоздавшие ответы уже никому не нужны
        if (out.length < nodes.length) unawaited(_cc.cancelPing());
        _emit(_state.copyWith(
          pingBusy: _singlePingBusy,
          delayByDirection: _delaysWith({
            for (final e in out.entries)
              if (shown.contains(e.key)) e.key: e.value,
          }, direction: direction),
          pingBatchGen: _state.pingBatchGen + 1,
        ));
        _recomputeDependencyHealth();
        _addDebug(DebugSource.app,
            'Node test finished (${out.length} of ${nodes.length})');
      }
    }
  }

  Future<void> _runAllUrltestGroups(int epoch) async {
    // §122 — snapshot тегов до цикла: state.ccGroups может смениться стримом
    // во время await'ов, а нам нужен стабильный список urltest-групп.
    // §677 — хвост §308 только для Fastest (без `mode` или
    // `mode: least_test`): ему нужен переселект самого быстрого. round_robin
    // пропускаем — force-тест пула тестирует ВСЕХ членов и пересобирает пул,
    // сводя на нет «тестируем только пул» балансировщика (§208). failover
    // пропускаем — force = полный прогон и перевыбор, удерживаемый узел
    // сменился бы без отказа (контракт режима §612); отказ ядро ловит само.
    // Режим — из конфига, который знает приложение (activeModel §311: срез
    // ядра при живом туннеле, иначе собранный). Без RPC к ядру.
    final model = _state.activeModel;
    final tags = <String>[];
    for (final g in _state.urltestGroups) {
      // §773 — режим по телу: имена ядра до и после lx.40 (Hold — `tolerance:
      // false`, Load balance — `mode: balancer`, failback — `mode: failover`).
      final kind = UrltestMode.ofBody(model[g.tag]?.raw);
      if (kind != UrltestMode.fastest) {
        final why = switch (kind) {
          UrltestMode.balancer => 'core tests the pool',
          UrltestMode.failover => 'core keeps the list order',
          _ => 'no reselect outside failure',
        };
        _addDebug(DebugSource.app,
            'Group URLTest skipped: ${g.tag} (${kind.wire}, $why)');
        continue;
      }
      tags.add(g.tag);
    }
    for (final tag in tags) {
      // Bug 2 fix: проверяем epoch на каждой итерации — если юзер нажал
      // cancel пока крутятся urltest-группы, прерываемся (auto-группа была
      // основным источником "ping продолжается" после Stop).
      if (_massPingEpoch != epoch) return;
      await runGroupUrltest(tag);
    }
    // §175 — весь пинг-прогон (ноды + urltest-группы) завершён → освобождаем
    // pingClient (lazy lifecycle: short-lived conn на прогон; одиночный замер и
    // прочие вызовы идут не по нему и обрыва не видят). Следующий прогон
    // поднимет свежий. При cancel — disconnect уже сделан в cancelMassPing.
    // §308: уже ЗАПУЩЕННЫЕ групповые прогоны это не отменяет — они живут в
    // ядре (boxService.ctx), а не в per-call ctx клиента; epoch-guard
    // выше прерывает лишь запуск следующих групп.
    if (_massPingEpoch == epoch) unawaited(_cc.cancelPing());
  }

  /// §286 — единая детерминированная остановка ВСЕГО пробирования. Дёргается из
  /// «сессия мертва» переходов: disconnected/revoked (`_handleStatusEvent`),
  /// смерть туннеля (`_onTunnelDead`). Гасит три независимых источника:
  ///  1. mass-ping — epoch-bump + `_cc.cancelPing()` (внутри `cancelMassPing`);
  ///  2. auto-ping-таймер (5с после connect) — чтобы не выстрелил в мёртвую сессию,
  ///     и повтор автопинга;
  ///  3. активные folder-probe sweep'ы (`ProbeRunner`) через `ProbeLifecycle`.
  /// Идемпотентно: каждый источник сам no-op, если неактивен.
  ///
  /// Сворачивание приложения сюда НЕ входит — см. [haltBackgroundProbing].
  void haltAllProbing() {
    cancelMassPing();
    _cancelAutoPingRetry();
    _autoPingTimer?.cancel();
    _autoPingTimer = null;
    ProbeLifecycle.I.haltAll();
  }

  /// §307 — остановка пробирования на сворачивании приложения (`onAppPaused`).
  /// В отличие от [haltAllProbing] **не трогает mass-ping**: запустить пинг
  /// списка и уйти в другое приложение — штатный сценарий, а до §307 фон рвал
  /// прогон и на resume пользователь видел частичные результаты (авто-перезапуска
  /// нет). Гасим только то, что в фоне бессмысленно или вредно:
  ///  1. auto-ping-таймер — отложенный выстрел по невидимому UI;
  ///  2. folder-probe sweep'ы — длинные (100+ нод) прогоны по живому ядру,
  ///     ради которых §286 и заводился (флуд `ccUrlTestOutbound` после стопа).
  void haltBackgroundProbing() {
    _autoPingTimer?.cancel();
    _autoPingTimer = null;
    ProbeLifecycle.I.haltAll();
  }

  void cancelMassPing() {
    if (!_massPingRunning) return;
    _massPingRunning = false;
    _massPingEpoch++;
    // §175 — РЕАЛЬНАЯ отмена in-flight тестов в ядре: disconnect pingClient
    // (отдельный CC-клиент) рвёт per-call ctx уже-ушедших в dial URLTest'ов
    // (ядро SPEC 015 §3.6), не дожидаясь TCPTimeout. Раньше (§122) отмены не
    // было — unary RPC дотухал сам, до ~10 «зомби»-тестов держались до timeout.
    // Epoch-bump (ниже) остаётся: мгновенно гасит ПРИМЕНЕНИЕ результатов в UI;
    // disconnect гасит сами dial'ы в ядре. Не трогает status/screen/profiler.
    unawaited(_cc.cancelPing());
    // Индикаторы прогона снимаем — иначе у нод, не успевших ответить, остаётся
    // "…" до следующего ping'а. Одиночные пинги идут дальше и свои сохраняют.
    _emit(_state.copyWith(pingBusy: _singlePingBusy));
    _addDebug(DebugSource.app, 'Mass ping cancelled');
  }
}
