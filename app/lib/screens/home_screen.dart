import 'dart:async';

import 'package:flutter/material.dart';

import '../controllers/home_controller.dart';
import '../controllers/subscription_controller.dart';
import '../models/home_state.dart';
import '../models/validation.dart';
import '../services/ai_chat/chat_controller.dart';
import '../services/background_update/background_update_bridge.dart';
import '../services/source_update_notice.dart';
import '../services/core_stop_notice.dart';
import '../services/chains/chain_trouble_state.dart';
import '../services/app_log.dart';
import '../services/core_reject/core_reject_guard.dart';
import '../services/core_reject/core_reject_runner.dart';
import '../services/core_reject/core_reject_state.dart';
import 'home/bootstrap_rebuild.dart';
import 'home/core_reject_ui.dart';
import '../services/error_humanize.dart';
import '../services/nudges/active_time_tracker.dart';
import '../services/nudges/nudge_service.dart';
import '../services/nudges/nudge_nav.dart';
import '../services/version_info.dart';
import 'about_screen.dart';
import 'app_settings_screen.dart';
import 'config_screen.dart';
import 'debug_screen.dart';
import 'home/nudge_screen.dart';
import 'routing_screen.dart';
import 'settings_screen.dart';
import 'diagnostics/diagnostics_screen.dart';
import 'stats_screen.dart';
import 'home/widgets/detour_cycle_sheet.dart';
import 'home/widgets/errors_counter_row.dart';
import 'home/widgets/traffic_bar.dart';
import 'owner_navigation.dart';
import 'subscriptions_screen.dart';
import 'subscriptions_screen/clipboard_analysis.dart' show lxboxLinkErrorText;
import 'home/widgets/progress_banner.dart';
import 'home/widgets/nodes_header.dart';
import 'home/widgets/home_drawer.dart';
import 'home/widgets/home_menu_button.dart';
import 'home/widgets/home_controls.dart';
import 'home/widgets/node_list.dart';
import 'home/widgets/status_chip.dart';
import '../widgets/pool_view_dialog.dart';
import 'home/home_menus.dart';
import '../services/usage_stats/usage_sender.dart';
import 'home/home_dialogs.dart';
import 'home/node_filter_view_model.dart';
import 'home/node_list_presenter.dart';
import 'home/openconnect_auth_ui.dart';
import 'home/node_actions.dart' show viewOutboundJson;
import '../vpn/cc_channel.dart' show CcChannel;
import 'home/restore_backup.dart';
import '../services/url_launcher.dart';
import 'home/startup_wizard.dart';
import '../services/debug/bootstrap.dart';
import '../services/debug/debug_registry.dart';
import '../services/haptic_service.dart';
import '../widgets/home_return_observer.dart';
import '../services/settings_storage.dart';
import '../services/lxbox_links.dart';
import '../services/rule_links.dart';
import '../services/rule_set_auto_updater.dart';
import '../services/subscription/auto_updater.dart';
import '../services/startup_timing.dart';
import '../services/update_checker.dart';
import '../vpn/box_vpn_client.dart';
import '../services/l10n/locale_controller.dart';
import 'home/widgets/template_warnings_snack.dart';
import 'home/widgets/rule_targets_snack.dart';
import '../widgets/double_back_to_exit.dart';
import '../services/probe/probe_lifecycle.dart';
import '../services/workspaces/workspace_controller.dart';
import 'home/widgets/workspace_menu.dart';
import 'home/home_header_mode.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver, TickerProviderStateMixin {
  late final HomeController _controller;
  /// §654 C — диалоги второго фактора и SSO openconnect.
  late final OpenConnectAuthPresenter _openConnectAuth =
      OpenConnectAuthPresenter(_controller);
  late final SubscriptionController _subController;
  late final AutoUpdater _autoUpdater;

  /// §366 — авто-обновление кэшированных rule-set'ов по TTL.
  late final RuleSetAutoUpdater _ruleSetAutoUpdater;

  /// §203 — per-tag GlobalKey'и строк node-list'а для `Scrollable.ensureVisible`
  /// («Select server» в меню auto-ноды скроллит к выбранному urltest-серверу).
  /// Ленивая карта: ключ на тег создаётся один раз и переживает rebuild'ы
  /// (иначе ensureVisible получил бы свежий несмонтированный context).
  final Map<String, GlobalKey> _nodeRowKeys = {};

  /// Задача 780 — шапка уезжает вместе со списком, когда в обычной раскладке
  /// под список остаётся меньше 4 строк ([HomeHeaderMode]). Замер — после
  /// кадра в [_measureHeaderMode].
  bool _compactHeader = false;
  final HomeHeaderMode _headerMode = HomeHeaderMode();
  final GlobalKey _headerKey = GlobalKey(debugLabel: 'home-header');
  final GlobalKey _errorsRowKey = GlobalKey(debugLabel: 'home-errors-row');
  final GlobalKey _bannersKey = GlobalKey(debugLabel: 'home-banners');
  final GlobalKey _progressKey = GlobalKey(debugLabel: 'home-progress');

  /// Размер окна и масштаб шрифта прошлого кадра: при их смене режим
  /// перемеряется с обычной раскладки (разница «обычная − ужатая» зависит
  /// от ширины).
  Size? _lastWindowSize;
  double? _lastTextScale;
  bool _forceHeaderMeasure = false;

  /// Высота окна над `Scaffold`: не зависит ни от режима, ни от клавиатуры.
  double _screenHeight = 0;

  /// Высота строки списка (в двух колонках — строки сетки) с отрисованной
  /// строки; 57 = 56 строки + разделитель, пока строк не было.
  double _rowHeight = 57;
  bool _rowHeightMeasured = false;
  bool _measureScheduled = false;
  bool _showsNodeList = false;

  GlobalKey _nodeRowKey(String tag) =>
      _nodeRowKeys.putIfAbsent(tag, () => GlobalKey());

  /// §203 — подсветить ноду [tag] и best-effort проскроллить к ней. Подсветка
  /// ставится всегда (state); скролл — только если строка смонтирована
  /// (ensureVisible по её GlobalKey). Дальняя нода в ленивом списке может быть
  /// не построена — тогда подсветка останется, юзер увидит её при прокрутке.
  void _scrollToNode(String tag) {
    _controller.setHighlightedNode(tag);
    final ctx = _nodeRowKeys[tag]?.currentContext;
    if (ctx == null) return;
    unawaited(Scrollable.ensureVisible(
      ctx,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
      alignment: 0.3,
    ));
  }

  /// §654 C — тап по метке «Waiting for sign-in» узла openconnect.
  void _openOpenConnect(String tag) =>
      unawaited(_openConnectAuth.open(context, tag));

  /// §208 — попап с составом пула round_robin-Направления по его auto-тегу.
  /// Title = label Направления (из groupLabels по базовому tag `<base>-auto`).
  void _showPool(String autoTag) {
    final base = autoTag.endsWith('-auto')
        ? autoTag.substring(0, autoTag.length - '-auto'.length)
        : autoTag;
    final label = _controller.state.groupLabels[base] ?? base;
    unawaited(showPoolDialog(
      context,
      autoTag: autoTag,
      title: label,
      fetch: _controller.getPoolState,
    ));
  }

  /// §101 — future от `_controller.init()`: bootstrap в
  /// `_initSubsAndAutoUpdate` ждёт его вместо слепой задержки 100ms.
  late final Future<void> _controllerInit;
  late final AnimationController _connectingAnim;
  final BoxVpnClient _vpn = BoxVpnClient();

  /// §107 single-flight: текущая пересборка конфига. Гейт на Start и
  /// повторные триггеры await'ят её вместо параллельного запуска второй.
  Future<void>? _rebuildInFlight;

  /// §622 — устройство в режиме TV: гайд пустого экрана предлагает приём
  /// настроек с телефона.
  bool _isTelevision = false;

  /// §107 (R3): one-shot listener «subController освободился — догнать
  /// pending rebuild», см. [_retryRebuildWhenIdle].
  VoidCallback? _idleRetryListener;

  /// §141 P1.9f — one-shot update-check таймер (5с после старта). Хранится,
  /// чтобы отменить в `dispose()`: `mounted`-guard в колбэке и так
  /// нейтрализует поздний выстрел, но висящий таймер — лишний (гигиена).
  Timer? _updateCheckTimer;

  // §085 R3 — весь node-filter state (§048 regex/protocols/subscriptions/
  // ping + show-detour/show-non-matching + §083 per-direction memory)
  // инкапсулирован в `NodeFilterViewModel`. home_screen подписывается на
  // него и rebuild'ит (`setState`) на каждый `notifyListeners`.
  late final NodeFilterViewModel _filter;

  /// Задача 083 (03.12.2026) — подписка на удаление Направления: его набор
  /// фильтров забывается и в памяти.
  StreamSubscription<String>? _directionDeletedSub;

  // §070 frozen-sort cache живёт в presenter'е (создаётся один раз в
  // initState → переживает rebuild'ы, cache-семантика идентична оригиналу).
  late final NodeListPresenter _nodeList;

  /// Derived UI flag. §076 banner gate:
  /// (а) `_subController.configDirty` — ВСЕГДА показываем banner (независимо
  ///     от tunnel state). Юзер видит pending changes даже когда VPN down,
  ///     может Apply из banner.
  /// (б) `state.configChangedNeedRestart && tunnelUp` — saved config обновлён
  ///     во время работы tunnel, running config устарел, нужен restart.
  bool get _needsRestart {
    final state = _controller.state;
    return _subController.configDirty ||
        (state.tunnelUp && state.configChangedNeedRestart);
  }

  /// Для side-effect'ов на transition tunnel (SnackBar при → revoked,
  /// управление `_connectingAnim`, авто-dismiss timer для lastError).
  /// Обновляются в `_onControllerChange` после каждого notifyListeners.
  /// Ключевое: side-effects **НЕ** в `build` (анти-паттерн Flutter) —
  /// вся мутация state/timers/animations идёт через этот listener.
  TunnelStatus _prevTunnel = TunnelStatus.disconnected;
  UiMsg? _prevError;

  /// Задача 772 — первый кадр со списком узлов ядра (туннель поднят)
  /// отмечен в строке старта.
  bool _startupListMarked = false;

  @override
  void initState() {
    super.initState();
    StartupTiming.I.mark('home');
    WidgetsBinding.instance.addObserver(this);
    // §622 — приём настроек с телефона в гайде пустого экрана только на TV.
    unawaited(UrlLauncher.isTelevision().then((tv) {
      if (tv && mounted) setState(() => _isTelevision = true);
    }));
    // Порядок: subController first → AutoUpdater видит entries,
    // HomeController holds AutoUpdater для VPN-transitions callback.
    _subController = SubscriptionController();
    _autoUpdater = AutoUpdater(_subController);
    _subController.bindAutoUpdater(_autoUpdater);
    // §366 — авто-обновление rule-set'ов. Создаём до HomeController: он
    // держит ссылку и дёргает `onVpnConnected` на transition.
    _ruleSetAutoUpdater = RuleSetAutoUpdater();
    _controller = HomeController(
      autoUpdater: _autoUpdater,
      ruleSetAutoUpdater: _ruleSetAutoUpdater,
    );
    // Задача 818, решение владельца 21.12.2026 — отказ ядра перед
    // перезапуском выключает мешающие узлы тем же циклом, что Start.
    _controller.bindReloadRefusalHealer((error) => healReloadRefusal(
          home: _controller,
          sub: _subController,
          error: error,
          rebuildAndSave: _coreRejectRebuild,
          askPrompt: _coreRejectAsk,
        ));
    // §366 — обновившийся `.srs` меняет содержимое конфига (путь тот же, но
    // ядро читает файл при старте) → пересобрать. Без reload: рвать рабочий
    // туннель ради обновлённого списка блокировок не стоит, новый файл
    // подхватится на ближайшем старте.
    // 801 (часть 2) — итог автообновления: плашка, а если туннель при этом
    // перезапустился сам (автоперезапуск) — всплывашка.
    _ruleSetAutoUpdater.bindOnChanged(() async {
      final reloadsBefore = _controller.reloadCount;
      await _reactToSubscriptionUpdate(reload: false);
      _announceAutoUpdate(
          ruleSets: true, reloaded: _controller.reloadCount != reloadsBefore);
    });
    // §323 — реакция на авто-обновление подписки. Привязываем ПОСЛЕ создания
    // HomeController (замыкание держит `_controller`, до этой строки его нет).
    _autoUpdater.bindOnUpdateReaction(_reactToSubscriptionUpdate);
    _autoUpdater.bindAutoChangeNotice(
        () => _controller.reloadCount,
        ({required bool reloaded}) =>
            _announceAutoUpdate(ruleSets: false, reloaded: reloaded));
    // §085 R3 — filter view-model: rebuild на любое изменение фильтров.
    // Задача 083 (03.12.2026) — фильтры пишутся на диск от имени владельца
    // сцены (§515): после смены воркспейса запись старой сцены отбрасывается.
    final filterBornGeneration = WorkspaceController.I.generation;
    _filter = NodeFilterViewModel(
      persist: (json) => SettingsStorage.runAsSceneOwner(
        () =>
            WorkspaceController.I.generation == filterBornGeneration &&
            !WorkspaceController.I.switching,
        () => SettingsStorage.setHomeFilters(json),
      ).catchError((Object e) {
        AppLog.I.warning('home filters save failed: $e');
      }),
    )..addListener(_onFilterChanged);
    unawaited(SettingsStorage.getHomeFilters().then(
      (json) {
        if (mounted) _filter.hydrate(json);
      },
      onError: (Object e) {
        AppLog.I.warning('home filters load failed: $e');
        if (mounted) _filter.hydrate(const {});
      },
    ));
    _directionDeletedSub =
        SettingsStorage.directionDeleted.listen(_filter.forgetDirection);
    // Создаём presenter один раз тут чтобы §070 frozen-sort cache переживал
    // rebuild'ы (как и раньше когда жил в State).
    _nodeList = NodeListPresenter(
      controller: _controller,
      subController: _subController,
      filter: _filter,
    );
    _connectingAnim = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    );
    // §356 — нативный аптайм туннеля как источник счётчика наработки:
    // переживает смахивание приложения, недостающее доливается при возврате.
    ActiveTimeTracker.I.uptimeMsProvider = _vpn.getTunnelUptimeMs;
    // §031 Debug API: публикуем контроллеры в реестр и, если пользователь
    // включал Debug API раньше, поднимаем сервер на старте.
    currentRouteScreen = _buildNudgeScreen;
    DebugRegistry.I.home = _controller;
    DebugRegistry.I.sub = _subController;
    DebugRegistry.I.autoUpdater = _autoUpdater;
    DebugRegistry.I.ruleSetAutoUpdater = _ruleSetAutoUpdater;
    // §168 — profiler берёт connections из CommandClient-стрима напрямую
    // (CcChannel.connections + profilerClient), источник внутренний. bindRuntime
    // удалён: пустой Clash-fetcher §122 давал buffer_count=0 (профайлер слеп).
    unawaited(applyDebugApiSettings());
    _controllerInit = _controller.init();
    unawaited(_controllerInit);
    // Задача 772 — сохранённый конфиг прочитан (главная знает узлы конфига).
    unawaited(_controllerInit.then((_) => StartupTiming.I.mark('config'),
        onError: (_) {}));
    unawaited(_initSubsAndAutoUpdate());
    // §366 — первая проверка TTL rule-set'ов через 30с после старта.
    _ruleSetAutoUpdater.start();
    unawaited(_loadHapticPref());
    // §417 — справочник workspaces для кнопки в AppBar.
    unawaited(WorkspaceController.I.refresh());
    // Track tunnel transitions для side-effect'ов (SnackBar при revoke,
    // animation для connecting, auto-dismiss timer для lastError).
    // AnimatedBuilder уже rebuildит UI на notifyListeners; listener здесь
    // нужен только для эффектов вне build-фазы.
    _prevTunnel = _controller.state.tunnel;
    _prevError = _controller.state.lastError;
    _controller.addListener(_onControllerChange);
    // §274 — «Направление не нашёл узлов» после сборки конфига → транзиентный
    // SnackBar (паттерн §166: всплывашка снизу, не баннер).
    _prevNoNodesStamp = _subController.directionsWithoutNodesStamp;
    _subController.addListener(_onDirectionsWithoutNodes);
    // §784 — правила, снятые сборкой из-за несуществующей цели, и
    // route_final, переключённый на vpn-1: та же транзиентная всплывашка.
    _prevRuleTargetsStamp = _subController.ruleTargetsStamp;
    _subController.addListener(_onRuleTargets);
    // §555 — предупреждения шаблона после сборки: снек со счётчиком.
    _prevTemplateStamp = _subController.templateWarningsStamp;
    _subController.addListener(_onTemplateWarnings);
    // §761 — сохранённые цепочки, которые сборка выбрасывает: проверка при
    // старте и после каждой сборки конфига (новый `configModel`) или смены
    // источников (пул ссылок позиций).
    _controller.addListener(_checkChainTroubles);
    _subController.addListener(_checkChainTroubles);
    _checkChainTroubles();
    // §565 / задача 570 — выбор члена selector-группы (главный экран, экран
    // узла) запоминается у своей группы папки или подписки.
    _controller.onMemberSelected = (group, node) => unawaited(
        _subController.rememberGroupMember(group, node, live: true));
    // §076: global home-return observer триггерит auto-rebuild когда
    // юзер возвращается на home с любого settings screen'а.
    homeReturnObserver.setHandler(_onReturnToHome);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Единый стартовый визард: notification → battery → add-tile,
      // последовательно (см. startup_wizard.dart). Раньше эти промпты шли
      // параллельно через unawaited и наезжали друг на друга.
      unawaited(StartupWizard(context, _vpn).run());
      // §105 — cold-start: на этот момент статус туннеля обычно ещё не
      // пришёл от native (connectedSince=null) → no-op; реальный показ
      // ловит _onControllerChange, когда придёт connected и сессия дорастёт.
      unawaited(_maybeShowNudge());
      // 802 — разговор с прошлого запуска: вопросу чата могло прийти время.
      unawaited(AiChatController.I.load());
      AiChatController.I.appShown(true);
      // §654 C — холодный старт тапом по «Sign-in required».
      unawaited(_controllerInit.then((_) {
        if (mounted) unawaited(_openConnectAuth.handleOpenRequest(context));
        if (mounted) unawaited(_openTaildropRequest()); // §707
        if (mounted) unawaited(_openLxboxLinkRequest()); // задача 819
      }));
    });
    // Update check (§036 + §390): снек показываем ТОЛЬКО из кеша, на старте.
    // Сетевой fetch (через 5 сек, throttled 24h) снек НЕ поднимает — его
    // результат ложится в `last_known_version` и всплывёт на следующем
    // запуске, где его подхватит hydrate(). Так уведомление никогда не
    // выскакивает поверх работающего приложения.
    unawaited(_hydrateAndMaybeNotify());
    _updateCheckTimer = Timer(const Duration(seconds: 5), () {
      if (!mounted) return;
      unawaited(
        UpdateChecker.I.maybeCheck(localVersion: VersionInfo.I.version),
      );
    });
  }

  /// §390 — единственная точка показа update-снека: кеш `last_known_version`
  /// на старте. `UpdateChecker.latest` при этом продолжает жить для About-блока
  /// и §047-эмиттера, но слушателя-показывателя у него больше нет.
  bool _updateSnackbarShown = false;
  Future<void> _hydrateAndMaybeNotify() async {
    await UpdateChecker.I.hydrate(localVersion: VersionInfo.I.version);
    final info = UpdateChecker.I.latest.value;
    if (info == null) return;
    if (_updateSnackbarShown) return;
    if (!mounted) return;
    // Флаг `_updateSnackbarShown` выставляется через `onShown` callback ровно
    // когда SnackBar реально показывается.
    await maybeShowUpdateSnackbar(
      context,
      info,
      onShown: () => _updateSnackbarShown = true,
    );
  }

  /// §274 — сборка конфига нашла Направления с фильтром-без-совпадений (Направление
  /// схлопнулся в block): исчезающая всплывашка снизу. Дедуп по stamp —
  /// один показ на сборку.
  int _prevNoNodesStamp = 0;
  void _onDirectionsWithoutNodes() {
    final stamp = _subController.directionsWithoutNodesStamp;
    if (stamp == _prevNoNodesStamp) return;
    _prevNoNodesStamp = stamp;
    final names = _subController.directionsWithoutNodes;
    if (names.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final msg = names.length == 1
          ? getLocalText.s("Direction \"%s\" matched no nodes — check its node filter.", names.first)
          : getLocalText.plural("%d directions matched no nodes — check their node filters.", names.length);
      // Без hideCurrentSnackBar: этот показ соседствует с actionable-снеками
      // того же rebuild-флоу («Config rebuilt … restart VPN», heal-счётчики)
      // — гасить их нельзя, встаём в очередь ScaffoldMessenger.
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(msg),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 5),
      ));
    });
  }

  /// §784 — сборка сняла правила, чья цель не существует (правило в
  /// хранилище цело), DNS-серверы с несуществующим detour и/или переключила
  /// маршрут по умолчанию на vpn-1:
  /// всплывашка снизу, один показ на сборку (дедуп по stamp). Конфиг при
  /// этом собран и применяется.
  int _prevRuleTargetsStamp = 0;
  final _ruleTargetsSnack = RuleTargetsSnack();
  void _onRuleTargets() {
    final stamp = _subController.ruleTargetsStamp;
    if (stamp == _prevRuleTargetsStamp) return;
    _prevRuleTargetsStamp = stamp;
    final dropped = _subController.droppedRuleTargets;
    final missingFinal = _subController.routeFinalMissing;
    final dnsDropped = _subController.droppedDnsDetours;
    final captured = _subController.capturedTargets;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _ruleTargetsSnack.show(context,
          rules: dropped,
          dns: dnsDropped,
          missingFinal: missingFinal,
          captured: captured);
    });
  }

  /// §555 / задача 570 — предупреждения движка шаблона (`template_degraded`)
  /// за сборку: короткий снек «Template: N warnings» с переходом в шторку
  /// кодов (тексты реестра). Сохранение конфига они не блокируют; дедуп по
  /// stamp — один показ на сборку.
  int _prevTemplateStamp = 0;
  void _onTemplateWarnings() {
    final stamp = _subController.templateWarningsStamp;
    if (stamp == _prevTemplateStamp) return;
    _prevTemplateStamp = stamp;
    final items = _subController.templateWarnings;
    if (items.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      showTemplateWarningsSnack(context, items);
    });
  }

  /// §761 — снимок, по которому цепочки проверены последний раз.
  Object? _chainCheckModel;
  Object? _chainCheckEntries;

  void _checkChainTroubles() {
    final model = _controller.state.configModel;
    final entries = _subController.entries;
    if (identical(model, _chainCheckModel) &&
        identical(entries, _chainCheckEntries)) {
      return;
    }
    _chainCheckModel = model;
    _chainCheckEntries = entries;
    unawaited(ChainTroubleState.I
        .refresh(model, [for (final e in entries) e.list]));
  }

  void _onControllerChange() {
    // §654 C — новый челлендж openconnect: диалог, если приложение на экране.
    if (mounted) {
      _openConnectAuth.onState(context,
          foreground: _lifecycle == AppLifecycleState.resumed);
    }
    final state = _controller.state;
    final now = state.tunnel;
    final nowError = state.lastError;
    // Задача 772 — список узлов ядра на главной (только при поднятом
    // туннеле): первый кадр после его появления.
    if (!_startupListMarked && state.nodes.isNotEmpty) {
      _startupListMarked = true;
      WidgetsBinding.instance
          .addPostFrameCallback((_) => StartupTiming.I.mark('list'));
    }

    // Animation control — вне build. Раньше было в _buildStatusChip, что
    // нарушало «build чистый» (multiple rebuilds в секунду на hot path'е
    // heartbeat'а / ping'а → лишние .repeat/.stop/.reset вызовы).
    final isConnecting = now == TunnelStatus.connecting;
    if (isConnecting && !_connectingAnim.isAnimating) {
      _connectingAnim.repeat();
    } else if (!isConnecting && _connectingAnim.isAnimating) {
      _connectingAnim.stop();
      _connectingAnim.reset();
    }

    // §050 — location-permission stop → AlertDialog with "Open Settings"
    // button instead of plain error. Background: ACCESS_BACKGROUND_LOCATION
    // on API 30+ can only be granted through Settings (not via runtime
    // permission dialog), so we explain and offer button. §279 — native
    // string protocol parsed into typed StopReason at ingestion
    // (HomeController), no string surgery here.
    final nowReason = state.stopReason;
    if (nowError != _prevError &&
        nowReason is StopPermissionLocation &&
        !_permissionDialogShowing) {
      _permissionDialogShowing = true;
      final permName = nowReason.permissions;
      // Clear immediately so toast/snackbar для same error не показывается.
      _controller.clearError();
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        await showLocationPermissionDialog(context, permName);
        _permissionDialogShowing = false;
      });
    }
    // §166 — обычные ошибки показываем ВСПЛЫВАШКОЙ СНИЗУ (SnackBar), не красным
    // баннером сверху. Новая lastError (не location-alert, тот обработан выше) →
    // snackbar + clearError, чтобы верхний banner не зажёгся. Location-alert и
    // config_load_error идут своими путями (dialog / отдельный banner-ключ).
    if (nowError != _prevError &&
        nowError != null &&
        nowReason is! StopPermissionLocation) {
      final msg = nowError;
      _controller.clearError();
      // Причину остановки ядра уже показывает плашка «Stopped: …» сверху —
      // всплывашка снизу с тем же текстом была бы дублем.
      final shownOnTop = CoreStopNotice.I.active &&
          msg is StopReasonMsg &&
          CoreStopNotice.I.message == msg.reason.message();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        // Прежнюю всплывашку гасим и тогда: после перезапуска, от которого
        // ядро отказалось, снизу висело бы «…VPN reloaded» рядом с плашкой.
        final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
        if (shownOnTop) return;
        messenger.showSnackBar(SnackBar(
          content: Text(msg.render()),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 5),
        ));
      });
    }

    // §083 — per-direction match-filter memory. Направление сменилось → save старого
    // + restore нового. ViewModel сам guard'ит no-op и notify'ит только при
    // реальной смене (→ _onFilterChanged → setState).
    _filter.syncDirection(state.selectedGroup);

    // §105 — накопление активного времени туннеля (порог nudge-диалога).
    // tick() дешёвый: пишет не чаще раза в минуту, сам решает когда.
    final wasUp = _prevTunnel == TunnelStatus.connected;
    final isUp = now == TunnelStatus.connected;
    if (wasUp != isUp) {
      unawaited(ActiveTimeTracker.I.onTunnelChanged(isUp));
    } else if (isUp) {
      unawaited(ActiveTimeTracker.I.tick());
    }
    // §105 — пока туннель активен и экран открыт, проверяем порог показа
    // (gate внутри: foreground + сессия ≥5мин + суммарно ≥3ч). Терминальный.
    if (isUp) unawaited(_maybeShowNudge());

    // §357 — Debug API `/nudges/preview`: одноразовый запрос немедленного
    // показа сообщения вне гейтов ленты (пороги/очередь/туннель не важны).
    final preview = _controller.takeNudgePreview();
    if (preview != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_pushNudge(
          preview.feed,
          preview.message,
          dryRun: preview.dryRun,
        ));
      });
    }

    _prevTunnel = now;
    _prevError = nowError;
  }

  bool _permissionDialogShowing = false;

  /// init подписок + затем `start()` AutoUpdater'а (триггер #1 appStart
  /// и заведение periodic-таймера на 1 час). Порядок важен — AutoUpdater
  /// итерирует `entries`, они должны быть загружены с диска.
  ///
  /// Bootstrap-config после init:
  ///   - если в storage есть subs но native ещё не имеет загруженного config'а
  ///     (`state.configRaw.isEmpty`) — auto-bootstrap (исходный сценарий).
  ///   - §076: если `subController.configDirty == true` (восстановлен из
  ///     mtime compare в `init`, означает kill mid-edit оставил settings
  ///     новее saved config) — также bootstrap. Тихое согласование.
  ///
  /// Закрывает класс «UI пустой после backup-import + restart» / «storage
  /// был мутирован через Debug API» / «kill во время editing → старый config».
  /// §417 — перед загрузкой workspace: пробы держат `cache.db` (§286),
  /// туннель — тем более. Возвращает «был ли туннель поднят» — новый
  /// `HomeScreen` поднимет его после пересборки.
  ///
  /// §515 — плюс апдейтер подписок. `dispose()` (в `dispose` экрана, то есть
  /// ПОСЛЕ загрузки слота) снимал только таймеры, а идущий проход продолжался:
  /// между подписками у него 10 с ± 2 с, и подписки прежнего слота уезжали в
  /// сцену нового. `halt()` прерывает проход на ближайшей проверке. Ответ уже
  /// летящего HTTP ловит барьер поколения в
  /// `SubscriptionController._persist` (§515) — здесь закрыт штатный путь.
  Future<bool> _stopForWorkspaceSwitch() async {
    _autoUpdater.halt();
    ProbeLifecycle.I.haltAll();
    final wasUp = _controller.state.tunnelUp;
    if (_controller.state.tunnel != TunnelStatus.disconnected) {
      await _controller.stop();
    }
    return wasUp;
  }

  Future<void> _initSubsAndAutoUpdate() async {
    await _subController.init();
    // Задача 772 — хранилище подписок прочитано, регидрация запущена.
    StartupTiming.I.mark('subscriptions');
    // Задача 772 — время пересборки на старте (только когда она была).
    int? rebuildMs;

    // §101 — bootstrap обязан дождаться:
    //   1. rehydrationDone — ноды подписок восстановлены из HTTP-кеша
    //      (иначе соберём конфиг из nodes=[] и молча потеряем подписку);
    //   2. _controllerInit — HomeController прочитал существующий config
    //      (нужен для решения `configRaw.isEmpty`; раньше — delay 100ms).
    try {
      await Future.wait([_subController.rehydrationDone, _controllerInit]);
      // До решения о пересборке: включённые серверы — в первый же конфиг.
      await _subController.restoreMasqueRejects();
      // Статистика: проверка «пора ли» на событиях окна — после регидрации,
      // чтобы отчёт видел узлы подписок.
      UsageSender.I.attach();
      // Задача 772 — точка «готов»: первый кадр с конфигом и узлами подписок.
      WidgetsBinding.instance
          .addPostFrameCallback((_) => StartupTiming.I.readyShown());
      if (mounted) {
        final hasEntries = _subController.entries.isNotEmpty;
        final emptyConfig = _controller.state.configRaw.isEmpty;
        final tunnelUp = _controller.state.tunnelUp;
        final dirty = _subController.configDirty;
        // §116 — лог триггера для девайс-смока (какой путь bootstrap'а горит).
        AppLog.I.info('bootstrap: entries=$hasEntries emptyConfig=$emptyConfig '
            'tunnelUp=$tunnelUp dirty=$dirty');

        // §417 — одноразовый флаг «VPN был поднят до загрузки workspace».
        final autoConnect = WorkspaceController.I.takePendingAutoConnect();
        // §768 — фоновый старт (автозапуск, плитка) отказал: конфиг был от
        // прошлой версии приложения. Пересобираем ниже (он грязный) и
        // поднимаем VPN, о котором человек уже просил.
        final startAfterRebuild = await _vpn.takeStartAfterRebuild();
        if (!mounted) return;
        // 781 — решение вынесено в чистую функцию (таблица в тесте); новое
        // правило: источников нет, а устаревший конфиг на диске есть.
        final action = bootstrapConfigAction(
          hasEntries: hasEntries,
          emptyConfig: emptyConfig,
          tunnelUp: tunnelUp,
          dirty: dirty,
        );
        // Конфиг актуален, сборки не будет: пометки сборки (⚠ у серверов,
        // бейджи подписок и папок) — из файла рядом с конфигом. Не ждём:
        // старт не замедляется, свежая сборка, прошедшая раньше, не
        // затирается.
        if (action == BootstrapConfigAction.none && hasEntries && !emptyConfig) {
          unawaited(_subController
              .restoreLastBuildRecords(_controller.state.configRaw));
        }
        if (action == BootstrapConfigAction.configLoadError) {
          // §116 case B — конфиг не прочёлся, но туннель жив и несёт рабочий
          // конфиг. НЕ пересобираем (нечего примирять, пересборка+tunnelUp =
          // ложный «config changed»). Постоянная error-плашка + рестарт.
          _controller.markConfigLoadError();
        } else if (action == BootstrapConfigAction.rebuild) {
          // case A (нет конфига, туннель не поднят) или реальный dirty →
          // пересобрать. Дифф в saveParsedConfig снимет ложный «config changed»,
          // если конфиг совпал с работающим.
          //
          // §338 — через общую воронку, а не голый generate+save: VpnService
          // переживает kill приложения, так что холодный старт с dirty при
          // ЖИВОМ туннеле реален — и хук автоприменения должен сработать и
          // здесь, иначе розовая плашка переживает включённую галку.
          // Внутри тот же generateConfig + saveParsedConfig + §107-restore.
          final rebuildClock = Stopwatch()..start();
          await _rebuildAndClearDirty(silent: true);
          rebuildMs = rebuildClock.elapsedMilliseconds;
          if (mounted) setState(() {});
          // §417 — поднять VPN снова ПОСЛЕ пересборки: конфиг слота
          // записан через saveConfig и лежит в native-кэше. Пересборка не
          // удалась (dirty остался) — на чужом конфиге не стартуем.
          if (autoConnect && mounted) {
            if (!_subController.configDirty) {
              // §605 — тот же путь, что у кнопки Start: страховка отказа ядра
              // (фича 478), иначе набор с отвергаемым узлом не поднимался.
              await _runWithCoreRejectGuard();
            } else {
              AppLog.I.warning(
                  'workspaces: auto-connect skipped — config still dirty');
            }
          }
        } else if (autoConnect) {
          AppLog.I.warning('workspaces: auto-connect skipped — nothing to '
              'rebuild (entries=$hasEntries dirty=$dirty)');
        }
        // §768 — старт, отложенный до пересборки. Пересборка не удалась
        // (конфиг всё ещё грязный) — со старым конфигом не стартуем.
        if (startAfterRebuild && !autoConnect && mounted &&
            !_controller.state.tunnelUp) {
          // 797 — при блокировке (§037) пересборки нет и флаг не гаснет:
          // стартует закреплённый конфиг, отметку версии обновит старт.
          if (!_subController.configDirty ||
              await SettingsStorage.getConfigLockedForDebug()) {
            AppLog.I.info('update: starting VPN deferred by the background start');
            await _runWithCoreRejectGuard();
          } else {
            AppLog.I.warning('update: deferred start skipped — config still dirty');
          }
        }
      }
    } catch (e) {
      // §101 review: throw из HomeController.init() (PlatformException из
      // getVpnStatus и т.п.) или saveParsedConfig не должен убивать метод —
      // ниже единственный call-site AutoUpdater.start() во всём app.
      // Bootstrap скипается, работаем с прежним конфигом.
      AppLog.I.error('Bootstrap skipped: ${humanizeError(e).renderEn()}');
    } finally {
      // §101 — AutoUpdater после bootstrap'а: его appStart-fetch'и персистят
      // настройки (mtime bump) и не должны попадать в окно сборки конфига.
      // mounted-guard: после dispose (autoUpdater остановлен) не рестартуем.
      // 781 — после восстановления бэкапа первый проход принудительный.
      // Запрос забирает только живой владелец сцены: бутстрап прежнего
      // экрана, дошедший сюда после remount'а, его не съест.
      if (mounted) {
        _autoUpdater.start(
            forceFirstPass: !_subController.stale &&
                WorkspaceController.I.takePendingSubscriptionRefresh());
      }
      // 027F — итог обновления при закрытом окне — плашкой. После бутстрапа:
      // первое «подключено» при открытии окна на работающем VPN гасит
      // плашку, а обновление этим подключением не применено.
      if (mounted) {
        BackgroundUpdateBridge.applyPendingNotice(
            onRefusal: _controller.showReloadRefusal,
            restored: _subController.masqueRestored);
      }
      StartupTiming.I.bootstrapDone(
          note: rebuildMs == null ? 'no rebuild' : 'rebuild $rebuildMs ms');
    }
  }

  Future<void> _loadHapticPref() async {
    await HapticService.I.loadFromPrefs();
  }

  @override
  void dispose() {
    // Порядок: сначала отменяем side-effects (timer, listener),
    // потом сами владельцы (autoUpdater имеет ref на subController,
    // controller имеет ref на autoUpdater — dispose в обратном порядке
    // созданию).
    final idleRetry = _idleRetryListener;
    if (idleRetry != null) {
      _subController.removeListener(idleRetry);
      _idleRetryListener = null;
    }
    _updateCheckTimer?.cancel(); // §141 P1.9f
    unawaited(_directionDeletedSub?.cancel());
    _filter.removeListener(_onFilterChanged);
    _filter.dispose();
    _controller.removeListener(_onControllerChange);
    _subController.removeListener(_onDirectionsWithoutNodes);
    _subController.removeListener(_onRuleTargets);
    // Итог сборки этой сцены не переживает её (смена воркспейса).
    _ruleTargetsSnack.dismiss();
    _subController.removeListener(_onTemplateWarnings);
    _controller.removeListener(_checkChainTroubles);
    _subController.removeListener(_checkChainTroubles);
    _controller.onMemberSelected = null;
    WidgetsBinding.instance.removeObserver(this);
    homeReturnObserver.clearHandler();
    _autoUpdater.dispose();
    _ruleSetAutoUpdater.dispose();
    // Ownership contract: HomeScreen владеет controller'ами + анимацией.
    // Раньше dispose пропускался — на проде ОС гасит процесс, но в
    // тестах / hot reload / будущем смене root widget'а получали бы
    // утечку _statusSub, heartbeat timer, transient timer, ChangeNotifier
    // listeners.
    _controller.dispose();
    _subController.dispose();
    _connectingAnim.dispose();
    super.dispose();
  }

  // §216 — когда app ушёл в настоящий фон (для замера длительности сна).
  DateTime? _pausedAt;
  static const _bgSnackThreshold = Duration(seconds: 30);

  /// §707 — тап по уведомлению Taildrop: вкладка Network узла-получателя.
  /// Узла нет в работающем конфиге — экран сам скажет «Not found».
  Future<void> _openTaildropRequest() async {
    final tag = await CcChannel.instance.takeTaildropOpenRequest();
    if (tag == null || tag.isEmpty || !mounted) return;
    viewOutboundJson(context, tag, _controller.state,
        subController: _subController,
        homeController: _controller,
        openNetwork: true);
  }

  /// Задача 819 — приложение открыли ссылкой `lxbox://`: правила — Routing →
  /// Rules и предпросмотр импорта, подписка и сервер — Servers и
  /// подтверждение добавления. Другие действия снаружи не исполняются.
  Future<void> _openLxboxLinkRequest() async {
    // Список источников прочитан: добавлять в недочитанный нельзя.
    await Future.wait([_controllerInit, _subController.rehydrationDone]);
    final link = await CcChannel.instance.takeRulesLinkRequest();
    if (link == null || link.isEmpty || !mounted) return;
    if (!isRulesLink(link)) {
      try {
        parseLxboxLink(link);
      } on LxboxLinkException catch (e) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(lxboxLinkErrorText(e.message))));
        return;
      }
      _showLinkScreen((_) => SubscriptionsScreen(
            subController: _subController,
            homeController: _controller,
            autoUpdater: _autoUpdater,
            link: link,
          ));
      return;
    }
    _showLinkScreen((_) => RoutingScreen(
          subController: _subController,
          homeController: _controller,
          initialTab: RoutingTab.rules,
          rulesLink: link,
        ));
  }

  /// Экран, открытый прошлой ссылкой. Пока он сверху, новая ссылка его
  /// заменяет: иначе каждая добавляла бы ещё один шаг «назад».
  Route<void>? _linkRoute;

  void _showLinkScreen(WidgetBuilder builder) {
    final route = MaterialPageRoute<void>(builder: builder);
    final navigator = Navigator.of(context);
    final replace = _linkRoute?.isCurrent ?? false;
    _linkRoute = route;
    unawaited(replace
        ? navigator.pushReplacement<void, void>(route)
        : navigator.push(route));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycle = state;
    if (state == AppLifecycleState.resumed) {
      _controller.onAppResumed();
      AiChatController.I.appShown(true); // вопросы по времени и новое в чатах
      // §654 C — тап по «Sign-in required» или челлендж, пришедший в фоне.
      unawaited(_openConnectAuth.handleOpenRequest(context));
      unawaited(_openTaildropRequest()); // §707
      unawaited(_openLxboxLinkRequest()); // задача 819
      _openConnectAuth.onState(context, foreground: true);
      _ruleSetAutoUpdater.onAppResumed(); // §366
      // §291 — досмотреть подписки на возврате из фона: periodic-таймер спит
      // вместе с замороженным процессом (свёрнут + VPN off), так что вечером
      // «обновлено 14ч назад». Не блокирует resync; `_running`/min-retry сами
      // защищают от частых сворачиваний, тумблер/updateIntervalHours==0 чтит.
      unawaited(_autoUpdater.maybeUpdateAll(UpdateTrigger.resumed));
      _maybeShowNudge();
      _maybeShowResumeSnack(); // §216
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      // §141 P0.2 — фон: гасим heartbeat-таймер (resident-drain). Resume вернёт
      // его через onAppResumed. `inactive` НЕ трогаем — это короткие transient
      // переходы (шторка, звонок, app-switcher preview), не настоящий фон.
      _pausedAt = DateTime.now(); // §216
      _controller.onAppPaused();
      AiChatController.I.appShown(false);
      _filter.flushPersist(); // задача 083 — фильтры на диск до фона
      // §366 — в фоне rule-set'ы не качаем: отменяем запланированную проверку.
      _ruleSetAutoUpdater.onAppPaused();
    }
  }

  // §216 — после ДОЛГОГО фона (> порога) при активном туннеле показываем
  // ненавязчивый SnackBar: стрим/heartbeat поднимаются после сна. Короткие
  // переходы (шторка/switcher) порога не достигают → без спама.
  void _maybeShowResumeSnack() {
    final pausedAt = _pausedAt;
    _pausedAt = null;
    if (pausedAt == null) return;
    if (DateTime.now().difference(pausedAt) < _bgSnackThreshold) return;
    if (!_controller.state.tunnelUp) return;
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(getLocalText.s("Resumed — syncing tunnel…")),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  // §105/§356 — состояние показа nudges-ленты (за процесс).
  AppLifecycleState _lifecycle = AppLifecycleState.resumed;
  NudgeFeed? _nudgeFeed;
  bool _nudgeFetched = false;
  bool _nudgeShown = false;
  bool _nudgeInFlight = false;

  /// §105/§356 — показ очередного сообщения ленты «поддержи автора» при
  /// открытии HOME, когда пользователь реально пользуется: app на переднем
  /// плане, туннель активен, текущая сессия (`now − connectedSince`) ≥
  /// `min_session_minutes` И наработка от baseline ≥ `min_active_hours`
  /// (выбор — `NudgeService.nextToShow`). Вызывается из app-resume
  /// и из `_onControllerChange` (тикает ~раз/сек при connected) — гейт ловит
  /// момент, когда сессия дорастает до порога, пока экран открыт.
  /// Терминальный (`_nudgeShown`) — один показ за процесс; fetch — однократ.
  /// §422 — сеть за лентой только при `auto_check_updates`; иначе
  /// [NudgeService.fetchOrCached] отдаёт кэш или bundled-копию
  /// без единого запроса (гейт внутри сервиса, здесь ничего не ветвится).
  Future<void> _maybeShowNudge() async {
    if (_nudgeShown || _nudgeInFlight || !mounted) return;
    if (_lifecycle != AppLifecycleState.resumed) return;
    final since = _controller.state.connectedSince;
    if (since == null) return; // туннель не активен — гейт «пользуется сейчас»
    _nudgeInFlight = true;
    try {
      // §593 — одна загрузка за процесс. После §422 при неудаче сети
      // fetchOrCached отдаёт кэш или копию из сборки, так что повторять
      // нечего; флаг не даёт звать загрузку каждую секунду при пустом
      // ответе (битый ассет).
      if (!_nudgeFetched) {
        _nudgeFetched = true;
        _nudgeFeed = await NudgeService.I.fetchOrCached();
      }
      final feed = _nudgeFeed;
      if (feed == null || !mounted) return;
      final session = DateTime.now().difference(since).inSeconds;
      final m = await NudgeService.I
          .nextToShow(feed, currentSessionSeconds: session);
      if (m == null || _nudgeShown || !mounted) return;
      _nudgeShown = true;
      await _pushNudge(feed, m);
    } finally {
      _nudgeInFlight = false;
    }
  }

  /// §357 — полноэкранный показ сообщения ленты (вместо AlertDialog).
  Future<void> _pushNudge(
    NudgeFeed feed,
    Nudge m, {
    bool dryRun = false,
  }) {
    return Navigator.of(context).push(MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => NudgeScreen(
        feed: feed,
        message: m,
        dryRun: dryRun,
        buildScreen: _buildNudgeScreen,
      ),
    ));
  }

  /// §357 — резолв lxbox-действия в экран приложения. null → кнопка
  /// скрывается (незнакомый маршрут у старой версии / гейт не прошёл).
  /// Контроллеры живут здесь — по той же причине, по которой экраны строит
  /// HomeDrawer.
  Widget? _buildNudgeScreen(NudgeLinkAction a) {
    if (a.action == 'add') {
      // Prefill поля ввода — добавление подтверждает сам юзер (§357: без
      // авто-add, nudges.json приезжает с GitHub).
      return SubscriptionsScreen(
        subController: _subController,
        homeController: _controller,
        autoUpdater: _autoUpdater,
        initialInput: a.payload,
      );
    }
    if (a.action != 'route') return null;
    final segs = routeSegments(a);
    final tab = segs.length > 1 ? segs[1] : null;
    final at = nudgeRouteTabIndex(segs.first, tab);
    switch (segs.first) {
      case 'servers':
        return SubscriptionsScreen(
          subController: _subController,
          homeController: _controller,
          autoUpdater: _autoUpdater,
        );
      case 'routing':
        return RoutingScreen(
          subController: _subController,
          homeController: _controller,
          initialTab: RoutingTab.values[at],
        );
      case 'dns':
        // §655 — DNS стал вкладкой Routing; `route:dns` из уже
        // опубликованных nudge-сообщений ведёт на неё.
        return RoutingScreen(
          subController: _subController,
          homeController: _controller,
          initialTab: RoutingTab.dns,
        );
      case 'vpn-settings':
        return SettingsScreen(
          subController: _subController,
          homeController: _controller,
          initialTab: at,
        );
      case 'app-settings':
        return AppSettingsScreen(initialTab: at);
      case 'speedtest':
        return DiagnosticsScreen(
          homeController: _controller,
          initialTab: DiagnosticsTab.speedTest,
        );
      case 'diagnostics':
        return DiagnosticsScreen(
          homeController: _controller,
          initialTab: DiagnosticsTab.values[at],
        );
      case 'stats':
        // Как пункт drawer: без поднятого туннеля данных нет — кнопку прячем.
        if (!_controller.state.tunnelUp) return null;
        return StatsScreen(
          configRaw: _controller.state.activeConfigRaw,
          subController: _subController,
          homeController: _controller,
          initialTab: StatsTab.values[at],
        );
      case 'config':
        return ConfigScreen(
          controller: _controller,
          subController: _subController,
        );
      case 'debug':
        return DebugScreen(initialTab: at);
      case 'about':
        // `about/donate` — экран About с сразу открытым попапом способов
        // поддержки (донат — состояние экрана, а не отдельный экран).
        return AboutScreen(openDonate: tab == 'donate');
      case 'profiler':
        // Семантический алиас: трафик-профайлер («куда ходят приложения») —
        // вкладка Live на Statistics (§264-266). НЕ Debug/Profiling: там
        // pprof-слепки ядра, другая фича. Гейт как у stats.
        if (!_controller.state.tunnelUp) return null;
        return StatsScreen(
          configRaw: _controller.state.activeConfigRaw,
          subController: _subController,
          homeController: _controller,
          initialTab: StatsTab.live,
        );
    }
    return null;
  }

  /// §085 R3 — rebuild при изменении фильтров (NodeFilterViewModel notify).
  void _onFilterChanged() {
    if (mounted) setState(() {});
  }

  /// Задача 780 — после кадра: сколько строк узлов поместилось бы под
  /// обычной (закреплённой) шапкой. Меньше 4 → шапка
  /// уезжает вместе со списком. Ориентация не учитывается — только высоты.
  void _scheduleHeaderMeasure() {
    if (_measureScheduled) return;
    _measureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      if (mounted) _measureHeaderMode();
    });
  }

  void _measureHeaderMode() {
    // Без списка узлов шапке не с чем уезжать; при открытом фильтре режим не
    // меняем, чтобы поле regex не переезжало под пальцем.
    if (!_showsNodeList) return;
    if (_filter.panelExpanded && !_forceHeaderMeasure) return;
    final header = _headerKey.currentContext?.findRenderObject();
    if (header is! RenderBox || !header.hasSize) return;
    if (!_rowHeightMeasured) {
      for (final key in _nodeRowKeys.values) {
        final row = key.currentContext?.findRenderObject();
        if (row is RenderBox && row.hasSize && row.size.height > 0) {
          _rowHeight = row.size.height;
          _rowHeightMeasured = true;
          break;
        }
      }
    }
    double heightOf(GlobalKey key) {
      final box = key.currentContext?.findRenderObject();
      return box is RenderBox && box.hasSize ? box.size.height : 0.0;
    }

    final errorsHeight = heightOf(_errorsRowKey);
    // Плашки и баннер прогресса приходят и уходят — в расчёт не идут, иначе
    // каждая плашка у порога переключала бы раскладку.
    final transient = heightOf(_bannersKey) + heightOf(_progressKey);
    _forceHeaderMeasure = false;
    final toolbar = AppBarTheme.of(context).toolbarHeight ?? kToolbarHeight;
    final compact = _headerMode.update(
      screenHeight: _screenHeight,
      overhead: MediaQuery.paddingOf(context).top + toolbar + errorsHeight,
      measuredHeader: header.size.height - transient,
      rowHeight: _rowHeight,
    );
    if (compact != _compactHeader) setState(() => _compactHeader = compact);
  }

  @override
  Widget build(BuildContext context) {
    // Задача 780 — высота окна над Scaffold: клавиатура (viewInsets) и
    // режим шапки её не меняют.
    return LayoutBuilder(builder: (context, constraints) {
      _screenHeight = constraints.maxHeight;
      final size = constraints.biggest;
      final textScale = MediaQuery.textScalerOf(context).scale(14);
      if ((_lastWindowSize != null && _lastWindowSize != size) ||
          (_lastTextScale != null && _lastTextScale != textScale)) {
        // Поворот, split-screen, смена шрифта: один кадр в обычной раскладке
        // и замер заново, в том числе при открытом фильтре.
        _compactHeader = false;
        _headerMode.reset();
        _forceHeaderMeasure = true;
      }
      _lastWindowSize = size;
      _lastTextScale = textScale;
      return _buildHome(context);
    });
  }

  Widget _buildHome(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([_controller, _subController]),
      builder: (context, _) {
        // Debug API `POST /action/preview-empty-state?on=true` имитирует
        // empty-state без потери данных: для UI configRaw/nodes выглядят
        // пустыми, реальный _controller.state не трогается.
        final realState = _controller.state;
        final state = _controller.previewEmpty
            ? realState.copyWith(configRaw: '', nodes: const [])
            : realState;
        final startActive = !state.tunnelUp;
        final startEnabled = !state.busy && !state.tunnelUp && state.configRaw.isNotEmpty;
        final stopEnabled = !state.busy && state.tunnelUp;
        // §328 — «нет серверов» считается по payload-нодам (конфиг + entries),
        // а не по наличию файла конфига: шаблонная сборка при нуле серверов
        // оставляет configRaw непустым навсегда. `e.nodeCount` — персистентный
        // кэш: у подписок `list.nodes` до rehydration пуст, по нему одному
        // гайд мигал бы на каждом старте.
        final showEmptyGuide = showAddServerGuide(
          tunnelUp: state.tunnelUp,
          configEmpty: state.configRaw.isEmpty,
          configNodeCount: state.configModel.nodeCount,
          anyServerNodes: _subController.entries
              .any((e) => e.nodeCount > 0 || e.list.nodes.isNotEmpty),
        );
        // Задача 780 — шапка (кнопки, Direction, трафик, «Nodes»). Empty
        // state (§328 — нет серверов, не «нет конфига») → guide + CTA берёт
        // на себя весь экран; controls/header не рисуем, чтобы
        // disabled-кнопка не путала первого пользователя.
        _showsNodeList = HomeNodeList.showsNodeList(state,
            showEmptyGuide: showEmptyGuide);
        final hasHeader = state.configRaw.isNotEmpty && !showEmptyGuide;
        // Задача 780 — под список мало места: заголовок и шапка уезжают
        // вместе со списком одной прокруткой, шапка ужата.
        final compact = _compactHeader && _showsNodeList && hasHeader;
        if (hasHeader) _scheduleHeaderMeasure();
        final header = !hasHeader
            ? null
            : KeyedSubtree(
                key: _headerKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    HomeControls(
                      controller: _controller,
                      subController: _subController,
                      presenter: _nodeList,
                      dense: compact,
                      bannersKey: _bannersKey,
                      connectingAnimChild: StatusChip(
                        state: state,
                        isRevoked: state.tunnel == TunnelStatus.revoked,
                        isConnecting: state.tunnel == TunnelStatus.connecting,
                        connectingAnim: _connectingAnim,
                      ),
                      state: state,
                      startActive: startActive,
                      startEnabled: startEnabled,
                      stopEnabled: stopEnabled,
                      needsRestart: _needsRestart,
                      // §116 — таймер теперь в BannerStack; здесь только clear.
                      errorTimerOnDismiss: _controller.clearError,
                      onStartWithAutoRefresh: () =>
                          unawaited(_startWithAutoRefresh()),
                      onRebuildAndClearDirty: _rebuildAndClearDirty,
                      onRebuildAndReconnect: _rebuildAndReconnect,
                      onRebuildAndStart: _rebuildAndStart,
                    ),
                    // §095 Filter mode — при открытой фильтр-панели прячем
                    // стат-полосу + Nodes-хедер, освобождая зону под ноды.
                    if (state.tunnelUp &&
                        (!_filter.panelExpanded || state.showingNetworks))
                      TrafficBar(
                        state: state,
                        controller: _controller,
                        subController: _subController,
                      ),
                    if (_subController.busy &&
                        _subController.progressMessage != null)
                      ProgressBanner(
                          key: _progressKey,
                          message:
                              _subController.progressMessage!.render()),
                    // §095 — NODES-строка только когда подключено И фильтр закрыт.
                    // STOP-режим: нод нет → фильтровать нечего → строку прячем.
                    // Задача 579: у NETWORKS панели фильтров нет — заголовок
                    // виден и при открытой панели.
                    if (state.tunnelUp &&
                        (!_filter.panelExpanded || state.showingNetworks)) ...[
                      SizedBox(height: compact ? 4 : 12),
                      NodesHeader(
                        controller: _controller,
                        subController: _subController,
                        filter: _filter,
                        onSortLongPress: () =>
                            showSortOptionsMenu(context, _controller),
                      ),
                      const SizedBox(height: 4),
                    ],
                  ],
                ),
              );
        final appBar = AppBar(
          // Задача 780 — в компактном режиме заголовок стоит в прокрутке под
          // полосой статус-бара (её даёт SafeArea тела).
          primary: !compact,
          leading: const HomeMenuButton(),
          // l10n-exempt: brand name, идентичен во всех локалях
          title: const Text('L×Box'),
          // §417 — имя текущего workspace + попап Load / Save as.
          actions: [
            WorkspaceMenuButton(stopVpn: _stopForWorkspaceSwitch),
            const SizedBox(width: 4),
          ],
        );
        final nodeList = HomeNodeList(
          controller: _controller,
          subController: _subController,
          autoUpdater: _autoUpdater,
          filter: _filter,
          presenter: _nodeList,
          state: state,
          showEmptyGuide: showEmptyGuide,
          onRestoreFromBackup: () => restoreFromBackup(context),
          onReceiveFromPhone: _isTelevision
              ? () => unawaited(receiveFromPhone(context))
              : null,
          onTapToConnect: () => unawaited(_startWithAutoRefresh()),
          rowKeyFor: _nodeRowKey, // §203
          onSelectServer: _scrollToNode, // §203
          onViewPool: _showPool, // §208
          onOpenConnectTap: _openOpenConnect, // §654
          scrollHeader: compact
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  // Боковые безопасные отступы заголовка (вырез в альбомной),
                  // как у закреплённого AppBar.
                  children: [
                    SafeArea(top: false, bottom: false, child: appBar),
                    ?header,
                  ],
                )
              : null,
        );
        // Задача 583 — выход по двойному «назад».
        return DoubleBackToExit(
          builder: (_, onDrawerChanged) => Scaffold(
            appBar: compact ? null : appBar,
            onDrawerChanged: onDrawerChanged,
            drawer: HomeDrawer(
              controller: _controller,
              subController: _subController,
              autoUpdater: _autoUpdater,
              buildRouteScreen: _buildNudgeScreen,
            ),
            body: SafeArea(
              top: compact,
              bottom: false,
              left: false,
              right: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!compact) ?header,
                  nodeList,
                  // §614 — фоновые ошибки: «Errors (N)» → журнал.
                  KeyedSubtree(
                    key: _errorsRowKey,
                    child: const ErrorsCounterRow(),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// Rebuild config → reconnect (если up) или start (если down). §107:
  /// dirty-флаг сбрасывает только успешный rebuild (внутри `_rebuildConfig`);
  /// при ошибке reconnect идёт со старым конфигом, banner остаётся.
  Future<void> _rebuildAndReconnect() async {
    await _rebuildConfig();
    if (!mounted) return;
    // §254 — reconnect при VPN off = фактический старт (reconnect делегирует
    // start); при VPN up новый конфиг не собран, reconnect поехал бы на старом
    // с диска. Оба — тихая подмена: показываем sheet, дальше не идём.
    if (_showDetourCycleSheetIfAny()) return;
    await _controller.reconnect();
  }

  /// Off-state: rebuild then start. Используется как default когда VPN off.
  Future<void> _rebuildAndStart() async {
    await _rebuildConfig();
    if (!mounted) return;
    // §254 — detour-цикл в пересборке: новый конфиг не собран, а старт со
    // старым с диска был бы тихой подменой. Показываем sheet с виновниками
    // и не стартуем — юзер устраняет причину сам.
    if (_showDetourCycleSheetIfAny()) return;
    await _controller.start();
    // §166 — snackbar ошибки теперь централизован в _onControllerChange
    // (любой источник lastError → всплывашка снизу). Здесь дубль убран.
  }

  /// §254 — если последняя генерация упала на detour-цикле, показывает
  /// bottom sheet со списком нод-виновников. true = показан (старт прервать).
  bool _showDetourCycleSheetIfAny() {
    final cycles =
        _subController.lastFatalIssues.whereType<DetourCycle>().toList();
    if (cycles.isEmpty) return false;
    unawaited(showDetourCycleSheet(context, cycles,
        onCulpritTap: _goToCulpritOwner));
    return true;
  }

  /// §255 — тап по ноде-виновнику в sheet: закрыть sheet и открыть экран
  /// владельца. Сама навигация (папка+подсветка / подписка / одиночный /
  /// Направление) — общий §258 `openTagOwner`. Владелец не найден (custom JSON) →
  /// открываем список Servers как fallback.
  void _goToCulpritOwner(String culpritTag) {
    Navigator.of(context).pop(); // закрыть sheet
    unawaited(openTagOwner(
      context,
      culpritTag,
      subController: _subController,
      homeController: _controller,
      onOwnerNotFound: () {
        if (!mounted) return;
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => SubscriptionsScreen(
            subController: _subController,
            homeController: _controller,
            autoUpdater: _autoUpdater,
          ),
        ));
      },
    ));
  }

  Future<void> _startWithAutoRefresh() async {
    // Если уже активен VPN другого приложения — наш старт молча отзовёт его
    // (onRevoke). Спросим подтверждение перед перебиванием чужого туннеля.
    // Только для ручного старта из UI; фоновые точки (tile/automation) не трогаем.
    // §528 — в proxy-режиме (без TUN) наш старт чужой туннель не трогает: там
    // `VpnService.prepare()` не зовётся (§192). Гейт и сам опрос native живут
    // в `confirmForeignVpnOverride` — один признак `hasTun` на оба гейта.
    if (!await confirmForeignVpnOverride(
      context: context,
      loadVpnMode: SettingsStorage.getVpnMode,
      isForeignVpnActive: _vpn.isForeignVpnActive,
    )) {
      return;
    }
    if (!mounted) return;
    // §107 гейт: pending-изменения или пересборка в полёте — сначала довести
    // конфиг на диске до актуального, потом стартовать. При ошибке сборки
    // (configDirty остаётся true) стартуем со старым конфигом — banner
    // продолжает гореть. Lock §037: generateConfig вернёт null silently,
    // стартуем с pinned-конфигом.
    final inFlight = _rebuildInFlight;
    if (inFlight != null) await inFlight;
    // §565 / задача 570 — выбор члена ручной группы, сделанный вживую, лежит
    // в состоянии, а не в конфиге на диске: старт пересобирает и его.
    if (_subController.configDirty || _subController.groupDefaultsPending) {
      await _rebuildAndClearDirty();
    }
    if (!mounted) return;
    // §254 — detour-цикл в свежей пересборке → sheet + отмена старта (см.
    // _rebuildAndStart).
    if (_showDetourCycleSheetIfAny()) return;
    // 797 — блокировка (§037) молча пропускает пересборку: сказать, что
    // стартует закреплённый конфиг, а не собранный из настроек.
    if (_subController.configDirty &&
        await SettingsStorage.getConfigLockedForDebug() &&
        mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            const ErrMsg(ErrKey.configLockedStartedWithoutRebuild).render()),
        duration: const Duration(seconds: 5),
      ));
    }
    // Обновление подписок теперь через AutoUpdater (см. services/subscription/
    // auto_updater.dart) — 4 триггера, общая логика. При Start никакого
    // синхронного HTTP-fetch'а не делаем: если подписки протухли, trigger 2
    // (VPN connected + 2 мин) подтянет их через туннель.
    // Фича 478 — реальный старт ядра идёт через страховку: отказ, назвавший
    // узел, выключает его и запускает тихий цикл checkConfig. Успешный старт
    // не платит ничего: перед обычным стартом проверок нет.
    await _runWithCoreRejectGuard();
    // §219 — inline error-snackbar удалён: он был мёртвым кодом. start()
    // эмитит lastError через _emit→notifyListeners→_onControllerChange, который
    // СИНХРОННО показывает snackbar и зовёт clearError() до возврата сюда →
    // lastError.isNotEmpty здесь всегда false. Ошибки централизованы в
    // _onControllerChange (см. коммент §166 выше).
  }

  /// Фича 478 — прогон страховки на одно нажатие Start. Дерево ветвлений —
  /// в `core_reject_guard.dart`; здесь только связка с экраном: вопрос
  /// человеку диалогом и плашка по итогу.
  ///
  /// Сам прогон живёт в `services/core_reject/core_reject_runner.dart` — его
  /// же зовёт `POST /action/start-vpn-headless?guard=true`, где экрана нет.
  /// Здесь остаётся ровно то, что без экрана невозможно: тихая пересборка со
  /// своими `mounted`-проверками и диалог предела кругов.
  Future<void> _runWithCoreRejectGuard() async {
    await runCoreRejectGuard(
      home: _controller,
      sub: _subController,
      rebuildAndSave: _coreRejectRebuild,
      askPrompt: _coreRejectAsk,
    );
  }

  /// Пересборка круга — тихая: человек в это время смотрит на кнопку
  /// Start, а не на снэкбары о пересобранном конфиге.
  Future<String?> _coreRejectRebuild() async {
    final ok = await _rebuildConfig(silent: true);
    return ok ? _controller.state.configRaw : null;
  }

  Future<CoreRejectPrompt> _coreRejectAsk(int limit) async {
    if (!mounted) return CoreRejectPrompt.stop;
    // Вопрос виден и Debug API — владелец проверяет фичу без экрана.
    final viaApi = CoreRejectState.I.askPrompt(limit);
    final viaUi = showCoreRejectPrompt(context, limit);
    final answer = await Future.any([viaApi, viaUi]);
    CoreRejectState.I.answerPrompt(answer);
    return answer;
  }

  /// §107 single-flight: параллельные триггеры (возврат на home + гейт на
  /// Start) делят одну пересборку. Dirty-флаг сбрасывает только успешный
  /// generate+save внутри `_rebuildConfig`.
  ///
  /// §323 — `silent` действует только на пересборку, которую этот вызов
  /// реально запустил. Присоединиться к чужой (уже летящей) и переубедить её
  /// молчать нельзя — snackbar там уже запланирован её инициатором. Для
  /// авто-обновления это верно по смыслу: юзер в тот момент что-то нажимал,
  /// его пересборка и отчитывается.
  ///
  /// §667 Р5 — присоединившийся вызов после чужой пересборки проверяет
  /// `configDirty` ещё раз: правка, сделанная за время её полёта (Routing,
  /// vars, тумблер — любой источник), в тот конфиг не попала, а поколение
  /// dirty (§667, `SettingsStorage`) не даёт `generateConfig` погасить флаг.
  /// Тогда — своя пересборка, один раз: если к этому моменту уже летит
  /// следующая, присоединяемся к ней без дальнейших повторов.
  Future<void> _rebuildAndClearDirty({bool silent = false}) async {
    // 801 — флаг поднят только обновлением подписки или набора правил:
    // пересборка молчит (снек «Config rebuilt … restart VPN» был бы той же
    // просьбой перезапуска, что и убранная плашка). Сбой сборки виден
    // плашкой (`revealConfigDirty`).
    silent = silent ||
        (_subController.configDirty && !_subController.configDirtyVisible);
    final inFlight = _rebuildInFlight;
    if (inFlight != null) {
      await inFlight;
      if (!mounted || !_subController.configDirty) return;
      await (_rebuildInFlight ??= _runRebuild(silent: silent));
      return;
    }
    await (_rebuildInFlight = _runRebuild(silent: silent));
  }

  Future<void> _runRebuild({required bool silent}) async {
    try {
      // §338 — одно чтение флага на пересборку: и текст snackbar'а, и гейт
      // ниже должны судить по одному значению (иначе юзер прочтёт
      // «перезагружаю», а галку он снял между двумя чтениями).
      final autoReload = await SettingsStorage.getAutoReloadOnChange();
      if (!mounted) return;
      final ok = await _rebuildConfig(silent: silent, autoReload: autoReload);
      if (mounted) setState(() {});
      // §338/§667 — воронка путей пересборки (возврат на home §076,
      // retry-when-idle §107, реакция подписки §323, гейт на Start,
      // bootstrap) сообщает гейту, что конфиг сохранён. Решение «применять
      // ли к живому туннелю» — в `HomeController.applyIfAutoReload`, общее с
      // путями мимо воронки (§558, Направление с home). Галку гейт читает сам;
      // здесь она нужна только тексту снека.
      if (ok && autoReload) await _controller.applyIfAutoReload();
    } finally {
      _rebuildInFlight = null;
    }
  }

  /// §076/§107: callback зарегистрированный в `homeReturnObserver`.
  /// Срабатывает когда юзер вернулся на home (root route стал top). Если
  /// есть pending changes — пересобираем lazy (всегда автоматически;
  /// настройка `auto_rebuild` удалена в §107). Staged-кэш (§107) к этому
  /// моменту уже содержит мутации экрана — гонки с dispose-flush'ем нет.
  void _onReturnToHome() {
    if (!mounted) return;
    if (!_subController.configDirty) return;
    if (_subController.busy) {
      // §107 (R3): сейчас не запустить (fetch/rebuild в полёте) — догнать,
      // когда controller освободится, не теряя триггер.
      _retryRebuildWhenIdle();
      return;
    }
    unawaited(_rebuildAndClearDirty());
  }

  /// §107 (R3): one-shot подписка — на первом `!busy` перепроверяем
  /// configDirty и догоняем pending rebuild.
  void _retryRebuildWhenIdle() {
    if (_idleRetryListener != null) return;
    void listener() {
      if (_subController.busy) return;
      _subController.removeListener(listener);
      _idleRetryListener = null;
      if (!mounted || !_subController.configDirty) return;
      unawaited(_rebuildAndClearDirty());
    }

    _idleRetryListener = listener;
    _subController.addListener(listener);
  }

  /// §323 — реакция на успешное авто-обновление подписки. Привязана в
  /// `initState` через `AutoUpdater.bindOnUpdateReaction`; зовётся один раз за
  /// проход апдейтера (не на каждую подписку).
  ///
  /// `reload=false` (режим `rebuild`, дефолт): пересобрать и записать. Туннель
  /// продолжает крутить старый конфиг, плашка «restart to apply» остаётся —
  /// применяет юзер.
  ///
  /// `reload=true` (режим `reload`): то же плюс in-place reload ядра. Гейт:
  /// reload'им ТОЛЬКО когда saved config реально разошёлся с running. Диff
  /// живёт в `saveParsedConfig` (§116) и после него виден как
  /// `configChangedNeedRestart`; провайдер, отдавший тот же список нод, даёт
  /// `changed=false` → флаг погашен → рвать туннель незачем.
  Future<void> _reactToSubscriptionUpdate({required bool reload}) async {
    if (!mounted) return;
    // Пересборка `silent`: юзер ничего не нажимал, snackbar был бы шумом.
    //
    // §331 (ревью) — чужую пересборку в полёте ждём, но своей НЕ пропускаем.
    // Чужая могла прочитать storage ДО того, как фетч записал новые ноды:
    // её generateConfig собрал старый состав и по завершении сбросил
    // configDirty — изменение подписки молча терялось, а reload ниже толкнул
    // бы ядру устаревший конфиг. Проверить это по configDirty после await
    // нельзя (сброс идёт ПОСЛЕ генерации — флаг уже чист), поэтому просто
    // пересобираем сами: если чужая всё же успела взять свежие ноды, наша
    // даст changed=false и обойдётся без побочных эффектов.
    final inFlight = _rebuildInFlight;
    if (inFlight != null) {
      await inFlight;
      if (!mounted) return;
    }
    await _rebuildAndClearDirty(silent: true);
    if (!mounted) return;
    // §338 — при включённой галке reload уже сделал гейт внутри
    // `_rebuildAndClearDirty` (и погасил флаг). Свой путь не нужен: гейт ниже
    // всё равно отсеял бы его, но зависеть от порядка гашения не хочется.
    if (!reload) return;
    // Туннель не поднят — reload'ить нечего, конфиг подхватится на Start.
    if (!_controller.state.tunnelUp) return;
    // Гейт «состав не изменился»: пересборка дала конфиг, идентичный
    // работающему. Ядро уже на нём — 3-секундный разрыв был бы ни за что.
    if (!_controller.state.configChangedNeedRestart) {
      AppLog.I.debug('§323: reload skipped — config identical to running');
      return;
    }
    // canReload внутри отсеет cooldown (3с) и не-connected состояние; сброс
    // `configChangedNeedRestart` при успехе тоже там (§323 fix).
    await _controller.reloadVpn();
  }

  /// 801 (часть 2) — сообщение об автоматическом обновлении, сменившем
  /// подписки или наборы правил. Туннель перезапустился в ходе реакции —
  /// всплывашка на 5 с (плашка «применится на старте» была бы неправдой);
  /// иначе — синяя плашка `SourceUpdateNotice` до тапа / крестика / старта.
  void _announceAutoUpdate({required bool ruleSets, required bool reloaded}) {
    if (!mounted) return;
    if (reloaded) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(ruleSets
            ? getLocalText.s("Rule sets updated, VPN reloaded")
            : getLocalText.s("Subscriptions updated, VPN reloaded")),
        duration: const Duration(seconds: 5),
        showCloseIcon: true,
      ));
      return;
    }
    if (ruleSets) {
      SourceUpdateNotice.I.reportRuleSets();
    } else {
      SourceUpdateNotice.I.reportSubscriptions(_subController.entries
          .where((e) => e.enabled)
          .fold<int>(0, (n, e) => n + e.nodeCount));
    }
  }

  /// Только пересборка конфига — без HTTP-fetch'а подписок. За fetch
  /// отвечает AutoUpdater (по 4 триггерам) и manual ⟳ на Servers.
  ///
  /// §107: `configDirty` сбрасывает успешная генерация (`generateConfig`,
  /// до записи на диск); если save не состоялся — восстанавливаем флаг,
  /// конфиг на диске остался старым.
  /// §323 — `silent`: пересборка не по нажатию юзера (авто-обновление
  /// подписки в фоне). Snackbar «Config rebuilt: N nodes» в этом случае —
  /// шум: юзер ничего не нажимал, а всплывашка раз в час раздражает не
  /// меньше плашки, из-за которой §323 и затевался.
  ///
  /// §338 — `autoReload`: галка «автоперезапуск при смене настроек» включена.
  /// Влияет только на ТЕКСТ snackbar'а: сам reload делает
  /// `HomeController.applyIfAutoReload` после нас. Читается вызывающим (одно
  /// чтение storage на пересборку), чтобы текст и гейт судили по одному
  /// значению.
  /// §419 — снек с причиной fatal-сборки. Detour-циклы не дублируем: их
  /// показывает sheet §254 (вызывающие проверяют `_showDetourCycleSheetIfAny`).
  void _showRebuildFailed() {
    if (_subController.lastFatalIssues.whereType<DetourCycle>().isNotEmpty) {
      return;
    }
    final err = _subController.lastError;
    if (err == null) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(
          getLocalText.s("Config rebuild failed: %s", err.render())),
      duration: const Duration(seconds: 6),
    ));
  }

  Future<bool> _rebuildConfig({
    bool silent = false,
    bool autoReload = false,
  }) async {
    final config = await _subController.generateConfig();
    if (config == null) {
      // 801 — сборка упала: тихий флаг от подписки становится видимым, плашка
      // здесь единственный сигнал (тихая пересборка снек не показывает).
      // Блокировка §037 тоже даёт null, но без ошибки — её не трогаем.
      if (_subController.lastError != null) SettingsStorage.revealConfigDirty();
      // §419 — fatal сборки виден с плашки. Раньше молчали: плашка
      // «Settings changed» оставалась, тап по ней ничего не показывал.
      if (mounted && !silent) _showRebuildFailed();
      return false;
    }
    if (!mounted) {
      _subController.configDirty = true;
      return false;
    }
    final ok = await _controller.saveParsedConfig(config,
        quiet: _subController.lastBuildQuiet);
    if (!ok) {
      _subController.configDirty = true;
      SettingsStorage.revealConfigDirty(); // 801 — сбой записи не тихий
      return false;
    }
    if (mounted && !silent) {
      final nodeCount = ParsedConfig.parse(config).nodeCount;
      // §338 — при включённой галке звать юзера перезапускать VPN нельзя: это
      // сделает `applyIfAutoReload` сразу после нас. Текст должен отчитаться о
      // применении, а не просить действия. `willAutoReload` — то же условие,
      // что в самом гейте (галка + туннель up + конфиг разошёлся с running +
      // `canReload`: §667 Д4 — в cooldown reload уйдёт лишь повтором через
      // ≤3 с, обещать «reloading» сейчас нечестно).
      //
      // §338 (device-скрин 02.08) — «restart VPN to apply» показываем ТОЛЬКО
      // при needRestart: до этого ветка (tunnelUp, !willAutoReload) звала
      // перезапускать и при changed=false — конфиг идентичен работающему,
      // применять нечего, текст врал. Ложь древняя (до §338 текст при живом
      // туннеле был безусловным), галка её лишь высветила.
      final needRestart = _controller.state.configChangedNeedRestart;
      final willAutoReload = autoReload &&
          _controller.state.tunnelUp &&
          needRestart &&
          _controller.canReload;
      // configChangedNeedRestart выставляется внутри saveParsedConfig,
      // AnimatedBuilder переотрисует через _needsRestart getter.
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            !_controller.state.tunnelUp || !needRestart
                ? getLocalText.plural("Config rebuilt: %d nodes", nodeCount)
                : willAutoReload
                    ? getLocalText.plural(
                        "Config rebuilt: %d nodes — reloading VPN", nodeCount)
                    : getLocalText.plural(
                        "Config rebuilt: %d nodes — restart VPN to apply",
                        nodeCount),
          ),
        ),
      );
    }
    return true;
  }
}
