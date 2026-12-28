import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../config/route_config.dart';
import '../vpn/box_vpn_client.dart';
import '../vpn/cc_channel.dart';
import '../config/config_parse.dart';
import '../models/direction.dart' show UrltestMode;
import '../models/home_state.dart';
import '../services/app_log.dart';
import '../services/automation/event_emitter.dart';
import '../services/chains/chain_takeover.dart' show chainDetourMapOf;
import '../services/config_dirty_check.dart';
import '../services/config_staleness.dart';
import '../services/error_format.dart';
import '../services/file_import.dart';
import '../services/masque_tunnel_status.dart' show kMasqueClientType;
import '../services/probe/probe_lifecycle.dart';
import '../services/rule_display_names.dart';
import '../services/rule_hits.dart' show RuleOriginsStore;
import '../services/build_records_store.dart' show BuildRecordsStore;
import '../services/pending_group_picks.dart';
import '../services/rule_name_resolver.dart';
import '../services/selector_info.dart';
import '../services/snapshots/snapshot_service.dart';
import '../services/settings_storage.dart';
import '../services/speed_meter.dart';
import '../services/workspaces/workspace_controller.dart';
import '../services/ai_chat/chat_controller.dart';
import '../services/nudges/nudge_service.dart';
import '../services/template_loader.dart';
import '../services/haptic_service.dart';
import '../services/usage_stats/usage_events.dart';
import '../services/rule_set_auto_updater.dart';
import '../services/source_update_notice.dart';
import '../services/core_stop_notice.dart';
import '../services/subscription/auto_updater.dart';
import '../services/core_reject/core_reject_state.dart';

part 'home_controller/config_io.dart';
part 'home_controller/heartbeat.dart';
part 'home_controller/ping_orchestration.dart';
part 'home_controller/dependency_health.dart';
part 'home_controller/node_selection.dart';

class HomeController extends ChangeNotifier
    with
        _ConfigIoMixin,
        _HeartbeatMixin,
        _PingMixin,
        _DependencyHealthMixin,
        _NodeSelectionMixin {
  HomeController({
    AutoUpdater? autoUpdater,
    RuleSetAutoUpdater? ruleSetAutoUpdater,
  })  : _autoUpdater = autoUpdater,
        _ruleSetAutoUpdater = ruleSetAutoUpdater;

  @override
  final BoxVpnClient _vpn = BoxVpnClient();
  final AutoUpdater? _autoUpdater;

  /// §366 — авто-обновление rule-set'ов. Опционален: тесты и headless-пути
  /// живут без него.
  final RuleSetAutoUpdater? _ruleSetAutoUpdater;
  StreamSubscription<TunnelStatusEvent>? _statusSub;

  /// §122 — единый канал данных от libbox CommandClient (заменил `ClashApiClient`
  /// HTTP-петли). Данные текут push-стримами `status`/`groups`.
  @override
  final CcChannel _cc = CcChannel.instance;

  /// §122 — подписки на push-стримы CommandClient'а. `status` (always-on:
  /// скорость/память/watchdog), `groups` (дерево групп → синтез `proxiesJson`).
  StreamSubscription<CcStatus>? _ccStatusSub;
  StreamSubscription<List<CcGroup>>? _ccGroupsSub;

  /// Задача 579 — подписка на состояние узлов Tailscale (NETWORKS). Dart-слушатель
  /// ставится один раз при первой надобности; подписку ядра держит
  /// [_syncTailnetStatus]. [_tailnetKey] — состав узлов и снапшот конфига ядра,
  /// под которые она поднята; `null` — подписки нет.
  StreamSubscription<List<CcTailscaleStatus>>? _tailnetSub;
  String? _tailnetKey;

  /// §654 C — поток состояния openconnect (подписку в ядре держит натив).
  StreamSubscription<CcOpenConnectSnapshot>? _openConnectSub;

  /// §654 C — последний снапшот натива (в state — только при tunnelUp).
  CcOpenConnectSnapshot _openConnectRaw = CcOpenConnectSnapshot.empty;

  /// §193 — resyncForReopen (§185 cold-start) делаем ОДИН раз за жизнь движка.
  /// На реконнектах refcount валиден (тот же движок) → resync только рвал бы
  /// connections-доставку (single-shot, без pull). false на свежем движке.
  bool _didColdStartResync = false;

  /// §125 — кеш tag→label Направлений (storage). Кладётся в state.groupLabels для
  /// home-dropdown. Обновляется в init + после правок Направлений.
  Map<String, String> _directionLabels = const {};

  /// Задача 724 — тег Направления, выбранного на главном экране последним
  /// (var `home_direction`). Переживает перезапуск приложения и туннеля.
  String? _savedDirection;

  /// Задача 724 — прочитать сохранённый тег. Зовётся из [init].
  @visibleForTesting
  Future<void> loadSavedDirection() async {
    final saved = await SettingsStorage.getHomeDirection();
    _savedDirection = saved.isEmpty ? null : saved;
  }

  /// Задача 724 — прогнать снимок групп через выбор Направления без стрима.
  @visibleForTesting
  void debugApplyGroups(List<CcGroup> groups) => _applyGroups(groups);

  /// §208 — auto-теги Направлений в режиме round_robin (`<tag>-auto`). Для гейта
  /// пункта «View pool» в меню auto-ноды (показываем только для round_robin —
  /// у least_test пула нет). Обновляется вместе с _directionLabels.
  Set<String> _roundRobinAutoTags = const {};

  /// §322 — auto-теги ВСЕХ Направлений (`vpn-N-auto`). Строгий различитель:
  /// ядру и наша группа §322, и двойник Направления — одинаковый `urltest`, а
  /// спец-обращение (подмена имени на «✨ Auto», пин в верхнюю секцию)
  /// положено только двойнику. Тег Направления генерит билдер, он не совпадает
  /// со сгенерированным из имени тегом группы §322.
  Set<String> _directionAutoTags = const {};

  @override
  HomeState _state = HomeState();
  HomeState get state => _state;

  /// §141 P1.9a — выставляется в `dispose()` (перед `super.dispose()`).
  /// Async-колбэки, переживающие dispose (delayed cooldown в `reloadVpn`,
  /// in-flight future'ы), проверяют флаг перед `notifyListeners()`, иначе
  /// «Bad state: cannot notify listeners after dispose» на hot-reload /
  /// быстрой навигации.
  bool _disposed = false;

  @override
  bool get _isDisposed => _disposed;

  /// §515 — поколение Workspaces, в котором создан контроллер.
  final int _bornGeneration = WorkspaceController.I.generation;

  /// §515 — контроллер больше не владеет сценой: disposed, слот сменился
  /// или идёт смена. Его записи в хранилище отбрасываются.
  bool get stale =>
      _disposed ||
      WorkspaceController.I.generation != _bornGeneration ||
      WorkspaceController.I.switching;

  /// §515 — запись от имени владельца сцены: после смены слота не пишет.
  Future<void> _persistOwned(String what, Future<void> Function() write) =>
      SettingsStorage.runAsSceneOwner(() => !stale, write)
          .catchError((Object e) {
        _addDebug(DebugSource.app, '$what save failed: $e');
      });

  /// UI-only override: при `true` `HomeScreen` рендерит empty-state как
  /// при чистой инсталляции, **не трогая** реальные данные `_state`.
  /// Управляется через Debug API `POST /action/preview-empty-state?on=...`.
  /// Полезно для скриншотов / UX-демо / регресс-тестинга empty-state'ов
  /// без `pm clear` и потери подписок.
  bool _previewEmpty = false;
  bool get previewEmpty => _previewEmpty;
  void setPreviewEmpty(bool on) {
    if (_previewEmpty == on) return;
    _previewEmpty = on;
    notifyListeners();
  }

  /// §357 — одноразовый запрос показа nudge-сообщения от Debug API
  /// (`POST /nudges/preview`). Паттерн preview-empty-state: handler кладёт
  /// запрос + notify, home_screen забирает через [takeNudgePreview] и
  /// открывает чат «L×Box» с этим сообщением вне гейтов ленты.
  NudgePreviewRequest? _nudgePreview;
  void requestNudgePreview(NudgePreviewRequest req) {
    _nudgePreview = req;
    notifyListeners();
  }

  NudgePreviewRequest? takeNudgePreview() {
    final r = _nudgePreview;
    _nudgePreview = null;
    return r;
  }

  /// Cooldown timestamps для recovery actions (reloadVpn / resetNetwork) —
  /// чтобы юзер не спамил кнопками при тревоге. См. spec 030 / 031.
  DateTime? _lastReloadTap;

  /// §771 — когда текущая сессия ядра начала считать (счётчики правил ядра
  /// обнуляются и на старте, и на успешном reload). `null` — неизвестно
  /// (reload прошёл мимо этого процесса UI) — тогда время подключения.
  DateTime? get coreCountingSince => _coreCountingSince ?? _state.connectedSince;
  DateTime? _coreCountingSince;
  DateTime? _lastResetNetworkTap;
  static const _defaultRecoveryCooldown = Duration(seconds: 3);
  static Duration _recoveryCooldown = _defaultRecoveryCooldown;

  /// Только для тестов: укоротить cooldown recovery-действий, чтобы повтор
  /// §667 не ждал живые 3 с. `null` возвращает прод-значение.
  @visibleForTesting
  static set recoveryCooldownForTesting(Duration? value) =>
      _recoveryCooldown = value ?? _defaultRecoveryCooldown;

  /// Часы watchdog'а (§122): метка status-снапшота и «тишина» в
  /// `_checkHeartbeat`. Тест подменяет их часами fake-async, иначе тишину
  /// дольше 8 с пришлось бы ждать вживую.
  static DateTime Function() _heartbeatNow = DateTime.now;

  /// Только для тестов: подменить часы watchdog'а. `null` — `DateTime.now`.
  @visibleForTesting
  static set heartbeatClockForTesting(DateTime Function()? now) =>
      _heartbeatNow = now ?? DateTime.now;

  /// One-shot timer for auto-ping-on-connect (5s after tunnel up). Отменяется
  /// при disconnect чтобы не стрельнул в уже отключённом состоянии.
  @override
  Timer? _autoPingTimer;

  /// Safety-timeout для transient-состояний (Starting/Stopping): если
  /// native застрял дольше порога — форсим disconnected в UI + force-stop
  /// сервиса (§129). Один Timer на всю жизнь контроллера, cancel'им при любой
  /// смене статуса (чтобы не срабатывал на уже разрешённом состоянии) и
  /// пересоздаём при новой transient-фазе.
  ///
  /// §140 — пороги РАЗДЕЛЕНЫ по фазе. `stopping` завис на 10с → ядро реально не
  /// отдаёт Stopped → force-stop оправдан. `connecting` дольше 15с — это чаще
  /// просто медленный, но ЖИВОЙ старт (сотовая, WARP-gen/AWG handshake), а не
  /// зависон; force-kill убивал бы рабочее подключение. Даём connecting больше.
  ///
  /// §140 — пороги ПЕРЕМЕННЫЕ (не `static const`): инициализируются из дефолтов
  /// ниже, но Debug API (`POST /action/set-transient-timeout` с query
  /// `connecting`/`stopping` в мс) может их переопределить для on-device теста
  /// force-stop'а (например, connecting=500мс, чтобы не ждать реальный зависон ядра).
  Timer? _transientTimeoutTimer;
  // §287 — 3с (было 10с): при stop с активным mass-ping'ом libbox `closeService()`
  // синхронно ждёт teardown всех WG-endpoint'ов, порождённых пингом (device-verified:
  // stop без пинга 0.16с, с пингом — упирался в этот таймаут ~10с). Снижение порога
  // раньше отдаёт управление force-stop-пути (`doForceStop`, teardown под
  // withTimeout(2с)) — юзер не ждёт зависший WG-teardown. box.Close() при этом не
  // обрывается: Kotlin перестаёт ЖДАТЬ, но Go-горутина доигрывает endpoint.Close()
  // по цепочке в фоне (воркеры гаснут по порядку, не зомби). Чистый stop = 0.16с,
  // запас до 3с большой; корень (closeService не должен ждать пинг-dial'ы) — в ядре.
  //
  // §415 — 3с ОКАЗАЛОСЬ МАЛО и порог поднят до 12с. §287 неявно считал, что
  // teardown либо мгновенный (0.16с), либо зависший; device-замер на тяжёлом
  // туннеле (AWG/WARP-эндпоинт + ~25 живых соединений) показал третий случай —
  // МЕДЛЕННЫЙ, НО ЖИВОЙ teardown 5.2с. На 3с эскалация била по здоровой
  // остановке: force-stop поверх штатной, и юзер видел ложную ошибку.
  //
  // Новый порог — backstop, а НЕ конкурент штатному стопу: он обязан быть
  // больше всей штатной лестницы, чтобы срабатывать только когда та уже
  // отработала и провалилась.
  //
  //   нативный stopAwait     9с   (BoxVpnService.STOP_AWAIT_TIMEOUT_MS)
  //     < Dart stopVPN      10с   (_Timeouts.stopVpn)
  //       < эскалация       12с   (здесь)
  //
  // Забота §287 (не заставлять юзера ждать зависший WG-teardown) при этом
  // сохранена: при РЕАЛЬНОМ зависании нативный бюджет истекает на 9с, `stop()`
  // получает `false` и показывает ошибку — эскалация тут уже не на критическом
  // пути, она добивает сервис, если ядро так и не отдало Stopped.
  static const _defaultStoppingTimeout = Duration(seconds: 12);
  static const _defaultConnectingTimeout = Duration(seconds: 15);
  Duration _stoppingTimeout = _defaultStoppingTimeout;
  Duration _connectingTimeout = _defaultConnectingTimeout;

  /// §140 — debug-only: переопределить transient-пороги (в миллисекундах).
  /// `null` аргумент = не трогать этот порог. Возвращает применённые значения.
  /// Используется `POST /action/set-transient-timeout` для on-device теста.
  ({int connectingMs, int stoppingMs}) debugSetTransientTimeouts({
    int? connectingMs,
    int? stoppingMs,
  }) {
    if (connectingMs != null) {
      _connectingTimeout = Duration(milliseconds: connectingMs);
    }
    if (stoppingMs != null) {
      _stoppingTimeout = Duration(milliseconds: stoppingMs);
    }
    _addDebug(DebugSource.app,
        '[vpn] transient timeouts set: connecting=${_connectingTimeout.inMilliseconds}ms stopping=${_stoppingTimeout.inMilliseconds}ms');
    return (
      connectingMs: _connectingTimeout.inMilliseconds,
      stoppingMs: _stoppingTimeout.inMilliseconds,
    );
  }

  /// §140 — debug-only: текущие transient-пороги (мс), для `GET`-чтения.
  ({int connectingMs, int stoppingMs}) get debugTransientTimeouts => (
        connectingMs: _connectingTimeout.inMilliseconds,
        stoppingMs: _stoppingTimeout.inMilliseconds,
      );

  /// §140 — debug-only: напрямую дёрнуть force-stop native-сервиса (минуя
  /// transient-таймаут). Для on-device проверки `doForceStop`-пути (порт 63130).
  Future<bool> debugForceStopVpn() => _vpn.forceStopVPN();

  // ---------------------------------------------------------------------------
  // Lifecycle
  // ---------------------------------------------------------------------------

  Future<void> init() async {
    await _loadSavedConfig();
    await refreshDirectionLabels(); // §125 — labels для home-dropdown
    // Задача 724 — до подписки на статус: первый снимок групп уже видит тег.
    await loadSavedDirection();
    await reloadPingOptions();
    _statusSub = _vpn.onStatusChanged.listen(_handleStatusEvent);
    // Native шлёт broadcast только на переходы. Если Flutter-процесс умер,
    // а foreground-service выжил (keep-on-exit), при reattach мы не узнаём
    // что туннель уже Started — поле застревает в `disconnected`, а Start-
    // кнопка может оказаться неактивна. Pull'им текущий статус и пропускаем
    // через тот же handler — он сам решит что эмитить.
    final pulled = await _vpn.getVpnStatus();
    _handleStatusEvent(TunnelStatusEvent(status: pulled, raw: pulled.name));
    // Окно открылось при опущенном VPN (в т.ч. тапом по уведомлению об
    // ошибке): служба могла сохранить причину, по которой ядро не поднялось.
    if (!_state.tunnelUp) unawaited(CoreStopNotice.I.pull(vpn: _vpn));
    // §654 C — подписку openconnect держит натив; здесь только слушатель и
    // текущий снапшот (висящий челлендж при открытии приложения).
    _openConnectSub ??= _cc.openConnectStatus.listen(_onOpenConnect,
        onError: (Object e) =>
            _addDebug(DebugSource.app, 'cc openconnect stream error: $e'));
    unawaited(refreshOpenConnect());
  }

  /// §654 C — снапшот openconnect от натива: при открытии приложения и на
  /// возврате из фона (поток мог не дойти, пока движок спал).
  Future<void> refreshOpenConnect() async {
    final snap = await _cc.getOpenConnectStatus();
    if (_disposed || snap == null) return;
    _onOpenConnect(snap);
  }

  void _onOpenConnect(CcOpenConnectSnapshot snap) {
    if (_disposed) return;
    final prev = _openConnectRaw;
    _openConnectRaw = snap;
    if (snap.endpoints.isEmpty &&
        snap.callback == null &&
        prev.endpoints.isEmpty &&
        prev.callback == null) {
      return;
    }
    _emit(_state); // _emit кладёт снапшот в state по tunnelUp
  }

  /// §125 — перечитать tag→label Направлений из storage и положить в state. Зовётся
  /// из init и после редактирования Направлений (Routing), чтобы home-dropdown
  /// показывал актуальные имена.
  Future<void> refreshDirectionLabels() async {
    final directions = await SettingsStorage.getDirections();
    if (_disposed) return;
    // §248/§274 — detour-Направление получает ⚙-префикс (display-only,
    // централизован в displayLabel): маркер «разрешён как detour-мишень».
    _directionLabels = {
      for (final c in directions) c.tag: c.displayLabel,
    };
    // §322 — auto-теги всех Направлений (различитель «двойник Направления vs группа»).
    _directionAutoTags = {for (final c in directions) c.autoTag};
    // §208 — auto-теги round_robin-Направлений (для гейта «View pool»).
    _roundRobinAutoTags = {
      for (final c in directions)
        if (c.auto?.mode == UrltestMode.balancer) c.autoTag,
    };
    // §251 — storage-fallback тегов селекторов: fold «селектор (выбор)» в
    // routing-строках работает и до первого подключения (двойники тоже —
    // detour-ссылка может указывать на `<tag>-auto`).
    SelectorInfo.I.setFallbackTags([
      for (final c in directions) ...[c.tag, c.autoTag],
    ]);
    _emit(_state.copyWith(
      groups: directionsFirst(_state.groups, _directionLabels.keys),
      groupLabels: _directionLabels,
      directionAutoTags: _directionAutoTags, // §322 — гейт пина в верхнюю секцию
    ));
  }

  /// §322 — true, если [tag] — auto-двойник НАПРАВЛЕНИЯ (`vpn-N-auto`), а не наша
  /// группа автовыбора. Только двойник получает подмену имени и пин наверх.
  bool isDirectionAutoTag(String tag) => _directionAutoTags.contains(tag);

  // ── §322 — ленивый кэш живых пулов для значков в списке ──
  //
  // `getPool` — unary-RPC ядра; дёргать его на каждый ребилд строки нельзя.
  // Тянем ОДИН раз на группу и держим до следующего пинг-раунда: состав пула
  // меняется вместе с задержками, а `pingBatchGen` — ровно тот сигнал.
  final _poolCache = <String, List<CcPoolSlot>>{};
  final _poolInFlight = <String>{};
  int _poolCacheGen = -1;

  /// Живой состав пула [tag] из кэша. `null` — ещё не тянули: вызов ставит
  /// фоновый запрос, результат приедет через `notifyListeners`.
  List<CcPoolSlot>? poolSlots(String tag) {
    // Пинг-раунд сменился → прежние слоты устарели.
    if (_poolCacheGen != _state.pingBatchGen) {
      _poolCacheGen = _state.pingBatchGen;
      _poolCache.clear();
      _poolInFlight.clear();
    }
    final cached = _poolCache[tag];
    if (cached != null) return cached;
    if (!_state.tunnelUp || !_poolInFlight.add(tag)) return null;
    unawaited(_fetchPool(tag));
    return null;
  }

  Future<void> _fetchPool(String tag) async {
    final slots = await _cc.getPool(tag);
    if (_disposed || slots == null) return;
    _poolCache[tag] = slots;
    notifyListeners();
  }

  /// §208/§322 — true, если у urltest-группы [autoTag] есть пул: это либо
  /// auto-двойник round_robin-Направления, либо узел автовыбора (§322) в режиме
  /// round_robin. Sync-геттер для гейта пункта «View pool» (least_test → пула
  /// нет). Для §322 смотрим тип прямо в конфиге: `balancer{}` в outbound'е
  /// есть только под round_robin (см. AutoSelectParams.toJson).
  bool isRoundRobinAuto(String autoTag) =>
      _roundRobinAutoTags.contains(autoTag) ||
      _state.configModel.rawOf(autoTag)?['balancer'] != null;

  /// §208/§209 — снапшот пула round_robin-группы [autoTag] (ядро SPEC 019 V2).
  /// `null` = CC-клиент недоступен (сервис down) — НЕ пустой пул. `[]` = пул
  /// пуст (не round_robin / нет данных). Идёт через незасыпающий pingClient →
  /// работает и в фоне (§209).
  Future<List<CcPoolSlot>?> getPool(String autoTag) => _cc.getPool(autoTag);

  /// §759 — пул вместе с состоянием самовосстановления (ядро SPEC 138).
  /// Контракт `null` / пустой пул — как у [getPool].
  Future<CcPoolState?> getPoolState(String autoTag) =>
      _cc.getPoolState(autoTag);

  @override
  void dispose() {
    _disposed = true; // §141 P1.9a — до super.dispose, гейтит async-колбэки
    _stopHeartbeat();
    _autoPingTimer?.cancel();
    _cancelAutoPingRetry();
    _transientTimeoutTimer?.cancel();
    _autoApplyRetry?.cancel(); // §667
    unawaited(_startVerdicts.close());
    _statusSub?.cancel();
    _ccStatusSub?.cancel();
    _ccGroupsSub?.cancel();
    _resetGroupsGate();
    _groupsPullTimer?.cancel();
    _tailnetSub?.cancel();
    _openConnectSub?.cancel(); // §654
    if (_tailnetKey != null) unawaited(_cc.releaseTailscaleStatus());
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // State helpers
  // ---------------------------------------------------------------------------

  @override
  void _emit(HomeState next) {
    // §221 — единый гейт use-after-dispose: любой _emit после dispose
    // (async-колбэк из start/stop/reconnect/switchNode/pullToRefresh, вернувшийся
    // за await) молча no-op вместо `notifyListeners after dispose`. Радикально
    // закрывает весь класс разом; точечные `if (_disposed) return` после await
    // (§219) остаются как ранний выход, но больше не единственная защита.
    if (_disposed) return;
    if (next.lastError case final e? when !identical(e, _state.lastError)) {
      _lastProblem = e;
    }
    // §654 C — снапшот openconnect виден только при поднятом туннеле: при
    // выключенном он протух (поток мог не дойти до спящего движка), а
    // пришедший раньше перехода в connected показывается на переходе.
    final oc = next.tunnelUp ? _openConnectRaw : CcOpenConnectSnapshot.empty;
    _state = identical(oc, next.openConnect)
        ? next
        : next.copyWith(openConnect: oc);
    notifyListeners();
    _syncTailnetStatus();
  }

  /// Задача 579 — подписка ядра `SubscribeTailscaleStatus` живёт, пока VPN
  /// включён и в конфиге есть Tailscale-узел (§608: NETWORKS или с exit
  /// node). Смена состава узлов или снапшота
  /// конфига ядра (перезагрузка) переподнимает её: после reload ядра прежний
  /// стрим может закончиться молча.
  void _syncTailnetStatus() {
    final s = _state;
    final nodes = s.tunnelUp ? s.tailscaleNodes : const <String>[];
    final key = nodes.isEmpty
        ? null
        : '${nodes.join('\n')}|${s.runningConfigRaw?.hashCode}';
    if (key == _tailnetKey) return;
    final wasActive = _tailnetKey != null;
    _tailnetKey = key;
    if (key == null) {
      // §581 — подписку держат и вкладки Network: снимается по счётчику.
      unawaited(_cc.releaseTailscaleStatus());
      if (s.tailscaleStatus.isNotEmpty) {
        _emit(s.copyWith(tailscaleStatus: const <String, CcTailscaleStatus>{}));
      }
      return;
    }
    // §122 — Dart-слушатель ДО старта подписки: иначе первый снапшот ядра
    // придёт при пустом native sink и потеряется.
    _tailnetSub ??= _cc.tailscaleStatus.listen((list) {
      if (_tailnetKey == null) return;
      // §581 — поток несёт и устройства сети; главному экрану нужны состояние
      // узла и число устройств (Debug API), перерисовка — только при их смене.
      // §608 — плюс exit node (имя, доступность) и срок ключа для строки узла.
      final prev = _state.tailscaleStatus;
      final same = prev.length == list.length &&
          list.every((e) {
            final p = prev[e.tag];
            return p != null &&
                p.backendState == e.backendState &&
                p.stateText == e.stateText &&
                p.peers.length == e.peers.length &&
                p.exitNode?.stableId == e.exitNode?.stableId &&
                p.exitNode?.hostName == e.exitNode?.hostName &&
                p.exitNode?.online == e.exitNode?.online &&
                p.self?.keyExpiry == e.self?.keyExpiry;
          });
      if (same) return;
      _emit(_state.copyWith(tailscaleStatus: {for (final e in list) e.tag: e}));
    }, onError: (Object e) {
      _addDebug(DebugSource.app, 'cc tailscale stream error: $e');
    });
    if (wasActive) {
      _addDebug(DebugSource.app, 'Tailscale status: resubscribe');
      unawaited(_cc.restartTailscaleStatus());
    } else {
      unawaited(_cc.acquireTailscaleStatus());
    }
  }

  /// Задача 579 — показать псевдо-направление NETWORKS. Выбранное настоящее
  /// направление и выход трафика не меняются.
  void openNetworks() {
    if (_state.networksOpen) return;
    _emit(_state.copyWith(networksOpen: true));
  }

  @override
  void _addDebug(DebugSource source, String message) {
    AppLog.I.log(
      source == DebugSource.core ? DebugLevel.info : DebugLevel.debug,
      message,
      source: source,
    );
  }

  // ---------------------------------------------------------------------------
  // Native VPN events
  // ---------------------------------------------------------------------------

  /// §250 — тестовый мост к приватному [_handleStatusEvent]: юнит-тесты
  /// прогоняют статус-события через реальный handler без native-стрима.
  @visibleForTesting
  void debugHandleStatusEvent(TunnelStatusEvent event) =>
      _handleStatusEvent(event);

  /// Тестовый мост к приватному [_onCcStatus]: тик status-стрима без
  /// канала. Подписка `CcChannel` на канал одна на процесс и живёт в зоне
  /// файла, который её поднял, — в общей сборке тик через канал до теста в
  /// `fakeAsync` вовремя не доходит.
  @visibleForTesting
  void debugCcStatusTick(CcStatus s) => _onCcStatus(s);

  /// Задача 772 — снимок групп так, как его отдаёт стрим ядра (с
  /// ограничением частоты применения).
  @visibleForTesting
  void debugOnCcGroups(List<CcGroup> groups) => _onCcGroups(groups);

  /// §290 — засеять минимум state для тестов `switchNode`-гейта и
  /// automation-preconditions (группа/tunnel/активная нода/список групп) без
  /// прогона всего стрима групп. §325 — плюс `delayByDirection` для регресса
  /// «mass-ping не стирает замеры чужих Направлений».
  @visibleForTesting
  void debugSeedNodeState({
    required String group,
    required String activeNode,
    bool tunnelUp = true,
    List<String>? groups,
    Map<String, Map<String, int>>? delayByDirection,
  }) =>
      _emit(_state.copyWith(
        tunnel: tunnelUp ? TunnelStatus.connected : TunnelStatus.disconnected,
        selectedGroup: group,
        activeInGroup: activeNode,
        highlightedNode: activeNode,
        groups: groups ?? <String>[group],
        delayByDirection: delayByDirection,
      ));

  /// Счётчик смен состояния туннеля и показанных причин стопа. Поиск имени
  /// правила для [StopDnsRuleIpOnly] идёт после стопа, асинхронно; новый
  /// старт или новая причина за это время меняют счётчик, и найденное имя
  /// уже не ставится. Сравнивать саму причину нельзя: экран, показав
  /// всплывающую строку, сразу зовёт [clearError], а вместе с `lastError`
  /// обнуляется и `stopReason`.
  int _statusEpoch = 0;

  /// Ядро отвергло DNS-правило, которое ссылается на набор из одних
  /// IP-адресов (`validate dns rule[N]`). Запись `dns.rules[N]` отправленного
  /// конфига ищется в карте происхождения правил, сохранённой при сборке, и
  /// причина стопа получает имя правила вкладки Rules. Нет карты, записи или
  /// правила — остаётся общий текст без имени; причина каждого такого выхода
  /// пишется в журнал.
  Future<void> _nameDnsRuleStop(StopDnsRuleIpOnly reason, int epoch) async {
    void skip(String why) =>
        AppLog.I.info('DNS rule stop: rule name not shown — $why');
    try {
      final config = _state.configRaw;
      if (config.isEmpty) return skip('no saved config');
      final origins = await RuleOriginsStore.loadFor(config);
      if (origins == null) {
        return skip('no rule origins map for the saved config');
      }
      final dns = origins.dns;
      if (reason.index >= dns.length) {
        return skip('dns rule ${reason.index} is out of the map '
            '(${dns.length} entries)');
      }
      final owner = dns[reason.index].owner;
      if (owner == null) {
        return skip('dns rule ${reason.index} has no Rules tab owner');
      }
      final rules = await SettingsStorage.getCustomRules();
      final i = rules.indexWhere((r) => r.id == owner);
      if (i < 0) return skip('rule $owner is not in the Rules tab');
      final titles = ruleDisplayNames(rules, TemplateLoader.cachedOrNull());
      final named = reason.withRuleName(titles[i]);
      if (_statusEpoch != epoch) {
        return skip('a new start or stop came while the name was looked up');
      }
      _emit(_state.copyWith(
        lastError: StopReasonMsg(named),
        stopReason: named,
        lastStartError: named.renderEn(),
      ));
    } catch (e) {
      AppLog.I.warning('DNS rule stop: rule name not resolved: $e');
    }
  }

  void _handleStatusEvent(TunnelStatusEvent event) {
    final tunnel = event.status;
    final prevTunnel = _state.tunnel;
    if (tunnel != prevTunnel) _statusEpoch++;
    // §614 — ошибки ядра при остановке (обрыв всех соединений) не считаются
    // в «Errors (N)»; error/unknown режим не меняют.
    switch (tunnel) {
      case TunnelStatus.stopping ||
            TunnelStatus.disconnected ||
            TunnelStatus.revoked:
        AppLog.I.coreTeardown = true;
      case TunnelStatus.connecting || TunnelStatus.connected:
        AppLog.I.coreTeardown = false;
      case TunnelStatus.error || TunnelStatus.unknown:
        break;
    }
    _addDebug(DebugSource.core,
        'status=${event.raw}${event.errorReason != null ? " reason=${event.errorReason}" : ""}');
    _addDebug(DebugSource.app,
        '[vpn] _handleStatusEvent raw="${event.raw}" tunnel=${tunnel.name} prev=${prevTunnel.name} need_restart_before=${_state.configChangedNeedRestart}');

    // Все мутации state складываем в **одно** copyWith в конце — было три
    // отдельных _emit (tunnel; then connectedSince+stale; then cleanup-
    // поля), каждый триггерил notifyListeners → 3 rebuild'а UI на одно
    // событие. Теперь один emit, одно rebuild.

    if (tunnel == TunnelStatus.connected) {
      // Фича 478 — ядро приняло конфиг: сигнальный/финальный старт удался.
      if (prevTunnel != TunnelStatus.connected) {
        _connectCount++;
        _coreCountingSince = null;
      }
      _settleStartOutcome(null);
      _emit(_state.copyWith(
        tunnel: tunnel,
        connectedSince: DateTime.now(),
        // На дубле connected ядро то же и конфиг у него прежний.
        configChangedNeedRestart: prevTunnel == TunnelStatus.connected &&
            _state.configChangedNeedRestart,
        // §311 — новая сессия ядра → старый снапшот протух; захват ниже.
        // На ДУБЛЕ connected (broadcast + §187-pull) НЕ сбрасываем: сессия та
        // же, иначе теряли бы уже захваченный снапшот и слали лишний RPC.
        runningConfigRaw: prevTunnel == TunnelStatus.connected
            ? _state.runningConfigRaw
            : _invalidateRunningConfig(),
        // §250 — успешный старт = ЕДИНСТВЕННОЕ место очистки lastStartError
        // (clearError/оптимистичные lastError: null его не трогают).
        lastStartError: '',
        lastStartErrorAt: null,
      ));
      // §187 — на cold-start (swipe-reopen) `connected` приходит pull'ом и
      // connectedSince выше = «сейчас», теряя реальное время старта. Подтянуть
      // native-uptime (переживает swipe) и скорректировать назад. Свежий старт →
      // uptime≈0 → коррекции нет (без регресса). Async — не блокирует отклик.
      unawaited(_syncUptimeFromNative());
      // §311 — снапшот работающего конфига: тянем СРАЗУ по факту старта сессии,
      // не дожидаясь groups-push'а (тот при reload может не прийти вовсе).
      // На дубле connected снапшот уже есть — guard внутри вернётся сразу.
      if (prevTunnel != TunnelStatus.connected) {
        unawaited(_captureRunningConfig());
      }
      // §122 — рантайм-данные текут из CommandClient-стримов (status/groups).
      // §185 — теперь async (resync протухшего refcount перед connectScreen).
      unawaited(_startCcStreams());
      // §165 — наполнить резолвер имён правил из custom_rules (для Stats/Conns
      // «Traffic by Rule»: c.rule ядра → title правила). Конфиг уже актуален
      // (раз connected) → правила те же, что зашиты в running-конфиг.
      // §279 — template даёт live-label'ы preset-правил (локализованный кэш;
      // холодный кэш → fallback на name-снапшоты, relocalize догонит).
      unawaited(SettingsStorage.getCustomRules().then((r) =>
          RuleNameResolver.I
              .setRules(r, template: TemplateLoader.cachedOrNull())));
      _startHeartbeat();
      _heartbeatFailNotified = false;
      HapticService.I.onVpnConnected();
      // 801 — плашка «обновились подписки / наборы правил»: VPN поднят на
      // свежем конфиге, обновление применено.
      SourceUpdateNotice.I.clear();
      CoreStopNotice.I.hide(); // ядро поднялось — прошлая причина неактуальна
      // AutoUpdater триггер #2: через 2 мин после connected.
      _autoUpdater?.onVpnConnected();
      // 802 — опрос сервера L×Box, который не дошёл: в ту же логику.
      AiChatController.I.vpnConnected();
      // §366 — проверка TTL rule-set'ов через 30с после connected.
      _ruleSetAutoUpdater?.onVpnConnected();
      unawaited(_scheduleAutoPing());
      // §047 — outgoing lifecycle event (gated, default OFF).
      AutomationEventEmitter.I.emitVpnConnected();
    } else if (tunnel == TunnelStatus.disconnected ||
        tunnel == TunnelStatus.revoked) {
      // §122 — guard от stale-терминала. Если мы УЖЕ в терминальном состоянии
      // (disconnected/revoked), повторный `Stopped` — это дребезг teardown'а
      // (несколько setStatus(Stopped)-путей в native) и НЕ должен повторно рвать
      // CC-стримы/обнулять state. Главный фикс дребезга — native dedup в
      // BoxService.setStatus; это вторая линия (defense-in-depth) на случай
      // error-несущего повтора, который native пропускает.
      if (prevTunnel == TunnelStatus.disconnected ||
          prevTunnel == TunnelStatus.revoked) {
        _addDebug(DebugSource.app,
            '[vpn] stale terminal ignored (tunnel=${tunnel.name} prev=${prevTunnel.name})');
        // Обновим только tunnel-статус (revoked поверх disconnected — важно для
        // haptic/UI), но НЕ трогаем groups/nodes/streams.
        if (tunnel != prevTunnel) _emit(_state.copyWith(tunnel: tunnel));
        _transientTimeoutTimer?.cancel();
        _transientTimeoutTimer = null;
        // Фича 478 — error-несущий Stopped резолвит ждущую страховку даже из
        // stale-terminal: иначе completer висит до таймаута, узел не выключается
        // (ревью guard_builder_api №10).
        final rawError = event.coreError ?? event.errorReason;
        if (rawError != null && rawError.isNotEmpty) {
          _settleStartOutcome(rawError);
        }
        return;
      }
      _stopHeartbeat();
      // §498 — плашка страховки сообщает о прошедшем старте; при Stop/Disconnected
      // уходит сама. Вердикты на узлах не снимаются. Исключение — плашка
      // перезапуска (818): туннель может моргнуть в ходе того же перезапуска,
      // ради которого узлы выключены, и плашка ушла бы, не показавшись.
      final holdUntil = _restartBannerHoldUntil;
      _restartBannerHoldUntil = null;
      if (holdUntil != null && DateTime.now().isBefore(holdUntil)) {
        _addDebug(DebugSource.app,
            '[vpn] tunnel down during the restart: the banner of the nodes turned off stays');
      } else {
        CoreRejectState.I.dismissBanner();
      }
      // §141 P1.2b / §286 — единый контракт «tunnel down»: гасим ВСЁ пробирование
      // (mass-ping + auto-ping-таймер + folder-probe sweep'ы) ПЕРЕД гашением
      // Направления, симметрично `_onTunnelDead`. Иначе воркеры/пробы дописывают
      // stale-результаты в мёртвую сессию (epoch-гейт mass-ping'а их самоисцелит,
      // но folder-probe не epoch-aware — явная отмена детерминирована).
      haltAllProbing();
      // §122 — гасим CommandClient-стримы и screenClient (disconnectScreen).
      // На следующем `connected` пересоберём (`_startCcStreams`).
      _stopCcStreams();
      // §165 — сброс кэша имён правил (правила могут смениться к след. запуску).
      RuleNameResolver.I.clear();
      // §251 — выборы групп протухли (туннель down); ТЕГИ остаются — история
      // профайлера/закрытых conns продолжает фолдиться корректно.
      SelectorInfo.I.clearSelected();
      // §279 — строковый native-протокол (errorReason + revoked-флаг)
      // парсится в typed StopReason здесь, при ingestion; UI ветвится по
      // типу, не по подстрокам. lastError хранит типизированный UiMsg
      // (рендер в build); машинный дубль (Debug API/AppLog) — renderEn().
      final stopReason = StopReason.fromEvent(
          revoked: tunnel == TunnelStatus.revoked,
          errorReason: event.errorReason,
          coreError: event.coreError);
      final reasonEn = stopReason?.renderEn() ?? '';
      // Фича 478 — отказ ядра: отдать его текст ждущей страховке. Берём
      // ДОСЛОВНЫЙ текст native-события, а не отрендеренную строку: разбор
      // PARSING_PRINCIPLES §9 работает по формату ядра, а не по обёртке приложения.
      //
      // Д-1 — сначала `coreError`: это сырой `t.message` ядра, без единой
      // обёртки. `errorReason` рядом с ним — локализованный шаблон
      // `stop_alert_start_failed` («Failed to start service: …», в ru
      // префикс другой), и он остаётся запасным путём для native старше
      // этого поля: разбор грамматику §9 находит в нём по вхождению, а не с
      // начала строки.
      _settleStartOutcome(event.coreError ?? event.errorReason ?? '');
      // VPN остановлен, потому что ядро не поднялось (старт с плитки,
      // перезапуск после обновления подписки…) — плашка сверху с причиной.
      // Идущий прогон страховки Start свою ошибку показывает сам: его
      // сигнальный старт падает штатно.
      if ((stopReason is StopError || stopReason is StopDnsRuleIpOnly) &&
          !CoreRejectState.I.guardActive) {
        CoreStopNotice.I.show(stopReason!.message());
      }
      // §557 — VPN опущен: выключатели узлов живут только в сеансе (А1).
      _disabledEndpoints.clear();
      _emit(
        _state.copyWith(
          tunnel: tunnel,
          lastError: stopReason != null
              ? StopReasonMsg(stopReason)
              : _state.lastError,
          stopReason: stopReason ?? _state.stopReason,
          // §250 — диагностический дубль для Debug API: живёт до следующего
          // УСПЕШНОГО старта (UI-consume через clearError его не затирает).
          // Пустой reason (чистый user-stop) НЕ затирает предыдущее значение —
          // симметрично поведению lastError строкой выше. Всегда English
          // (wire-поверхность, spec §4.4).
          lastStartError:
              reasonEn.isNotEmpty ? reasonEn : _state.lastStartError,
          lastStartErrorAt:
              reasonEn.isNotEmpty ? DateTime.now() : _state.lastStartErrorAt,
          ccGroups: const <CcGroup>[],
          groups: <String>[],
          nodes: <String>[],
          highlightedNode: null,
          traffic: TrafficSnapshot.zero,
          connectedSince: null,
          configChangedNeedRestart: false,
          runningConfigRaw: _invalidateRunningConfig(), // §311 — running перестал существовать
          // §557 — без ядра состояний узлов нет; «off» не должен пережить сеанс.
          endpointStates: const <String, String>{},
          endpointIdleSince: const <String, int>{},
        ),
      );
      // Haptic — на революд/краш тяжёлый, на user-инициированный stop лёгкий.
      // Триггерим только если был up (не из connecting → disconnect).
      if (prevTunnel == TunnelStatus.connected) {
        if (tunnel == TunnelStatus.revoked) {
          HapticService.I.onVpnCrashed();
        } else {
          HapticService.I.onVpnDisconnected();
        }
        // AutoUpdater триггер #4: только если реально ушли из connected
        // (чтобы не срабатывать при revoked → disconnected дубле).
        _autoUpdater?.onVpnStopped();
        AiChatController.I.vpnStopped();
      }
      if (reasonEn.isNotEmpty) {
        _addDebug(DebugSource.core, reasonEn);
      }
      // Отказ ядра на DNS-правиле с набором из одних IP-адресов: назвать
      // правило вкладки Rules, которое эту запись выпустило.
      if (stopReason is StopDnsRuleIpOnly) {
        unawaited(_nameDnsRuleStop(stopReason, _statusEpoch));
      }
      // §047 — outgoing lifecycle events (gated, default OFF). revoked → своё
      // событие; ошибочный stop (errorReason present) → VPN_ERROR + DISCONNECTED;
      // чистый user-stop → DISCONNECTED reason=user.
      if (tunnel == TunnelStatus.revoked) {
        AutomationEventEmitter.I.emitVpnRevoked();
        AutomationEventEmitter.I.emitVpnDisconnected('revoked');
      } else if (event.errorReason != null) {
        AutomationEventEmitter.I.emitVpnError('tunnel_error', event.errorReason!);
        AutomationEventEmitter.I.emitVpnDisconnected('error');
      } else {
        AutomationEventEmitter.I.emitVpnDisconnected('user');
      }
    } else if (tunnel == TunnelStatus.stopping || tunnel == TunnelStatus.connecting) {
      _stopHeartbeat();
      _emit(_state.copyWith(tunnel: tunnel));
      _armTransientTimeout(tunnel);
      return;
    } else {
      _stopHeartbeat();
      _emit(_state.copyWith(tunnel: tunnel));
    }

    // non-transient terminal event — safety-timer больше не нужен.
    _transientTimeoutTimer?.cancel();
    _transientTimeoutTimer = null;
  }

  /// §519 — надбавка к порогу `connecting` за КАЖДЫЙ wireguard/AWG-endpoint в
  /// конфиге. Пост-старт ядра стартует endpoint'ы СТРОГО ПОСЛЕДОВАТЕЛЬНО
  /// (`adapter/endpoint/manager.go` — цикл `for _, endpoint := range
  /// m.endpoints` под `m.access`), и стоимость одного на устройстве — 6.8–9.3с
  /// (замер на эмуляторе, demo 24.09.2026: `post-start endpoint/wireguard[…]
  /// completed (6.84s)`, суммарно `post-start manager completed (21.48s)`).
  /// Фиксированный порог 15с поэтому упирался НЕ в зависон, а в арифметику:
  /// живой старт с двумя endpoint'ами его уже не проходил.
  ///
  /// 10с — верхняя граница замера с запасом на телефон под нагрузкой. Порог
  /// РАСТЁТ линейно с N, потому что линейна и сама работа ядра.
  static const _connectingTimeoutPerEndpoint = Duration(seconds: 10);

  /// §519 — жёсткий потолок для `connecting`, чтобы конфиг на сотню
  /// endpoint'ов не превратил safety-timer в «никогда». 4 мин — тот порядок,
  /// на котором демо поднималось стабильно через Debug-override (240000мс).
  static const _connectingTimeoutCap = Duration(minutes: 4);

  /// §596 — надбавка к базе за КАЖДЫЙ узел сохранённого конфига (outbounds и
  /// endpoints узлов). Ядро инициализирует каждый узел на старте, и на
  /// подписке в ~230 узлов на слабом устройстве `Started` приходил ровно на
  /// 15с — таймаут убивал уже поднятый туннель. Решение владельца 30.09.2026:
  /// 0,1с на узел, 240 узлов → 24с; до 150 узлов действует база 15с.
  static const _connectingTimeoutPerNode = Duration(milliseconds: 100);

  /// §519 — сколько wireguard/AWG-endpoint'ов ядру придётся поднять на этом
  /// старте. Считаем по сохранённому конфигу (`kind == 'endpoint'`): это ровно
  /// та секция, которую перебирает endpoint-manager ядра. Прочие протоколы
  /// (vless/hysteria2/…) живут в `outbounds` и в пост-старте не блокируют.
  int get _configEndpointCount =>
      _state.configModel.nodes.where((n) => n.kind == 'endpoint').length;

  /// §596 — сколько узлов ядру придётся инициализировать: все узлы
  /// сохранённого конфига (`configModel.nodes`, outbounds и endpoints).
  int get _configNodeCount => _state.configModel.nodes.length;

  /// §519/§596 — порог для фазы `connecting`:
  /// `max(15с, 0,1с × узлы) + 10с × endpoint'ы`, но не выше потолка 4 мин.
  /// База 15с — защита от «ядро молчит»; узловая часть растёт с размером
  /// подписки (§596), endpoint'ная — с последовательным пост-стартом WG/AWG
  /// (§519). Debug-override (`set-transient-timeout`) СОХРАНЯЕТ приоритет и
  /// отменяет масштабирование: он задаёт точное значение для on-device теста
  /// force-stop'а (§140).
  Duration get _effectiveConnectingTimeout {
    if (_connectingTimeout != _defaultConnectingTimeout) {
      return _connectingTimeout; // §140 — debug-override берём дословно
    }
    final byNodes = _connectingTimeoutPerNode * _configNodeCount;
    final base = byNodes > _connectingTimeout ? byNodes : _connectingTimeout;
    final scaled =
        base + _connectingTimeoutPerEndpoint * _configEndpointCount;
    return scaled > _connectingTimeoutCap ? _connectingTimeoutCap : scaled;
  }

  /// §519/§596 — visible for testing / Debug API: действующий порог
  /// `connecting` в мс вместе с числом узлов и endpoint'ов, из которых он
  /// выведен.
  ({int connectingMs, int nodes, int endpoints})
      get debugEffectiveConnectingTimeout => (
            connectingMs: _effectiveConnectingTimeout.inMilliseconds,
            nodes: _configNodeCount,
            endpoints: _configEndpointCount,
          );

  /// §596 — ожидание вердикта страховки (фича 478) не короче порога
  /// `connecting`: иначе на большой подписке страховка бросила бы ждать
  /// ('' = «ответить нечем») раньше, чем safety-timer вынесет свой вердикт.
  /// 45с — прежнее значение, запас 5с — на доставку события Stopped.
  Duration get _startVerdictTimeout {
    final byConnecting =
        _effectiveConnectingTimeout + const Duration(seconds: 5);
    const floor = Duration(seconds: 45);
    return byConnecting > floor ? byConnecting : floor;
  }

  /// §519 — visible for testing: положить `configRaw` в state напрямую, минуя
  /// `saveParsedConfig` (тот идёт через native `saveConfig` и парс в изоляте —
  /// в unit-тесте это стенд, а не предмет проверки). Порог `connecting`
  /// выводится ровно из этого поля, поэтому тесту нужен именно он.
  @visibleForTesting
  void debugSetConfigRaw(String raw) =>
      _emit(_state.copyWith(configRaw: raw));

  /// §667 — засеять снапшот работающего конфига (§311) без RPC к ядру: тесты
  /// `saveParsedConfig` проверяют вердикт §324 против известного running.
  @visibleForTesting
  void debugSetRunningConfigRaw(String raw) =>
      _emit(_state.copyWith(runningConfigRaw: raw));

  /// §324 — пересчёт флага «нужен перезапуск» по снапшоту, как после захвата
  /// running config (тест возврата процесса UI к живому туннелю).
  @visibleForTesting
  Future<void> debugReconcileRestartFlag() => _reconcileRestartFlag();

  /// §677 — засеять снапшот групп ядра (`ccGroups`) без стрима: тест хвоста
  /// mass-ping проверяет, по каким urltest-группам идёт групповой URLTest.
  @visibleForTesting
  void debugSetCcGroups(List<CcGroup> groups) =>
      _emit(_state.copyWith(ccGroups: groups));

  /// Служба VPN чинит старт (фича 478, `StartRepair.kt`): ядро уже ответило,
  /// срок `connecting` считается заново с повтора старта. Срок самой починки
  /// держит служба.
  bool _startTimeoutHeld = false;

  void holdStartTimeout() {
    _startTimeoutHeld = true;
    if (_state.tunnel == TunnelStatus.connecting) {
      _transientTimeoutTimer?.cancel();
      _transientTimeoutTimer = null;
    }
  }

  void releaseStartTimeout() {
    _startTimeoutHeld = false;
    if (!_disposed && _state.tunnel == TunnelStatus.connecting) {
      _armTransientTimeout(TunnelStatus.connecting);
    }
  }

  /// Перезапускает safety-timer на transient-фазу. Cancel'ит предыдущий
  /// (защита от спама `Future.delayed` при множественных stopping/
  /// connecting подряд) и стартует новый. §140 — порог зависит от фазы:
  /// `connecting` (медленный старт) — длиннее, `stopping` (реальный зависон) — 3с (§287).
  /// §519 — порог `connecting` ещё и масштабируется числом endpoint'ов.
  void _armTransientTimeout(TunnelStatus expected) {
    _transientTimeoutTimer?.cancel();
    if (_startTimeoutHeld && expected == TunnelStatus.connecting) return;
    final timeout = expected == TunnelStatus.connecting
        ? _effectiveConnectingTimeout
        : _stoppingTimeout;
    // §519 — снимок числа endpoint'ов на момент постановки: конфиг может быть
    // перезаписан за время ожидания, а причина должна называть то N, из
    // которого выведен ИМЕННО этот порог.
    final endpointsAtArm = _configEndpointCount;
    if (expected == TunnelStatus.connecting) {
      _addDebug(
          DebugSource.app,
          '[vpn] connecting timeout armed: ${timeout.inMilliseconds}ms '
          '(nodes=$_configNodeCount endpoints=$endpointsAtArm)');
    }
    _transientTimeoutTimer = Timer(timeout, () async {
      if (_state.tunnel != expected) return;
      // Статистика использования: старт не уложился в срок окна (1020).
      if (expected == TunnelStatus.connecting) usageEvent(1020, split: true);
      _addDebug(
          DebugSource.app, 'Timeout in ${expected.name}, forcing disconnect');
      // §129 — таймаут transient-фазы = ядро НЕ отдало Stopped само (зависло
      // вхолостую: detour AWG→WG #2 — tun0 жив, 0 трафика, dial заклинен).
      // Раньше тут был только _emit(disconnected) — UI «disconnected», а
      // VpnService продолжал жить и роутить вхолостую, кнопка не реагировала.
      // Теперь принудительно прибиваем сервис (stopSelf в обход зависшего
      // teardown). НЕ обычный stopVPN — тот кооперативный, ждёт Stopped и сам
      // виснет. forceStopVPN — fire-and-forget. После — синхронизируем UI.
      await _vpn.forceStopVPN();
      if (_disposed) return; // §219 — могли dispose'нуться за await → не эмитим
      _addDebug(DebugSource.app, '[vpn] forceStopVPN sent (timeout in ${expected.name})');
      if (_state.tunnel != expected) return;
      // §251 — синтезированный tunnel-down: настоящий Stopped потом проглотит
      // stale-terminal guard, его clearSelected недостижим — чистим здесь.
      SelectorInfo.I.clearSelected();
      // §519 — таймаут ОБЯЗАН оставить причину. Раньше писался только
      // `lastError` (UI-строка, живёт до первого `clearError`), а
      // `lastStartError`/`stopReason` оставались пустыми: снаружи остановка
      // выглядела «молча не соединяется» при пустых `last_error`/
      // `last_start_error` и `core_reject: idle`. Для `connecting` причина
      // типизированная (`StopStartTimeout` — порог и число endpoint'ов в
      // тексте); для `stopping` оставляем прежний `connectionTimedOut`:
      // там причина «ядро не отдало Stopped», а не арифметика пост-старта.
      final timedOutStart = expected == TunnelStatus.connecting;
      final reason = timedOutStart
          ? StopStartTimeout(
              seconds: timeout.inSeconds, endpoints: endpointsAtArm)
          : null;
      if (reason != null) {
        _addDebug(DebugSource.app, reason.renderEn());
      }
      _disabledEndpoints.clear(); // §557 — сеанс VPN кончился (А1)
      _emit(_state.copyWith(
        tunnel: TunnelStatus.disconnected,
        lastError: reason != null
            ? StopReasonMsg(reason)
            : const ErrMsg(ErrKey.connectionTimedOut),
        stopReason: reason ?? _state.stopReason,
        // §250 — машинный дубль для Debug API/дампа: всегда English.
        lastStartError: reason?.renderEn() ?? _state.lastStartError,
        lastStartErrorAt: reason != null ? DateTime.now() : _state.lastStartErrorAt,
        ccGroups: const <CcGroup>[],
        groups: <String>[],
        nodes: <String>[],
        traffic: TrafficSnapshot.zero,
        connectedSince: null,
        configChangedNeedRestart: false,
        runningConfigRaw: _invalidateRunningConfig(), // §311 — синтезированный down
        // §557 — без ядра состояний узлов нет; «off» не должен пережить сеанс.
        endpointStates: const <String, String>{},
        endpointIdleSince: const <String, int>{},
      ));
      // Фича 478 — страховка ждёт вердикта старта; таймаут — тоже вердикт.
      // Без этого completer висел до своих 45с, а узел не выключался.
      if (timedOutStart) _settleStartOutcome(reason!.renderEn());
    });
  }

  // Tunnel heartbeat (_startHeartbeat / _stopHeartbeat / _checkHeartbeat /
  // _onTunnelDead / _tryCleanStop) вынесен в `home_controller/heartbeat.dart`
  // (`_HeartbeatMixin`).

  // Config persistence + import (clipboard / file) вынесены в
  // `home_controller/config_io.dart` (`_ConfigIoMixin`): _loadSavedConfig /
  // saveParsedConfig / saveConfigRaw / readFromClipboard / readFromFile.
  // §122 — Clash endpoint rebuild выпилен (данные текут CommandClient-стримами).

  // ---------------------------------------------------------------------------
  // VPN tunnel control
  // ---------------------------------------------------------------------------

  // ---------------------------------------------------------------------------
  // stop/start/reconnect — intent-based primitives
  //
  // Дизайн (после sink-fix в BoxVpnClient + blocking stopVPN на native):
  //   - `_stopInternal` / `_startInternal` — внутренние примитивы, делают
  //     один native call, без busy-management. `_stopInternal` на успехе
  //     снимает `configChangedNeedRestart`.
  //   - `stop` / `start` — public, оборачивают internal в `busy=true/false`
  //     try/finally + error surfacing в `lastError`.
  //   - `reconnect` — композиция `_stopInternal` → `_startInternal` под
  //     одним `busy`-wrap'ом. Никакого `firstWhere`/`timeout` на Dart
  //     стороне: `stopVPN` теперь блокирующий на native, caller получает
  //     control только после `setStatus(Stopped)`.
  //
  // Почему intent-based reset `configChangedNeedRestart=false` в _stopInternal
  // (а не только в _handleStatusEvent на Stopped/Started):
  //   1. Семантическая чистота. Юзер явно применил намерение (stop = "туннель
  //      прекращается, saved больше не vs running"). Старт так не умеет: при
  //      поднятом VPN служба его не исполняет, флаг снимает `connected`.
  //   2. Broadcast-канал остаётся unreliable-by-design на системном уровне
  //      (Doze, OOM, process kill) — intent reset не зависит от доставки.
  //   3. `_handleStatusEvent` reset (строки 101/127) остаётся как defense
  //      in depth: если transition пришёл без intent (например, revoke
  //      от другого VPN), флаг тоже сбросится. Идемпотентно, конфликтов нет.
  // ---------------------------------------------------------------------------

  /// Atomic stop: blocking native call + intent-based sticky reset.
  /// Returns true если native реально остановился, false на timeout.
  Future<bool> _stopInternal() async {
    final ok = await _vpn.stopVPN();
    _addDebug(DebugSource.app, '[vpn] stopVPN returned $ok');
    if (ok) {
      // Intent-based reset: юзер остановил туннель, saved конфиг больше
      // не "stale vs running" — running перестал существовать.
      _emit(_state.copyWith(configChangedNeedRestart: false));
    }
    return ok;
  }

  /// §123 — собрать и отправить строки foreground-уведомления.
  ///   title = `L×Box [final = <route.final>]` (label Направления, иначе tag)
  ///   text  = `<селектор>: <выбранная нода>`, напр. `Germany: L: 🇫🇮⚡Финляндия-2`
  ///           (селектор — label Направления, иначе tag).
  ///           Селектор = selectedGroup, нода = его `now` (= activeInGroup,
  ///           которое applyGroup заполняет из entry['now'] группы).
  ///           Нет ноды → только селектор; нет конфига → пусто (native подставит
  ///           статусный fallback "Connected").
  /// Dart владеет обеими строками — native при своих show(...) не затирает их.
  @override
  Future<void> _pushNotificationLabels() async {
    // §311 — шторка описывает ТЕКУЩИЙ туннель → route.final из среза ядра
    // (activeConfigRaw; фоллбэк на файл, если снапшот ещё не подтянут).
    final lines = notificationLines(
      routeFinal: RouteConfig.finalTag(_state.activeConfigRaw),
      selectedGroup: _state.selectedGroup,
      activeInGroup: _nodeLabelForNotification(_state.activeInGroup),
      directionLabels: _directionLabels,
    );
    await _vpn.setNotificationTitle(lines.title);
    await _vpn.setNotificationText(lines.text);
  }

  /// Имя узла в шторке — как в списке на главном: Направление своим названием,
  /// автогруппа Направления и direct — словом «Auto» / «Direct», прочее тегом.
  String? _nodeLabelForNotification(String? tag) {
    if (tag == null) return null;
    final direction = _directionLabels[tag];
    if (direction != null) return direction;
    final type = _state.activeModel[tag]?.type;
    final (role, fallback) = switch (type) {
      'urltest' when isDirectionAutoTag(tag) => ('auto', 'Auto'),
      'direct' => ('direct', 'Direct'),
      'block' => ('block', 'Block'),
      _ => ('', ''),
    };
    if (role.isEmpty) return tag;
    final title = TemplateLoader.cachedOrNull()
        ?.groupTemplates
        .magicNodes[role]
        ?.title;
    return title == null || title.isEmpty ? fallback : title;
  }

  /// Строки шторки без побочных эффектов (см. [_pushNotificationLabels]).
  /// Направление подписано label'ом (`directionLabels[tag]`), tag — фоллбэк.
  @visibleForTesting
  static ({String title, String text}) notificationLines({
    required String? routeFinal,
    required String? selectedGroup,
    required String? activeInGroup,
    required Map<String, String> directionLabels,
  }) {
    final title = (routeFinal == null || routeFinal.isEmpty)
        ? 'L×Box'
        : 'L×Box [final = ${directionLabels[routeFinal] ?? routeFinal}]';

    // selectedGroup = активный селектор (vpn-1), activeInGroup = его выбранная
    // нода (`now`). Формат подтекста: «<селектор>: <нода>».
    final group = selectedGroup == null
        ? null
        : (directionLabels[selectedGroup] ?? selectedGroup);
    final node = activeInGroup;
    final String text;
    if (group != null && group.isNotEmpty) {
      text = (node != null && node.isNotEmpty) ? '$group: $node' : group;
    } else {
      text = (node != null && node.isNotEmpty) ? node : (routeFinal ?? '');
    }
    return (title: title, text: text);
  }

  /// Atomic start: native call; флаг «нужен перезапуск» снимет `connected`.
  /// Returns true если startVPN принят (reached Starting), false иначе.
  /// Фича 478 — ожидание ИСХОДА реального старта. `startVPN()` отвечает лишь
  /// «принято к исполнению», а вердикт ядра приходит асинхронно событием
  /// статуса: `connected` = приняло, `disconnected` с текстом = отказ.
  /// Страховке нужен именно исход, поэтому здесь его ждёт completer, который
  /// разрешает обработчик события.
  Completer<String?>? _startOutcome;

  /// Все вердикты старта подряд, как их получает [_settleStartOutcome]:
  /// `null` — VPN поднялся, иначе причина остановки (пусто — без причины).
  Stream<String?> get startVerdicts => _startVerdicts.stream;
  final _startVerdicts = StreamController<String?>.broadcast(sync: true);

  /// Сколько раз VPN поднимался: по разнице видно, что соединение новое.
  int get connectCount => _connectCount;
  int _connectCount = 0;

  /// Последняя ошибка для человека: `lastError` экран гасит, едва показав.
  UiMsg? _lastProblem;

  /// Почему последний [start] или [reconnect] не дошёл до службы VPN; пусто —
  /// причина неизвестна, `null` — команда принята.
  String? get startProblem => _startProblem;
  String? _startProblem;

  void _noteStartProblem() => _startProblem = _lastProblem?.renderEn() ?? '';

  /// Разрешить ожидание: `null` — ядро приняло, иначе текст отказа.
  void _settleStartOutcome(String? error) {
    if (!_startVerdicts.isClosed) _startVerdicts.add(error);
    final c = _startOutcome;
    if (c == null || c.isCompleted) return;
    _startOutcome = null;
    c.complete(error);
  }

  /// Фича 478 — реальный старт ядра с ожиданием вердикта. `null` — принято;
  /// строка — текст отказа ядра (её разбирает PARSING_PRINCIPLES §9). Таймаут отдаёт
  /// пустую строку: ответить нечем, страховка деградирует консервативно.
  ///
  /// [guarded] — отказ разберёт вызывающий (страховка): службе VPN не нужно
  /// просить свою починку старта (`StartRepair.kt`).
  Future<String?> startAndAwaitVerdict({
    Duration? timeout,
    bool guarded = false,
  }) async {
    final effectiveTimeout = timeout ?? _startVerdictTimeout;
    final existing = _startOutcome;
    if (existing != null && !existing.isCompleted) {
      return existing.future.timeout(effectiveTimeout, onTimeout: () => '');
    }
    final c = Completer<String?>();
    _startOutcome = c;
    await start(guarded: guarded);
    if (_state.tunnel == TunnelStatus.connected) {
      _settleStartOutcome(null);
      return null;
    }
    // Старт не дошёл до ядра (startVPN отказал / нет Activity) — вердикта не ждём.
    // Причину берём не из `lastError`: экран, показав, сразу её гасит, и
    // после отказа в разрешении VPN Start оставался серым весь срок (372).
    final problem = _startProblem;
    if (!c.isCompleted && problem != null) {
      _settleStartOutcome(problem);
      return c.future;
    }
    return c.future.timeout(effectiveTimeout, onTimeout: () {
      // Завершаем ИМЕННО этот completer: иначе join-ожидающий висит, а
      // поздний Stopped не выключит узел; чужой (новый) _startOutcome не трогаем.
      if (!c.isCompleted) {
        if (_startOutcome == c) _startOutcome = null;
        c.complete('');
      }
      return '';
    });
  }

  /// §494 — ожидание вердикта headless-старта (`startVpnHeadless`). Тот же
  /// completer, что [startAndAwaitVerdict], но без Activity: для
  /// `POST /action/start-vpn-headless?guard=true`.
  Future<String?> startAndAwaitVerdictHeadless({
    Duration? timeout,
    bool guarded = false,
  }) async {
    final effectiveTimeout = timeout ?? _startVerdictTimeout;
    final existing = _startOutcome;
    if (existing != null && !existing.isCompleted) {
      return existing.future.timeout(effectiveTimeout, onTimeout: () => '');
    }
    final c = Completer<String?>();
    _startOutcome = c;
    final r = await _vpn.startVpnHeadless(guarded: guarded);
    if (!r.started) {
      // Сервис не стартовал — вердикта ядра нет. Пустая строка = unavailable
      // (как needsConsent): не подставляем stale lastError прошлого старта.
      _settleStartOutcome('');
      return c.future;
    }
    if (_state.tunnel == TunnelStatus.connected) {
      _settleStartOutcome(null);
      return null;
    }
    return c.future.timeout(effectiveTimeout, onTimeout: () {
      if (!c.isCompleted) {
        if (_startOutcome == c) _startOutcome = null;
        c.complete('');
      }
      return '';
    });
  }

  Future<bool> _startInternal({bool guarded = false}) async {
    if (!await _staleConfigGate()) return false;
    await _pushNotificationLabels();
    final ok = await _vpn.startVPN(guarded: guarded);
    // Флаг «нужен перезапуск» здесь не снимаем: `true` значит «команда
    // принята», а при поднятом VPN служба её не исполняет, и ядро остаётся на
    // прежнем конфиге. Снимает `connected` нового запуска.
    _addDebug(DebugSource.app, '[vpn] startVPN returned $ok');
    return ok;
  }

  /// 797 — конфиг на диске собран прошлой версией приложения (пересборка не
  /// удалась или заблокирована): сервис такой конфиг не запускает и отвечает
  /// «откройте приложение», хотя окно открыто. Проверка — до `startVPN`,
  /// общая для всех стартов из окна.
  /// - конфиг заблокирован (§037): закреплённый конфиг стартует, как задумано
  ///   блокировкой; тот же текст пересохраняется, это обновляет отметку версии
  ///   (снек о блокировке показывает кнопка Start на главной);
  /// - иначе не стартуем, причину видит пользователь и лог.
  /// `false` — старт отменён, `lastError` уже выставлен.
  Future<bool> _staleConfigGate() async {
    if (!await _settingsReplacedGate()) return false;
    if (!await _vpn.isConfigFromOtherVersion()) return true;
    if (await SettingsStorage.getConfigLockedForDebug()) {
      final text = await _vpn.getConfig();
      final restamped =
          text.isNotEmpty && text != '{}' && await _vpn.saveConfig(text);
      AppLog.I.warning('config locked (Debug API): starting the pinned config '
          'built by the previous app version, no rebuild '
          '(version stamp ${restamped ? 'updated' : 'NOT updated'})');
      return true;
    }
    AppLog.I.error('start refused: the config was built by the previous app '
        'version and was not rebuilt (see the config build error above)');
    _emit(_state.copyWith(
        lastError: const ErrMsg(ErrKey.configFromOtherVersionNotRebuilt)));
    return false;
  }

  /// Задача 811 — настройки заменены целиком (слот Workspaces, бэкап), а
  /// конфиг на диске собран из прежних: служба такой конфиг не запускает
  /// («Settings were replaced…»). Start окна пересобирает грязный конфиг до
  /// этой проверки, так что сюда он доходит, только если пересборки не было:
  /// - конфиг закреплён (§037): закреплённый конфиг стартует, как задумано
  ///   блокировкой; отметка перестаёт его считать устаревшим
  ///   ([PendingGroupPicks.pinnedConfigStarts]), посев ждёт снятия
  ///   блокировки;
  /// - иначе (сборка не удалась — её ошибку уже показали) не стартуем.
  /// Без отметки — одна проверка файла.
  Future<bool> _settingsReplacedGate() async {
    if (!await PendingGroupPicks.configPredatesSettings()) return true;
    if (await SettingsStorage.getConfigLockedForDebug()) {
      await PendingGroupPicks.pinnedConfigStarts();
      AppLog.I.warning('config locked (Debug API): starting the pinned config '
          'though the settings were replaced, no rebuild');
      return true;
    }
    AppLog.I.error('start refused: the settings were replaced and the config '
        'on disk was built from the previous ones (see the config build error '
        'above)');
    // Причину (ошибку сборки) уже показали; здесь — что VPN не поднят.
    _emit(_state.copyWith(lastError: const ErrMsg(ErrKey.failedToStartVpn)));
    return false;
  }

  Future<void> start({bool guarded = false}) async {
    CoreStopNotice.I.hide(); // новая попытка — прошлая причина не к ней
    _lastProblem = null;
    _startProblem = null;
    _emit(_state.copyWith(busy: true, lastError: null));
    try {
      final ok = await _startInternal(guarded: guarded);
      // 797 — отказ проверки конфига уже назвал причину.
      if (!ok && _state.lastError == null) {
        _emit(_state.copyWith(lastError: const ErrMsg(ErrKey.failedToStartVpn)));
      }
      if (!ok) _noteStartProblem();
    } catch (e) {
      _emit(_state.copyWith(lastError: formatUserError(e)));
      _noteStartProblem();
      _addDebug(DebugSource.app, 'startVPN exception: $e');
    } finally {
      _emit(_state.copyWith(busy: false));
    }
  }

  /// `true` — служба остановила туннель, ядро уже закрыто.
  Future<bool> stop() async {
    var ok = false;
    // Фича 478, ревью после v2.25.1 (M2): любой Stop — жест «туннель не
    // нужен», и идущий прогон страховки он гасит так же, как кнопка Start в
    // фазе тихого цикла. Иначе автомат доводил цикл до чистого `check` и
    // ФИНАЛЬНЫМ стартом поднимал туннель через секунды после Stop. Сюда
    // сходятся кнопка Stop, `POST /action/stop-vpn` и прочие Dart-пути;
    // нативные (плитка, Intent API, Locale) приходят событием
    // `vpn-stop-requested` (`automation_dispatcher.dart`). Без прогона — no-op.
    CoreRejectState.I.cancelRun();
    // §614 — до события `stopping`: ядро может начать рвать соединения раньше.
    AppLog.I.coreTeardown = true;
    _emit(_state.copyWith(busy: true, lastError: null));
    try {
      ok = await _stopInternal();
      if (!ok) {
        _emit(_state.copyWith(lastError: const ErrMsg(ErrKey.stopTimedOut)));
      }
    } catch (e) {
      _emit(_state.copyWith(lastError: formatUserError(e)));
      _addDebug(DebugSource.app, 'stopVPN exception: $e');
    } finally {
      _emit(_state.copyWith(busy: false));
    }
    return ok;
  }

  /// Можно ли сейчас триггерить in-place reload (cooldown-aware). UI bind'ит
  /// `IconButton.onPressed` к этому, чтобы кнопка disabled на 3s после tap'а
  /// и недоступна когда туннель не up.
  bool get canReload =>
      _state.tunnel == TunnelStatus.connected &&
      !_checkingBeforeReload &&
      (_lastReloadTap == null ||
          DateTime.now().difference(_lastReloadTap!) > _recoveryCooldown);

  /// Задача 818 — идёт проверка конфига ядром перед перезапуском: на большом
  /// конфиге она дольше cooldown'а, второй перезапуск за это время не нужен.
  bool _checkingBeforeReload = false;

  /// Задача 818 — за что ядро не приняло конфиг при последнем [reloadVpn]
  /// или [reconnect];
  /// `null` — отказа не было. Для ответов вне экрана: `lastError` экран гасит,
  /// как только показал.
  String? get reloadRefusal => _reloadRefusal;
  String? _reloadRefusal;

  /// До какого момента падение туннеля не снимает плашку узлов, выключенных
  /// перед перезапуском (818): перезапуск может пройти с кратким обрывом.
  DateTime? _restartBannerHoldUntil;
  static const _restartBannerHold = Duration(seconds: 60);

  /// Задача 818, решение владельца 21.12.2026 — что делать с отказом ядра
  /// перед перезапуском: выключить названные узлы, как при Start
  /// (`healReloadRefusal`). Привязывает экран, у которого есть контроллер
  /// подписок; без привязки — отказ показывается, как раньше.
  Future<({bool clean, String error})> Function(String error)?
      _reloadRefusalHealer;

  void bindReloadRefusalHealer(
          Future<({bool clean, String error})> Function(String error)?
              healer) =>
      _reloadRefusalHealer = healer;

  /// Ядро перезапущено мимо [reloadVpn] (возврат снапшота): снимок работающего
  /// конфига и плашка «нужен перезапуск» — от нового экземпляра.
  void coreRestartedOutside() {
    if (_disposed || !_state.tunnelUp) return;
    _reloadCount++;
    _coreCountingSince = DateTime.now();
    final stale = _state.runningConfigRaw;
    _emit(_state.copyWith(
        runningConfigRaw: _invalidateRunningConfig(),
        configChangedNeedRestart: false));
    unawaited(_captureRunningConfig(staleRaw: stale));
  }

  /// 801 — число успешных reload'ов: по разнице до и после реакции на
  /// автообновление экран решает, перезапускался ли туннель.
  int get reloadCount => _reloadCount;
  int _reloadCount = 0;

  /// In-place reload sing-box runtime через `commandServer.startOrReloadService`.
  /// Tunnel дропается на ~3s, Android Service не убивается. См. spec 030.
  ///
  /// `false` — reload не ушёл: недоступен, native ответил ошибкой или ядро не
  /// приняло сохранённый конфиг (818; VPN остаётся на прежнем).
  Future<bool> reloadVpn() async {
    if (!canReload) return false;
    final prevReloadTap = _lastReloadTap;
    _lastReloadTap = DateTime.now();
    notifyListeners();
    if (!await _savedConfigAccepted()) {
      _lastReloadTap = prevReloadTap;
      if (!_disposed) notifyListeners();
      return false;
    }
    // §141 P1.9b — раньше исключение из reloadVPN проглатывалось (uncaught
    // async) → cooldown оставался занятым, юзер не видел ошибки. Теперь
    // surface'им через _emit(lastError) и откатываем cooldown, чтобы повтор
    // был доступен сразу.
    // §311 — reload пересоздаёт box → снапшот running config протухает.
    // Запоминаем прежний ДО сброса: по нему захват ниже отличит «ядро уже
    // подменило box» от «ещё отдаёт старое». Сброс до native-вызова, epoch-bump
    // обесценивает ответ in-flight запроса от старого box'а.
    final staleSnapshot = _state.runningConfigRaw;
    _emit(_state.copyWith(runningConfigRaw: _invalidateRunningConfig()));
    final bool ok;
    try {
      ok = await _vpn.reloadVPN();
      _addDebug(DebugSource.app, '[vpn] reload → ok=$ok');
      // §323 — intent-based reset, как в `_stopInternal()`: ядро перечитало
      // конфиг с диска (`ConfigManager.load()` → `startOrReloadService`), значит
      // running == saved и плашка «restart to apply» неактуальна. Раньше флаг
      // выживал успешный reload, и юзер видел плашку над уже применённым
      // конфигом — жать было нечего. Только при ok: провалившийся reload
      // оставил ядро на старом конфиге, плашка там честная.
      if (ok && !_disposed) {
        _reloadCount++;
        SourceUpdateNotice.I.clear(); // 801 — обновление применено
        _coreCountingSince = DateTime.now(); // §771 — счётчики ядра с нуля
        _emit(_state.copyWith(configChangedNeedRestart: false));
      }
    } catch (e) {
      _lastReloadTap = prevReloadTap; // откат cooldown
      _addDebug(DebugSource.app, '[vpn] reload error: $e');
      if (!_disposed) {
        _emit(_state.copyWith(
            lastError: PrefixedMsg(ErrPrefix.reloadFailed, formatUserError(e))));
      }
      return false;
    }
    // §311 — ПЕРЕзахват снапшота после reload'а. Прямой триггер обязателен:
    // groups-push при in-place reload может не прийти вовсе (CommandClient
    // переживает reload, дерево групп то же, а `_startGroupsPull` заводится
    // только на переходе в connected, которого при reload нет — §049 F4).
    // Device-факт 26.07: пока захват висел на `_applyGroups`, снапшот залипал
    // в null до конца сессии, и весь UI молча деградировал на saved-файл.
    //
    // staleRaw — вторая половина того же device-факта: `reloadVPN` шлёт
    // broadcast и сразу возвращает управление, а ядро в этот момент ещё
    // STARTED со СТАРЫМ box'ом и честно отдаёт доreload'ный конфиг (ретрай
    // «по null» его не отсеет). Поэтому ждём ответ, ОТЛИЧНЫЙ от прежнего.
    unawaited(_captureRunningConfig(staleRaw: staleSnapshot));

    // §367 — автопинг после in-place reload. Та же дыра, что у снапшота выше
    // (§311) и у `_startGroupsPull` (§049 F4): `_scheduleAutoPing` висит на
    // ПЕРЕХОДЕ в connected, а при reload перехода нет — статус остаётся
    // connected. Симптом: сменил подписку с включённой галкой автоприменения,
    // экран перерисовался новым составом узлов, но все они без задержек —
    // пинга никто не запускал (при обычном старте он идёт сам).
    //
    // Состав узлов после reload другой, значит прежние `lastDelay` к ним не
    // относятся. Тот же 5-секундный отложенный запуск, что на connect: ядру
    // нужно время поднять новые outbound'ы. Гейты (галка `auto_ping_on_start`,
    // tunnelUp, непустой список) — внутри `_scheduleAutoPing`.
    //
    // ВАЖНО: сначала подтянуть группы, потом планировать пинг. `_state.nodes`
    // (по которому пингуем) наполняет `_applyGroups` из groups-стрима, а тот
    // при in-place reload может не прийти вовсе — ровно то, о чём §311-коммент
    // выше. Device-факт 03.08: reload отработал, снапшот захватился, а
    // groups-push не пришёл — таймер срабатывал на пустом/устаревшем списке и
    // тихо выходил по `nodes.isEmpty`. Пинга не было, хотя экран показывал
    // новый состав (его рисует saved-конфиг, не ядро). Тот же unary-`getGroups`,
    // что делает pull-to-refresh — им юзер и «чинил» это руками.
    unawaited(() async {
      await pullToRefresh();
      await _scheduleAutoPing();
    }());

    // Cooldown timer перерендерит canReload через 3s — назначаем future
    // notifyListeners (без heavy timer'а; achievable через delayed Future).
    // §141 P1.9a — гейт `_disposed`: контроллер мог умереть за время cooldown.
    Future.delayed(_recoveryCooldown, () {
      if (!_disposed && _lastReloadTap != null) notifyListeners();
    });
    return ok;
  }

  /// Задача 818 — примет ли ядро сохранённый конфиг. При reload ядро сначала
  /// закрывает работающий экземпляр, и отказ нового конфига оставлял человека
  /// без VPN. `false` — причина отказа уже в `lastError`, либо за время
  /// проверки VPN выключился.
  ///
  /// Конфиг, на котором ядро уже работает, не проверяется. Нет ответа (старый
  /// native, таймаут) — reload идёт как прежде.
  Future<bool> _savedConfigAccepted() async {
    _reloadRefusal = null;
    // Флаг «нужен перезапуск» без снимка работающего конфига не доказывает,
    // что ядро уже на сохранённом: после прошлого перезапуска снимок ещё не
    // пришёл, а повторная запись того же конфига флаг гасит (дифф с прошлой
    // записью). Тогда проверяем, как при поднятом флаге.
    if (!_state.configChangedNeedRestart && _state.runningConfigRaw != null) {
      return true;
    }
    _checkingBeforeReload = true;
    var healed = false;
    try {
      while (true) {
        final config = _state.configRaw;
        final check = await _vpn.checkConfig(config);
        if (_disposed || _state.tunnel != TunnelStatus.connected) return false;
        // Конфиг успели пересобрать: ядро прочтёт новый, проверять его.
        if (_state.configRaw != config) continue;
        if (check == null || check.ok) return true;
        var refusal = check.error;
        // Узлы, мешающие подъёму, выключаются, как при Start; один раз на
        // перезапуск — цикл выключения сам доводит конфиг до чистого.
        final healer = _reloadRefusalHealer;
        if (healer != null && !healed) {
          healed = true;
          _addDebug(DebugSource.app,
              '[vpn] the core refused the config before restart: $refusal');
          final r = await healer(refusal);
          if (_disposed || _state.tunnel != TunnelStatus.connected) {
            return false;
          }
          if (r.clean) {
            _restartBannerHoldUntil =
                DateTime.now().add(_restartBannerHold);
            continue;
          }
          if (r.error.isEmpty) return false; // отменил человек
          refusal = r.error;
        }
        _addDebug(DebugSource.app,
            '[vpn] restart skipped, the core refused the config: $refusal');
        _reloadRefusal = refusal;
        _emit(_state.copyWith(
            lastError: PrefixedMsg(ErrPrefix.reloadFailed, RawMsg(refusal))));
        return false;
      }
    } finally {
      _checkingBeforeReload = false;
    }
  }

  /// §667 — единственный гейт «применять ли сохранённый конфиг к живому
  /// туннелю» (§338). Пути пересборки (воронка home, правка цепочек и
  /// добавление источников §558, Направление с home) лишь сообщают сюда, что
  /// конфиг сохранён; решение — здесь, одно для всех. `true` — reload
  /// запущен. Условия, все одновременно:
  ///
  /// 1. галка «Auto-restart VPN on settings change» включена;
  /// 2. туннель up («перезапуск» ≠ «запуск»: лежащий подхватит конфиг на Start);
  /// 3. `configChangedNeedRestart` — §324-вердикт: saved разошёлся с running
  ///    (`fresh` → ядро уже на этом конфиге, рвать незачем);
  /// 4. [canReload] — connected и cooldown 3 с прошёл.
  ///
  /// Срыв только по cooldown (п. 4 при connected) планирует ОДИН отложенный
  /// повтор на момент его истечения: до §667 скип был молчаливым, и вторая
  /// правка в пределах 3 с оставалась розовой плашкой (Д4). Повтор заново
  /// проверяет все четыре условия (конфиг могли применить руками, туннель —
  /// опустить) и второго таймера при ждущем не ставит. Срыв по не-connected
  /// повтора не планирует.
  ///
  /// На окно от решения «запускаем» до конца [reloadVpn] держит
  /// `state.autoApplying` — плашка «restart VPN» подавлена (см. поле).
  Future<bool> applyIfAutoReload() async {
    if (_disposed) return false;
    if (!_state.tunnelUp) return false;
    if (!_state.configChangedNeedRestart) {
      AppLog.I.debug('§338: reload skipped — config identical to running');
      return false;
    }
    if (!await SettingsStorage.getAutoReloadOnChange()) return false;
    // Условия 2–3 — заново: галка читалась через await.
    if (_disposed || !_state.tunnelUp || !_state.configChangedNeedRestart) {
      return false;
    }
    if (!canReload) {
      if (_state.tunnel == TunnelStatus.connected && _lastReloadTap != null) {
        _scheduleAutoApplyRetry();
        AppLog.I.warning(
            '§338: reload skipped — cooldown, retry scheduled');
      } else {
        AppLog.I.warning(
            '§338: reload skipped — not connected, banner stays');
      }
      return false;
    }
    _autoApplyRetry?.cancel();
    _autoApplyRetry = null;
    AppLog.I.info('§338: auto-reload on settings change');
    _emit(_state.copyWith(autoApplying: true));
    try {
      return await reloadVpn();
    } finally {
      if (!_disposed) _emit(_state.copyWith(autoApplying: false));
    }
  }

  /// §667 — отложенный повтор [applyIfAutoReload] после cooldown. Один на
  /// контроллер: второй вызов во время ожидания таймер не трогает.
  Timer? _autoApplyRetry;

  /// §667 — тестовый мост: ждёт ли повтор авто-применения.
  @visibleForTesting
  bool get autoApplyRetryPendingForTesting => _autoApplyRetry?.isActive ?? false;

  void _scheduleAutoApplyRetry() {
    if (_autoApplyRetry?.isActive ?? false) return;
    // `canReload` требует строго БОЛЬШЕ cooldown'а — небольшой запас, чтобы
    // повтор не споткнулся о тот же гейт на границе.
    final elapsed = DateTime.now().difference(_lastReloadTap!);
    var wait = _recoveryCooldown - elapsed + const Duration(milliseconds: 100);
    if (wait.isNegative) wait = const Duration(milliseconds: 100);
    _autoApplyRetry = Timer(wait, () {
      _autoApplyRetry = null;
      if (_disposed) return;
      unawaited(applyIfAutoReload());
    });
  }

  /// Reset network sub-state (experimental, spec 031). Не дропает runtime.
  /// UI пока не использует — только через Debug API для экспериментов.
  Future<bool> resetNetwork() async {
    if (_state.tunnel != TunnelStatus.connected) return false;
    if (_lastResetNetworkTap != null &&
        DateTime.now().difference(_lastResetNetworkTap!) < _recoveryCooldown) {
      return false;
    }
    _lastResetNetworkTap = DateTime.now();
    final ok = await _vpn.resetNetwork();
    _addDebug(DebugSource.app, '[vpn] resetNetwork → ok=$ok');
    return ok;
  }

  /// Reconnect = `_stopInternal` → `_startInternal`. Blocking на native
  /// даёт нам уверенность что между stop и start нет race окна в
  /// `onStartCommand` guard'е. busy=true держится на всю цепочку, чтобы
  /// UI не дал повторно нажать.
  ///
  /// Если туннель уже down — просто делегируем в `start()`.
  Future<void> reconnect() async {
    if (_checkingBeforeReload) {
      // 818 — перезапуск уже идёт
      _startProblem = 'another restart is still running';
      return;
    }
    _reloadRefusal = null;
    final wasUp = _state.tunnel == TunnelStatus.connected ||
        _state.tunnel == TunnelStatus.connecting;
    if (!wasUp) {
      await start();
      return;
    }
    _lastProblem = null;
    _startProblem = null;
    _emit(_state.copyWith(busy: true, lastError: null));
    try {
      // 818 — как в [reloadVpn]: отвергнутый конфиг не выключает VPN.
      if (_state.tunnel == TunnelStatus.connected &&
          !await _savedConfigAccepted()) {
        return;
      }
      final stopped = await _stopInternal();
      if (!stopped) {
        _emit(_state.copyWith(
            lastError: const ErrMsg(ErrKey.stopTimedOutReconnectAborted)));
        _noteStartProblem();
        _addDebug(DebugSource.app, 'reconnect: stop timed out, aborting start');
        return;
      }
      final started = await _startInternal();
      if (!started && _state.lastError == null) {
        _emit(_state.copyWith(lastError: const ErrMsg(ErrKey.failedToStartVpn)));
      }
      if (!started) _noteStartProblem();
    } catch (e) {
      _emit(_state.copyWith(lastError: formatUserError(e)));
      _noteStartProblem();
      _addDebug(DebugSource.app, 'reconnect exception: $e');
    } finally {
      _emit(_state.copyWith(busy: false));
    }
  }

  // ---------------------------------------------------------------------------
  // §122 — CommandClient data streams (заменяют Clash API HTTP-петли)
  // ---------------------------------------------------------------------------

  /// Таймстемп последнего status-снапшота — для watchdog (§122 заменяет
  /// heartbeat HTTP-fail: «тишина» стрима = ядро не отвечает).
  DateTime? _lastCcStatusAt;
  @override
  DateTime? get lastCcStatusAt => _lastCcStatusAt;

  /// §187 — скорректировать `connectedSince` по реальному uptime туннеля из
  /// native (companion, переживает swipe). Зовётся на `connected`. На свежем
  /// старте uptime≈0 → коррекции нет; на cold-start (reopen) uptime значимый →
  /// сдвигаем `connectedSince` назад на реальное время старта. Порог 2с отсекает
  /// дребезг свежего старта (мелкая задержка между Started и pull).
  Future<void> _syncUptimeFromNative() async {
    final uptimeMs = await _vpn.getTunnelUptimeMs();
    if (_disposed || _state.tunnel != TunnelStatus.connected) return;
    if (uptimeMs < 2000) return; // свежий старт — connectedSince≈now уже верно
    final realStart = DateTime.now().subtract(Duration(milliseconds: uptimeMs));
    _emit(_state.copyWith(connectedSince: realStart));
  }

  /// Поднять push-стримы CommandClient'а и `screenClient` (outbounds+groups+
  /// connections). Зовётся на `connected`. Идемпотентно — отменяет прежние
  /// подписки перед новыми (защита от двойного connect).
  Future<void> _startCcStreams() async {
    _ccStatusSub?.cancel();
    _ccGroupsSub?.cancel();
    _resetGroupsGate();
    // §122 КРИТИЧНО — ПОРЯДОК: сперва навешиваем Dart-подписки (это
    // инициализирует ленивые `late final` стримы CcChannel → ставит native
    // sink'и через EventChannel.onListen), и ТОЛЬКО ПОТОМ connectScreen().
    // Иначе race: connectScreen() поднимает screenClient, ядро эмитит РАЗОВЫЙ
    // снапшот groups до того как Dart-подписка успела встать → снапшот
    // отбрасывается (sink ещё null) → «главный экран пустой при старте».
    _ccStatusSub = _cc.status.listen(_onCcStatus, onError: (Object e) {
      _addDebug(DebugSource.app, 'cc status stream error: $e');
    });
    _ccGroupsSub = _cc.groups.listen(_onCcGroups, onError: (Object e) {
      _addDebug(DebugSource.app, 'cc groups stream error: $e');
    });
    // §185 — cold-start после swipe-keep: native screenRefs протух (PERSISTENT
    // поле CC, пережил swipe; Dart-движок умер без disconnectScreen). Сбросить
    // refcount/паузу + закрыть осиротевший screen/profiler-клиент ПЕРЕД
    // connectScreen, иначе тот увидит refs>0 → не переподнимет screenClient на
    // свежие sink'и → пустой UI.
    //
    // §193 — resync зовём ТОЛЬКО на ПЕРВЫЙ `_startCcStreams` нового Dart-движка
    // (cold-start). Раньше — на КАЖДЫЙ `connected` (реконнект тоже): resync
    // disconnect'ит screenClient, а connections — single-shot (нет pull, нет
    // нового reset при refcount>0) → Stats терял соединения на любой реконнект.
    // groups самоисцелялись pull'ом, connections — нет. На реконнектах refcount
    // консистентен (тот же движок) → resync не нужен, обычный connectScreen.
    if (!_didColdStartResync) {
      _didColdStartResync = true;
      await _cc.resyncForReopen();
      if (_disposed || !_state.tunnelUp) return; // ушли за await
    }
    // §2.8 — теперь sink'и стоят + refcount чист → поднимаем screenClient.
    unawaited(_cc.connectScreen());
    // §605 — profilerClient (запись Live, dns-детектор) пережил остановку
    // туннеля только в Dart-счётчике: native его порвал. Переподнимаем.
    unawaited(_cc.restartProfiler());
    unawaited(_cc.restartScreenDns()); // §816 — то же для DNS на Conns
    // §122/SPEC015 — детерминированный pull стартового снапшота групп. Раньше
    // тут был watchdog, пересоздававший весь screenClient (`refreshScreen`) —
    // он НЕ заставлял ядро переслать снапшот (device-факт: 2 ретрая впустую).
    // Теперь честный unary `getGroups`: читает дерево групп напрямую, минуя
    // гонку стартового push'а (`waitForStarted`/SubscribeGroups). Push-стрим
    // остаётся для live-обновлений; pull — гарантия что экран не пуст.
    _startGroupsPull();
  }

  /// §311 — guard от параллельных захватов снапшота.
  bool _fetchingRunningConfig = false;

  /// Захват, попрошенный новой сессией ядра, пока шёл прежний: без него снимок
  /// оставался пустым до перезапуска приложения (возврат снапшота сразу после
  /// пересоздания главного экрана).
  ({String? stale})? _captureNext;

  /// §311 — пауза перед первым запросом снапшота после `reloadVpn`.
  /// `reloadVPN` шлёт broadcast и сразу возвращает управление; ядро в этот
  /// момент ещё STARTED со старым box'ом, поэтому мгновенный RPC отдал бы
  /// доreload'ный конфиг (device-факт 26.07). 1.2с — с запасом к наблюдаемой
  /// подмене; ретраи ниже добирают, если ядро задержалось.
  static const _reloadCapturePause = Duration(milliseconds: 1200);

  /// §311 — epoch сессии ядра для снапшота. Bump'ается ВМЕСТЕ с каждым
  /// сбросом `runningConfigRaw`. Нужен потому, что `tunnelUp` НЕ различает
  /// сессии: in-place reload идёт **без status-flap** (§049 F4 — ядро остаётся
  /// `Started`), CommandServer его переживает, а groups-стрим не гасится.
  /// Без epoch'а fetch, стартовавший до/во время reload'а, отвечал бы конфигом
  /// СТАРОГО box'а и коммитил его ПОСЛЕ сброса — pre-check `!= null` затем
  /// блокировал бы refetch, и stale-снапшот управлял бы `activeModel` до конца
  /// сессии (ровно класс бага §311). Образец — epoch-гейт mass-ping'а.
  int _runningConfigEpoch = 0;

  /// §311 — инвалидация снапшота: bump epoch'а + сам сброс одним движением.
  /// Возвращает `null` для передачи в `copyWith(runningConfigRaw: ...)`, чтобы
  /// «сбросили, но забыли bump'нуть» было невыразимо. Зовётся на КАЖДОМ
  /// переходе сессии ядра (см. вызовы).
  @override
  String? _invalidateRunningConfig() {
    _runningConfigEpoch++;
    _cancelAutoPingRetry(); // повтор — про узлы прежнего конфига
    return null;
  }

  /// §311 — захват снапшота работающего конфига (kernel SPEC 036).
  ///
  /// Триггерится **прямо** на сменах сессии ядра — переход в `connected` и
  /// `reloadVpn` — а не побочным эффектом чужого пути. Раньше висел на
  /// `_applyGroups`, и device-тест 26.07 показал дыру: при in-place reload
  /// groups-push может не прийти вовсе (CommandClient переживает reload, дерево
  /// групп то же, а `_startGroupsPull` заводится только на переходе в connected,
  /// которого при reload не бывает — §049 F4) → снапшот залипал в `null` на всю
  /// сессию, и весь UI молча деградировал на saved-файл.
  ///
  /// Неблокирующе (`unawaited` на вызывающей стороне) + короткий ретрай:
  /// `startOrReloadService` асинхронный, сразу после старта/reload'а новый box
  /// ещё не `STARTED` и RPC отвечает `FailedPrecondition` (обвязка → null).
  /// Шаги те же, что у groups-pull (SPEC015). Исчерпали попытки — остаёмся без
  /// снапшота: `activeModel` деградирует к saved-файлу (поведение до §311).
  Future<void> _captureRunningConfig({String? staleRaw}) async {
    if (_disposed) return;
    if (_fetchingRunningConfig) {
      _captureNext = (stale: staleRaw);
      return;
    }
    if (!_state.tunnelUp) return;
    _fetchingRunningConfig = true;
    final epoch = _runningConfigEpoch;
    try {
      // §311 — после reload'а первый ответ приходит от ЕЩЁ НЕ подменённого
      // box'а: `reloadVPN` шлёт broadcast и сразу возвращает управление, ядро
      // в этот момент STARTED со старым конфигом. RPC при этом не ошибается —
      // он честно отдаёт доreload'ный документ, поэтому ретрай «по null» его
      // не отсеивает (device-факт 26.07). Отсеиваем по содержимому: пока ответ
      // равен известному устаревшему снапшоту — ждём и спрашиваем снова.
      if (staleRaw != null) await Future<void>.delayed(_reloadCapturePause);
      // §384 — последний непустой ответ, равный `staleRaw`. Нужен для
      // fallback'а ниже: reload на байт-в-байт идентичный конфиг (типовой
      // случай — подписка отдала тот же список нод) даёт ответ, вечно равный
      // прежнему снапшоту, и цикл «ждём ОТЛИЧНЫЙ ответ» исчерпывает попытки.
      String? echoedRaw;
      var attempts = _groupsPullMaxAttempts;
      for (var attempt = 0; attempt < attempts; attempt++) {
        final raw = await _cc.getRunningConfig();
        // §219 — dispose/ушли из connected за await → не эмитим.
        if (_disposed || !_state.tunnelUp) return;
        // §311 — сессия ядра сменилась за время RPC (reload/реконнект): ответ
        // от СТАРОГО box'а, коммитить нельзя. Захват новой сессии ждёт конца
        // этой петли ([_captureNext]).
        if (epoch != _runningConfigEpoch) {
          _addDebug(DebugSource.app,
              '[cc] running config dropped (epoch $epoch → $_runningConfigEpoch)');
          return;
        }
        if (raw != null && raw != staleRaw) {
          _emit(_state.copyWith(runningConfigRaw: raw));
          _addDebug(DebugSource.app,
              '[cc] running config captured (${raw.length} bytes)');
          _reapplyDisabledEndpoints(); // §557 — новый box стартовал
          unawaited(_reconcileRestartFlag()); // §324 — флаг по снапшоту ядра
          unawaited(_applyPendingGroupPicks()); // задача 811
          return;
        }
        // null = ядро ещё не STARTED; == staleRaw = box ещё не подменён.
        if (raw != null) echoedRaw = raw;
        // Обычное окно кончилось, а ядро всё отдаёт прежний документ. Если он
        // не совпадает с сохранённым конфигом, это ещё старый box: reload
        // идёт дольше окна (тяжёлый конфиг, медленное устройство), и принять
        // этот ответ значит залипнуть со старым снапшотом. Ждём дольше.
        if (attempt == attempts - 1 &&
            attempts == _groupsPullMaxAttempts &&
            staleRaw != null &&
            echoedRaw != null &&
            await _echoBehindSaved(echoedRaw)) {
          if (_disposed || !_state.tunnelUp) return;
          attempts = _reloadCaptureLongAttempts;
          _addDebug(DebugSource.app,
              '[cc] running config still the previous one after reload, waiting longer');
        }
        await Future<void>.delayed(_groupsPullStep);
      }
      // §384 — попытки исчерпаны, но ядро всё это время СТАБИЛЬНО отвечало тем
      // же документом. Через ~5с после успешного reload'а это уже не «box ещё
      // не подменён», а «новый box крутит идентичный конфиг» — законный ответ.
      // Коммитим его: иначе снапшот залипает в null до конца сессии, §324
      // теряет собеседника и отвечает `unknown` на каждое сохранение, а плашка
      // «Config changed» становится неснимаемой (device-verified на эмуляторе).
      if (echoedRaw != null && epoch == _runningConfigEpoch && !_disposed) {
        _emit(_state.copyWith(runningConfigRaw: echoedRaw));
        _addDebug(DebugSource.app,
            '[cc] running config unchanged after reload (${echoedRaw.length} bytes)');
        _reapplyDisabledEndpoints(); // §557 — новый box стартовал
        unawaited(_reconcileRestartFlag()); // §324 — флаг по снапшоту ядра
        unawaited(_applyPendingGroupPicks()); // задача 811
      } else if (!_disposed) {
        _addDebug(DebugSource.app,
            '[cc] running config unavailable after $_groupsPullMaxAttempts attempts');
      }
    } finally {
      _fetchingRunningConfig = false;
      final next = _captureNext;
      _captureNext = null;
      if (next != null && epoch != _runningConfigEpoch) {
        unawaited(_captureRunningConfig(staleRaw: next.stale));
      }
    }
  }

  /// Отстаёт ли ответ ядра [echo] от сохранённого конфига: вердикт §324 по
  /// нему — `stale`. Нет файла или ответа нет — `false` (как раньше).
  Future<bool> _echoBehindSaved(String echo) async {
    try {
      final saved = await ConfigDirtyCheck.readSavedConfig();
      if (saved == null || saved.trim().isEmpty) return false;
      return await _checkStaleness(saved, running: echo) ==
          StalenessVerdict.stale;
    } catch (_) {
      return false;
    }
  }

  /// Попыток захвата снапшота, пока после reload ядро отдаёт прежний документ,
  /// не совпадающий с сохранённым: ~30 с вместе с обычным окном.
  static const _reloadCaptureLongAttempts = 75;

  Timer? _groupsPullTimer;
  // getGroups бросает (status.Error), пока сервис не STARTED — ретраим короткими
  // шагами, ПОКА не получим снапшот. Не «N попыток и сдаёмся»: pull дешёвый и
  // детерминированный, тянем до успеха либо до ухода из connected.
  static const _groupsPullStep = Duration(milliseconds: 400);
  static const _groupsPullMaxAttempts = 12; // ~5с суммарно — щедрый STARTED- window

  void _startGroupsPull([int attempt = 0]) {
    if (attempt == 0) _resetGroupMembers(); // §795 — новый старт, новый состав
    _groupsPullTimer?.cancel();
    _groupsPullTimer = Timer(_groupsPullStep, () async {
      if (!_state.tunnelUp) return; // ушли из connected — pull неактуален
      // Группы уже наполнены (push доехал) — pull не нужен.
      if (_state.ccGroups.isNotEmpty) return;
      final groups = await _cc.getGroups();
      if (_disposed || !_state.tunnelUp) return; // §219 — dispose/ушли за await
      if (groups == null) {
        // Ядро ещё не STARTED (getGroups бросил) — ретраим.
        if (attempt + 1 < _groupsPullMaxAttempts) {
          _startGroupsPull(attempt + 1);
        } else {
          _addDebug(DebugSource.app,
              '[cc] getGroups still unavailable after $_groupsPullMaxAttempts attempts');
        }
        return;
      }
      if (groups.isEmpty) {
        // STARTED, но групп реально нет (конфиг без selector'ов) — применим как
        // есть (один раз), повторно не тянем.
        _addDebug(DebugSource.app, '[cc] getGroups → empty (no selector groups)');
        _applyGroups(groups);
        return;
      }
      _addDebug(DebugSource.app,
          '[cc] getGroups pull → ${groups.length} groups');
      _applyGroups(groups);
    });
  }

  /// §535 (ядро SPEC 097) — снять состояния WG/AWG-endpoint'ов unary-pull'ом.
  ///
  /// Единственный путь: `endpointState`/`idleSinceSeconds` ядро заполняет
  /// только в ответе `GetOutbounds`; поток `outbounds` и дерево групп их не
  /// несут. Зовётся с heartbeat-тика (5 с) при живом туннеле.
  ///
  /// no-throw и не трогает state зря: `null` (ядро не-STARTED / нет клиента)
  /// оставляет прошлую карту — «неизвестно» не должно стирать показанное.
  /// Узлы без состояния (не endpoint'ы) в карту не кладём.
  @override
  Future<void> _refreshEndpointStates() async {
    final list = await _cc.getOutbounds();
    if (_disposed || !_state.tunnelUp) return; // §219 — ушли за await
    if (list == null) return; // недоступно — прошлую карту не трогаем
    final next = <String, String>{};
    final idle = <String, int>{};
    // §715 — замеры URL-теста ядра (история узла, общая для всех групп):
    // в псевдо-Направление `coreDirection`, в показе — «чужой» замер §325.
    // 0 при ненулевом времени теста = ядро мерило и не дождалось → ERR.
    final core = <String, int>{};
    for (final o in list) {
      if (o.urlTestTime > 0) {
        core[o.tag] = o.urlTestDelay > 0 ? o.urlTestDelay : -1;
      }
      if (o.endpointState.isEmpty) continue;
      next[o.tag] = o.endpointState;
      // §540 — простой нужен только спящим (свойства узла: «idle for N s»).
      if (o.endpointState == CcEndpointState.asleep) {
        idle[o.tag] = o.idleSinceSeconds;
      }
    }
    // §557 — страховка решения А1: ядро не хранит выключатель, и узел из
    // множества, который ядро видит включённым, значит, что старт/reload
    // прошёл мимо переприменения. Гасим его снова с этого же тика.
    final drifted = [
      for (final t in _disabledEndpoints)
        if (next[t] != null && next[t] != CcEndpointState.disabled) t,
    ];
    if (drifted.isNotEmpty) unawaited(_disableEndpoints(drifted));
    // Ровно те же карты — не будим UI лишним emit'ом (тик идёт каждые 5 с).
    final prev = _state.endpointStates;
    final prevIdle = _state.endpointIdleSince;
    final prevCore = _state.delayByDirection[HomeState.coreDirection] ??
        const <String, int>{};
    if (next.length == prev.length &&
        next.entries.every((e) => prev[e.key] == e.value) &&
        idle.length == prevIdle.length &&
        idle.entries.every((e) => prevIdle[e.key] == e.value) &&
        core.length == prevCore.length &&
        core.entries.every((e) => prevCore[e.key] == e.value)) {
      return;
    }
    final delays = Map<String, Map<String, int>>.of(_state.delayByDirection);
    if (core.isEmpty) {
      delays.remove(HomeState.coreDirection);
    } else {
      delays[HomeState.coreDirection] = core;
    }
    _emit(_state.copyWith(
      endpointStates: next,
      endpointIdleSince: idle,
      delayByDirection: delays,
    ));
  }

  /// §557 (ядро SPEC 106) — теги WG/AWG-узлов, выключенных пользователем в
  /// этом сеансе VPN. Ядро выключатель не хранит (reload/apply стартует все
  /// узлы включёнными), поэтому множество переприменяется после каждого
  /// старта ядра в сеансе и сбрасывается, когда туннель опускается (решение А1).
  final Set<String> _disabledEndpoints = <String>{};

  /// §557 — выключить/включить WG/AWG-узел на лету. `null` — успех, иначе
  /// код отказа (`not_found` / `invalid_argument` / `failed_precondition` /
  /// `unavailable` / `error`); текст для юзера строит UI. Узел, выбранный
  /// сейчас в selector, выключать можно: трафик через него просто встанет,
  /// как у мёртвого узла (решение Б1).
  Future<String?> setEndpointEnabled(String tag, bool enabled) async {
    if (!_state.tunnelUp) return 'failed_precondition';
    // Включение убирает тег из множества ДО вызова: тик heartbeat'а между
    // вызовом и ответом не должен погасить узел обратно.
    if (enabled) _disabledEndpoints.remove(tag);
    final String st;
    try {
      st = await _cc.setEndpointEnabled(tag, enabled);
    } on PlatformException catch (e) {
      if (enabled && e.code != 'not_found') _disabledEndpoints.add(tag);
      _addDebug(DebugSource.app,
          '[cc] setEndpointEnabled($tag, $enabled) → ${e.code}: ${e.message}');
      return e.code;
    } on MissingPluginException {
      if (enabled) _disabledEndpoints.add(tag);
      return 'error';
    }
    if (_disposed) return null;
    if (!enabled) _disabledEndpoints.add(tag);
    _addDebug(DebugSource.app, '[cc] setEndpointEnabled($tag, $enabled) → $st');
    _patchEndpointState(tag, st);
    return null;
  }

  /// §557 — состояние из ответа выключателя сразу в карту, не дожидаясь тика.
  void _patchEndpointState(String tag, String st) {
    if (st.isEmpty || !_state.tunnelUp) return;
    final next = Map<String, String>.of(_state.endpointStates)..[tag] = st;
    final idle = Map<String, int>.of(_state.endpointIdleSince);
    if (st != CcEndpointState.asleep) idle.remove(tag);
    _emit(_state.copyWith(endpointStates: next, endpointIdleSince: idle));
  }

  /// Задача 811 — запасной путь для выбора сервера, который ядро не видит
  /// (пары [PendingGroupPicks]): служба отдаёт его ядру сама после старта и
  /// перезагрузки; здесь — на захвате снимка новой сессии, если пары ещё
  /// ждут. Решает и выбирает та же функция службы в `:bg` под её монитором:
  /// второй проход видит пару снятой. Проходы окна не накладываются. Ядро
  /// крутит не тот конфиг, что на диске (сборка сохранена без перезапуска,
  /// вердикт §324 не `fresh`), — пары ждут перезапуска: теги относятся к
  /// конфигу на диске.
  bool _applyingPendingPicks = false;

  Future<void> _applyPendingGroupPicks() async {
    if (_applyingPendingPicks || _disposed || !_state.tunnelUp) return;
    _applyingPendingPicks = true;
    try {
      if (!await PendingGroupPicks.exists()) return;
      final saved = await ConfigDirtyCheck.readSavedConfig();
      if (saved == null || saved.trim().isEmpty) return;
      if (await _checkStaleness(saved) != StalenessVerdict.fresh) return;
      if (_disposed || !_state.tunnelUp) return;
      final applied = await _cc.applyPendingGroupPicks();
      if (applied <= 0 || _disposed || !_state.tunnelUp) return;
      final fresh = await _cc.getGroups();
      if (fresh != null && !_disposed) _applyGroups(fresh);
    } catch (e) {
      _addDebug(DebugSource.app, 'pending group picks: $e');
    } finally {
      _applyingPendingPicks = false;
    }
  }

  /// §557 — переприменить множество выключенных после старта/reload'а ядра.
  /// Зовётся по факту захвата снапшота новой сессии (§311), то есть когда
  /// новый box уже STARTED. Тег, которого в конфиге больше нет (или он
  /// перестал быть WG/AWG), выкидывается молча.
  void _reapplyDisabledEndpoints() {
    if (_disabledEndpoints.isEmpty) return;
    unawaited(_disableEndpoints(_disabledEndpoints.toList()));
  }

  Future<void> _disableEndpoints(List<String> tags) async {
    final epoch = _runningConfigEpoch;
    for (final tag in tags) {
      if (_disposed || !_state.tunnelUp || epoch != _runningConfigEpoch) return;
      if (!_disabledEndpoints.contains(tag)) continue; // успели включить
      try {
        final st = await _cc.setEndpointEnabled(tag, false);
        if (_disposed || !_disabledEndpoints.contains(tag)) continue;
        _patchEndpointState(tag, st);
      } on PlatformException catch (e) {
        if (e.code == 'not_found' || e.code == 'invalid_argument') {
          _disabledEndpoints.remove(tag);
        }
        _addDebug(DebugSource.app,
            '[cc] re-disable $tag → ${e.code}: ${e.message}');
      } on MissingPluginException {
        return;
      }
    }
  }

  /// Отменить подписки + опустить `screenClient`. Зовётся на disconnect/dead.
  @override
  void _stopCcStreams() {
    _ccStatusSub?.cancel();
    _ccStatusSub = null;
    _ccGroupsSub?.cancel();
    _ccGroupsSub = null;
    _resetGroupsGate();
    _groupsPullTimer?.cancel();
    _groupsPullTimer = null;
    _lastCcStatusAt = null;
    // §122 — сбросить replay-кэши, чтобы при следующем connect новый подписчик
    // не получил устаревший снапшот прошлой сессии (мигание старых групп/нод).
    _cc.resetCaches();
    unawaited(_cc.disconnectScreen());
  }

  /// §122 — status-стрим тикает часто (0.2с на Stats). На главном экране скорость в
  /// шапке не нужна с такой частотой, а `_emit` ребилдит весь HomeScreen
  /// (node-list 95 нод) → 10 ребилдов/сек = лаги/батарея. Эмитим traffic не
  /// чаще [_trafficEmitThrottle]; Stats/Conns берут полный 0.2с-поток напрямую.
  static const _trafficEmitThrottle = Duration(seconds: 1);
  DateTime? _lastTrafficEmitAt;

  /// §800 — скорость для плашки на главной (по итогам из status-стрима).
  final _speed = SpeedMeter();

  /// §3.1 — статус-снапшот. `*Total` — накопленный объём (traffic).
  /// `connectionsIn/Out` — для бейджа активных.
  void _onCcStatus(CcStatus s) {
    if (!_state.tunnelUp) return;
    final now = _heartbeatNow();
    // Watchdog обновляем на КАЖДЫЙ тик (дёшево, без emit) — он гейтит dead-tunnel.
    _lastCcStatusAt = now;
    _heartbeatFailures = 0;
    // Throttle тяжёлого _emit (ребилд node-list): не чаще 1с.
    if (_lastTrafficEmitAt != null &&
        now.difference(_lastTrafficEmitAt!) < _trafficEmitThrottle) {
      return;
    }
    _lastTrafficEmitAt = now;
    _speed.add(now, s.uplinkTotal, s.downlinkTotal);
    _emit(_state.copyWith(
      traffic: TrafficSnapshot(
        uploadTotal: s.uplinkTotal,
        downloadTotal: s.downlinkTotal,
        uploadSpeed: _speed.upload,
        downloadSpeed: _speed.download,
        activeConnections: s.connectionsIn + s.connectionsOut,
        connectionsIn: s.connectionsIn, // §194 — раздельно для шапки ↑In ↓Out
        connectionsOut: s.connectionsOut,
        memory: s.memory,
        // byRule/byApp — из connections-стрима (stats-экран), не из status.
        byRule: _state.traffic.byRule,
        byApp: _state.traffic.byApp,
      ),
    ));
  }

  /// §2.4 — снапшот дерева групп из CommandClient. Кладём в `state.ccGroups`
  /// (источник истины) и пере-применяем логику выбора группы. reset-снапшот:
  /// каждый снапшот ПОЛНОСТЬЮ заменяет `ccGroups` (replace-not-merge, §2.8).
  void _onCcGroups(List<CcGroup> groups) {
    if (!_state.tunnelUp) return;
    // §122 КОРЕНЬ пустых групп — стабилизация push'а. Ядро (гонка
    // waitForStarted/SubscribeGroups) ИЗРЕДКА шлёт пустой снапшот groups поверх
    // уже наполненного дерева — это шум, а НЕ «групп больше нет»: при поднятом
    // туннеле с живым трафиком selector-группа в конфиге есть всегда. Принять
    // пустой снапшот = перетереть live `ccGroups/groups/nodes` пустотой
    // (device-факт: groups мелькают 95→0). Игнорируем пустой push, если уже есть
    // непустой снапшот. Первый легитимный пустой (старт, ccGroups ещё пуст)
    // проходит. Детерминированное наполнение — unary `getGroups`-pull
    // (`_startGroupsPull`, SPEC015); этот guard — защита live-данных от пустых
    // push'ей и при наличии pull (не «обезьянье тыканье»: пустых групп при
    // connected не бывает).
    if (groups.isEmpty && _state.ccGroups.isNotEmpty) {
      _addDebug(DebugSource.app,
          '[cc] empty groups push ignored (have ${_state.ccGroups.length} live)');
      return;
    }
    // Задача 772 — не чаще раза в [_groupsApplyMinInterval]: во время замеров
    // ядро шлёт дерево групп до 4 раз в секунду (`urlTestPushMinInterval`
    // 250 мс), и на тысяче узлов каждое применение — полная перестройка
    // главной. Первый снимок применяется сразу, следующие в окне склеиваются
    // в последний (снимок полный, replace-not-merge — промежуточные не нужны).
    if (_groupsGate != null) {
      _pendingGroups = groups;
      return;
    }
    _applyGroupsGated(groups);
  }

  static const _groupsApplyMinInterval = Duration(milliseconds: 500);
  Timer? _groupsGate;
  List<CcGroup>? _pendingGroups;

  void _applyGroupsGated(List<CcGroup> groups) {
    _applyGroups(groups);
    _groupsGate = Timer(_groupsApplyMinInterval, () {
      _groupsGate = null;
      final pending = _pendingGroups;
      _pendingGroups = null;
      if (pending == null || _disposed || !_state.tunnelUp) return;
      _applyGroupsGated(pending);
    });
  }

  void _resetGroupsGate() {
    _groupsGate?.cancel();
    _groupsGate = null;
    _pendingGroups = null;
  }

  /// Задача 724 — какое Направление показать на главном экране: текущее, пока
  /// оно есть в списке; иначе сохранённое последнее выбранное; иначе первое.
  /// `route.final` в выборе не участвует.
  @visibleForTesting
  static String? pickDirection({
    required String? current,
    required String? saved,
    required List<String> groups,
  }) {
    if (current != null && groups.contains(current)) return current;
    if (saved != null && groups.contains(saved)) return saved;
    return groups.isNotEmpty ? groups.first : null;
  }

  /// Порядок списка сверху (решение владельца 22.12.2026, как у лаунчера):
  /// сначала Направления в порядке таба Directions ([directions]), затем
  /// остальные группы (свёртки источников, группы ссылок) в порядке ядра.
  @visibleForTesting
  static List<String> directionsFirst(
      List<String> groups, Iterable<String> directions) {
    final present = groups.toSet();
    final first = {
      for (final t in directions)
        if (present.contains(t)) t,
    };
    return [
      ...first,
      for (final g in groups)
        if (!first.contains(g)) g,
    ];
  }

  /// Общее ядро: из свежего снапшота групп пересчитать список selector-групп,
  /// выбрать активную (текущая → сохранённая → первая, [pickDirection]) и
  /// применить её ноды.
  /// Вызывается из стрима И из `reloadProxies` (pull-refresh / после switchNode).
  @override
  void _applyGroups(List<CcGroup> ccGroups) {
    SnapshotService.I.noteGroups(ccGroups);
    _usageGroups(ccGroups);
    // §251 — снапшот «тег группы → её текущий выбор» для fold'а
    // «селектор (выбор)» в routing-строках и пикере detour. Все группы
    // (selector + urltest): detour-ссылка может указывать и на двойник.
    // §344 — пустое `selected` НЕ выбор: у round_robin-группы (§208/§322)
    // одного выбранного нет по определению, ядро отдаёт ''. Пропустив его,
    // мы бы нарушили контракт `selectedOf` («null = выбор неизвестен») и
    // цепочка §258 нарисовала бы хоп с пустым тегом.
    SelectorInfo.I.setGroups({
      for (final g in ccGroups)
        if (g.selected.isNotEmpty) g.tag: g.selected,
    });
    // Сначала фиксируем свежий снапшот в state, чтобы производные геттеры
    // (`selectorGroupTags`/`groupOf`) считали по новым данным.
    var next = _state.copyWith(ccGroups: ccGroups);

    final groups = directionsFirst(
      next.selectorGroupTags.where((name) => name != 'GLOBAL').toList(),
      _directionLabels.keys,
    );

    final initial = pickDirection(
      current: next.selectedGroup,
      saved: _savedDirection,
      groups: groups,
    );

    _emit(next.copyWith(
        groups: groups, groupLabels: _directionLabels, selectedGroup: initial));
    unawaited(applyGroup(initial));
    // §355 — выбор групп сменился → пересчитать граф зависимостей (мёртвая
    // нода могла стать/перестать быть корнем беды через выбор Направления).
    _recomputeDependencyHealth();
  }

  /// Статистика использования: выбор сервера в показанном Направлении (10) —
  /// запоминается при смене. Переключения Auto (952) и событие
  /// `ACTIVE_NODE_CHANGED` с `reason=urltest` считает служба VPN (`:bg`,
  /// `AutoSwitch.kt`): они нужны и при закрытом окне. Не бросает.
  int? _usageLastPick;
  void _usageGroups(List<CcGroup> ccGroups) {
    try {
      final prev = _state;
      if (!prev.tunnelUp) return;
      final after = {for (final g in ccGroups) g.tag: g.selected};
      final dir = prev.selectedGroup;
      final pick = usagePickCode(dir, after[dir]);
      if (pick != null && pick != _usageLastPick) {
        _usageLastPick = pick;
        usageState('pick', pick);
      }
    } catch (_) {}
  }

  /// Переприменение после switchNode|groupUrltest. §122 — данные текут стримом;
  /// здесь лишь пере-применяем логику выбора группы поверх ПОСЛЕДНЕГО снапшота.
  @override
  Future<void> reloadProxies() async {
    if (!_state.tunnelUp) return;
    _applyGroups(_state.ccGroups);
  }

  // §355 граф detour-зависимостей (directDependentsOf,
  // _recomputeDependencyHealth) — `home_controller/dependency_health.dart`
  // (`_DependencyHealthMixin`); выбор узла (pullToRefresh, applyGroup,
  // selectInGroup, switchNode, onMemberSelected) —
  // `home_controller/node_selection.dart` (`_NodeSelectionMixin`).

  // Ping / URLTest оркестрация (runNodeUrltest, ping-option resolve chain,
  // reloadPingOptions, _scheduleAutoPing, runGroupUrltest, runMassUrltest,
  // _runAllUrltestGroups, cancelMassPing, massPingRunning) вынесена в
  // `home_controller/ping_orchestration.dart` (`_PingMixin`).

  // ---------------------------------------------------------------------------
  // UI selection helpers
  // ---------------------------------------------------------------------------

  void setSelectedGroup(String? group) {
    final prevGroup = _state.selectedGroup;
    // §070: bump cache gen — group switch = новый pool, sort заново.
    // Задача 579 — выбор настоящего направления уводит с NETWORKS.
    _emit(_state.copyWith(
      selectedGroup: group,
      pingBatchGen: _state.pingBatchGen + 1,
      networksOpen: false,
    ));
    // §047 — outgoing state event (gated, default OFF). Эмитим только на
    // реальную смену группы (не повторный select той же).
    if (group != null && group != prevGroup) {
      AutomationEventEmitter.I.emitGroupChanged(prevGroup, group, 'user');
    }
    // Задача 724 — явный выбор (список главного экрана, automation `set-group`)
    // запоминается на диск; подстановка из `_applyGroups` сюда не заходит,
    // поэтому запасное «первое в списке» само себя не запоминает.
    if (group != null && group != _savedDirection) {
      _savedDirection = group;
      unawaited(_persistOwned(
          'home direction', () => SettingsStorage.setHomeDirection(group)));
    }
  }

  void setHighlightedNode(String nodeTag) {
    _emit(_state.copyWith(highlightedNode: nodeTag));
  }

  void cycleSortMode() {
    // §100 — manualOrder больше НЕ сбрасывается при уходе из manual: порядок
    // персистится, повторный выбор «Custom» восстанавливает его.
    _emit(_state.copyWith(sortMode: _state.sortMode.next));
    _persistSort();
  }

  /// §100 — выбрать режим сортировки напрямую (из sort-меню), включая `manual`
  /// (раньше manual входился только через drag). При выборе manual — видимые
  /// grab-strip'ы (§098). Порядок ручной сортировки сохраняется.
  void setSortMode(NodeSortMode mode) {
    if (mode == _state.sortMode) return;
    _emit(_state.copyWith(sortMode: mode));
    _persistSort();
  }

  /// §100 — персист текущего режима + manual-порядка в `lxbox_settings.json`.
  void _persistSort() {
    final mode = _state.sortMode.name;
    final order = _state.manualOrder;
    unawaited(_persistOwned(
        'node sort', () => SettingsStorage.setNodeSort(mode, order)));
  }

  // §070 — sort options setters (per-session toggle'ы).
  void setPinDirect(bool v) => _emit(_state.copyWith(pinDirect: v));
  void setPinAuto(bool v) => _emit(_state.copyWith(pinAuto: v));
  void setResortOnManualPing(bool v) =>
      _emit(_state.copyWith(resortOnManualPing: v));

  /// §076: external mark «running tunnel config устарел, нужен restart».
  /// Используется когда настройка применяется **вне** config pipeline:
  /// VpnService.Builder native toggles (allow_bypass / keep_on_exit /
  /// background_mode) — они set'ятся на establish(), restart обновит.
  /// Если tunnel down — флаг не set'им (новое значение подхватится на
  /// следующем start без restart'а).
  void markConfigChangedNeedRestart() {
    if (_state.tunnelUp) {
      _emit(_state.copyWith(
          configChangedNeedRestart: true, restartQuiet: false));
    }
  }

  /// §071: commit drag-reorder в manual mode.
  /// [newOrder] — полный non-pinned порядок (без direct/auto если они pinned).
  /// Заодно переключает sortMode на `manual`.
  void commitManualReorder(List<String> newOrder) {
    _emit(_state.copyWith(
      sortMode: NodeSortMode.manual,
      manualOrder: List<String>.unmodifiable(newOrder),
    ));
    _persistSort(); // §100 — сохранить порядок ручной сортировки
  }

  void clearError() {
    if (_state.lastError != null) {
      _emit(_state.copyWith(lastError: null));
    }
  }

  /// Задача 791 ч. 6 — страховка (фича 478) кончилась отказом `checkConfig`:
  /// реального старта с этой ошибкой не было, событие натива её не принесёт,
  /// и на экране осталась бы ошибка первого старта про уже выключенный узел.
  /// Ч. 7 — тем же путём: пересобрать конфиг не удалось
  /// ([StopGuardRebuildFailed]) и Stop на пределе кругов. Ошибка прогона —
  /// она же `lastStartError` (Debug API `last_start_error`): иначе там
  /// оставалась бы ошибка первого старта.
  void showGuardError(StopReason reason) {
    _statusEpoch++;
    _emit(_state.copyWith(
      lastError: StopReasonMsg(reason),
      stopReason: reason,
      lastStartError: reason.renderEn(),
      lastStartErrorAt: DateTime.now(),
    ));
  }

  /// Задача 818 — проход обновления при закрытом окне не перезапустил VPN:
  /// ядро не приняло новый конфиг. Окно при открытии показывает причину тем
  /// же «Reload failed: …», что и отказ перед перезапуском из окна.
  void showReloadRefusal(String refusal) {
    if (_disposed) return;
    _reloadRefusal = refusal;
    _emit(_state.copyWith(
        lastError: PrefixedMsg(ErrPrefix.reloadFailed, RawMsg(refusal))));
  }

  /// §775 — окно в фоне: поток групп ядра погашен (§164), [state] держит
  /// выбор групп на момент сворачивания.
  bool _inBackground = false;

  /// §775 — свежий снапшот групп для читателя вне экрана (Debug API `/state`).
  /// На переднем плане поток групп живой — ничего не делает; в фоне тянет
  /// группы одним unary `getGroups` ([pullToRefresh]), поток не поднимает.
  Future<void> refreshGroupsIfBackground() async {
    if (_inBackground && _state.tunnelUp) await pullToRefresh();
  }

  /// Called when the app returns from background. Verifies tunnel health:
  ///   1. One-shot pull `getVpnStatus` → если native divergent от Dart state
  ///      (напр., service умер силой Doze/OOM пока app был suspended, и
  ///      broadcast'а не было) — прогоняем через тот же `_handleStatusEvent`,
  ///      чтобы UI синхронизировался.
  ///   2. Если после pull'а туннель всё ещё up — heartbeat для проверки что
  ///      Clash отвечает.
  ///
  /// Event-driven (не polling) — дёргается только на lifecycle resume,
  /// в steady-state ничего не крутится.
  void onAppResumed() {
    _inBackground = false;
    unawaited(_resyncOnResume());
    unawaited(refreshOpenConnect()); // §654 C
  }

  /// §141 P0.2 — app ушёл в фон: останавливаем heartbeat-таймер. Это
  /// единственный always-on resident-drain (Timer.periodic(20s) → 2 loopback-
  /// HTTP + парсинг всего списка соединений на каждый тик). В фоне UI не виден,
  /// stale-state не важен, а dead-tunnel в фоне поймает native-broadcast путь
  /// (`onStatusChanged` → `_handleStatusEvent`), не heartbeat.
  ///
  /// Симметрично `onAppResumed`/`_resyncOnResume`: resume пере-синхронизирует
  /// статус и (если tunnelUp) делает немедленный `_checkHeartbeat`, который сам
  /// перезапускает таймер через первый успешный тик? Нет — `_checkHeartbeat`
  /// таймер не создаёт. Поэтому на resume рестартуем явно (см. `_resyncOnResume`).
  void onAppPaused() {
    _inBackground = true;
    _stopHeartbeat();
    // §286 — folder-probe sweep / auto-ping-таймер переживали фон, т.к.
    // onAppPaused гасил только status+screen-клиенты, и «молотили после
    // сворачивания». Безусловно (не завязано на tunnelUp) — headless-проба
    // папки может идти и при down-туннеле.
    // §307 — но mass-ping в фоне НЕ рвём: «запустил пинг списка и свернул» —
    // штатный сценарий, а автоперезапуска на resume нет.
    haltBackgroundProbing();
    // §164 — энергомодель: в фоне UI не виден → гасим status+screen CC-клиенты
    // (0 тиков/0 drain). profilerClient НЕ трогаем (recording живёт в фоне).
    // Выключение VPN в фоне ловит нативный broadcast (не CC) → не слепнем.
    if (_state.tunnelUp) unawaited(_cc.pauseClients());
  }

  Future<void> _resyncOnResume() async {
    try {
      final native = await _vpn.getVpnStatus();
      if (native != _state.tunnel) {
        _addDebug(DebugSource.app,
            '[vpn] onAppResumed: divergence native=${native.name} state=${_state.tunnel.name} — re-sync');
        _handleStatusEvent(TunnelStatusEvent(status: native, raw: native.name));
      }
    } catch (e) {
      _addDebug(DebugSource.app, '[vpn] onAppResumed pull error: $e');
    }
    // §164 — возврат из фона: поднимаем status(NORMAL)+screen(если потребители
    // живы). Делаем ПОСЛЕ resync статуса — если туннель за время фона лёг,
    // _handleStatusEvent уже погасил CC через _stopCcStreams, и resume не нужен.
    if (_state.tunnelUp) unawaited(_cc.resumeClients());
    // §141 P0.2 — heartbeat был остановлен на paused; если туннель всё ещё жив,
    // перезапускаем таймер и делаем немедленный тик (подтянуть свежий traffic
    // сразу, не ждать первые 20с). `_resyncOnResume` мог уже синхронизировать
    // tunnel через native-pull выше — если он лёг, `_handleStatusEvent` сам
    // не стартовал heartbeat (только connected-ветка стартует).
    if (_state.tunnelUp) {
      // §216 — инфо о пробуждении: в фоне status-стрим и heartbeat были погашены
      // (§141/§164, экономия батареи). Пишем в лог явный маркер, чтобы «тишина»
      // после сна не читалась как сбой, и взводим грейс — первый heartbeat-тик
      // не штрафуем, ждём восстановления стрима.
      _addDebug(DebugSource.app,
          'Resumed from background — re-syncing tunnel (heartbeat/streams were paused)');
      _skipNextHeartbeatFail = true;
      _startHeartbeat();
      unawaited(_checkHeartbeat());
    }
  }
}
