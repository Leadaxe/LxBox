import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/auto_select.dart';
import '../models/codec/source_record.dart';
import '../models/core_reject_verdict.dart';
import '../models/import_rule.dart';
import '../models/node_link.dart';
import '../models/direction.dart'
    show Direction, deleteReplacementTags, retargetDirectionNames;
import '../models/link_group.dart';
import '../models/node_spec.dart';
import '../models/node_warning.dart';
import '../models/server_list.dart';
import '../models/source_dialect.dart';
import '../models/source_replace.dart';
import '../models/source_entry.dart';
import '../models/ui_msg.dart';
import '../models/subscription_meta.dart';
import '../models/template_vars.dart';
import '../models/tls_policy.dart';
import '../models/tunnel_status.dart';
import '../models/validation.dart';
import '../services/rule_hits.dart';
import '../services/app_log.dart';
import '../services/build_records_store.dart';
import '../services/pending_group_picks.dart';
import '../services/automation/automation_sync.dart' show pushDirectionAutoTags;
import '../services/taildrop_tags_sync.dart' show pushTaildropTags;
import 'subscription_controller/cache_rehydrate.dart';
import 'subscription_controller/core_reject_ops.dart';
import 'subscription_controller/refresh_timing.dart';
import '../services/copy_names.dart';
import '../services/core_reject/core_reject_guard.dart';
import '../services/automation/event_emitter.dart';
import '../services/config_dirty_check.dart';
import '../services/error_humanize.dart';
import '../services/folder_find_replace.dart';
import '../services/parse_hints.dart';
import '../services/usage_stats/usage_events.dart';
import '../services/usage_stats/usage_formats.dart';
import '../services/relative_time.dart';
import '../services/node_emoji.dart';
import '../services/node_hash.dart';
import '../services/node_link_address.dart';
import '../services/settings_storage/node_link_registry.dart';
import '../services/tailscale_state/state_keys.dart';
import '../services/tailscale_state/state_store.dart';
import '../services/url_mask.dart';
import '../services/builder/handshake_detour.dart'
    show
        HandshakeMode,
        HandshakeWarmup,
        handshakeModeOf,
        handshakeWarmupOf,
        kHandshakeModeKey,
        kHandshakeWarmupKey,
        takesHandshakeDetour,
        unfoldHandshake;
import '../services/tailscale_network.dart' show withBodyFields;
import '../services/warp/masque_http.dart';
import '../services/warp/masque_sni.dart' show masqueSniOf, withMasqueSni;
import '../services/warp/warp_server.dart' show warpServerOf, withWarpServer;
import '../services/builder/build_config.dart';
import '../services/own_only_fields.dart' show withoutOwnOnlyFields;
import '../services/subscription/network_nodes.dart';
import '../services/builder/direction_pool_preview.dart'
    show readStoredBuildSettings;
import '../services/builder/if_engine.dart' show TemplateWarning;
import '../vpn/box_vpn_client.dart';
import '../services/parser/amnezia_link.dart'
    show amneziaLinkHasOwnName, withAmneziaProfileName;
import '../services/parser/body_decoder.dart';
import '../services/parser/ini_parser.dart';
import '../services/parser/json_comments.dart';
import '../services/parser/parse_all.dart';
import '../services/parser/parse_env_snapshot.dart';
import '../services/parser/pasted_links.dart';
import '../services/parser/source_classify.dart';
import '../services/parser/source_name.dart';
import '../services/parser/tailscale_split.dart';
import '../services/parser/bare_proxy_url.dart';
import '../services/parser/unreadable_node.dart' show unreadableName;
import '../services/parser/uri_parsers.dart';
import '../services/parser/uri_utils.dart';
import '../services/haptic_service.dart';
import '../services/rule_target_servers.dart';
import '../services/builder/node_link_pool.dart'
    show computeNodeLinkPool, subscriptionFinalTags;
import '../services/direction_mutations.dart';
import '../services/server_names.dart';
import '../services/settings_storage.dart';
import '../services/main_direction_guard.dart';
import '../services/startup_timing.dart';
import '../services/subscription/auto_updater.dart';
import '../services/subscription/http_cache.dart';
import '../services/subscription/input_helpers.dart';
import '../services/subscription/node_budget.dart';
import '../services/subscription/sources.dart';
import '../services/subscription/subscription_identity.dart';
import '../services/warp/masque_account.dart';
import '../services/warp/masquerade_params.dart';
import '../services/warp/warp_account.dart';
import '../services/warp/warp_client.dart';
import '../services/warp/warp_endpoint_picker.dart';
import '../services/warp/scan/candidate_generator.dart';
import '../services/warp/scan/scan_models.dart';
import '../services/warp/scan/scan_node_builder.dart';
import '../services/warp/scan/scan_pool.dart';
import '../services/workspaces/workspace_controller.dart';
import '../services/workspaces/workspace_store.dart';
import '../services/warp/device_ipv6.dart';

// Та же библиотека (`part`), поэтому library-private доступ
// (`_replaceList`, `_formatAgo`) к/между основным файлом и part'ом доступен.
part 'subscription_controller/subscription_entry.dart';
part 'subscription_controller/node_budget_ops.dart';
part 'subscription_controller/folder_ops.dart';
part 'subscription_controller/link_notice.dart';
part 'subscription_controller/draft_ops.dart';

/// §368 — исход добавления JSON-формы. Три состояния, а не bool: «форму не
/// узнали» и «форму узнали, но узлов не собралось» дают разные сообщения, и
/// bool заставлял вызывающего затирать более точную ошибку общей.
enum _JsonAdd { added, empty, notJson }

/// Сервер WARP и его помощник, добавленные одной вставкой.
typedef _LinkedWarp = ({
  SubscriptionEntry warp,
  SubscriptionEntry helper,
  int node,
});

/// Имя узла WireGuard-конфига, у которого нет ни комментария-имени под
/// `[Peer]`, ни имени файла (последнее звено цепочки имени INI).
const _kIniDefaultName = 'WireGuard';

/// Сервер быстрого старта WARP: [detour] и [handshake] — имя сервера того же
/// вызова или папки, через который он идёт или открывается; [inAuto] `false` —
/// автовыбор его не берёт.
typedef WarpQuickNode = ({
  String baseTag,
  String Function(String tag) uriFor,
  String? detour,
  String? handshake,
  bool inAuto,
});

/// Основной контроллер подписок. Владеет `List<ServerList>`, делает
/// fetch/parse через `parseFromSource`, собирает конфиг через `buildConfig`.
class SubscriptionController extends ChangeNotifier with _FolderOpsMixin {
  /// §515 — поколение Workspaces, в котором контроллер родился. Сцена на диске
  /// принадлежит ровно одному слоту, а `_persist()` переписывает весь набор
  /// контейнеров целиком (§524 — `sources_rules.dart` → `_writeEntries` через
  /// фасад `saveServerLists`) — без привязки к слоту. Пересоздание экрана (`main.dart`, ключ по
  /// `WorkspaceController.generation`) даёт новый контроллер, но асинхронные
  /// хвосты старого (летящий HTTP подписки, 10-секундная пауза апдейтера между
  /// подписками, `toggleAt` из ещё живого обработчика) продолжают жить и
  /// пишут состав ПРЕЖНЕГО слота в файл, который к тому моменту принадлежит
  /// НОВОМУ. Ближайший `load`/`saveAs` копирует испорченную сцену в папку
  /// слота — подмена закрепляется на диске.
  ///
  /// Барьер стоит на уровне контроллера, а не в писателе хранения: там под
  /// него попали бы легитимные писатели, не принадлежащие `HomeScreen`
  /// (импорт бэкапа, Debug API, шаги `_reloadStateFromDisk`), и их записи
  /// молча терялись бы.
  final int _bornGeneration = WorkspaceController.I.generation;

  /// §515 — контроллер прошёл `dispose()`. Проверяется в `_persist()` и после
  /// каждого `await` в долгих асинхронных проходах.
  bool _disposed = false;

  /// Списки источников, с которых снята эта копия ([forkDraft]); `null` — это
  /// настоящий контроллер.
  List<ServerList>? _draftOf;

  /// §515 — «этот контроллер больше не владеет сценой»: либо его уже
  /// disposed'нули, либо Workspaces успел сменить слот. Публичный, чтобы
  /// асинхронные проходы (fetch, регидрация) могли выйти рано, не дожидаясь
  /// собственного `_persist`.
  bool get stale =>
      _disposed ||
      WorkspaceController.I.generation != _bornGeneration ||
      WorkspaceController.I.switching;

  /// §515 — аккаунт WARP/MASQUE пишется после сетевой регистрации; за время
  /// запроса слот мог смениться. Запись идёт от имени владельца сцены: у
  /// устаревшего контроллера она обрывается [StaleSceneOwnerError] до
  /// изменения кэша, аккаунт в чужой слот не попадает.
  @override
  Future<void> _persistAccount(Future<void> Function() write) =>
      SettingsStorage.runAsSceneOwner(() => !stale, write);

  @override
  void _warnAccountDropped(String kind) => AppLog.I.warning(
      'workspaces: $kind account write dropped — controller from '
      'generation $_bornGeneration');

  @override
  void dispose() {
    _disposed = true;
    SettingsStorage.nodeBudget.removeListener(_onNodeBudgetChanged);
    super.dispose();
  }

  /// Бюджет узлов — идёт пересчёт долей ([_scheduleNodeBudgetRebalance]).
  bool _budgetRebalancing = false;

  /// Бюджет узлов — запрос пересчёта пришёл во время прохода.
  bool _budgetRebalanceAgain = false;

  /// Бюджет узлов — последний запущенный пересчёт долей.
  @visibleForTesting
  Future<void>? lastNodeBudgetRebalanceForTesting;

  void _onNodeBudgetChanged() => _scheduleNodeBudgetRebalance();

  /// Бюджет узлов — ручное (серверы, включённые члены папок) занимает весь
  /// бюджет: подпискам не остаётся ничего.
  bool get nodeBudgetUsedByManual =>
      countManualBudgetNodes(_entries.map((e) => e.list)) >=
      SettingsStorage.nodeBudget.value;

  /// Бюджет узлов — пересчитать доли и перерезать подписки из кэша тела.
  Future<void> rebalanceNodeBudget() {
    _scheduleNodeBudgetRebalance();
    return lastNodeBudgetRebalanceForTesting ?? Future<void>.value();
  }

  /// §515 — disposed-контроллер молчит вместо `assert`-падения. У контроллера
  /// 58 точек `_persist` + `notifyListeners`, и любой асинхронный хвост
  /// (летящий фетч, ещё не отработавший обработчик кнопки) доходит до notify
  /// уже после `HomeScreen.dispose()`. Барьер в `_persist` запись отменяет, но
  /// `ChangeNotifier.notifyListeners` на этом же пути роняет debug-сборку
  /// assert'ом «used after being disposed» — на проде это был бы тихий no-op,
  /// а в тестах и профиле падение на месте, не имеющем отношения к дефекту.
  /// Слушателей после `dispose()` нет по построению, уведомлять некого.
  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  @override
  List<SubscriptionEntry> _entries = [];
  List<SubscriptionEntry> get entries => _entries;

  /// §446 — подстановка состава подписок в тестах, без похода в хранение и
  /// сеть. Продовый путь наполнения — `loadFromStorage` / `add*`.
  @visibleForTesting
  void debugSetEntries(List<SubscriptionEntry> entries) {
    _entries = entries;
  }

  /// AutoUpdater устанавливается внешним кодом (HomeScreen) после construction —
  /// конструкторы циклические (AutoUpdater хочет controller, controller хочет
  /// updater для ручного resetFailCount). Optional — контроллер работает и без.
  AutoUpdater? _autoUpdater;
  void bindAutoUpdater(AutoUpdater u) {
    _autoUpdater = u;
  }

  @override
  bool _busy = false;
  bool get busy => _busy;

  /// §113 — флаг живёт в `SettingsStorage` (объект, где меняются настройки):
  /// config-значимые сейверы сами его поднимают. Здесь — делегат, чтобы все
  /// существующие read/write-сайты (home, debug, bootstrap) не менялись.
  bool get configDirty => SettingsStorage.configDirty;
  set configDirty(bool v) => SettingsStorage.configDirty = v;

  /// 801 — флаг поднят не только загрузкой подписки (см.
  /// [SettingsStorage.configDirtyVisible]): по нему плашка и подсветка ⟳.
  bool get configDirtyVisible => SettingsStorage.configDirtyVisible;

  /// 801 — последняя успешная сборка не несла видимых правок: всё, что
  /// подняло флаг до её старта, пришло из загрузки подписок. Запись такого
  /// конфига при живом туннеле не зовёт перезапускать VPN.
  bool get lastBuildQuiet => _lastBuildQuiet;

  bool _lastBuildQuiet = false;

  /// §101 — завершение стартового восстановления нод из HTTP-кеша.
  /// Bootstrap-rebuild (home_screen) обязан дождаться, иначе соберёт конфиг
  /// из подписок с ещё пустыми `nodes` и молча потеряет их outbounds.
  final Completer<void> _rehydrated = Completer<void>();
  Future<void> get rehydrationDone => _rehydrated.future;

  /// §101 — test seam: подменный HTTP-клиент для `_fetchEntryByRef`.
  @visibleForTesting
  @override
  http.Client? httpClientForTesting;

  /// §219 — test seam: future последнего unawaited `HttpCache.save` в
  /// success-path. Тесты `await`-ят его вместо хрупкого `Future.delayed`,
  /// чтобы детерминированно дождаться записи кэша.
  @visibleForTesting
  Future<void>? lastCacheSaveForTesting;

  UiMsg? _lastError;

  /// §279 Phase 4 — хранимая ошибка = [UiMsg] (рендер в build). null = нет.
  UiMsg? get lastError => _lastError;


  /// §722 D — последняя вставка/импорт принесла документ (или элемент
  /// массива), обрезанный до узловых массивов: остальное не сохранено.
  /// Экран говорит об этом одной строкой («Only the nodes are saved…»).
  bool get lastExtrasDropped => _lastExtrasDropped;

  /// Ссылки, убранные из последней вставки: серверов с такими тегами в тексте не
  /// было. Человеку о них не говорят (решение владельца 27.12.2026), API
  /// называет в ответе.
  List<RemovedLink> get lastRemovedLinks => _lastRemovedLinks;
  @override
  List<RemovedLink> _lastRemovedLinks = const [];
  bool _lastExtrasDropped = false;

  /// §254 — структурный дубль [lastError]: fatal-issues последней генерации.
  /// UI различает по типу (DetourCycle → bottom sheet со списком виновников
  /// вместо плоского SnackBar). Очищается на входе в generateConfig,
  /// заполняется только из [FatalValidationException].
  List<ValidationIssue> _lastFatalIssues = const [];
  List<ValidationIssue> get lastFatalIssues => _lastFatalIssues;

  /// §704 — конфиг последней сборки ДО миксинов (в том числе сборки, которую
  /// отверг fatal миксина). База предпросмотра и автодополнения формы
  /// миксина и `GET /mixins/{id}/preview`: к ней применяются миксины выше
  /// по списку (`mixinPreviewBase`). `null` — сборки в этой сессии не было.
  /// Отказ миксина в [lastFatalIssues] — `MixinIssue` с `mixinId`.
  Map<String, dynamic>? _lastConfigBeforeMixins;
  Map<String, dynamic>? get lastConfigBeforeMixins => _lastConfigBeforeMixins;

  /// Фича 478 — обратная карта последней сборки «финальный тег → исходный
  /// узел» (PARSING_PRINCIPLES §9.3). Живёт ровно до следующей сборки: страховка
  /// пересобирает конфиг перед каждым кругом и читает карту сразу.
  Map<String, NodeSpec> _lastTagMap = const {};
  Map<String, NodeSpec> get lastEmittedTagMap => _lastTagMap;

  /// §675 — итоговый тег узла автовыбора последней сборки → его spec
  /// (значки пула на главном). До первой сборки пусто.
  Map<String, AutoSelectSpec> _lastGroupTagMap = const {};
  @override
  Map<String, AutoSelectSpec> get lastEmittedGroupMap => _lastGroupTagMap;

  @visibleForTesting
  void debugSetLastEmittedGroupMap(Map<String, AutoSelectSpec> map) {
    _lastGroupTagMap = map;
  }

  /// §505 — предупреждения сборки по финальному config-тегу (гард реестра).
  Map<String, List<NodeWarning>> _lastBuildWarningsByTag = const {};
  Map<String, List<NodeWarning>> get lastBuildWarningsByTag =>
      _lastBuildWarningsByTag;

  /// §498 — подмена обратной карты последней сборки в тестах навигации листа.
  @visibleForTesting
  void debugSetLastEmittedTagMap(Map<String, NodeSpec> map) {
    _lastTagMap = map;
  }

  @visibleForTesting
  void debugSetLastBuildWarningsByTag(Map<String, List<NodeWarning>> map) {
    _lastBuildWarningsByTag = map;
  }

  /// §615 — коды последней сборки, адресованные источнику целиком, по `id`
  /// источника (`node_detour_through_group`): счётчик строки подписки/папки.
  Map<String, List<RegistryWarning>> _lastSourceBuildCodes = const {};
  Map<String, List<RegistryWarning>> get lastSourceBuildCodes =>
      _lastSourceBuildCodes;

  @visibleForTesting
  void debugSetLastSourceBuildCodes(Map<String, List<RegistryWarning>> map) {
    _lastSourceBuildCodes = map;
  }

  /// Поколение записей последней сборки: растёт на каждой сборке. Загрузка
  /// записей с диска ([restoreLastBuildRecords]) по нему видит, что свежая
  /// сборка прошла раньше неё, и ничего не трогает.
  int _buildRecordsGen = 0;

  /// Тест-шов: гонка «свежая сборка, пока читался файл записей».
  @visibleForTesting
  Future<void> Function()? debugBeforeRestoreApply;

  /// Холодный старт без пересборки: поднять записи последней сборки
  /// ([lastBuildWarningsByTag], [lastSourceBuildCodes], [lastEmittedTagMap],
  /// [lastEmittedGroupMap] — без неё [rememberGroupMember] не узнаёт группу)
  /// из файла рядом с конфигом, если он описывает сохранённый конфиг
  /// [savedConfig]. Карта тегов разрешается по узлам после регидрации.
  /// Записей нет или им нельзя верить — ничего не меняется. Не бросает.
  Future<void> restoreLastBuildRecords(String savedConfig) async {
    final gen = _buildRecordsGen;
    final records = await BuildRecordsStore.loadFor(savedConfig);
    await debugBeforeRestoreApply?.call();
    if (records == null || stale || gen != _buildRecordsGen) return;
    final lists = [for (final e in _entries) e.list];
    _lastTagMap = records.resolveTagMap(lists);
    _lastGroupTagMap = records.resolveGroupMap(lists);
    _lastBuildWarningsByTag = records.warningsByTag;
    _lastSourceBuildCodes = records.sourceCodes;
    AppLog.I.info('bootstrap: last build records restored '
        '(${records.warningsByTag.length} node tags, '
        '${records.sourceCodes.length} sources, ${_lastTagMap.length} nodes, '
        '${_lastGroupTagMap.length} groups)');
    notifyListeners();
  }

  /// §704 — база предпросмотра миксинов без сборки (тесты Debug API и UI).
  @visibleForTesting
  void debugSetLastConfigBeforeMixins(Map<String, dynamic>? config) {
    _lastConfigBeforeMixins = config;
  }

  /// §274 — Направления, чей node_filter отсёк все ноды в последней УСПЕШНОЙ
  /// сборке (display-имена; Направление схлопнулось в block-fallback). [stamp]
  /// монотонно растёт на каждой сборке с непустым списком — Home дедупит
  /// по нему транзиентный SnackBar (один показ на сборку, не на rebuild
  /// виджетов).
  List<String> _directionsWithoutNodes = const [];
  List<String> get directionsWithoutNodes => _directionsWithoutNodes;
  int _directionsWithoutNodesStamp = 0;
  int get directionsWithoutNodesStamp => _directionsWithoutNodesStamp;

  /// §784 — правила, снятые последней УСПЕШНОЙ сборкой из-за цели, которой
  /// нет в конфиге, `route_final`, переключённый на vpn-1, и DNS-серверы,
  /// выпавшие из-за висячего `detour`. Stamp растёт на каждую сборку, где
  /// есть хоть что-то из этого, — Home показывает один SnackBar на сборку.
  List<DroppedRuleTarget> _droppedRuleTargets = const [];
  List<DroppedRuleTarget> get droppedRuleTargets => _droppedRuleTargets;
  String? _routeFinalMissing;
  String? get routeFinalMissing => _routeFinalMissing;
  List<DroppedDnsDetour> _droppedDnsDetours = const [];
  List<DroppedDnsDetour> get droppedDnsDetours => _droppedDnsDetours;
  // Задача 790 — цели-серверы, чей тег забрал узел подписки или папки.
  List<CapturedTarget> _capturedTargets = const [];
  List<CapturedTarget> get capturedTargets => _capturedTargets;
  int _ruleTargetsStamp = 0;
  int get ruleTargetsStamp => _ruleTargetsStamp;

  /// Итог одной сборки ЗАМЕНЯЕТ прежний, пустой тоже. Stamp растёт, если
  /// есть что показать или было что показывать: Home по пустому итогу
  /// закрывает прежнюю всплывашку. Новый воркспейс — новый контроллер
  /// (`HomeScreen` с ключом поколения), итог начинается с пустого.
  void _setRuleTargets(List<DroppedRuleTarget> rules, String? missingFinal,
      List<DroppedDnsDetour> dns,
      [List<CapturedTarget> captured = const []]) {
    final had = _droppedRuleTargets.isNotEmpty ||
        _routeFinalMissing != null ||
        _droppedDnsDetours.isNotEmpty ||
        _capturedTargets.isNotEmpty;
    _droppedRuleTargets = rules;
    _routeFinalMissing = missingFinal;
    _droppedDnsDetours = dns;
    _capturedTargets = captured;
    if (had ||
        rules.isNotEmpty ||
        missingFinal != null ||
        dns.isNotEmpty ||
        captured.isNotEmpty) {
      _ruleTargetsStamp++;
      notifyListeners();
    }
  }

  /// §555 / задача 570 — предупреждения движка шаблона последней успешной
  /// сборки (`template_degraded`): Home показывает их коротким снеком
  /// «Template: N warnings» с переходом в шторку кодов. Сохранение они не
  /// блокируют. Stamp растёт на каждую сборку с непустым списком — один
  /// показ на сборку.
  /// §565 / задача 570 — выбор члена ручной группы записан в состояние при
  /// живом туннеле, а конфиг на диске не пересобран (ядро уже переключено
  /// вживую). Старт VPN обязан пересобрать конфиг, иначе следующий запуск
  /// взял бы прежний `default`. Сбрасывается любой сборкой.
  bool _groupDefaultsPending = false;
  bool get groupDefaultsPending => _groupDefaultsPending;

  List<TemplateWarning> _templateWarnings = const [];
  List<TemplateWarning> get templateWarnings => _templateWarnings;
  int _templateWarningsStamp = 0;
  int get templateWarningsStamp => _templateWarningsStamp;

  UiMsg? _progressMessage;
  UiMsg? get progressMessage => _progressMessage;

  String? _lastGeneratedConfig;
  String? get lastGeneratedConfig => _lastGeneratedConfig;


  Future<void> init() async {
    try {
      await _initBody();
    } catch (_) {
      // §101 review: если init упал ДО запуска rehydrate, completer не
      // должен зависнуть навечно для сторонних awaiter'ов rehydrationDone
      // (restore-flow вызывает init() повторно; тесты).
      if (!_rehydrated.isCompleted) _rehydrated.complete();
      rethrow;
    }
  }

  Future<void> _initBody() async {
    final lists = await SettingsStorage.getServerLists();
    // Бюджет узлов — значение для долей разбора; смена бюджета перерезает
    // подписки из кэша.
    await SettingsStorage.getNodeBudget();
    SettingsStorage.nodeBudget.removeListener(_onNodeBudgetChanged);
    SettingsStorage.nodeBudget.addListener(_onNodeBudgetChanged);
    _entries = lists.map((l) => SubscriptionEntry(list: l)).toList();
    // §076: bootstrap mtime compare — restore in-memory configDirty после
    // possible kill mid-session. Если settings новее чем saved config →
    // есть pending changes, нужен rebuild. Триггерится в home_screen
    // bootstrap path или при первом возврате на home.
    // §447 — флаг, поднятый в этом процессе (загрузка слота Workspaces,
    // restore), mtime-сравнение не опускает: он живёт статикой в
    // SettingsStorage и переживает пересоздание HomeScreen, а mtime к этому
    // моменту уже мог выровнять любой `_save()`.
    if (configDirty) {
      AppLog.I.info('init: configDirty=true kept from this process');
    } else {
      configDirty = await ConfigDirtyCheck.isDirty();
      if (configDirty) {
        AppLog.I.info('init: configDirty=true via mtime compare');
      }
    }
    // Если app был убит во время fetch'а, status=inProgress остаётся
    // на диске и залочит подписку навсегда (guard в _fetchEntryByRef).
    // Sweep: inProgress → failed. lastUpdateAttempt сохраняем — min-retry
    // 15 мин продолжит работать.
    var swept = false;
    for (var i = 0; i < _entries.length; i++) {
      final l = _entries[i].list;
      if (l is SubscriptionServers &&
          l.lastUpdateStatus == UpdateStatus.inProgress) {
        _entries[i]._replaceList(
            l.copyWith(lastUpdateStatus: UpdateStatus.failed));
        swept = true;
      }
    }
    // §331 (ревью) — keepDirtyFlag: sweep inProgress→failed — метаданные.
    // Иначе после крэша во время фетча каждый старт app начинался бы с синей
    // плашки. `configDirty` на init и так восстановлен mtime-сравнением выше —
    // sweep не должен его перебивать.
    if (swept) await _persist(keepDirtyFlag: true);
    notifyListeners();
    // Восстанавливаем узлы из кэша тел HTTP-подписок — офлайн доступ.
    // Без этого после перезапуска app узлы пропадали, пока пользователь
    // вручную не нажимал refresh.
    unawaited(_rehydrateFromCache());
  }

  Future<void> _rehydrateFromCache() async {
    // Задача 772 — строка времени старта: регидрация целиком, чтение тел и
    // разбор (сумма по подпискам).
    final readBefore = _hydrateReadUs, parseBefore = _hydrateParseUs;
    var hydrated = 0;
    try {
      // §101 — обход по снапшоту ссылок (паттерн _fetchEntryByRef): между
      // await'ами юзер может перетащить (§098 moveEntry) или удалить entry,
      // запись по индексу затёрла бы list ЧУЖОЙ entry.
      final entries = List<SubscriptionEntry>.of(_entries);
      for (final entry in entries) {
        final list = entry.list;
        if (list is! SubscriptionServers) continue;
        // §652 — на старте только включённые: узлы выключенной в конфиг не
        // попадают, а разбор большого тела подвешивал UI. Выключенная
        // догружается по требованию — [ensureHydrated].
        if (!list.enabled) continue;
        hydrated++;
        await ensureHydrated(entry);
        // §515 — регидрация стартует `unawaited` из `_initBody`: контроллер
        // прежнего слота может дожить до неё уже после переключения.
        if (stale) return;
        // §652 — плитки оживают по мере готовности, а не разом в конце.
        notifyListeners();
      }
    } finally {
      if (!_rehydrated.isCompleted) _rehydrated.complete();
      final nodes = _entries.fold<int>(0, (n, e) => n + e.list.nodes.length);
      StartupTiming.I.mark('rehydrated',
          note: '$hydrated subscriptions, $nodes nodes; '
              'read ${(_hydrateReadUs - readBefore) ~/ 1000} ms, '
              'parse ${(_hydrateParseUs - parseBefore) ~/ 1000} ms');
    }
  }

  /// Задача 772 — суммарное время чтения тел кэша и разбора в регидрации.
  int _hydrateReadUs = 0;
  int _hydrateParseUs = 0;

  /// §652 — тест-шов: подмена воркера разбора кэша (счёт вызовов, отказ).
  @visibleForTesting
  Future<CacheParseResult> Function(
      CacheParseInput input, ParseEnvSnapshot env)? cacheParseWorkerForTesting;

  /// §652 — восстанавливает узлы подписки из кэша тела, если их ещё нет.
  ///
  /// Идемпотентен: узлы есть — выход сразу; конкурентные вызовы на одну
  /// запись делят одну `Future`; повторный вызов для того же URL после
  /// неудачи (тела нет, 0 узлов) кэш не перечитывает. Не бросает.
  /// `configDirty` не поднимает: регидрация состав конфига не меняет.
  ///
  /// Точки вызова: старт (только включённые), включение ([toggleAt]), начало
  /// [generateConfig] (включённые без узлов — в том числе включённые через
  /// Debug API), сетевое обновление до чтения прежних узлов, открытие экрана
  /// подписки.
  Future<void> ensureHydrated(SubscriptionEntry entry) {
    if (stale) return Future<void>.value();
    final list = entry.list;
    if (list is! SubscriptionServers || list.nodes.isNotEmpty) {
      return Future<void>.value();
    }
    final pending = entry._hydration;
    if (pending != null && entry._hydrationUrl == list.url) return pending;
    entry._hydrationUrl = list.url;
    return entry._hydration = _hydrateEntry(entry, list);
  }

  Future<void> _hydrateEntry(
      SubscriptionEntry entry, SubscriptionServers list) async {
    final shortUrl = maskSubscriptionUrl(list.url);
    final clock = Stopwatch()..start();
    try {
      final body = await HttpCache.loadBody(list.url);
      _hydrateReadUs += clock.elapsedMicroseconds;
      if (stale) return;
      if (body == null || body.isEmpty) {
        // §615 — раньше пропуск молчал: вкладка Nodes писала «No nodes
        // found» при живом `last_node_count`.
        if (list.lastNodeCount > 0 || list.lastUpdated != null) {
          final path = await HttpCache.bodyPath(list.url);
          if (stale) return;
          AppLog.I.warning(
              'Re-hydrate: no cached body for "${list.name}" '
              '($shortUrl), expected $path — '
              'nodes not loaded until the next update');
        }
        entry._markBodyCacheMissing();
        return;
      }
      // Бюджет узлов — доля подписки и узлы со ссылками режутся в воркере.
      final budget = await _nodeBudgetInputFor(list);
      if (stale) return;
      final parseStartUs = clock.elapsedMicroseconds;
      var parsed = await _parseCachedBody(CacheParseInput(
        body: body,
        rules: list.activeImportRules,
        disabledHashes: list.disabledHashes,
        nodeWarnings: list.nodeWarnings,
        quota: budget.quota,
        protected: budget.protected,
      ), shortUrl);
      _hydrateParseUs += clock.elapsedMicroseconds - parseStartUs;
      if (stale) return;
      // Бюджет узлов — пусто после обрезки (доля 0) — не пустой разбор.
      if (parsed.totalNodeCount == 0) {
        // §101 — раньше скипали молча; UI-счётчик при этом показывает
        // stale lastNodeCount. Логируем с подсказкой, что в кеше.
        final hint = parsed.emptyHint;
        AppLog.I.warning(
            'Re-hydrate: cached body parsed to 0 nodes for '
            '$shortUrl${hint != null ? ' — $hint' : ''}');
        return;
      }
      // §101 — guard после await'ов (и после воркера, §652): entry могли
      // удалить; list мог подменить конкурентный fetch или UI-сеттер
      // (rename/enabled — они сохраняют nodes как есть). Применяем кеш только
      // если у ТЕКУЩЕГО list по-прежнему нет нод, и копируем на него (не на
      // устаревший снимок) — правки юзера не теряются.
      if (!_entries.contains(entry)) return;
      final cur = entry.list;
      if (cur is! SubscriptionServers ||
          cur.url != list.url ||
          cur.nodes.isNotEmpty) {
        return;
      }
      // §652 — входы разбора (отметки, вердикты, правила) сменились, пока
      // воркер работал: разбор повторяется на main по текущим.
      if (!identical(cur.disabledHashes, list.disabledHashes) ||
          !identical(cur.nodeWarnings, list.nodeWarnings) ||
          !identical(cur.importRules, list.importRules) ||
          cur.importRulesEnabled != list.importRulesEnabled) {
        parsed = parseCachedBody(CacheParseInput(
          body: body,
          rules: cur.activeImportRules,
          disabledHashes: cur.disabledHashes,
          nodeWarnings: cur.nodeWarnings,
          quota: budget.quota,
          protected: budget.protected,
        ));
        if (parsed.totalNodeCount == 0) return;
      }
      final nodes = parsed.nodes;
      final migrated = parsed.migrated;
      // У записи прежней версии всё, что лежит в кэше, — имеющиеся узлы.
      final admitted = admitNetworkNodes(
        nodes: nodes,
        previous: nodes,
        disabled: migrated ?? cur.disabledHashes,
        known: cur.networkNodes,
        now: DateTime.now(),
      );
      final next = cur.copyWith(
        nodes: nodes,
        lastNodeCount: nodes.length,
        totalNodeCount: parsed.totalNodeCount,
        disabledHashes: admitted.disabled,
        networkNodes: admitted.known,
        dropped: parsed.dropped,
      );
      entry._replaceList(next);
      entry._budgetQuota = budget.quota;
      // §400 — результат миграции обязан лечь на диск: иначе legacy-ключи
      // прогоняются заново на каждом старте. Метаданные — флаг пересборки
      // не поднимаем (регидрация состав конфига не меняет).
      // Так же и отметки узлов, входящих в чужую сеть.
      if (migrated != null || !identical(admitted.known, cur.networkNodes)) {
        await _persist(keepDirtyFlag: true);
      }
      final detours = nodes.where((n) => n.chained != null).length;
      entry.nodeCount = nodes.length;
      entry.status =
          SubStatusNodes(nodes.length, detours: detours, cached: true);
      AppLog.I.info('Re-hydrated ${nodes.length} nodes from cache: $shortUrl');
      // Бюджет узлов — полный размер мог смениться (тело, import-правила):
      // доли остальных подписок пересчитываются.
      if (parsed.totalNodeCount != list.nodeCountBeforeCut) {
        _scheduleNodeBudgetRebalance();
      }
    } catch (e) {
      AppLog.I.warning(
          'Re-hydrate failed for $shortUrl: ${humanizeError(e).renderEn()}');
    }
  }

  /// §652 — разбор кэша в отдельном isolate; отказ воркера (исключение,
  /// ошибка инициализации синглтонов) → тот же разбор на main с warning.
  /// Записи журнала, сделанные разбором в воркере, воспроизводятся здесь.
  Future<CacheParseResult> _parseCachedBody(
      CacheParseInput input, String shortUrl) async {
    final worker = cacheParseWorkerForTesting ?? parseCachedBodyInIsolate;
    try {
      final result = await worker(input, ParseEnvSnapshot.capture());
      replayCapturedLogs(result.logs);
      return result;
    } catch (e) {
      AppLog.I.warning('Re-hydrate: worker failed for $shortUrl '
          '(${humanizeError(e).renderEn()}) — parsing on main');
      return parseCachedBody(input);
    }
  }

  /// §652 C — тест-шов: подмена воркера разбора ответа источника подписки.
  @visibleForTesting
  Future<FetchParseResult> Function(
      FetchParseInput input, ParseEnvSnapshot env)? fetchParseWorkerForTesting;

  /// §652 C — разбор тела подписки (ответ сети, снапшот файловой, тело
  /// нового файла) в отдельном isolate; отказ воркера → тот же разбор на
  /// main с warning. Записи журнала воркера воспроизводятся здесь.
  ///
  /// [timing] — строка времени обновления (задача 772): вызов воркера,
  /// возврат и воспроизведение журнала по часам процесса.
  Future<FetchParseResult> _parseFetchedBody(
      FetchParseInput input, String shortUrl,
      {RefreshTiming? timing}) async {
    final worker = fetchParseWorkerForTesting ?? parseFetchedInIsolate;
    final calledAtUs = DateTime.now().microsecondsSinceEpoch;
    try {
      final result = await worker(input, ParseEnvSnapshot.capture());
      final returnedAtUs = DateTime.now().microsecondsSinceEpoch;
      replayCapturedLogs(result.logs);
      timing?.noteWorker(result.timing,
          calledAtUs: calledAtUs,
          returnedAtUs: returnedAtUs,
          replayUs: DateTime.now().microsecondsSinceEpoch - returnedAtUs);
      return result;
    } catch (e) {
      AppLog.I.warning('Parse: worker failed for $shortUrl '
          '(${humanizeError(e).renderEn()}) — parsing on main');
      timing?.noteMainFallback();
      return parseFetchedWithRules(input);
    }
  }

  /// §074 — add a fully-constructed UserServer (used by Add server wizard
  /// для SOCKS5 form тab). Не парсит — caller уже построил `UserServer` с
  /// нодами. Persist + lastError-aware (паттерн как `addFromInput`).
  /// URI/JSON tabs идут через [addFromInput] напрямую — тут только
  /// structured form path.
  Future<void> addUserServer(UserServer us) async {
    _usageOrigin(UsageFirstServer.other);
    _busy = true;
    _lastError = null;
    notifyListeners();
    try {
      // Имя узла — ровно то, что в поле формы: значок по умолчанию форма
      // ставит в само поле, человек видит его и может стереть.
      final before = _lists();
      _entries.add(SubscriptionEntry(list: us, nodeCount: us.nodes.length));
      await _persistAdded(before);
      AppLog.I.info(
          'addUserServer: ${us.id} ${us.name} (${us.nodes.length} node)');
    } catch (e) {
      _lastError = humanizeError(e);
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// §025 — «Get WARP». Регистрирует устройство в Cloudflare (приватный ключ
  /// генерится на телефоне) и добавляет готовый WireGuard-узел как UserServer.
  ///
  /// Идемпотентность: при `reuse=true` (default) переиспользует закешированный
  /// аккаунт вместо новой регистрации. Перед добавлением убирает прежний
  /// WARP-узел (по тегу WARP/WARP+), чтобы не плодить дубли. `forceNew=true` —
  /// чистит кеш и регистрирует заново.
  ///
  /// Возвращает зарегистрированный [WarpAccount] (для UI-статуса) или бросает —
  /// caller показывает [lastError].
  Future<WarpAccount?> addWarp({
    String? licenseKey,
    // §386 (01.11) — null = юзер endpoint не выбирал. Любое значение, включая
    // дефолтный `engage…:2408`, — выбор юзера и едет в узел как есть.
    String? endpoint,
    bool reuse = true,
    bool forceNew = false,
    bool obfuscate = false,
    QuicParams quicParams = const QuicParams(),
    // §304 — persistent keepalive (секунды) для узла: держит NAT/сессию живыми
    // при простое. null → не писать keepalive (как раньше). Ручная регистрация
    // подставляет 25 из Advanced; генератор §284 сюда не ходит.
    int? persistentKeepalive,
    WarpClient? client,
  }) async {
    _usageOrigin(UsageFirstServer.warp);
    _busy = true;
    _lastError = null;
    notifyListeners();
    final warp = client ?? WarpClient();
    try {
      WarpAccount? account =
          (reuse && !forceNew) ? await SettingsStorage.getWarpAccount() : null;

      // Если есть кеш, но юзер ввёл новый license (аккаунт ещё free или
      // привязан к другому) — регистрируем заново, чтобы привязать (PATCH к
      // чужой сессии хрупок).
      final wantsLicense = licenseKey != null && licenseKey.trim().isNotEmpty;
      if (account != null &&
          wantsLicense &&
          (!account.warpPlus || account.license != licenseKey.trim())) {
        account = null;
      }

      // §143 — резолвим masquerade-домен (пустой id → рандом из пула) и
      // рандомный endpoint (только при обфускации + невыбранном endpoint).
      final picker = await WarpEndpointPicker.load();
      final resolvedParams = (quicParams.sni.trim().isEmpty &&
              picker.randomSni().isNotEmpty)
          ? quicParams.copyWith(sni: picker.randomSni())
          : quicParams;
      // §138 — endpoint, который реально должен попасть в узел. Юзер выбрал
      // (любой, включая дефолт — §386) → он; не выбрал + обфускация →
      // рандомный §136; иначе дефолт (у свежей регистрации — host из ответа).
      final userPicked = endpoint != null;
      // §305 — v6-endpoint только если у сети устройства есть IPv6 (иначе
      // мёртв); галка Enable IPv6 — об адресе туннеля, не о сети.
      final allowV6 = await DeviceIpv6.available();
      final String resolvedEndpoint = endpoint ??
          (obfuscate
              ? (picker.randomEndpoint(allowV6: allowV6) ??
                  WarpAccount.defaultEndpoint)
              : WarpAccount.defaultEndpoint);

      account ??= await warp.register(
        licenseKey: licenseKey,
        endpoint: (userPicked || obfuscate) ? resolvedEndpoint : null,
        nowIso8601: DateTime.now().toUtc().toIso8601String(),
        obfuscate: obfuscate,
        quicParams: resolvedParams,
        // register сам не рандомит — endpoint уже резолвлен здесь (§138).
        randomEndpoint: null,
      );

      // §138 — ПРИМЕНЯЕМ резолвнутый endpoint к аккаунту независимо от того,
      // свежий он или из кеша. Корень бага: при закешированном аккаунте
      // register() минуется (account ??=), и выбранный в Advanced endpoint
      // игнорировался → в узел шёл старый endpoint из кеша.
      if (resolvedEndpoint != account.endpoint &&
          (userPicked || obfuscate)) {
        account = account.copyWith(endpoint: resolvedEndpoint);
      }

      // §126 — обфускация чисто клиентская (не требует ре-регистрации в
      // Cloudflare). Если переиспользуем кеш, но галка/параметры сменились —
      // (пере)генерируем awg поверх существующего аккаунта; off → снимаем.
      account = _syncWarpObfuscation(account, obfuscate, resolvedParams);

      await _persistAccount(() => SettingsStorage.setWarpAccount(account));

      // §137 — НЕ удаляем прежние WARP-узлы: каждый Get WARP добавляет новый,
      // юзер сам решает нужны ли дубли (разные endpoint/SNI/обфускация). Тег с
      // коллизия-суффиксом (` 2`/` 3`), эмодзи внутри тега (☁️ plain / ⛈️ AWG).
      final tag = await _uniqueWarpTag(
          WarpAccount.nodeTag(warpPlus: account.warpPlus, hasAwg: account.awg != null));

      // §142 — reserved (client_id) в узел не пишется никогда (ни plain, ни
      // AWG): DPI режет WARP по client_id (диагностика 2026-11-24).

      // §126 — обфусцированный узел добавляем через `.conf` (i1 ~1700b удобнее
      // провести INI-путём); plain WARP — короткий URI как раньше.
      if (account.awg != null) {
        await _addWarpObfuscated(account, tag,
            persistentKeepalive: persistentKeepalive);
      } else {
        await _addWarpPlain(account, tag,
            persistentKeepalive: persistentKeepalive);
      }
      if (_lastError != null) return null;
      return account;
    } on StaleSceneOwnerError {
      _warnAccountDropped('WARP');
      return null;
    } catch (e) {
      _lastError = humanizeError(e);
      AppLog.I.error('addWarp failed: ${_lastError?.renderEn()}');
      return null;
    } finally {
      if (client == null) warp.close();
      _busy = false;
      notifyListeners();
    }
  }

  /// §130 — регистрирует MASQUE-WARP и добавляет узел. Отдельный путь от
  /// [addWarp] (ECDSA-крипта, двухшаговый enroll, Outbound вместо Endpoint).
  /// [vhttp] — версия HTTP `h3` (дефолт) или `h2`; §393: свойство узла, не
  /// аккаунта, поэтому в кеш не пишется. Кеш переиспользуется как в §025.
  Future<MasqueAccount?> addMasque({
    String vhttp = 'h3',
    String? sni,
    String? idleTimeout,
    String? keepAlive,
    // §305 — ручной override endpoint. null → endpoint из регистрации. Пишется
    // только в узел, НЕ в кеш аккаунта (кеш держит канонический server реги).
    String? server,
    int? port,
    bool reuse = true,
    bool forceNew = false,
    WarpClient? client,
  }) async {
    _usageOrigin(UsageFirstServer.warp);
    _busy = true;
    _lastError = null;
    notifyListeners();
    final warp = client ?? WarpClient();
    try {
      MasqueAccount? account = (reuse && !forceNew)
          ? await SettingsStorage.getMasqueAccount()
          : null;

      account ??= await warp.registerMasque(
        nowIso8601: DateTime.now().toUtc().toIso8601String(),
        sni: sni,
        idleTimeout: idleTimeout,
        keepAlive: keepAlive,
      );

      // SNI/тюнинг — клиентские, применяем к кешу без ре-регистрации.
      // Версия HTTP сюда не идёт (§393): она уходит прямо в URI узла.
      account = account.copyWith(
        sni: sni,
        idleTimeout: idleTimeout,
        keepAlive: keepAlive,
      );

      // Имя не задано — пишется подобранное по стране: пустое ядро заменило бы
      // своим.
      if (account.sni.trim().isEmpty) {
        final p = await WarpEndpointPicker.load();
        account = account.copyWith(sni: p.recommendedMasqueSni);
      }

      await _persistAccount(() => SettingsStorage.setMasqueAccount(account));

      // §305 — override endpoint применяем ТОЛЬКО к узлу (после setMasqueAccount,
      // чтобы кеш держал server реги). Срабатывает если задан server ИЛИ port
      // (порт-only override не теряется). Пустое поле → значение из реги.
      // copyWith не несёт server/port → полный конструктор (как _masqueUri).
      final hasServerOverride = server != null && server.trim().isNotEmpty;
      final hasPortOverride = port != null && port > 0;
      if (hasServerOverride || hasPortOverride) {
        account = MasqueAccount(
          privKeyDer: account.privKeyDer,
          serverPubDer: account.serverPubDer,
          clientV4: account.clientV4,
          clientV6: account.clientV6,
          server: hasServerOverride ? server.trim() : account.server,
          port: hasPortOverride ? port : account.port,
          deviceId: account.deviceId,
          token: account.token,
          createdAt: account.createdAt,
          sni: account.sni,
          idleTimeout: account.idleTimeout,
          keepAlive: account.keepAlive,
        );
      }

      final tag = await _uniqueWarpTag(MasqueAccount.nodeTag());
      await _addMasqueNode(account, tag, vhttp: vhttp);
      if (_lastError != null) return null;
      return account;
    } on StaleSceneOwnerError {
      _warnAccountDropped('MASQUE');
      return null;
    } catch (e) {
      _lastError = humanizeError(e);
      AppLog.I.error('addMasque failed: ${_lastError?.renderEn()}');
      return null;
    } finally {
      if (client == null) warp.close();
      _busy = false;
      notifyListeners();
    }
  }

  /// §130 — MASQUE-узел через `masque://` URI (аналог [_addWarpPlain]).
  Future<void> _addMasqueNode(MasqueAccount account, String tag,
      {String vhttp = 'h3'}) async {
    final spec =
        parseLinkViaPipeline(account.toMasqueUri(vhttp: vhttp)) as MasqueSpec?;
    if (spec == null) {
      _lastError = const ErrMsg(ErrKey.invalidMasqueConfig);
      return;
    }
    final tagged = MasqueSpec(
      id: spec.id,
      tag: tag,
      label: tag,
      server: spec.server,
      port: spec.port,
      rawSource: spec.rawSource,
      privateKeyDer: spec.privateKeyDer,
      publicKeyDer: spec.publicKeyDer,
      localAddresses: spec.localAddresses,
      profile: spec.profile,
      vhttp: spec.vhttp,
      sni: spec.sni,
      disableSni: spec.disableSni,
      mtu: spec.mtu,
      idleTimeout: spec.idleTimeout,
      keepAlive: spec.keepAlive,
      tlsExtra: spec.tlsExtra,
      warnings: spec.warnings,
    )..bodyDelta = spec.bodyDelta; // §560/§570 — поля тела вне модели
    _entries.add(SubscriptionEntry(
      list: UserServer(
        id: newUuidV4(),
        name: '',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        origin: UserSource.paste,
        rawBody: tagged.toUri(),
        nodes: [tagged],
      ),
      nodeCount: 1,
    ));
    await _persist();
  }

  /// §126 — приводит obfuscation у [account] к запрошенному состоянию.
  /// Обфускация клиентская → меняем `awg` без ре-регистрации в Cloudflare.
  /// `obfuscate` off → снимаем awg (если был); on → ставим, если его нет
  /// (свежий register уже проставил — тогда no-op; кешированный аккаунт без
  /// awg или с awg — перегенерируем, чтобы применить актуальный шаблон).
  WarpAccount _syncWarpObfuscation(
      WarpAccount account, bool obfuscate, QuicParams quicParams) {
    if (!obfuscate) {
      return account.awg == null ? account : account.copyWith(clearAwg: true);
    }
    return account.copyWith(awg: WarpClient.buildAmneziaAwg(quicParams));
  }

  /// §137 — базовый [base]-тег + суффикс ` 2`/` 3`/… если уже занят любым
  /// своим сервером или корневым именем. Эмодзи уже в [base] (☁️/⛈️).
  Future<String> _uniqueWarpTag(String base) async {
    final existing = (await _serverNames()).all;
    if (!existing.contains(base)) return base;
    for (var i = 2;; i++) {
      final candidate = '$base $i';
      if (!existing.contains(candidate)) return candidate;
    }
  }

  /// §126/§137/§142 — обфусцированный WARP-узел через `.conf`/[parseWireguardIni]
  /// (несёт AWG; без reserved). [tag] (с эмодзи ⛈️ +
  /// коллизия-суффикс) ставится принудительно (INI-путь иначе дал бы `WireGuard`).
  Future<void> _addWarpObfuscated(WarpAccount account, String tag,
      {int? persistentKeepalive}) async {
    final spec = parseWireguardIni(
        account.toWireguardConf(persistentKeepalive: persistentKeepalive));
    if (spec == null) {
      _lastError = const ErrMsg(ErrKey.invalidWarpConfigObfuscated);
      return;
    }
    final tagged = WireguardSpec(
      id: spec.id,
      tag: tag,
      label: tag,
      server: spec.server,
      port: spec.port,
      rawSource: spec.rawSource,
      privateKey: spec.privateKey,
      localAddresses: spec.localAddresses,
      peers: spec.peers,
      mtu: spec.mtu,
      awg: spec.awg,
      warnings: spec.warnings,
    )..bodyDelta = spec.bodyDelta; // §560/§570 — поля тела вне модели
    // rawBody = toUri() (с тегом во фрагменте) → тег переживает reload/re-parse.
    _entries.add(SubscriptionEntry(
      list: UserServer(
        id: newUuidV4(),
        name: '',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        origin: UserSource.paste,
        rawBody: tagged.toUri(),
        nodes: [tagged],
      ),
      nodeCount: 1,
    ));
    await _persist();
  }

  /// §137/§142 — plain WARP-узел (без AWG) через короткий URI с [tag],
  /// без reserved.
  Future<void> _addWarpPlain(WarpAccount account, String tag,
      {int? persistentKeepalive}) async {
    final spec = parseLinkViaPipeline(
            account.toWireguardUri(persistentKeepalive: persistentKeepalive))
        as WireguardSpec?;
    if (spec == null) {
      _lastError = const ErrMsg(ErrKey.invalidWarpConfig);
      return;
    }
    final tagged = WireguardSpec(
      id: spec.id,
      tag: tag,
      label: tag,
      server: spec.server,
      port: spec.port,
      rawSource: spec.rawSource,
      privateKey: spec.privateKey,
      localAddresses: spec.localAddresses,
      peers: spec.peers,
      mtu: spec.mtu,
      awg: spec.awg,
      warnings: spec.warnings,
    )..bodyDelta = spec.bodyDelta; // §560/§570 — поля тела вне модели
    _entries.add(SubscriptionEntry(
      list: UserServer(
        id: newUuidV4(),
        name: '',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        origin: UserSource.paste,
        rawBody: tagged.toUri(),
        nodes: [tagged],
      ),
      nodeCount: 1,
    ));
    await _persist();
  }

  /// §090 G2b — авто-эмодзи при создании UserServer: если имя первой ноды
  /// придумало приложение (своего имени у текста нет) и эмодзи в нём нет,
  /// кладём дефолтный (по протоколу/серверу) в name-часть rawBody
  /// и ре-деривим nodes из него (UserServer персистит только rawBody). На
  /// ошибку парса / отсутствие изменений — возвращаем исходный.
  ///
  /// [generatedName] — вызывающий уже знает, что имя придумал разбор, хотя
  /// в `rawBody` оно записано (узел Tailscale, выделенный из вставки).
  UserServer _autoEmoji(UserServer us, {bool generatedName = false}) {
    if (us.nodes.isEmpty || us.rawBody.isEmpty) return us;
    if (keepsTagAsWritten(us.nodes.first)) return us; // §762 — impair
    // `vpn://`: эмодзи — имя первого узла (`tag` записи), ссылка не меняется:
    // фрагмент переименовал бы и прочие контейнеры профиля.
    if (us.rawBody.startsWith('vpn://')) {
      final first = us.nodes.first;
      if (!hasEmoji(first.tag)) {
        first.applyRecordName('${defaultEmojiFor(first)} ${first.tag}');
      }
      return us;
    }
    final newRaw = _isJsonDocument(us.rawBody, us.dialect)
        ? _documentWithDefaultEmoji(us.rawBody, us.dialect, us.nodes.first)
        : _isLinkList(us.rawBody) && isDirectLink(us.rawBody.trim())
            // Список ссылок — значок получает каждый узел без своего, как у
            // одиночной ссылки (по первому `#` текста его получал только
            // первый узел).
            ? [
                for (final l in us.rawBody.split('\n')) _linkWithDefaultEmoji(l)
              ].join('\n')
            : generatedName && !hasEmoji(us.nodes.first.tag)
                ? prependEmojiToRawBody(
                    us.rawBody, defaultEmojiFor(us.nodes.first))
                : withDefaultEmoji(us.rawBody, us.nodes.first);
    if (newRaw == us.rawBody) return us;
    try {
      final newNodes = parseAll(decode(newRaw), own: true);
      return newNodes.isEmpty ? us : us.copyWith(rawBody: newRaw, nodes: newNodes);
    } catch (_) {
      return us;
    }
  }

  /// Все значения `tag` в JSON-тексте (на любой глубине); не JSON — пусто.
  static Set<String> _writtenTags(String text) {
    final out = <String>{};
    void walk(Object? v) {
      if (v is Map) {
        final t = v['tag'];
        if (t is String) out.add(t);
        v.values.forEach(walk);
      } else if (v is List) {
        v.forEach(walk);
      }
    }
    try {
      walk(jsonDecode(jsonSourceText(text)));
    } catch (_) {}
    return out;
  }

  /// Строка списка ссылок со значком по умолчанию для её узла; не ссылка или
  /// не разобралась — как есть.
  static String _linkWithDefaultEmoji(String line) {
    final t = line.trim();
    if (!isDirectLink(t)) return line;
    final node = parseUri(t);
    return node == null ? line : withDefaultEmoji(t, node);
  }

  /// §722 — источник — документ JSON-диалекта (узловые массивы в корне).
  static bool _isJsonDocument(String raw, SourceDialect dialect) {
    if (!dialect.isJson) return false;
    try {
      final v = jsonDecode(jsonSourceText(raw));
      return v is Map &&
          nodeArrayKeysOf(dialect).any((k) => v[k] is List) &&
          v[dialect == SourceDialect.singbox ? 'type' : 'protocol'] == null;
    } catch (_) {
      return false;
    }
  }

  /// §722 — дефолтный эмодзи владельцу документа: тег ставится узлу (ссылки
  /// на него в документе переписываются), а не в корень документа.
  static String _documentWithDefaultEmoji(
      String raw, SourceDialect dialect, NodeSpec owner) {
    if (hasEmoji(owner.tag)) return raw;
    // §741 — документ с комментариями пересобирается без них (известное
    // ограничение: переименование узла документа текст не правит).
    final doc = (jsonDecode(jsonSourceText(raw)) as Map).cast<String, dynamic>();
    // Тег, записанный в документе, — явное имя: остаётся как есть. Значок
    // только имени, которое придумал разбор (`vless-host-443`).
    final written = [
      for (final k in nodeArrayKeysOf(dialect))
        if (doc[k] is List)
          for (final n in doc[k] as List)
            if (n is Map && n['tag'] is String) n['tag'] as String,
    ];
    if (written.contains(owner.tag)) return raw;
    final emoji = defaultEmojiFor(owner);
    final renamed = renameNodeInDocument(
        doc, dialect, owner.tag.isEmpty ? emoji : '$emoji ${owner.tag}',
        oldTag: owner.tag);
    return renamed ? const JsonEncoder.withIndent('  ').convert(doc) : raw;
  }

  /// §500 — отказ одиночного ввода: базовая фраза + причины в шторке.
  void _setParseInputReject(
    ErrKey key,
    String input, {
    RegistryWarning? verdict,
    List<NodeWarning>? dropped,
    bool refusalText = false,
  }) {
    final all = <NodeWarning>[
      ?verdict,
      ...?dropped,
    ];
    final sorted = maskSecretDropWarnings(sortedDropWarnings(all));
    if (sorted.isEmpty) {
      _lastError = ErrMsg(key);
      return;
    }
    _lastError = ParseInputRejectedMsg(
      key,
      dropped: sorted,
      sourceLabel: inputSourceLabel(input),
      refusalText: refusalText,
    );
  }

  /// §243 — [nameHint] (имя файла без расширения при импорте из файла)
  /// становится tag'ом узла для WG/AWG INI-ветки (фрагмент синтетического
  /// URI, живёт в rawBody ⇒ переживает рестарт). Ветка `vpn://` hint
  /// сознательно НЕ получает: её rawBody = оригинальная ссылка, имя
  /// потерялось бы при ре-парсе после рестарта.
  /// [origin] — откуда приехала строка. Дефолт `paste` сохраняет поведение
  /// всех существующих вызовов; §375 (QR-сканер) передаёт `UserSource.qr`.
  /// [subscriptionName] — название подписки из ссылки `lxbox://sub/` (задача
  /// 819); пусто — имя даст ответ сервера, как у вставленного адреса.
  Future<void> addFromInput(String input,
      {String? nameHint,
      UserSource origin = UserSource.paste,
      String subscriptionName = ''}) async {
    // Задача 821 — несколько обычных `http(s)://`, и все — прокси: список
    // серверов, как несколько ссылок любой другой схемы.
    final pasted = proxyListOfBareUrls(input) ?? input.trim();
    if (pasted.isEmpty) return;
    _usageOrigin(isSubscriptionUrl(pasted)
        ? UsageFirstServer.subscription
        : origin == UserSource.paste
            ? UsageFirstServer.pastedLink
            : UsageFirstServer.other);
    // Несколько строк, среди них адреса подписок: каждый адрес — своя
    // подписка, как одна вставленная ссылка подписки; остальные строки
    // (ссылки узлов) — одна запись общим разбором списка ссылок. Целиком
    // текст уходил одним адресом подписки (`s1.txt%0Ahttp://…`) → 404.
    final lines = [
      for (final l in pasted.split('\n'))
        if (l.trim().isNotEmpty) l.trim(),
    ];
    // Профиль OpenVPN — один документ: адрес в его строке подпиской не станет.
    if (lines.length > 1 &&
        lines.any(isSubscriptionUrl) &&
        !isOpenVpnProfile(pasted)) {
      for (final l in lines.where(isSubscriptionUrl)) {
        await addFromInput(l, origin: origin);
      }
      final rest = lines.where((l) => !isSubscriptionUrl(l)).join('\n');
      if (rest.isNotEmpty) {
        await addFromInput(rest, nameHint: nameHint, origin: origin);
      }
      return;
    }
    // Контракт 1.1.176 — ссылка-указатель на подписку (узла в ней нет, код
    // отказа несёт адрес в параметре `subscription_url`) заводит подписку по
    // этому адресу вместо отказа.
    final trimmed = subscriptionUrlOfLink(pasted) ?? pasted;

    final before = _lists();
    _busy = true;
    _lastError = null;
    _lastExtrasDropped = false;
    _lastRemovedLinks = const [];
    notifyListeners();
    // Input может быть URL подписки (с токеном), direct-link (vless://user@host),
    // JSON-outbound. Маскируем, если detect'им URL — иначе только kind.
    final inputPreview = isSubscriptionUrl(trimmed)
        ? maskSubscriptionUrl(trimmed)
        : (trimmed.startsWith('{') || trimmed.startsWith('['))
            ? '<JSON outbound>'
            : isOpenVpnProfile(trimmed)
                ? '<OpenVPN profile>'
                : '<proxy link>';
    AppLog.I.info('addFromInput: $inputPreview');

    try {
      if (isSubscriptionUrl(trimmed)) {
        final list = SubscriptionServers(
          id: newUuidV4(),
          name: subscriptionName,
          enabled: true,
          tagPrefix: _autoTagPrefixForName(subscriptionName),
          detourPolicy: DetourPolicy.defaults,
          url: trimmed,
          updateIntervalHours: 0, // §685 — «As subscription»
        );
        _entries.add(SubscriptionEntry(list: list));
        await _persist();
        await _fetchEntry(_entries.length - 1);
      } else if (isWireGuardConfig(trimmed)) {
        final verdict = XrayDropVerdict();
        var spec = parseWireguardIni(trimmed,
            nameHint: nameHint, dropped: verdict);
        if (spec == null) {
          _setParseInputReject(ErrKey.invalidWireguardConfig, trimmed,
              verdict: verdict.reason);
          return;
        }
        // §090 G2b × §456 — в INI тега нет, эмодзи некуда дописать (как в
        // ссылку или JSON), поэтому оно ставится прямо в тег узла. Тег —
        // поле записи, так что эмодзи переживает рестарт: при чтении узел
        // разбирается с ним как с nameHint. Только имени по умолчанию
        // (`WireGuard`): имя файла и имя из комментария под `[Peer]` —
        // явные, остаются как есть.
        final generatedName = (nameHint == null || nameHint.trim().isEmpty) &&
            spec.tag == _kIniDefaultName;
        if (generatedName && !hasEmoji(spec.tag)) {
          final emoji = defaultEmojiFor(spec);
          spec = WireguardSpec(
            id: spec.id,
            tag: '$emoji ${spec.tag}',
            // label — то же имя, что и tag (оба из имени узла); список
            // серверов показывает label, поэтому эмодзи нужно и здесь.
            label: spec.label.isEmpty ? '' : '$emoji ${spec.label}',
            server: spec.server,
            port: spec.port,
            rawSource: spec.rawSource,
            privateKey: spec.privateKey,
            localAddresses: spec.localAddresses,
            peers: spec.peers,
            mtu: spec.mtu,
            awg: spec.awg,
            warnings: spec.warnings,
          )..bodyDelta = spec.bodyDelta; // §560 — поля тела вне модели
        }
        final wgServer = UserServer(
          id: newUuidV4(),
          name: '',
          enabled: true,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
          origin: origin,
          rawBody: spec.rawSource,
          nodes: [spec],
        );
        _entries.add(SubscriptionEntry(
            list: wgServer, nodeCount: wgServer.nodes.length));
        await _persistAdded(before);
      } else if (isOpenVpnProfile(trimmed)) {
        final dropped = <NodeWarning>[];
        final nodes =
            parseAll(decode(trimmed), nameHint: nameHint, dropped: dropped);
        if (nodes.isEmpty) {
          // Фраза отказа — текст кода реестра: он говорит, что сделать с
          // профилем (вшить файлы, взять профиль TUN).
          _setParseInputReject(ErrKey.invalidOpenVpnProfile, trimmed,
              dropped: dropped, refusalText: true);
          return;
        }
        final spec = nodes.first;
        // Имя файла и имя из профиля — явные; значок только имени, которое
        // подставил разбор: адрес сервера.
        if ((nameHint == null || nameHint.trim().isEmpty) &&
            spec.tag == spec.server &&
            !hasEmoji(spec.tag)) {
          spec.applyRecordName('${defaultEmojiFor(spec)} ${spec.tag}');
        }
        final ovpnServer = UserServer(
          id: newUuidV4(),
          name: '',
          enabled: true,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
          origin: origin,
          rawBody: spec.rawSource,
          nodes: [spec],
        );
        _entries.add(SubscriptionEntry(
            list: ovpnServer, nodeCount: ovpnServer.nodes.length));
        await _persistAdded(before);
      } else if (isAmneziaVpnLink(trimmed)) {
        // §110 — Amnezia vpn://: один UserServer на ссылку, нод может быть
        // несколько (по WG/AWG контейнеру). rawBody = оригинальная ссылка,
        // fromJson ре-парсит её тем же decode-путём. Ключ без `#имя` получает
        // имя профиля из самого ключа — в тексте источника, чтобы его
        // видели и перечитывание записи, и все контейнеры.
        final link = withAmneziaProfileName(trimmed);
        final nodes = parseAll(decode(link));
        if (nodes.isEmpty) {
          _lastError = const ErrMsg(ErrKey.noWgInVpnLink);
          return;
        }
        final added = UserServer(
          id: newUuidV4(),
          name: '',
          enabled: true,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
          origin: origin,
          rawBody: link,
          nodes: nodes,
        );
        // Имя после `#`, имя профиля и комментарий-имя под `[Peer]` в
        // конфиге ключа — явные; значок только имени, которое подставили мы:
        // адрес сервера (`hostName`) или `WireGuard`.
        final named = amneziaLinkHasOwnName(trimmed) ||
            (link == trimmed && nodes.first.tag != _kIniDefaultName);
        final vpnServer = named ? added : _autoEmoji(added);
        _entries.add(SubscriptionEntry(
            list: vpnServer, nodeCount: vpnServer.nodes.length));
        await _persistAdded(before);
      } else if (isDirectLink(trimmed) &&
          _isLinkList(trimmed) &&
          decode(trimmed) is UriLines) {
        // Несколько ссылок одной вставкой — общий разбор списка ссылок: одна
        // запись, узел на ссылку, любые схемы. Разбор всего текста как одной
        // ссылки отвергал вторую строку (`tt://` — отказ формы целиком).
        if (await _addUriLines(decode(trimmed) as UriLines, trimmed,
                origin: origin) ==
            _JsonAdd.added) {
          await _persistAdded(before);
        }
      } else if (isDirectLink(trimmed)) {
        final verdict = XrayDropVerdict();
        final spec = parseUri(trimmed, dropped: verdict);
        if (spec == null) {
          _setParseInputReject(ErrKey.couldNotParseDirectLink, trimmed,
              verdict: verdict.reason);
          return;
        }
        final dlServer = _autoEmoji(UserServer(
          id: newUuidV4(),
          name: '',
          enabled: true,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
          origin: origin,
          rawBody: trimmed,
          nodes: [spec],
        ));
        _entries.add(SubscriptionEntry(
            list: dlServer, nodeCount: dlServer.nodes.length));
        await _persistAdded(before);
      } else {
        // §741 — комментарии `//`, `/* */`, `#` остаются в источнике записи
        // как набраны; разбор снимает их сам (`decode` → `jsonSourceText`).
        final links = resolvePastedLinks(trimmed);
        final linked = <_LinkedWarp>[];
        _lastRemovedLinks = links.removed;
        switch (await _addPastedJson(links, linked, origin: origin)) {
          case _JsonAdd.added:
            await _persistAdded(before);
            for (final l in linked) {
              final to = nodeAddressIn(
                  l.helper.list, l.helper.list.nodes[l.node]);
              if (to != null) {
                await setServerHandshakeDetour(_entries.indexOf(l.warp), to);
              }
            }
          case _JsonAdd.empty:
            // Форму опознали, узлов не собралось — ошибку уже выставил
            // `_addJsonNodes`, и она точнее, чем «не распознано».
            break;
          case _JsonAdd.notJson:
            _lastError = const ErrMsg(ErrKey.inputNotRecognized);
        }
      }
    } catch (e) {
      _lastError = humanizeError(e);
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// Вставленный JSON: серверы обычным путём, затем серверы WARP, чей помощник
  /// есть в том же тексте, — их пары уходят в [linked], ссылка ставится после
  /// записи, когда имена окончательные.
  Future<_JsonAdd> _addPastedJson(PastedLinks links, List<_LinkedWarp> linked,
      {required UserSource origin}) async {
    final start = _entries.length;
    var result = _JsonAdd.empty;
    for (final text in links.texts) {
      final r = await _addJsonNodes(text, origin: origin);
      if (result != _JsonAdd.added) result = r;
    }
    final warps = <(SubscriptionEntry, PastedWarp)>[];
    for (final w in links.linked) {
      final at = _entries.length;
      if (await _addJsonNodes(w.text, origin: origin) != _JsonAdd.added) {
        continue;
      }
      result = _JsonAdd.added;
      warps.add((_entries[at], w));
    }
    (SubscriptionEntry, int)? find(String tag) {
      for (final e in _entries.skip(start)) {
        final i = e.list.nodes.indexWhere((n) => n.tag == tag && !n.isGroup);
        if (i >= 0) return (e, i);
      }
      return null;
    }

    for (final (warp, w) in warps) {
      if (find(w.helper) == null && w.helperText != null) {
        await _addJsonNodes(w.helperText!, origin: origin);
      }
      final helper = find(w.helper);
      if (helper == null) {
        // Помощник сам не разобрался: указывать не на кого.
        _lastRemovedLinks = [
          ..._lastRemovedLinks,
          (
            tag: warp.list.nodes.first.tag,
            field: 'handshake_detour',
            target: w.helper
          ),
        ];
        continue;
      }
      linked.add((warp: warp, helper: helper.$1, node: helper.$2));
    }
    if (result == _JsonAdd.added) _lastError = null;
    return result;
  }

  /// §368 — JSON любой из четырёх форм (одиночный outbound, массив
  /// outbound'ов, полный конфиг, массив конфигов) → одна запись.
  ///
  /// Гейт один — `decode` и ветка, которой опознан документ; своей эвристики
  /// («начинается с `{` и содержит `"type"`») здесь больше нет: она была
  /// третьей по счёту и разошлась с превью (§368 §1).
  ///
  /// Одна запись, а не N: раньше массив outbound'ов раскладывался по одной
  /// записи на элемент («v1 behavior parity»). Вставленный файл — один
  /// источник, и обновляться он должен целиком.
  Future<_JsonAdd> _addJsonNodes(String text,
      {UserSource origin = UserSource.paste}) async {
    final decoded = decode(text);
    // §480 Д-4 — список ссылок, завёрнутый в base64 целиком. Декодер такое
    // тело разворачивает и отдаёт `UriLines` (ветка `base64_wrapped`
    // реестра), но сюда приходит только JSON, и вставка отвечала «не
    // распознано» — при том, что ТОТ ЖЕ текст без base64 проходил, а
    // подписка с таким телом по ссылке читается штатно.
    //
    // Гейт — `wrapped`, а не «похоже на base64»: голый список ссылок
    // приезжает тем же `UriLines`, и его разбирают ветки выше (`isDirectLink`
    // для одной ссылки); перехватывать его здесь значило бы заводить
    // второй путь для уже работающего входа.
    if (decoded is UriLines &&
        (decoded.originText != null || !_looksLikeUriList(text))) {
      return _addUriLines(decoded, text, origin: origin);
    }
    if (decoded is! JsonConfig) return _JsonAdd.notJson;
    // §483 — «форма даёт узлы» спрашивается у самой ветки: вид без маппера
    // (Clash, нераспознанный JSON) элементов не имеет по определению.
    // Перечислять виды здесь незачем — список разъезжался бы с реестром
    // молча, а новый вид источника получал бы «не распознано».
    if (decoded.source.mapper == null) return _JsonAdd.notJson;

    final dropped = <NodeWarning>[];
    var nodes = parseAll(decoded, dropped: dropped);
    // §585 — узел незнакомого приложению типа принимается только своей
    // записью: ровно один узел (свой сервер, а не файловая подписка).
    if (nodes.isEmpty) nodes = acceptsOwnUnknownType(decoded) ?? nodes;
    if (nodes.isEmpty) {
      _setParseInputReject(ErrKey.noValidOutboundsInJson, text,
          dropped: dropped);
      return _JsonAdd.empty;
    }

    // §437 — узлы Tailscale из многоузловой вставки выделяются в свои
    // `UserServer`: связка (маршрут в tailnet + DNS-сервер узла) есть только у
    // свободных узлов, а внутри подписки она бы пропала — устройство видно в
    // консоли tailnet, а связи с пирами нет. Остаток уезжает прежним путём
    // ТЕКСТОМ без tailscale-записей: у файловой подписки тело лежит в кэше и
    // перечитывается на старте, и узел вернулся бы дублем.
    if (nodes.length > 1 && nodes.any((n) => n is TailscaleSpec)) {
      final rest = textWithoutTailscale(decoded);
      // Тег, записанный во вставке, — явное имя; без него имя придумал
      // разбор, и узел получает значок по умолчанию.
      final written = _writtenTags(text);
      var added = false;
      for (final n in nodes.whereType<TailscaleSpec>()) {
        final srv = _autoEmoji(generatedName: !written.contains(n.tag), UserServer(
          id: newUuidV4(),
          name: '',
          enabled: true,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
          origin: origin,
          rawBody: n.toUri(),
          nodes: [n],
        ));
        _entries.add(SubscriptionEntry(list: srv, nodeCount: 1));
        added = true;
      }
      if (rest != null) {
        final tail = await _addJsonNodes(rest, origin: origin);
        // Остаток из одних групп — не ошибка вставки: узлы Tailscale уже
        // добавлены, а сообщение «нет пригодных outbound'ов» соврало бы.
        if (tail == _JsonAdd.empty && added) _lastError = null;
      }
      if (added) return _JsonAdd.added;
    }

    // §722 (контракт 1.1.165, §11 п.2) — вход текста: вид и элементы даёт
    // движок одной функцией. Массив — форма ввода: по записи на элемент, у
    // каждой свой вид. Документ — одна запись целиком, обрезанная до
    // узловых массивов; запись выводит из него все свои узлы.
    final c = classifySource(text);
    if (c.wasArray) {
      var added = 0;
      for (final item in c.items) {
        final own = _ownNodesOf(item.text);
        if (own.isEmpty) continue;
        _entries.add(_ownJsonEntry(item, own, origin));
        if (item.extrasDropped) _lastExtrasDropped = true;
        added++;
      }
      if (added == 0) {
        _setParseInputReject(ErrKey.noValidOutboundsInJson, text,
            dropped: dropped);
        return _JsonAdd.empty;
      }
      return _JsonAdd.added;
    }

    final item = c.items.isNotEmpty
        ? c.items.first
        : SourceItem(text, dialectOfDecoded(decoded) ?? SourceDialect.singbox);
    final own = _ownNodesOf(item.text);

    // §368 — документ с группами (`selector`/`urltest`) своей записью не
    // выражается: `UserServer` групп не держит. Такой конфиг приезжает
    // файловой подпиской (`file:<uuid>`, автообновление выключено), как
    // импорт файла с группами.
    if ((own.isEmpty ? nodes : own).any((n) => n.isGroup)) {
      final url = 'file:${newUuidV4()}';
      await HttpCache.save(url, text, const {});
      final list = SubscriptionServers(
        id: newUuidV4(),
        name: '',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        url: url,
        lastUpdated: DateTime.now(),
        lastUpdateStatus: UpdateStatus.ok,
        lastNodeCount: nodes.length,
        updateIntervalHours: -1, // §129 — файловая: авто-обновления нет
        networkNodes: null, // вставка: узлы считаются имеющимися
        dropped: summaryDropped(dropped),
        nodes: nodes,
      );
      _entries.add(SubscriptionEntry(list: list, nodeCount: nodes.length));
      return _JsonAdd.added;
    }

    _entries.add(_ownJsonEntry(item, own.isNotEmpty ? own : nodes, origin));
    if (item.extrasDropped) _lastExtrasDropped = true;
    return _JsonAdd.added;
  }

  /// §722 — узлы своей записи из текста элемента (разбор своего источника:
  /// вход `singbox` у sing-box, §585 — узел незнакомого типа тоже узел).
  static List<NodeSpec> _ownNodesOf(String text) {
    try {
      final decoded = decode(text);
      final own = parseAll(decoded, own: true);
      return own.isNotEmpty ? own : (acceptsOwnUnknownType(decoded) ?? own);
    } catch (_) {
      return const [];
    }
  }

  /// §722 — своя запись из элемента входа: текст и вид из классификации.
  SubscriptionEntry _ownJsonEntry(
      SourceItem item, List<NodeSpec> nodes, UserSource origin) {
    final srv = _autoEmoji(UserServer(
      id: newUuidV4(),
      name: '',
      enabled: true,
      tagPrefix: '',
      detourPolicy: DetourPolicy.defaults,
      origin: origin,
      rawBody: item.text,
      dialect: item.dialect,
      nodes: nodes,
    ));
    return SubscriptionEntry(list: srv, nodeCount: srv.nodes.length);
  }

  /// §480 Д-4 — ввод УЖЕ является списком ссылок, оболочку снимать не с чего.
  ///
  /// Спрашивается исходный текст, а не форма ответа: `UriLines` приходит и от
  /// голого списка, и от завёрнутого в base64, а различать их нужно — голый
  /// список разбирают ветки выше.
  static bool _looksLikeUriList(String text) => text.contains('://');

  /// Больше одной непустой строки — список, а не одна ссылка.
  static bool _isLinkList(String text) =>
      text.split('\n').where((l) => l.trim().isNotEmpty).length > 1;

  /// §480 Д-4 — список ссылок из снятой оболочки → запись.
  ///
  /// Контейнер выбирается тем же порогом, что и у JSON (§368/§129): один
  /// узел — сервер, несколько — файловая подписка. В кэш кладётся ИСХОДНЫЙ
  /// текст (завёрнутый): тело подписки перечитывается на старте тем же
  /// `decode`, и он развернёт оболочку заново.
  Future<_JsonAdd> _addUriLines(UriLines decoded, String text,
      {UserSource origin = UserSource.paste}) async {
    final dropped = <NodeWarning>[];
    final nodes = parseAll(decoded, dropped: dropped);
    if (nodes.isEmpty) {
      // Заголовок про JSON — только JSON-вставке (объект подписки); текст
      // (отчёт-записи, base64-список) получает общий.
      final head = text.trimLeft();
      final isJson = head.startsWith('{') || head.startsWith('[');
      _setParseInputReject(
          isJson
              ? ErrKey.noValidOutboundsInJson
              : ErrKey.noServersFoundInInput,
          text,
          dropped: dropped,
          // Контракт 1.1.214 — документ записей: фраза — текст кода отказа.
          refusalText: decoded.records != null);
      return _JsonAdd.empty;
    }
    // Контракт 1.1.211 (§2.2) — документ записей хранится своими ссылками:
    // строк, которых правило не читает (почта, служебные id), в хранилище
    // нет. Прочие оболочки хранятся как вставлены — тело разворачивается
    // заново тем же `decode`.
    final stored = decoded.originText ?? text;

    // Документ записей хранится списком ссылок — это та же запись, что у
    // вставки нескольких ссылок: свой сервер с узлом на ссылку, имя — узла
    // (а не служебный адрес файловой подписки `file:<uuid>`).
    // Список голых ссылок — тоже свой сервер; файловая подписка остаётся
    // оболочкам, которые разворачиваются заново (base64-список, объект).
    if (nodes.length > 1 &&
        decoded.originText == null &&
        !_looksLikeUriList(text)) {
      final url = 'file:${newUuidV4()}';
      await HttpCache.save(url, stored, const {});
      _entries.add(SubscriptionEntry(
        list: SubscriptionServers(
          id: newUuidV4(),
          name: '',
          enabled: true,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
          url: url,
          lastUpdated: DateTime.now(),
          lastUpdateStatus: UpdateStatus.ok,
          lastNodeCount: nodes.length,
          updateIntervalHours: -1, // §129 — файловая: авто-обновления нет
          networkNodes: null, // вставка: узлы считаются имеющимися
          dropped: summaryDropped(dropped),
          nodes: nodes,
        ),
        nodeCount: nodes.length,
      ));
      return _JsonAdd.added;
    }

    final srv = _autoEmoji(UserServer(
      id: newUuidV4(),
      name: '',
      enabled: true,
      tagPrefix: '',
      detourPolicy: DetourPolicy.defaults,
      origin: origin,
      rawBody: stored,
      nodes: nodes,
    ));
    _entries.add(SubscriptionEntry(list: srv, nodeCount: srv.nodes.length));
    return _JsonAdd.added;
  }

  /// §439 (D-114) — уведомления о ссылках, погашенных удалением узла или
  /// источника: кого удалили и какие detour'ы и позиции цепочек задело.
  ///
  /// Читаются экраном после мутации и показываются snackbar'ом — тем же
  /// механизмом, что rules/detours/includes-heal (§202/§248). Молчать нельзя:
  /// снятый detour меняет маршрут узла, цепочка 3+ хопов после вычистки
  /// эмитится УКОРОЧЕННЫМ маршрутом.
  final List<NodeLinkNotice> _linkNotices = [];

  /// Забрать накопленные уведомления (экран показывает, контроллер копит: у
  /// контроллера нет `BuildContext`).
  List<NodeLinkNotice> takeLinkNotices() {
    if (_linkNotices.isEmpty) return const [];
    final out = List<NodeLinkNotice>.of(_linkNotices);
    _linkNotices.clear();
    return out;
  }

  /// Реестр ссылок переписал цепочки хранения: экраны с буфером цепочек
  /// перечитывают их ([takeChainsRelinked]).
  bool _chainsRelinked = false;

  /// Забрать флаг «цепочки переписаны реестром ссылок».
  bool takeChainsRelinked() {
    final v = _chainsRelinked;
    _chainsRelinked = false;
    return v;
  }

  @override
  List<ServerList> _lists() => [for (final e in _entries) e.list];

  /// §439 — реестр ссылок (D-113, D-114) после мутации `_entries`: адреса
  /// узлов [before] → текущие. Удалённые гаснут (и все пары на контейнеры
  /// [goneContainers]), перенесённые и переименованные переписываются — в
  /// источниках (`_entries`) и в цепочках хранения. Зовётся ДО `_persist()`:
  /// источники ложатся на диск уже с переписанными ссылками.
  ///
  /// [renamed] — узел, заменивший прежний (правка тела). [subject] — что
  /// удалено, для уведомления; без него погашенное только логируется.
  @override
  Future<NodeLinkChange?> _relink(
    List<ServerList> before, {
    Map<NodeSpec, NodeSpec> renamed = const {},
    Set<String> goneContainers = const {},
    NodeLinkSubject? subject,
  }) async {
    final after = _lists();
    // §445 — записи каталогов состояния Tailscale идут за узлами. До раннего
    // выхода: перестановка тёзок меняет ключ записи, но не адрес узла.
    await _relinkTailscaleState(before, after, renamed);
    // Задача 790 — правила и DNS-серверы на одиночном сервере идут за его
    // финальным тегом (переименование, смена префикса записи).
    await _retargetServerTargets(before, after, renamed);
    final diff = diffNodeAddresses(before, after, renamed: renamed);
    // Фича 033 — контейнеры, которых больше нет (в т. ч. роспуск папки с
    // сохранением серверов): член группы «весь контейнер» на них снимается.
    final afterIds = {
      for (final l in after)
        if (l is! UserServer) l.id,
    };
    final removedContainers = {
      for (final l in before)
        if (l is! UserServer && !afterIds.contains(l.id)) l.id,
    };
    if (diff.moves.isEmpty &&
        diff.gone.isEmpty &&
        goneContainers.isEmpty &&
        removedContainers.isEmpty) {
      return null;
    }
    final chains = await SettingsStorage.getChains();
    final groups = await SettingsStorage.getLinkGroups();
    final r = relinkNodeLinks(
      after,
      chains,
      groups: groups,
      moves: diff.moves,
      gone: diff.gone,
      goneContainers: goneContainers,
      removedContainers: removedContainers,
    );
    for (var i = 0; i < _entries.length && i < r.lists.length; i++) {
      if (!identical(r.lists[i], after[i])) _entries[i]._replaceList(r.lists[i]);
    }
    if (r.cleared.chainsChanged || r.rewritten.chainsChanged) {
      await SettingsStorage.setChains(r.chains);
      _chainsRelinked = true;
    }
    // Фича 033 — члены корневых групп переписаны или сняты.
    if (r.cleared.linkGroupsChanged || r.rewritten.linkGroupsChanged) {
      await SettingsStorage.setLinkGroups(r.groups);
    }
    final cleared = r.cleared;
    if (!cleared.isEmpty) {
      AppLog.I.info('Node links cleared: ${cleared.detourCarriers.length} '
          'detour(s), ${cleared.groupMembers} group member(s), '
          '${cleared.positions} chain position(s), '
          '${cleared.linkGroupMembers} auto group member(s)');
    }
    // Помощник WARP не снят, но узел без него в VPN не идёт: назвать и его.
    if (subject != null &&
        (!cleared.isEmpty || cleared.handshakeCarriers.isNotEmpty)) {
      _linkNotices.add(NodeLinkNotice(subject: subject, change: cleared));
    }
    if (!r.rewritten.isEmpty) {
      AppLog.I.info('Node links rewritten: '
          '${r.rewritten.detourCarriers.length} detour(s), '
          '${r.rewritten.groupMembers} group member(s), '
          '${r.rewritten.positions} chain position(s)');
    }
    return cleared;
  }

  /// Задача 790 — правила и DNS идут за своим сервером (одиночным и из
  /// папки). Пул источников считается, только когда на ушедший тег есть
  /// ссылка: он идёт по всем узлам.
  Future<void> _retargetServerTargets(List<ServerList> before,
      List<ServerList> after, Map<NodeSpec, NodeSpec> renamed) async {
    final tags = renamedServerTags(before, after, renamed: renamed);
    if (tags.isEmpty) return;
    final impact = await SettingsStorage.outboundRefImpact(tags);
    if (impact.rules.isEmpty &&
        !impact.routeFinal &&
        impact.dnsServers.isEmpty) {
      return;
    }
    final groups = await SettingsStorage.getLinkGroups();
    final moves = serverTargetMoves(
      before,
      after,
      renamed: renamed,
      groups: groups,
      directions: await SettingsStorage.getDirections(),
      rootTags: await _groupAndChainTags(groups),
    );
    if (moves.isEmpty) return;
    final r = await SettingsStorage.retargetOutboundRefs(moves);
    configDirty = true;
    AppLog.I.info('Server targets renamed: ${moves.length} tag(s), '
        '${r.rules} rule(s), ${r.dnsServers} DNS server(s)');
  }

  Future<Set<String>> _groupAndChainTags(List<LinkGroup> groups) async => {
        for (final g in groups) g.tag,
        for (final c in await SettingsStorage.getChains()) c.tag,
      };

  /// Задача 790 — финальные теги целей источника [index] (на них могут
  /// ссылаться правила и DNS): одиночный сервер или папка, у папки — только
  /// члены [members], если заданы; выключенные тоже. Пусто — ни один узел не
  /// цель.
  @override
  Future<List<String>> serverTargetTagsAt(int index,
      {Set<int>? members}) async {
    if (index < 0 || index >= _entries.length) return const [];
    final list = _entries[index].list;
    // 565F — вместе с источником уходит и его группа.
    final replace =
        members == null ? await replaceTagsAt(index) : const <String>[];
    final nodes = switch (list) {
      UserServer() => list.nodes,
      FolderServers() => [
          for (var i = 0; i < list.members.length; i++)
            if (members == null || members.contains(i)) ?list.members[i].node,
        ],
      SubscriptionServers() => const <NodeSpec>[],
    };
    if (nodes.isEmpty) return replace;
    final groups = await SettingsStorage.getLinkGroups();
    final servers = deletedServerTags(
      _lists(),
      nodes,
      groups: groups,
      directions: await SettingsStorage.getDirections(),
      rootTags: await _groupAndChainTags(groups),
    );
    return [...servers, ...replace];
  }

  /// 565F — имена группы, которой заменён источник [index]: на них могут
  /// ссылаться правила, `route_final` и DNS. Имя, которое носит ещё кто-то,
  /// остаётся ему и сюда не входит. Источник не заменён — пусто.
  @override
  Future<List<String>> replaceTagsAt(int index) async {
    if (index < 0 || index >= _entries.length) return const [];
    final entry = _entries[index];
    final names = entry.replace?.names ?? const <String>[];
    if (names.isEmpty) return const [];
    final others = await _rootNamesExcept(entry);
    return [
      for (final n in names)
        if (!others.contains(n)) n,
    ];
  }

  Future<Set<String>> _rootNamesExcept(SubscriptionEntry entry) async =>
      ServerNames.rootNamesOf(
        directions: await SettingsStorage.getDirections(),
        tags: await _groupAndChainTags(await SettingsStorage.getLinkGroups()),
        lists: [
          for (final e in _entries)
            if (!identical(e, entry)) e.list,
        ],
      );

  /// 565F — группы [names] больше нет: её галки в Направлениях сняты.
  @override
  Future<void> _dropReplaceIncludes(List<String> names) async {
    if (names.isEmpty) return;
    final gone = names.toSet();
    final before = await SettingsStorage.getDirections();
    if (!before.any((d) => d.include.any(gone.contains))) return;
    await DirectionMutations.bulkReplace([
      for (final d in before)
        d.include.any(gone.contains)
            ? d.copyWith(include: [
                for (final t in d.include)
                  if (!gone.contains(t)) t,
              ])
            : d,
    ]);
  }

  /// 565F — источник [entry] только что заменён группой [next]: Направления,
  /// где стояли его серверы, а имя группы фильтр не пропускает, получают её
  /// опцией. Где серверов не было, группа не появляется.
  Future<void> _includeReplaceGroup(
      SubscriptionEntry entry, SourceReplace next) async {
    final tag = next.tag.trim();
    if (tag.isEmpty || (await _rootNamesExcept(entry)).contains(tag)) return;
    final directions = await SettingsStorage.getDirections();
    // Пустой и подходящий фильтр берёт группу сам.
    bool misses(Direction d) =>
        d.nodeFilter.isNotEmpty &&
        !d.include.contains(tag) &&
        d.filterNodeTags([tag]).isEmpty;
    if (!directions.any(misses)) return;
    final own = Set<NodeSpec>.identity()..addAll(entry.list.nodes);
    final tags = <String>[];
    computeNodeLinkPool(
      _lists(),
      directions: directions,
      linkGroupTags: [
        for (final g in await SettingsStorage.getLinkGroups())
          if (g.enabled) g.tag,
      ],
      onNodeEmitted: (node, finalTag) {
        if (own.contains(node)) tags.add(finalTag);
      },
    );
    final healed = [
      for (final d in directions)
        misses(d) && d.filterNodeTags(tags).isNotEmpty
            ? d.copyWith(include: [...d.include, tag])
            : d,
    ];
    await DirectionMutations.bulkReplace(healed);
  }

  /// Цель замены [to] проверяется до любой записи: вне
  /// [deleteReplacementTags] — [ArgumentError].
  @override
  Future<void> _checkReplacement(List<String> targets, String to) async {
    if (targets.isEmpty) return;
    final dirs = await SettingsStorage.getDirections();
    if (!deleteReplacementTags(dirs, '').contains(to)) {
      throw ArgumentError.value(to, 'to', 'not a replacement target');
    }
  }

  /// Правила, `route_final` и DNS-серверы на удалённых серверах [targets] —
  /// на цель замены [to].
  @override
  Future<void> _retargetDeleted(List<String> targets, String to) async {
    if (targets.isEmpty) return;
    await SettingsStorage.retargetOutboundRefs({for (final t in targets) t: to});
    configDirty = true;
  }

  /// Удалить источник [index]. Задача 790 — правила, `route_final` и
  /// DNS-серверы на узлах одиночного сервера переходят на цель замены [to]
  /// (по умолчанию vpn-1; цель вне [deleteReplacementTags] — [ArgumentError]
  /// до любой записи).
  Future<void> removeAt(int index, {String to = 'vpn-1'}) async {
    if (index < 0 || index >= _entries.length) return;
    final targets = await serverTargetTagsAt(index);
    await _checkReplacement(targets, to);
    final replaceTags = await replaceTagsAt(index);
    final before = _lists();
    final gone = _entries.removeAt(index);
    final list = gone.list;
    // Статистика использования — вид ответа удалённой подписки забывается.
    if (list is SubscriptionServers) forgetSubscriptionFormat(list.id);
    await _retargetDeleted(targets, to);
    await _dropReplaceIncludes(replaceTags);
    // §439 (D-114) — ссылки на узлы удалённого источника гаснут: detour
    // снимается, позиция уходит из цепочки (цепочка остаётся, §393 D2).
    await _relink(
      before,
      goneContainers: {if (list is! UserServer) list.id},
      subject: NodeLinkSubject.of(list, name: gone.displayName),
    );
    await _persist();
    notifyListeners();
  }

  /// Задача 821 — подписка [id], которая ни разу не загрузилась, становится
  /// HTTP(S)-прокси по тому же адресу ([SubscriptionEntry.proxyLink]) на своём
  /// месте в списке. Имя, данное подписке, важнее имени после `#`.
  /// [skipCertCheck] — не проверять сертификат прокси. `false` — заменять
  /// нечего: записи нет или она успела загрузиться.
  Future<bool> replaceSubscriptionWithProxy(String id,
      {bool skipCertCheck = false}) async {
    final diskKeys = await SettingsStorage.getSourceKeys();
    final index = _entries.indexWhere((e) => e.id == id);
    if (index < 0) return false;
    final entry = _entries[index];
    var raw = entry.proxyLink;
    if (raw == null) return false;
    if (skipCertCheck) raw = proxyLinkWithoutCertCheck(raw);
    final given = entry.name.trim();
    if (given.isNotEmpty) raw = rawWithName(raw, given);
    final spec = parseUri(raw);
    if (spec == null) return false;
    final old = entry.list;
    final server = _autoEmoji(UserServer(
      id: newUuidV4(),
      name: '',
      enabled: old.enabled,
      tagPrefix: old.tagPrefix,
      detourPolicy: old.detourPolicy,
      tls: old.tls,
      origin: UserSource.paste,
      rawBody: raw,
      nodes: [spec],
    ));
    final before = _lists();
    // Соседка сверху в общем списке — может быть цепочкой или группой.
    final diskAt = diskKeys.indexOf(sourceKeyForIdOf(id));
    final prevKey = diskAt > 0 ? diskKeys[diskAt - 1] : null;
    _entries[index] =
        SubscriptionEntry(list: server, nodeCount: server.nodes.length);
    forgetSubscriptionFormat(id);
    final freed = await _freeNewNames(before);
    await _relink(
      before,
      renamed: freed,
      goneContainers: {id},
      subject: NodeLinkSubject.of(old, name: entry.displayName),
    );
    await _persist();
    if (diskAt >= 0) await _placeOnDiskAfterKey(prevKey, [server.id]);
    notifyListeners();
    AppLog.I.info('Subscription replaced with an HTTP proxy server: '
        '${maskSubscriptionUrl((old as SubscriptionServers).url)}');
    return true;
  }

  Future<void> renameAt(int index, String name) async {
    if (index < 0 || index >= _entries.length) return;
    _entries[index]._replaceList(_renameList(_entries[index].list, name));
    await _persist();
    notifyListeners();
  }

  /// 801 — исход для всплывашки ручного Update: состав сменился / тот же /
  /// загрузка не удалась.
  Future<SubscriptionUpdateOutcome> updateAt(int index) async {
    if (index < 0 || index >= _entries.length) {
      return SubscriptionUpdateOutcome.failed;
    }
    final entry = _entries[index];
    final list = entry.list;
    // Сбрасываем session fail-count для этой подписки — ручной refresh =
    // осознанное действие юзера, замороженная подписка должна разморозиться.
    if (list is SubscriptionServers) {
      _autoUpdater?.resetFailCount(list.url);
    }
    final changed = await _fetchEntryByRef(entry, trigger: UpdateTrigger.manual);
    if (changed) return SubscriptionUpdateOutcome.changed;
    final fresh = entry.list;
    return fresh is SubscriptionServers &&
            fresh.lastUpdateStatus == UpdateStatus.ok
        ? SubscriptionUpdateOutcome.unchanged
        : SubscriptionUpdateOutcome.failed;
  }

  /// §129 — новая файловая подписка из тела файла. Парсит тело; при > 1 ноде
  /// создаёт `SubscriptionServers(url: file:<uuid>)` + снапшот в HttpCache.
  /// Возвращает true, если создана файловая подписка; false — если нод ≤ 1
  /// (caller должен упасть на старое поведение `addFromInput`).
  Future<bool> addFileSubscription(String body, String fileName) async {
    _usageOrigin(UsageFirstServer.subscription);
    // §652 C — тело подписки разбирается в isolate.
    // Бюджет узлов — новой подписки ещё нет в списке: доля по остальным.
    final probe = SubscriptionServers(
      id: newUuidV4(),
      name: '',
      enabled: true,
      tagPrefix: '',
      detourPolicy: DetourPolicy.defaults,
      url: '',
    );
    final quota = _nodeBudgetQuotaFor(probe);
    final parsed = await _parseFetchedBody(
        FetchParseInput(fetch: FetchResult(body), quota: quota),
        'file "$fileName"');
    final result = parsed.result;
    // ≤1 → не файловая (spec 129); считается выдача до обрезки по бюджету.
    if (parsed.totalNodeCount <= 1) return false;

    final url = 'file:${newUuidV4()}';
    await HttpCache.save(url, body, const {});
    final name = result.meta?.profileTitle ?? _stripExt(fileName);
    final admitted = admitNetworkNodes(
      nodes: result.nodes,
      disabled: const {},
      known: const {},
      now: DateTime.now(),
    );
    final list = SubscriptionServers(
      disabledHashes: admitted.disabled,
      networkNodes: admitted.known,
      id: probe.id,
      name: name,
      enabled: true,
      // §647 — имя известно сразу: префикс из его эмодзи.
      tagPrefix: _autoTagPrefixForName(name),
      detourPolicy: DetourPolicy.defaults,
      url: url,
      meta: result.meta,
      lastUpdated: DateTime.now(),
      lastUpdateStatus: UpdateStatus.ok,
      lastNodeCount: result.nodes.length,
      totalNodeCount: parsed.totalNodeCount,
      updateIntervalHours: -1, // §129 — файловая: никогда не обновлять авто (-1)
      dropped: summaryDropped(result.dropped),
      nodes: result.nodes,
    );
    final entry = SubscriptionEntry(list: list, nodeCount: result.nodes.length)
      .._budgetQuota = quota;
    _entries.add(entry);
    // Статистика использования — вид ответа (не ждётся, не бросает).
    rememberSubscriptionFormat(list.id, result.decoded);
    await _persist();
    notifyListeners();
    AppLog.I.info('Added file subscription "$name": ${result.nodes.length} nodes');
    return true;
  }

  /// §129 — транзакционная смена источника подписки (Edit source: online↔file).
  /// Ровно один из: [httpUrl] (online `http(s)://…`) или [fileBody] (тело нового
  /// файла → file-режим, url = свежий `file:<uuid>`). **Инвариант: старый
  /// кэш/url/ноды сбрасываются ТОЛЬКО после успеха нового (> 0 нод), иначе
  /// полный откат — подписка остаётся на прежнем источнике, юзер не остаётся без
  /// нод.** Возвращает пустую строку при успехе, текст ошибки — при откате.
  Future<UiMsg?> updateSourceAt(int index,
      {String? httpUrl, String? fileBody}) async {
    if (index < 0 || index >= _entries.length) {
      return const ErrMsg(ErrKey.invalidSubscription);
    }
    final entry = _entries[index];
    final old = entry.list;
    if (old is! SubscriptionServers) {
      return const ErrMsg(ErrKey.notASubscription);
    }

    final toFile = fileBody != null;
    final newUrl = toFile ? 'file:${newUuidV4()}' : (httpUrl ?? '').trim();
    if (newUrl.isEmpty) return const ErrMsg(ErrKey.noSourceProvided);

    _busy = true;
    notifyListeners();
    try {
      // 1. Получаем НОВЫЙ источник (ещё ничего не трогаем).
      // §289 — сохраняем per-subscription идентичность при смене источника.
      // §652 C — сеть на main, разбор тела в isolate.
      final fetched = toFile
          ? FetchResult(fileBody)
          : await fetchRaw(UrlSource(newUrl, identity: old.identity),
              client: httpClientForTesting);
      // Бюджет узлов — доля подписки и узлы со ссылками режутся в воркере.
      final budget = await _nodeBudgetInputFor(old);
      final parsed = await _parseFetchedBody(
          FetchParseInput(
              fetch: fetched,
              quota: budget.quota,
              protected: budget.protected),
          maskSubscriptionUrl(newUrl));
      final result = parsed.result;

      // 2. Успех нового = > 0 нод. Иначе — полный откат (§101-инвариант).
      // Бюджет узлов — считается выдача до обрезки.
      if (parsed.totalNodeCount == 0) {
        return const ErrMsg(ErrKey.couldNotLoadNewSource);
      }

      // 3. Коммит: снапшот нового + чистка старого кэша + подмена url/nodes.
      // §603 — онлайн-источник тоже: без снапшота нового ответа офлайн-старт
      // давал 0 узлов до следующего успешного обновления.
      if (isFileSubscription(newUrl)) {
        await HttpCache.save(newUrl, fileBody!, const {});
      } else {
        await HttpCache.save(newUrl, result.rawBody, result.headers);
      }
      if (old.url != newUrl) {
        await _removeCacheIfOrphan(old.url, except: entry);
      }
      // §129/§685 — file → interval -1 (никогда авто, сервера нет); с файла на
      // URL → «As subscription» (0); URL → URL — выбор пользователя остаётся.
      final nextInterval = toFile
          ? -1
          : (isFileSubscription(old.url) ? 0 : old.updateIntervalHours);
      final admitted = admitNetworkNodes(
        nodes: result.nodes,
        previous: old.nodes,
        disabled: old.disabledHashes,
        known: old.networkNodes,
        now: DateTime.now(),
      );
      final next = old.copyWith(
        url: newUrl,
        disabledHashes: admitted.disabled,
        networkNodes: admitted.known,
        meta: result.meta,
        lastUpdated: DateTime.now(),
        lastUpdateStatus: UpdateStatus.ok,
        lastNodeCount: result.nodes.length,
        totalNodeCount: parsed.totalNodeCount,
        consecutiveFails: 0,
        updateIntervalHours: nextInterval,
        dropped: summaryDropped(result.dropped),
        nodes: result.nodes,
      );
      entry._replaceList(next);
      // Статистика использования — вид ответа (не ждётся, не бросает).
      rememberSubscriptionFormat(next.id, result.decoded,
          headers: result.headers);
      entry._budgetQuota = budget.quota;
      entry.nodeCount = result.nodes.length;
      await _persist();
      notifyListeners();
      AppLog.I.info(
          'Source changed → ${maskSubscriptionUrl(newUrl)}: ${result.nodes.length} nodes');
      return null;
    } catch (e) {
      AppLog.I.warning('updateSourceAt failed (kept current): $e');
      return const ErrMsg(ErrKey.couldNotLoadNewSource);
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// Имя файла без расширения — дефолтное имя файловой подписки.
  static String _stripExt(String fileName) {
    final dot = fileName.lastIndexOf('.');
    return dot > 0 ? fileName.substring(0, dot) : fileName;
  }

  /// Публичный доступ к [_stripExt] для UI (§234 — имя из имени файла).
  static String fileBaseName(String fileName) => _stripExt(fileName);

  /// §647 — префикс тегов из эмодзи первого имени подписки, свободный среди
  /// префиксов остальных источников списка (подписки и UserServer). [selfId] —
  /// подписка, уже лежащая в списке: её собственный префикс не в счёт. Эмодзи
  /// в имени нет — пустая строка.
  String _autoTagPrefixForName(String name, {String? selfId}) {
    final candidate = emojiPrefixFromTitle(name);
    if (candidate.isEmpty) return '';
    return dedupTagPrefix(
      candidate,
      _entries
          .where((e) => e.list.id != selfId)
          .map((e) => e.list.tagPrefix)
          .where((p) => p.isNotEmpty),
    );
  }

  // §234 — операции с папками живут в `subscription_controller/folder_ops.dart`
  // (`_FolderOpsMixin`); публичные статики папок — делегаты по прежнему имени.

  /// См. [_FolderOpsMixin.memberNameHintFor].
  static String memberNameHintFor(NodeSpec n) =>
      _FolderOpsMixin.memberNameHintFor(n);

  /// См. [_FolderOpsMixin.memberRawFor].
  static String memberRawFor(NodeSpec n, {String? document}) =>
      _FolderOpsMixin.memberRawFor(n, document: document);

  /// См. [_FolderOpsMixin.rawWithName].
  static String rawWithName(String raw, String name) =>
      _FolderOpsMixin.rawWithName(raw, name);

  /// См. [_FolderOpsMixin.kScanFolderName].
  static const kScanFolderName = _FolderOpsMixin.kScanFolderName;

  /// См. [_FolderOpsMixin.kScanProbeUrl].
  static const kScanProbeUrl = _FolderOpsMixin.kScanProbeUrl;

  /// Публичный refresh для AutoUpdater. Помечает попытку
  /// (`lastUpdateAttempt` + `lastUpdateStatus`) и персистит, чтобы триггер #1
  /// (app start) после рестарта мог принять решение.
  ///
  /// §331 (ревью) — возвращает «состав узлов изменился» (true только при
  /// успешном фетче с реально новым составом). AutoUpdater по этому значению
  /// гейтит реакцию `onUpdateAction`: без гейта подписка с тем же списком нод
  /// запускала бы пересборку (а в режиме reload — и попытку reload) на каждом
  /// часовом тике. Ручной путь (⟳ → `_fetchEntryByRef`) гейтится тем же
  /// `sameComposition` внутри.
  ///
  /// Ручной ⟳ всех подписок — [pending]: сетевой ответ, который проход
  /// запустил заранее (загрузки параллельны, применение по одной). Ошибка
  /// загрузки уходит в обычный путь неудачи. [reactHere] = false: реакцию
  /// `onUpdateAction` применяет проход, один раз в конце.
  Future<bool> refreshEntry(SubscriptionEntry entry,
          {UpdateTrigger? trigger,
          FetchResult? prefetched,
          Future<FetchResult>? pending,
          bool reactHere = true,
          void Function(FetchResult fetched)? onFetched}) =>
      _fetchEntryByRef(entry,
          trigger: trigger,
          prefetched: prefetched,
          pending: pending,
          reactHere: reactHere,
          onFetched: onFetched);

  /// Сетевой запрос тела подписки — тот же, что в [refreshEntry] (своя
  /// identity, тестовый клиент). Проход ручного ⟳ запускает его заранее.
  Future<FetchResult> fetchSubscriptionBody(SubscriptionServers list) =>
      fetchRaw(UrlSource(list.url, identity: list.identity),
          client: httpClientForTesting);

  /// Ручной ⟳ всех подписок — строка показывает загрузку с момента, когда
  /// запрос ушёл в сеть, а не когда до записи дошла очередь применения.
  /// Возвращает прежний статус для [restoreFetchingStatus].
  UiMsg? markFetching(SubscriptionEntry entry) {
    final prev = entry.status;
    entry.status = const SubStatusFetching();
    notifyListeners();
    return prev;
  }

  /// Снять пометку [markFetching], если запись так и не применилась (проход
  /// прерван, ответ не понадобился). Статус, выставленный применением, не
  /// трогает.
  void restoreFetchingStatus(SubscriptionEntry entry, UiMsg? prev) {
    if (entry.status is! SubStatusFetching) return;
    entry.status = prev;
    notifyListeners();
  }

  Future<void> toggleAt(int index) async {
    if (index < 0 || index >= _entries.length) return;
    final entry = _entries[index];
    final enabling = !entry.list.enabled;
    // §652 (а) — выключенная подписка на старте не разбиралась: узлы из кэша
    // догружаются ДО записи и уведомления, иначе включённая подписка ушла бы
    // в пересборку пустой. Индекс после await мог сместиться — дальше по
    // ссылке на entry.
    //
    // §667 Р3 — dirty ДО первого await: гидрация большой подписки занимает
    // заметные доли секунды и `busy` не поднимает; Back в это окно давал
    // `_onReturnToHome` чистый флаг — пересборки нет, флаг поднимался уже на
    // home синей плашкой (Д1). Ранний return ниже флаг не откатывает: лишняя
    // пересборка дешевле потерянного изменения.
    if (enabling && entry.list is SubscriptionServers) {
      configDirty = true;
      await ensureHydrated(entry);
      if (stale || !_entries.contains(entry)) return;
    }
    final list = entry.list;
    final ServerList next = switch (list) {
      UserServer u when enabling =>
        u.copyWith(enabled: true, warnings: dropVerdict(u.warnings)),
      _ => _toggleEnabled(list, enabling),
    };
    entry._replaceList(next);
    await _persist();
    notifyListeners();
  }

  Future<void> moveEntry(int from, int to) async {
    if (from < 0 || from >= _entries.length) return;
    if (to < 0 || to >= _entries.length) return;
    final entry = _entries.removeAt(from);
    _entries.insert(to, entry);
    await _persist();
    notifyListeners();
  }

  /// Группу или цепочку записали мимо контроллера: открытый список источников
  /// перечитывает [sourceEntries].
  void sourcesWritten() => notifyListeners();

  /// §524 — ВЕСЬ список источников в порядке `sources[]`: подписки, серверы,
  /// папки и цепочки одним рядом. Один упорядоченный список — единственный
  /// источник истины о порядке; до §524 порядок жил `List<String>` в state
  /// одного экрана, а контроллер держал только половину записей.
  ///
  /// Контейнеры берутся из [entries] (живой состав с fetch-состоянием),
  /// цепочки и нечитаемые записи — с диска: цепочка написана пользователем
  /// руками и переживает и обновление подписки, и её удаление.
  Future<List<SourceEntry>> sourceEntries() async {
    final disk = await SettingsStorage.getSourceEntries();
    final live = {for (final e in _entries) sourceKeyForIdOf(e.id): e.list};
    final seen = <String>{};
    final out = <SourceEntry>[];
    for (final e in disk) {
      final k = e.sourceKey;
      if (e is ContainerEntry) {
        final l = live[k];
        // Запись, которой в контроллере уже нет (удалена, но диск ещё не
        // перечитан), в список не попадает: состав задаёт контроллер.
        if (l == null) continue;
        out.add(ContainerEntry(l));
      } else {
        out.add(e);
      }
      seen.add(k);
    }
    // Записи контроллера, которых на диске ещё нет (только что добавленные и
    // не долетевший `_persist`) — в конец, как встают новые записи.
    for (final e in _entries) {
      if (seen.add(sourceKeyForIdOf(e.id))) out.add(ContainerEntry(e.list));
    }
    return out;
  }

  /// §524 — применить порядок общего списка ОДНОЙ записью на диск.
  ///
  /// [keys] — новый порядок ключей любого рода ([SourceEntry.sourceKey]):
  /// `id:<uuid>` у контейнера, `chain:<tag>` у цепочки. До §524 экран делал
  /// на один drag ДВЕ независимо падающие записи (`reorderSources` +
  /// `applyEntryOrder`); здесь запись одна, и `_entries` синхронизируется с
  /// ней в памяти, без второго `_persist`.
  ///
  /// `false` — перестановка отвергнута (состав не совпал), порядок не тронут;
  /// причина в AppLog (§511 m4: раньше отказ был тихим).
  Future<bool> applySourceOrder(List<String> keys) async {
    if (stale) return false; // §515 — чужая сцена, писать нечего
    final ok = await SettingsStorage.reorderSources(keys);
    if (!ok) return false;
    final rank = <String, int>{
      for (var i = 0; i < keys.length; i++) keys[i]: i,
    };
    // Взаимный порядок контейнеров зеркалим в `_entries`: без этого
    // следующий `_persist()` (toggle, rename, авто-refresh) вернул бы на диск
    // прежний порядок контейнеров.
    mergeSort(_entries,
        compare: (a, b) => (rank[sourceKeyForIdOf(a.id)] ?? rank.length)
            .compareTo(rank[sourceKeyForIdOf(b.id)] ?? rank.length));
    configDirty = true;
    notifyListeners();
    return true;
  }

  /// §509/§524 — взаимный порядок контейнеров. Состав [ids] обязан совпасть с
  /// текущими записями; места цепочек и нечитаемых записей не двигаются.
  ///
  /// Перестановка ОБЩЕГО списка (drag на Servers) идёт через
  /// [applySourceOrder]: одна запись на жест вместо двух.
  ///
  /// `false` — состав не совпал, порядок не тронут; причина в AppLog
  /// (§511 m4: раньше отказ был тихим).
  Future<bool> applyEntryOrder(List<String> ids) async {
    final byId = {for (final e in _entries) e.id: e};
    if (ids.length != _entries.length || ids.toSet() != byId.keys.toSet()) {
      AppLog.I.warning('applyEntryOrder rejected: '
          'ids=${ids.length}, entries=${_entries.length}');
      return false;
    }
    _entries
      ..clear()
      ..addAll([for (final id in ids) byId[id]!]);
    await _persist();
    notifyListeners();
    return true;
  }

  /// Член ручной группы [groupTag] (ФИНАЛЬНЫЙ тег конфига), записанный в
  /// настройках: `manualDefault` группы папки или
  /// [SubscriptionServers.groupDefaults] подписки — тот, что станет `default`
  /// следующей сборки. Итоговый тег члена — по обратной карте последней
  /// сборки. `null` — группа не своя (Направление, свёртка), выбора в
  /// настройках нет или член не нашёлся: тогда верен `default` конфига.
  ///
  /// Выбор, сделанный вживую при туннеле ([rememberGroupMember] с `live`),
  /// лежит здесь до пересборки, а `default` конфига на диске — прежний.
  @override
  String? storedGroupMember(String groupTag) {
    final group = _lastGroupTagMap[groupTag];
    if (group is! AutoSelectSpec || !group.isManual) return null;
    NodeSpec? member;
    for (final e in _entries) {
      final list = e.list;
      switch (list) {
        case FolderServers():
          final g = list.members
              .map((m) => m.node)
              .firstWhere((n) => n == group, orElse: () => null);
          if (g is! AutoSelectSpec) continue;
          final raw = g.manualDefault;
          if (raw.isEmpty) return null;
          member = list.members
              .map((m) => m.node)
              .firstWhere((n) => n is! AutoSelectSpec && n?.tag == raw,
                  orElse: () => null);
        case SubscriptionServers():
          if (!list.nodes.contains(group)) continue;
          final raw = list.groupDefaults[group.tag];
          if (raw == null) return null;
          member = list.nodes.firstWhere(
              (n) => n is! AutoSelectSpec && n.tag == raw,
              orElse: () => group);
          if (identical(member, group)) return null;
        case UserServer():
          continue;
      }
      break;
    }
    if (member == null) return null;
    for (final e in _lastTagMap.entries) {
      if (identical(e.value, member)) return e.key;
    }
    return null;
  }

  /// Замена `entry.list` на новый ServerList (для экранов, меняющих политику
  /// или tagPrefix). Сам ServerList immutable; вызывающий строит новый через
  /// `copyWith` на subscription/user-обёртке.
  /// §565 / задача 570 — запомнить выбранного члена группы ручного рода
  /// (`selector`). [groupTag] и [memberTag] — ФИНАЛЬНЫЕ теги собранного
  /// конфига; узлы ищутся обратной картой последней сборки. Группа папки —
  /// её `manualDefault` (как в редакторе группы); группа подписки —
  /// [SubscriptionServers.groupDefaults] рядом с записью источника.
  ///
  /// [live] — ядро уже переключено вживую (`selectOutbound`): конфиг на диске
  /// тогда не помечается устаревшим (плашка и автоперезапуск были бы
  /// шумом), но следующий старт VPN его пересоберёт
  /// ([groupDefaultsPending]). Без туннеля — обычная правка: конфиг
  /// устарел. `false` — группа не своя (Направление, свёртка) или член не
  /// из неё: выбор живёт только в ядре.
  Future<bool> rememberGroupMember(String groupTag, String memberTag,
      {required bool live}) async {
    // Задача 811 — живой выбор уже в ядре (и в `cache.db`): ждущая пара
    // группы снимается, даже если запомнить выбор не вышло.
    if (live) unawaited(PendingGroupPicks.forget(groupTag));
    final ok = await _rememberGroupMember(groupTag, memberTag, live: live);
    // Выбор без VPN ядро на старте не видит (`cache.db` раньше `default`):
    // пара «группа → член» ждёт старта ядра.
    if (ok && !live) {
      final member = storedGroupMember(groupTag);
      await (member == null
          ? PendingGroupPicks.awaitBuild(groupTag)
          : PendingGroupPicks.picked(groupTag, member));
    }
    return ok;
  }

  Future<bool> _rememberGroupMember(String groupTag, String memberTag,
      {required bool live}) async {
    // Группа — не узел: её итоговый тег знает карта групп сборки.
    final group = _lastGroupTagMap[groupTag];
    final member = _lastTagMap[memberTag];
    if (group is! AutoSelectSpec || !group.isManual || member == null) {
      return false;
    }
    for (final e in _entries) {
      final list = e.list;
      ServerList? next;
      switch (list) {
        case SubscriptionServers():
          if (!list.nodes.contains(group) || !list.nodes.contains(member)) {
            continue;
          }
          if (list.groupDefaults[group.tag] == member.tag) return true;
          next = list.copyWith(
              groupDefaults: {...list.groupDefaults, group.tag: member.tag});
        case FolderServers():
          final i = list.members.indexWhere((m) => m.node == group);
          if (i < 0) continue;
          final raw = list.members.firstWhere((m) => m.node == member,
              orElse: () => FolderMember(raw: ''));
          if (raw.node == null) return false;
          if (group.manualDefault == raw.node!.tag) return true;
          final m = list.members[i];
          final members = [...list.members];
          final chosen = group.copyWith(manualDefault: raw.node!.tag);
          members[i] = FolderMember.auto(chosen,
              enabled: m.enabled, warnings: m.warnings);
          next = list.copyWith(members: members);
          // Узел группы сменился: карта групп сборки ведёт к новому, чтобы
          // до пересборки она не отдавала устаревший `manualDefault`.
          _lastGroupTagMap = {..._lastGroupTagMap, groupTag: chosen};
        case UserServer():
          continue;
      }
      e._replaceList(next);
      if (live) {
        _groupDefaultsPending = true;
        await _persist(keepDirtyFlag: true);
      } else {
        await _persist();
      }
      notifyListeners();
      return true;
    }
    return false;
  }

  /// Фича 478 / PARSING_PRINCIPLES §9.3 — выключить узел, названный ядром, и записать
  /// рядом вердикт. [tag] — ФИНАЛЬНЫЙ тег собранного конфига; узел ищется
  /// обратной картой последней сборки ([lastEmittedTagMap]), которую выдала
  /// та же сборка. Производные записи (хоп цепочки, узел папки, префикс
  /// подписки, WARP) ведут к своему ИСХОДНОМУ узлу.
  ///
  /// `false` — тегу не нашлось узла (служебная запись приложения) либо
  /// выключить его нечем: автоматики нет, цикл страховки прерывается.
  Future<CoreRejectNodeRef?> disableNodeByCoreTag(String tag, String reason) async {
    final node = _lastTagMap[tag];
    if (node == null) return null;
    for (var i = 0; i < _entries.length; i++) {
      final list = _entries[i].list;
      final ref = nodeRefFor(list, node);
      final applied = applyVerdict(list, node, reason);
      if (!applied.changed) continue;
      _entries[i]._replaceList(applied.list);
      _entries[i].nodeCount = _entries[i].list.nodes.length;
      // Список узлов и вкладка Notifications читают `NodeSpec.warnings`;
      // без штампа вердикт жил бы только в хранилище до следующего разбора.
      stampNodeWarnings(
          node, [StoredWarning.coreRejected(reason, ref: ref)]);
      await _persist();
      notifyListeners();
      return ref;
    }
    return null;
  }

  /// То же для цепочки (контракт 1.1.274): `null` — цепочки с таким тегом нет
  /// (её добавил миксин).
  Future<CoreRejectNodeRef?> disableChainByCoreTag(
      String tag, String reason) async {
    if (!await SettingsStorage.rejectChain(tag, reason)) return null;
    notifyListeners();
    return CoreRejectNodeRef(sourceId: kRejectedChainSource, nodeKey: tag);
  }

  /// §503 — узел из листа страховки по идентичности вердикта, не по карте
  /// текущей сборки (выключенный узел из сборки исключён).
  CoreRejectNavigationTarget? resolveCoreRejectNavigation(DisabledNode disabled) =>
      resolveCoreRejectNode(
        [
          for (var i = 0; i < _entries.length; i++)
            (i, _entries[i].id, _entries[i].list),
        ],
        disabled,
        emittedTagMap: _lastTagMap,
      );

  /// Фича 478 — все вердикты, стоящие сейчас: тег-идентичность → причина.
  /// Отдаёт их Debug API и плашка.
  List<({String source, String tag, String reason})> get coreRejectedNodes {
    final out = <({String source, String tag, String reason})>[];
    for (final e in _entries) {
      final list = e.list;
      // §494 — displayName: у одиночного сервера list.name пуст (§243).
      final source = e.displayName;
      switch (list) {
        case SubscriptionServers():
          for (final w in list.nodeWarnings.entries) {
            for (final v in w.value) {
              if (v.isCoreRejected) {
                out.add((source: source, tag: w.key, reason: v.reason));
              }
            }
          }
        case FolderServers():
          for (final m in list.members) {
            for (final v in m.warnings) {
              if (v.isCoreRejected) {
                out.add((
                  source: source,
                  tag: m.node?.tag ?? m.nameHint,
                  reason: v.reason
                ));
              }
            }
          }
        case UserServer():
          for (final v in list.warnings) {
            if (v.isCoreRejected) {
              out.add((
                source: source,
                tag: list.nodes.isEmpty ? source : list.nodes.first.tag,
                reason: v.reason
              ));
            }
          }
      }
    }
    return out;
  }

  /// Фича 478 — ручное включение узла ПО ТЕГУ (Debug API, плашка «Show»):
  /// вердикт стирается, узел проверится заново. `false` — узла нет.
  ///
  /// [tag] — финальный тег ядра (с префиксом подписки) либо сырой тег
  /// идентичности: сначала [lastEmittedTagMap], как у [disableNodeByCoreTag].
  Future<bool> enableNodeByCoreTag(String tag) async {
    final mapped = _lastTagMap[tag];
    if (mapped != null) {
      for (var i = 0; i < _entries.length; i++) {
        final applied = revertVerdict(_entries[i].list, mapped);
        if (!applied.changed) continue;
        _entries[i]._replaceList(applied.list);
        _entries[i].nodeCount = _entries[i].list.nodes.length;
        unstampCoreRejected(mapped);
        await _persist();
        notifyListeners();
        return true;
      }
    }
    for (var i = 0; i < _entries.length; i++) {
      final list = _entries[i].list;
      switch (list) {
        case SubscriptionServers():
          if (!list.nodeWarnings.containsKey(tag) &&
              !list.disabledHashes.containsKey(tag)) {
            continue;
          }
          final disabled = Map<String, DateTime>.from(list.disabledHashes)
            ..remove(tag);
          _entries[i]._replaceList(clearSubscriptionVerdict(
              list.copyWith(disabledHashes: disabled), tag));
        case FolderServers():
          final at = list.members.indexWhere(
              (m) => (m.node?.tag ?? m.nameHint) == tag);
          if (at < 0) continue;
          final members = [...list.members];
          members[at] = members[at]
              .copyWith(enabled: true, warnings: dropVerdict(members[at].warnings));
          _entries[i]._replaceList(list.copyWith(members: members));
        case UserServer():
          final own = list.nodes.isEmpty ? list.name : list.nodes.first.tag;
          if (own != tag) continue;
          _entries[i]._replaceList(
              list.copyWith(enabled: true, warnings: dropVerdict(list.warnings)));
      }
      _entries[i].nodeCount = _entries[i].list.nodes.length;
      await _persist();
      notifyListeners();
      return true;
    }
    return false;
  }

  /// Узлы, включённые [restoreMasqueRejects] в этом запуске: плашка прошлой
  /// сборки о них уже неверна.
  Set<CoreRejectNodeRef> get masqueRestored => _masqueRestored;
  Set<CoreRejectNodeRef> _masqueRestored = const {};

  /// Один раз на хранилище: включить серверы, которые выключил дефект 2.27.0
  /// ([restoreMasqueRejectsIn]). Зовёт окно до решения о пересборке: включение
  /// поднимает [configDirty], и серверы попадают в первый же конфиг. Не
  /// бросает; сбой — повтор при следующем открытии окна.
  Future<void> restoreMasqueRejects() async {
    try {
      if (stale || await SettingsStorage.getMasqueRejectsRestored()) return;
      final refs = <CoreRejectNodeRef>{};
      var changed = false;
      for (final e in _entries) {
        final r = restoreMasqueRejectsIn(e.list);
        if (identical(r.list, e.list)) continue;
        e._replaceList(r.list);
        refs.addAll(r.refs);
        changed = true;
      }
      if (changed) {
        _masqueRestored = refs;
        await _persist();
        notifyListeners();
        AppLog.I.info('${refs.length} server(s) switched off by the core\'s '
            '"unknown outbound type: masque" are on again');
      }
      if (!stale) await SettingsStorage.markMasqueRejectsRestored();
    } catch (e) {
      AppLog.I.warning('servers switched off by "unknown outbound type: '
          'masque" are not switched on: $e');
    }
  }

  Future<void> replaceList(int index, ServerList next) async {
    if (index < 0 || index >= _entries.length) return;
    final prev = _entries[index].list;
    // §603 (вопрос 5 аудита §591, решение A) — смена адреса без фетча (Debug
    // API `PUT /subs/{id}`): прежние узлы и кэш живут до первого успешного
    // обновления по новому адресу. Кэш адресован URL — переносим его под
    // новый, иначе после перезапуска регидрации не из чего поднять узлы.
    if (prev is SubscriptionServers &&
        next is SubscriptionServers &&
        prev.url != next.url) {
      await HttpCache.copy(prev.url, next.url);
      await _removeCacheIfOrphan(prev.url, except: _entries[index]);
    }
    _entries[index]._replaceList(next);
    await _persist();
    notifyListeners();
  }

  /// §603 — кэш адресован URL, и две записи с одним URL делят его: удаляем,
  /// только если адрес больше никому не нужен.
  Future<void> _removeCacheIfOrphan(String url,
      {required SubscriptionEntry except}) async {
    final used = _entries.any((e) =>
        !identical(e, except) &&
        e.list is SubscriptionServers &&
        (e.list as SubscriptionServers).url == url);
    if (used) return;
    if (SettingsStorage.inDraft) {
      SettingsStorage.afterCommit(() => unawaited(HttpCache.remove(url)));
      return;
    }
    await HttpCache.remove(url);
  }

  /// §652 (б) — [ensureHydrated] для всех включённых подписок без узлов.
  Future<void> _hydrateEnabledEntries() async {
    for (final e in List<SubscriptionEntry>.of(_entries)) {
      final l = e.list;
      if (l is SubscriptionServers && l.enabled && l.nodes.isEmpty) {
        await ensureHydrated(e);
      }
    }
  }

  /// 797 — последний записанный в лог текст проблемы сборки: пересборку
  /// зовут десятки мест, одинаковые строки не забивают сохраняемый лог.
  static String? _lastLoggedBuildProblem;

  static void _logBuildProblemOnce(String message, {required bool error}) {
    if (message == _lastLoggedBuildProblem) return;
    _lastLoggedBuildProblem = message;
    error ? AppLog.I.error(message) : AppLog.I.warning(message);
  }

  Future<String?> generateConfig() async {
    // §037: Когда юзер pin'ит свой config через Debug API `PUT /config`,
    // ставится lock var. Любые UI-driven rebuild'ы возвращают null
    // silently — config.json остаётся как был. Все 24+ callsite'а уже
    // делают `if (json != null)` skip-check, так что null не ломает ничего.
    if (await SettingsStorage.getConfigLockedForDebug()) {
      // 797 — WARNING (в экспортируемом логе), один раз за процесс: иначе
      // заблокированный конфиг не виден в логе пользователя.
      _logBuildProblemOnce('generateConfig: skipped — config locked in Debug '
          'API settings (config_locked_for_debug=true), the saved config is '
          'used as is', error: false);
      // §254 — не дать залипшему DetourCycle прошлой генерации показать
      // ложный sheet и отменить старт с запиненным конфигом.
      _lastFatalIssues = const [];
      return null;
    }
    _busy = true;
    _lastError = null;
    _lastFatalIssues = const [];
    notifyListeners();
    // §360/§667 Р5 — поколение dirty на момент, с которого `_generate` начнёт
    // читать входы. Мутация, прилетевшая ПОКА мы генерируем (toggle подписки
    // на Servers, правка Routing, var, тумблер — любой источник), в этот
    // конфиг уже не попала: гасить по ней `configDirty` — значит молча
    // выбросить изменение до следующей случайной мутации. До §667 сверялся
    // только состав источников (`_compositionSignature`), правки вне состава
    // терялись (Д6); поколение покрывает всё по построению — каждый подъём
    // флага его инкрементирует.
    try {
      // §652 (б) — включённые подписки без узлов (выключенные на старте и
      // включённые мимо [toggleAt], например Debug API `PATCH enabled`)
      // догружаются из кэша ДО снимка: регидрация флаг не поднимает.
      await _hydrateEnabledEntries();
      final generation = SettingsStorage.configDirtyGeneration;
      final quiet = !SettingsStorage.configDirtyVisible;
      // Записи самой сборки (сиды, DNS-листы, generatedVars) — в зоне «своих»
      // записей: поколение они не двигают.
      // §515 — сборка пишет от имени владельца сцены: после смены слота её
      // первое же чтение хранилища обрывается, чужие DNS-листы и сиды в
      // кэш цели не попадают.
      final config = await SettingsStorage.runAsSceneOwner(() => !stale,
          () => SettingsStorage.withoutDirtyBump(_generate));
      // 781 — сцену переписали, пока шла сборка (восстановление бэкапа):
      // конфиг собран из прежнего снимка. Не отдавать его на запись и флаг
      // не гасить — пересоберёт новый контроллер.
      if (stale) throw const StaleSceneOwnerError();
      _lastGeneratedConfig = config;
      _lastBuildQuiet = quiet;
      // Записи этой сборки — на диск вместе с её конфигом, когда тот
      // сохранится (`saveParsedConfig`, проход без окна).
      final records = BuildRecords.capture(
        warningsByTag: _lastBuildWarningsByTag,
        sourceCodes: _lastSourceBuildCodes,
        tagMap: _lastTagMap,
        groupMap: _lastGroupTagMap,
        lists: [for (final e in _entries) e.list],
      );
      SettingsStorage.afterCommit(
          () => BuildRecordsStore.stage(config, records));
      // Задача 811 — ручные группы этой сборки с выбором в настройках: их
      // засеет сохранение конфига после смены слота или восстановления
      // бэкапа. Считаются только тогда.
      final groupTags = _lastGroupTagMap.keys.toList();
      SettingsStorage.afterCommit(
          () => PendingGroupPicks.stageBuild(config, () => [
                for (final g in groupTags)
                  if (storedGroupMember(g) != null) g,
              ]));
      _lastLoggedBuildProblem = null;
      // §707 итер. 9 — итоговые теги узлов с полями Taildrop: теги этой
      // сборки (с суффиксом дедупа), в зеркало boxvpn_boot.
      final taildropLists = [for (final e in _entries) e.list];
      final taildropTags = _lastTagMap;
      SettingsStorage.afterCommit(() =>
          unawaited(pushTaildropTags(taildropLists, emitted: taildropTags)));
      // Теги автогрупп Направлений этой сборки — службе (автосмена узла).
      SettingsStorage.afterCommit(() => unawaited(pushDirectionAutoTags()));
      if (SettingsStorage.configDirtyGeneration == generation) {
        configDirty = false;
      } else {
        AppLog.I.info(
            '§360: settings changed during rebuild — configDirty kept');
      }
      return config;
    } on StaleSceneOwnerError {
      AppLog.I.warning('workspaces: config build dropped — controller from '
          'generation $_bornGeneration');
      return null;
    } catch (e) {
      // Статистика: конфигурация не собралась. Проба правки не в счёт — за
      // ней идёт обычная сборка.
      if (!SettingsStorage.inDraft) usageEvent(1300, split: true);
      _lastError = humanizeError(e);
      // 797 — сбой сборки в экспортируемый лог (раньше — только снек).
      _logBuildProblemOnce(
          'generateConfig: config build failed: ${_lastError!.renderEn()}',
          error: true);
      // §254 — сохранить структуру fatal-issues для UI (DetourCycle → sheet).
      if (e is FatalValidationException) _lastFatalIssues = e.issues;
      return null;
    } finally {
      _busy = false;
      _progressMessage = null;
      notifyListeners();
    }
  }

  /// §435 — native `Context.filesDir` для `state_directory` узлов Tailscale.
  /// Кэшируется только успешный ответ (в юнит-тестах канала нет → пусто).
  static String? _filesDirCache;

  /// §445 — корень каталогов состояния Tailscale для тестов (без native-канала).
  @visibleForTesting
  static set debugTailscaleStateRoot(String? root) => _filesDirCache = root;

  /// §445 — ответ «ядро остановлено» для тестов; `null` — native-статус.
  @visibleForTesting
  static Future<bool> Function()? debugCoreStopped;

  /// §445 — ядро остановлено: native-статус `Stopped`. Ошибка канала —
  /// считается поднятым: каталоги состояния не удаляются.
  static Future<bool> _coreStopped() async {
    final override = debugCoreStopped;
    if (override != null) return override();
    try {
      final status = await BoxVpnClient().getVpnStatus();
      return status == TunnelStatus.disconnected ||
          status == TunnelStatus.revoked;
    } catch (_) {
      return false;
    }
  }

  /// §445 — индекс каталогов состояния Tailscale перед сборкой: имена
  /// каталогов узлов слота `current`, миграция, сироты. `null` — корня нет
  /// или индекс недоступен (имя по финальному тегу).
  Future<Map<NodeSpec, String>?> _prepareTailscaleState(
      String root, List<ServerList> lists) async {
    if (root.isEmpty) return null;
    // Индекс каталогов — файл, и пустые каталоги он чистит: проба правки его
    // не ведёт ([SubscriptionController.draftConfigIsFinal]).
    if (SettingsStorage.inDraft) return null;
    try {
      final m = await WorkspaceStore.I.readManifest();
      return await TailscaleStateStore.I.prepareForBuild(
        root: root,
        slot: m.current,
        slotNames: m.names,
        lists: lists,
        coreStopped: _coreStopped,
      );
    } catch (e) {
      AppLog.I.warning('Tailscale state index unavailable: $e');
      return null;
    }
  }

  /// §445 — операция реестра над записями каталогов состояния Tailscale
  /// (переименование, перенос, удаление узла или источника).
  Future<void> _relinkTailscaleState(
    List<ServerList> before,
    List<ServerList> after,
    Map<NodeSpec, NodeSpec> renamed,
  ) async {
    if (!hasTailscaleNodes(before) && !hasTailscaleNodes(after)) return;
    if (SettingsStorage.inDraft) {
      SettingsStorage.afterCommit(
          () => unawaited(_relinkTailscaleState(before, after, renamed)));
      return;
    }
    final root = await _tailscaleStateRoot();
    if (root.isEmpty) return;
    try {
      final m = await WorkspaceStore.I.readManifest();
      await TailscaleStateStore.I.relink(
        root: root,
        slot: m.current,
        slotNames: m.names,
        before: before,
        after: after,
        renamed: renamed,
        coreStopped: _coreStopped,
      );
    } catch (e) {
      AppLog.I.warning('Tailscale state relink failed: $e');
    }
  }
  Future<String> _tailscaleStateRoot() async {
    final cached = _filesDirCache;
    if (cached != null) return cached;
    try {
      final native = await BoxVpnClient().getFilesDir();
      if (native != null && native.isNotEmpty) {
        _filesDirCache = native;
        return native;
      }
    } catch (_) {
      // Канал недоступен (тесты, ранний старт) — без корня.
    }
    return '';
  }

  /// §578/§656 — поле записи узла [flag] своего сервера ([memberIndex] null)
  /// или члена папки (TEMPLATE_LANG §6.6). Хранится только `true`; правка
  /// помечает конфиг грязным через [_persist], как соседние правки записи.
  Future<UiMsg?> setNodeRecordFlag(
      int index, int? memberIndex, NodeRecordFlag flag, bool value) async {
    if (index < 0 || index >= _entries.length) {
      return const ErrMsg(ErrKey.serverNotFound);
    }
    final entry = _entries[index];
    final list = entry.list;
    if (memberIndex == null) {
      if (list is! UserServer) return const ErrMsg(ErrKey.serverNotFound);
      if (flag.ofServer(list) == value) return null;
      entry._replaceList(flag.onServer(list, value));
    } else {
      if (list is! FolderServers) return const ErrMsg(ErrKey.notAFolder);
      if (memberIndex < 0 || memberIndex >= list.members.length) {
        return const ErrMsg(ErrKey.serverNotFound);
      }
      final members = [...list.members];
      if (flag.ofMember(members[memberIndex]) == value) return null;
      members[memberIndex] = flag.onMember(members[memberIndex], value);
      entry._replaceList(list.copyWith(members: members));
    }
    // §707 итер. 9 — поля Taildrop в конфиг не идут: конфиг не грязнеет,
    // множества тегов уходят в зеркало сразу (без пересборки).
    await _persist(keepDirtyFlag: !flag.inConfig);
    if (!flag.inConfig) {
      final lists = [for (final e in _entries) e.list];
      final tags = _lastTagMap;
      if (SettingsStorage.inDraft) {
        SettingsStorage.afterCommit(
            () => unawaited(pushTaildropTags(lists, emitted: tags)));
      } else {
        await pushTaildropTags(lists, emitted: tags);
      }
    }
    notifyListeners();
    return null;
  }

  Future<String> _generate() async {
    AppLog.I.info('Generating config...');
    _progressMessage = const SubStatusBuildingConfig();
    notifyListeners();

    // §565 / задача 570 — выбор члена групп ручного рода подписки
    // (`groupDefaults`) накладывается на копии узлов только для сборки.
    // Обратная карта сборки ниже возвращается к узлам-оригиналам: по ней
    // экраны и страховка ищут узел в `_entries` равенством.
    final originals = Map<NodeSpec, NodeSpec>.identity();
    final lists = <ServerList>[];
    for (final e in _entries) {
      final l = e.list;
      if (l is SubscriptionServers && l.groupDefaults.isNotEmpty) {
        final applied = l.withGroupDefaultsApplied();
        for (var k = 0; k < l.nodes.length; k++) {
          originals[applied.nodes[k]] = l.nodes[k];
        }
        lists.add(applied);
      } else {
        lists.add(l);
      }
    }
    // §435 — корень `state_directory` узлов Tailscale: native filesDir
    // (кэш на процесс, как у §316; без канала — пусто, поле не пишется).
    final tailscaleStateRoot = await _tailscaleStateRoot();

    // §644 — первый seed дефолтных пресетов, если его ещё не было (сборка
    // до первого открытия Routing); §578 — разовый шаг: поздний дефолтный
    // пресет (`tailscale`) у пользователя с уже засеянными дефолтами.
    await SettingsStorage.seedDefaultPresets();
    await SettingsStorage.seedLateDefaultPresets();

    // §674 — тот же снимок хранилища читает превью пула Направлений.
    final settings = await readStoredBuildSettings(
      tailscaleStateRoot: tailscaleStateRoot,
      // §445 — имена каталогов из индекса (стабильны при переименовании).
      tailscaleStateDirs:
          await _prepareTailscaleState(tailscaleStateRoot, lists),
    );

    final result = await buildConfig(lists: lists, settings: settings);
    _lastTagMap = originals.isEmpty
        ? result.nodeByEmittedTag
        : {
            for (final e in result.nodeByEmittedTag.entries)
              e.key: originals[e.value] ?? e.value,
          };
    _groupDefaultsPending = false;
    _lastGroupTagMap = result.groupByEmittedTag;
    _lastBuildWarningsByTag = result.nodeBuildWarningsByEmittedTag;
    _lastSourceBuildCodes = result.sourceBuildCodes;
    _buildRecordsGen++;
    // §704 — до проверки fatal: при отказе миксина форма должна видеть базу.
    _lastConfigBeforeMixins = result.configBeforeMixins ?? result.config;

    // Записываем обратно то, что buildConfig сгенерил (clash_api/secret на
    // первом запуске). GUI не обязано знать про этот механизм — достаточно
    // пройти по `generatedVars` и сохранить.
    for (final e in result.generatedVars.entries) {
      await SettingsStorage.setVar(e.key, e.value);
    }

    final outs = (result.config['outbounds'] as List?)?.length ?? 0;
    final eps = (result.config['endpoints'] as List?)?.length ?? 0;
    AppLog.I.info('Config built: $outs outbounds + $eps endpoints, ${lists.length} lists');
    for (final w in result.emitWarnings) {
      AppLog.I.warning(w);
    }
    // §141 P0.1 — fatal-валидация теперь блокирующая (контракт `validation.dart`
    // «Fatal → UI отказывается запускать VPN»). Раньше issues только логировались,
    // а битый configJson всё равно возвращался → доезжал до save/ядра. Бросаем
    // исключение ПОСЛЕ записи generatedVars (clash_api/secret уже персистнуты —
    // безвредно), но ДО возврата json: `generateConfig`-catch выставит
    // `_lastError` и вернёт null, все callsite сделают skip-save.
    if (result.validation.hasFatal) {
      // Отказ сборки — тоже итог: прежний результат всплывашки не держится.
      _setRuleTargets(const [], null, const []);
      final fatal = result.validation.fatal;
      for (final issue in fatal) {
        AppLog.I.error('Validation: ${issue.renderEn()}');
      }
      throw FatalValidationException(fatal);
    }
    // §274 — пустые Направления (фильтр отсёк все ноды) → транзиентный SnackBar
    // на Home. Только успешная сборка: при fatal юзер получает свой sheet,
    // дублировать шум не надо.
    _directionsWithoutNodes = result.directionsWithoutNodes;
    if (_directionsWithoutNodes.isNotEmpty) {
      _directionsWithoutNodesStamp++;
      notifyListeners();
    }
    _setRuleTargets(result.droppedRuleTargets, result.routeFinalMissing,
        result.droppedDnsDetours, result.capturedTargets);
    _templateWarnings = result.templateWarnings;
    if (_templateWarnings.isNotEmpty) {
      _templateWarningsStamp++;
      notifyListeners();
    }
    // §771 — карта «запись конфига → правило вкладки Rules» рядом с конфигом:
    // по ней вкладка раскладывает счётчики срабатываний ядра.
    await RuleOriginsStore.save(result.config, result.ruleOrigins);
    return result.configJson;
  }

  Future<bool> _fetchEntry(int index, {UpdateTrigger? trigger}) async {
    if (index < 0 || index >= _entries.length) return false;
    return _fetchEntryByRef(_entries[index], trigger: trigger);
  }

  /// Fetch по ссылке на entry, а не индексу. Защищает от race conditions:
  /// если между добавлением entry и `await _persist` подмешался ещё один
  /// `addFreeList` / `addFromInput`, индекс уже сместился, но ссылка валидна.
  ///
  /// Записывает `lastUpdateAttempt` (всегда) и `lastUpdateStatus` (ok|failed)
  /// в `SubscriptionServers` и сразу персистит — чтобы AutoUpdater после
  /// рестарта app не пытался обновить ту же подписку через 5 секунд.
  ///
  /// §331 (ревью) — возвращает «состав узлов изменился»: true ТОЛЬКО при
  /// успешном фетче с новым составом (см. `_compositionKey`). Скипы, фейлы и
  /// «тот же список» → false. Контракт для гейта реакции в AutoUpdater.
  ///
  /// §603 — [prefetched]: готовый ответ (тело + заголовки) вместо сетевого
  /// запроса; кэш тела тогда не перезаписывается. [onFetched] получает ответ
  /// успешного сетевого фетча (> 0 узлов) — AutoUpdater отдаёт его записям с
  /// тем же URL в том же проходе.
  ///
  /// 801 — весь путь загрузки идёт в зоне подписки: поднятый им флаг
  /// «настройки новее конфига» тихий (плашки нет), пересборка — как прежде.
  Future<bool> _fetchEntryByRef(SubscriptionEntry entry,
          {UpdateTrigger? trigger,
          FetchResult? prefetched,
          Future<FetchResult>? pending,
          bool reactHere = true,
          void Function(FetchResult fetched)? onFetched}) =>
      SettingsStorage.asSourceContentUpdate(() => _fetchEntryByRefInZone(entry,
          trigger: trigger,
          prefetched: prefetched,
          pending: pending,
          reactHere: reactHere,
          onFetched: onFetched));

  Future<bool> _fetchEntryByRefInZone(SubscriptionEntry entry,
      {UpdateTrigger? trigger,
      FetchResult? prefetched,
      Future<FetchResult>? pending,
      bool reactHere = true,
      void Function(FetchResult fetched)? onFetched}) async {
    // §652 (в) — прежние узлы нужны ниже (`oldBodies` вердиктов, ключ
    // состава): у неразобранной выключенной подписки их ещё нет, и пустой
    // список снял бы вердикты `core_rejected`, а состав всегда «менялся бы».
    // До фетча — пока кэш тела не перезаписан ответом.
    if (entry.list is SubscriptionServers) {
      await ensureHydrated(entry);
      if (stale) return false;
    }
    final list = entry.list;
    if (list is! SubscriptionServers) return false;

    // §129 — файловая подписка: источник локальный, снапшот живёт в HttpCache.
    // Автоматически перечитать файл нельзя (Вариант Б: доступ между сессиями не
    // храним). Обновление файловой — повторный разбор снапшота (§603: иначе
    // import-правила, изменённые на вкладке Filters, до перезапуска не
    // применялись); файл не перечитывается, снапшота нет → keep-previous.
    // Новый файл — только через Edit source → Choose file (updateSourceAt).
    final isFile = isFileSubscription(list.url);
    if (isFile && prefetched == null) {
      final body = await HttpCache.loadBody(list.url);
      if (body == null || body.isEmpty) {
        // §734 — раньше пропуск молчал (debug): пользователь жал Update и не
        // видел ничего. Признак [SubscriptionEntry.fileNeedsRepick] уже
        // поставила ensureHydrated выше; UI по нему просит выбрать файл.
        AppLog.I.warning('Update skipped for file subscription "${list.name}": '
            'its file is not on this device — choose it again via Edit source');
        return false;
      }
      prefetched =
          FetchResult(body, null, await HttpCache.loadHeaders(list.url) ?? {});
    }
    final pre = prefetched;
    final local = pre != null;

    // Дедупликация: если предыдущий fetch этой же подписки ещё идёт
    // (ручной refresh нажали 2 раза подряд, или manual + триггер совпали),
    // не стартуем второй HTTP. Guard снимается по успеху/фейлу в том же
    // вызове (status→ok|failed). Crash-safe: init() sweep чистит зависший
    // inProgress.
    if (list.lastUpdateStatus == UpdateStatus.inProgress) {
      AppLog.I.debug(
          'Fetch skipped — already inProgress: ${maskSubscriptionUrl(list.url)}');
      return false;
    }

    // Масированный URL (T2-3): char-truncation раньше мог оставить токен
    // в логе (провайдеры вроде `https://host/sub/<token>` укладываются в 60
    // символов). `maskSubscriptionUrl` рубит на host.
    final shortUrl = maskSubscriptionUrl(list.url);
    final triggerName = trigger?.name ?? 'manual';
    AppLog.I.info('Fetching subscription [$triggerName]: $shortUrl');
    // Задача 772 — время этапов: одна строка на обновление, только успех и
    // пустой разбор (ошибка и ранние выходы — без строки).
    RefreshTiming? timing = RefreshTiming(shortUrl);
    final attemptAt = DateTime.now();
    var compositionChanged = false;
    try {
      entry.status = const SubStatusFetching();
      entry.certCheckFailed = false;
      // Помечаем попытку до начала fetch'а, чтобы при крэше app
      // (или kill процесса) AutoUpdater всё равно увидел, что мы пробовали.
      //
      // §331 (ревью) — keepDirtyFlag: пометка попытки — чистые метаданные
      // (`lastUpdateAttempt`, `inProgress`), билдер их не читает, пересобирать
      // не из чего. Ранний вариант поднимал здесь флаг и «восстанавливал» его
      // после fetch'а — с гонкой: реальная правка юзера, сделанная ВО ВРЕМЯ
      // fetch'а (сетевые секунды), затиралась восстановлением. Не поднимаем —
      // и восстанавливать нечего, гонка исчезает по построению.
      entry._replaceList(list.copyWith(
        lastUpdateAttempt: attemptAt,
        lastUpdateStatus: UpdateStatus.inProgress,
      ));
      await _persist(keepDirtyFlag: true);
      notifyListeners();
      timing.lap('persist');

      // §289 — per-subscription идентичность (null → глобальная).
      // §302 — import-rules здесь не участвуют: применяются ниже, к уже
      // разобранным узлам.
      // §652 C — сеть (ретраи, ожидание I/O) на main, разбор ответа и
      // import-правила — в isolate.
      final fetched = pre ??
          await (pending ??
              fetchRaw(UrlSource(list.url, identity: list.identity),
                  client: httpClientForTesting));
      timing.lap('fetch', note: local ? 'local body' : null);
      // §515 — сетевые секунды это окно, в котором пользователь успевает
      // переключить пространство. Выходим до разбора результата: писать в
      // чужую сцену нечего (барьер в `_persist` поймал бы и так, но тогда
      // entry и статусы старого контроллера уехали бы в лог как «обновлено»).
      if (stale) {
        AppLog.I.warning(
            'workspaces: fetch result dropped — workspace switched: $shortUrl');
        return false;
      }
      final ruleSource = entry.list as SubscriptionServers;
      // Бюджет узлов — доля подписки и узлы со ссылками режутся в воркере.
      final budget = await _nodeBudgetInputFor(ruleSource);
      timing.lap('budget');
      final parsed = await _parseFetchedBody(
          FetchParseInput(
              fetch: fetched,
              rules: ruleSource.activeImportRules,
              quota: budget.quota,
              protected: budget.protected),
          shortUrl,
          timing: timing);
      timing.lap('parse', note: timing.parseDetail);
      // §515 / §101 — и после воркера: пространство могли переключить,
      // запись — удалить или перевести на другой источник (Edit source).
      if (stale) {
        AppLog.I.warning(
            'workspaces: fetch result dropped — workspace switched: $shortUrl');
        return false;
      }
      final afterParse = entry.list;
      if (!_entries.contains(entry) ||
          afterParse is! SubscriptionServers ||
          afterParse.url != list.url) {
        AppLog.I.debug('Fetch result dropped — entry removed or source '
            'changed while parsing: $shortUrl');
        // Плитка не должна остаться в «Fetching»: состояние записи уже
        // выставил тот, кто сменил источник.
        if (_entries.contains(entry)) {
          entry.status = SubStatusNodes(entry.list.nodes.length);
          notifyListeners();
        }
        return false;
      }
      final result = parsed.result;
      AppLog.I.info(
          'Fetched ${result.nodes.length} nodes from $shortUrl'
          '${result.meta?.profileTitle == null ? "" : " (title: ${result.meta!.profileTitle})"}');

      // §101 (R4) — HTTP 200, но тело распарсилось в 0 нод (HTML-заглушка,
      // DDoS-challenge, чужой формат). Это failure, не success: НЕ затираем
      // рабочий кеш на диске и in-memory ноды последнего удачного fetch'а.
      // Parse hint (night T3-3) диагностирует, что пришло вместо подписки.
      // Бюджет узлов — пусто после обрезки (доля 0) — не пустой ответ.
      if (parsed.totalNodeCount == 0) {
        // Статистика использования — ответ Clash запоминается и без серверов
        // (не ждётся, не бросает; обновление остаётся неуспешным).
        rememberEmptySubscriptionFormat(list.id, result.decoded, result.rawBody);
        final hint =
            diagnoseEmptyParse(result.rawBody, decoded: result.decoded);
        if (hint != null) AppLog.I.warning('Parse hint: $hint');
        AppLog.I.warning(
            'Fetch returned 0 nodes for $shortUrl — keeping previous state');
        entry.status = entry.nodeCount > 0
            ? SubStatusUpdateFailed(entry.nodeCount, zeroParsed: true)
            : SubStatusZeroNodes(hint);
        final current = entry.list as SubscriptionServers;
        entry._replaceList(current.copyWith(
          lastUpdateAttempt: attemptAt,
          lastUpdateStatus: UpdateStatus.failed,
          consecutiveFails: current.consecutiveFails + 1,
          // §561/§570 — сводка держит причины ПОСЛЕДНЕГО разбора: пустой
          // ответ объясняет себя там же, где и удачный (узлы остаются от
          // прошлого, кэш тела не перезаписан — после перезапуска сводку
          // восстановит разбор кэша).
          // Пустое тело — не отброшенная запись.
          dropped: hint == kEmptyResponseHint
              ? const []
              : summaryDropped(result.dropped),
        ));
        try {
          // §331 (ревью) — keepDirtyFlag: фейл-статус — метаданные, состав
          // узлов не менялся. Без гейта каждый неудачный фетч (провайдер лёг,
          // авиарежим) поднимал синюю плашку «Settings changed» — раз в час,
          // на конфиге, который никто не трогал.
          await _persist(keepDirtyFlag: true);
        } catch (e) {
          // §101 review: persist-фейл не должен уйти в общий catch — там
          // consecutiveFails инкрементится повторно и haptic дублируется.
          // In-memory состояние уже корректно; теряем только запись на диск.
          AppLog.I.error(
              'Persist failed after empty fetch: ${humanizeError(e).renderEn()}');
        }
        if (trigger == UpdateTrigger.manual) HapticService.I.onFetchError();
        usageEvent(1200, split: true); // статистика: подписка не обновилась
        // §047 — outgoing subscription event (gated, default OFF, throttled).
        AutomationEventEmitter.I
            .emitSubRefreshFailed(shortUrl, '0 nodes parsed');
        notifyListeners();
        timing.lap('after');
        AppLog.I.debug(timing.render(result: '0 nodes'));
        return false;
      }

      // Кешируем сырое тело и заголовки на диск для офлайн-реактивации после
      // перезапуска (см. `_rehydrateFromCache`) и для Source-вкладки (fallback).
      // §219 — трекаем future для детерминированного await в тестах.
      // §603 — готовый ответ (снапшот файловой / ответ того же URL в проходе)
      // уже лежит в кэше под этим URL: перезаписывать нечем.
      if (!local) {
        final saveFuture =
            HttpCache.save(list.url, result.rawBody, result.headers);
        lastCacheSaveForTesting = saveFuture;
        unawaited(saveFuture);
        onFetched?.call(FetchResult(result.rawBody, null, result.headers));
      }
      final warnNodes = result.nodes.where((n) => n.warnings.isNotEmpty).length;
      if (warnNodes > 0) {
        AppLog.I.warning('$warnNodes nodes with warnings (XHTTP fallback etc.)');
      }
      entry.nodeCount = result.nodes.length;
      final detours = result.nodes.where((n) => n.chained != null).length;
      entry.status = SubStatusNodes(result.nodes.length, detours: detours);
      // Статистика использования — вид ответа (не ждётся, не бросает).
      rememberSubscriptionFormat(list.id, result.decoded,
          headers: local ? null : result.headers);

      final current = entry.list as SubscriptionServers;
      final nextName = current.name.isEmpty && result.meta?.profileTitle != null
          ? result.meta!.profileTitle!
          : current.name;
      // §647 — первое непустое имя при пустом префиксе: префикс из эмодзи
      // имени. Ровно один раз — у названной подписки (в том числе с
      // очищенным пользователем префиксом) ветка не срабатывает. Пишем мимо
      // relinkServerTagPrefix: на новый префикс ещё никто не ссылается.
      final firstName = current.name.isEmpty && nextName.isNotEmpty;
      final nextPrefix = firstName && current.tagPrefix.isEmpty
          ? _autoTagPrefixForName(nextName, selfId: current.id)
          : current.tagPrefix;

      // §129/§685 — семантика интервала:
      //   -1 = «Don't auto-update»;
      //    0 = «As subscription» — действует серверный profile-update-interval
      //        (из `meta`), без заголовка 24 ч;
      //   >0 = обновлять раз в N часов; сервер выбор НЕ перезаписывает.
      //   Правило — [nextUpdateIntervalHours] / [effectiveUpdateIntervalHours].
      final nextInterval = nextUpdateIntervalHours(current.updateIntervalHours);
      // §302 — import-rules применяем к УЖЕ РАЗОБРАННЫМ узлам (их emit-JSON):
      // REPLACE патчит узел (`patchedJson` → уходит в конфиг), DISABLE даёт
      // identity-хеши для §283. Делаем это ДО GC ниже, чтобы GC (now -
      // lastSeen = 0 ≤ TTL) свежие пометки не снял: правило — источник истины
      // и переставляется на КАЖДОМ refresh.
      //
      // Хеш считается ПОСЛЕ патча, тем же путём, что у билдера (обе стороны —
      // `nodeIdentityHash` того же инстанса), поэтому пометка гарантированно
      // совпадает с узлом, который билдер увидит.
      final ruleNow = DateTime.now();
      // §652 C — правила применены в воркере по снимку на старте разбора.
      // Сменились, пока он работал (вкладка Filters), — применяем текущие
      // заново на main: прогон стартует с чистого узла (§307).
      final ruleMarks = identical(current.importRules, ruleSource.importRules) &&
              current.importRulesEnabled == ruleSource.importRulesEnabled
          ? parsed.ruleMarks
          : applyRulesToNodes(result.nodes, current.activeImportRules);

      // §400 (IDENTITY.md §5.1) — миграция legacy-ключей: отметки, записанные
      // до перехода на тег, опознаются по форме 64-hex и переезжают на
      // идентичность узла с тем же содержимым. Гоняем по ПОЛНОМУ свежему
      // списку (до GC и до фильтра выключенных: legacy-ключ опознаётся именно
      // по выключенному узлу) и ДО GC — иначе GC снёс бы ещё не переехавший
      // ключ как «не встреченный в теле».
      final migrated =
          migrateLegacyDisabledKeys(current.disabledHashes, result.nodes);

      // §283 — GC отметок disable ТОЛЬКО здесь (успешный сетевой fetch =
      // единственный сигнал «нода ушла из подписки»; failed fetch и
      // регидрация из кэша состав не проясняют; §603 — повторный разбор
      // снапшота file:-подписки тоже, GC для неё пропускаем). Хеш свежих нод
      // считаем лишь когда есть что чистить.
      final freshIdentities = sourceDisableKeys(result.nodes).values.toSet();
      final baseDisabled =
          isFile || (migrated.isEmpty && ruleMarks.disable.isEmpty)
          ? migrated
          : gcDisabledHashes(
              migrated,
              freshIdentities,
              updateIntervalHours: effectiveUpdateIntervalHours(
                  nextInterval, result.meta?.updateIntervalHours),
              now: ruleNow,
            );
      // §332 — итог правил поверх GC (правило > GC): ENABLE снимает отметки
      // (включая ручные §283), DISABLE ставит.
      final nextDisabled = applyRuleMarks(
        baseDisabled,
        enable: ruleMarks.enable,
        disable: ruleMarks.disable,
        now: ruleNow,
      );
      // Фича 478 / PARSING_PRINCIPLES §9.4 — вердикт привязан к ТЕЛУ узла: здесь старое и
      // новое тела доступны одновременно. Тело то же → вердикт держится;
      // тело изменилось ИЛИ старого тела нет (кэш пуст) → вердикт снимается
      // И узел включается обратно. Обновление ядра вердикты НЕ сбрасывает.
      final gcWarnings = gcNodeWarnings(
        current.nodeWarnings,
        nextDisabled,
        freshIdentities,
      );
      final verdicts = refreshSubscriptionVerdicts(
        disabled: nextDisabled,
        warnings: gcWarnings,
        oldBodies: bodiesByIdentity(current.nodes),
        newBodies: bodiesByIdentity(result.nodes),
      );
      // Фича 478 — уцелевшие вердикты дописываем на свежеразобранные узлы.
      stampStoredVerdicts(result.nodes, verdicts.warnings);
      // Новый узел, входящий в чужую сеть, — выключенным. После вердиктов:
      // снятый вердикт относился к прежнему узлу под этим именем.
      final admitted = admitNetworkNodes(
        nodes: result.nodes,
        previous: current.nodes,
        disabled: verdicts.disabled,
        known: isFile || current.networkNodes == null
            ? current.networkNodes
            : gcDisabledHashes(current.networkNodes!, freshIdentities,
                updateIntervalHours: effectiveUpdateIntervalHours(
                    nextInterval, result.meta?.updateIntervalHours),
                now: ruleNow),
        now: ruleNow,
        keepOn: ruleMarks.enable,
      );

      final next = current.copyWith(
        name: nextName,
        tagPrefix: nextPrefix,
        meta: result.meta,
        // §603 — файловая: источник не перечитывался, «обновлено» не сдвигаем.
        lastUpdated: isFile ? current.lastUpdated : DateTime.now(),
        lastUpdateAttempt: attemptAt,
        lastUpdateStatus: UpdateStatus.ok,
        lastNodeCount: result.nodes.length,
        totalNodeCount: parsed.totalNodeCount,
        consecutiveFails: 0,
        updateIntervalHours: nextInterval,
        disabledHashes: admitted.disabled,
        networkNodes: admitted.known,
        nodeWarnings: verdicts.warnings,
        dropped: summaryDropped(result.dropped),
        nodes: result.nodes,
      );
      entry._replaceList(next);
      entry._budgetQuota = budget.quota;
      // §331 — состав узлов тот же ⇒ пересобирать конфиг не из чего, синюю
      // плашку «Settings changed» не поднимаем. На диск пишем всё равно:
      // last_updated / last_update_attempt / GC-отметки обновиться должны.
      //
      // Что входит в «состав» — ровно то, что видит билдер: identity-хеши
      // узлов В ПОРЯДКЕ следования (порядок значим — от него зависят
      // номера дедупа allocateTag и порядок в пулах) плюс набор disable-отметок
      // (§283: снятая/поставленная отметка меняет, что эмитится, при том же
      // списке узлов). Всё прочее в подписке — метаданные, конфиг от них не
      // зависит.
      final sameComposition = _compositionKey(current.nodes, current.disabledHashes.keys) ==
          _compositionKey(result.nodes, admitted.disabled.keys);
      // §349 — выключенная подписка в конфиг не эмитится (билдер пропускает
      // `!list.enabled`): её состав на конфиг не влияет, флаг не поднимаем.
      // Иначе §337 («обновлять выключенные») давал ложную синюю плашку на
      // каждом проходе с новым составом — пересборке нечего менять. При
      // включении подписки dirty поднимет сам тоггл enabled.
      final affectsConfig = current.enabled;
      // Единственный persist фетч-пути, которому ПОЗВОЛЕНО поднять флаг — и
      // только при реально изменившемся составе. Все остальные (попытка,
      // фейлы, sweep) — метаданные с keepDirtyFlag: true, поэтому никакого
      // «запомнить и восстановить» здесь больше нет (см. историю §331: у
      // restore-варианта была гонка с правками юзера во время fetch'а).
      timing.lap('apply');
      await _persist(keepDirtyFlag: sameComposition || !affectsConfig);
      timing.lap('save');
      compositionChanged = !sameComposition;
      if (sameComposition) {
        AppLog.I.debug('§331: composition unchanged for $shortUrl');
      }
      // §331 — ручной ⟳ идёт сюда, минуя `AutoUpdater.maybeUpdateAll`, поэтому
      // реакцию подписки (`onUpdateAction`) применяем здесь сами. Только при
      // РЕАЛЬНО изменившемся составе: иначе кнопка «обновить» на неизменной
      // подписке рвала бы туннель на 3 секунды ни за что.
      //
      // Авто-триггеры реакцию получают в `maybeUpdateAll` — там она
      // агрегируется за весь проход (один reload на N подписок, а не N).
      // §349 — и реакция только для включённой: выключенная не в конфиге,
      // пересборка/reload ей нечего применять (зеркало гейта auto_updater).
      if (reactHere &&
          trigger == UpdateTrigger.manual &&
          !sameComposition &&
          affectsConfig) {
        switch (next.onUpdateAction) {
          case SubscriptionOnUpdateAction.reload:
            await _autoUpdater?.applyReaction(reload: true);
          case SubscriptionOnUpdateAction.rebuild:
            await _autoUpdater?.applyReaction(reload: false);
          case SubscriptionOnUpdateAction.none:
            break;
        }
        timing.lap('reaction', note: next.onUpdateAction.name);
      }
      // Haptic только на user-инициированные fetch'и — auto/periodic тихие.
      if (trigger == UpdateTrigger.manual) HapticService.I.onFetchSuccess();
      // §047 — outgoing subscription event (gated, default OFF). delta =
      // прирост нод относительно прошлого успешного fetch'а. sub_id = masked
      // host (стабильный, не утекает токен).
      AutomationEventEmitter.I.emitSubRefreshed(
        shortUrl,
        result.nodes.length,
        result.nodes.length - current.lastNodeCount,
      );
    } catch (e) {
      timing = null;
      if (trigger != UpdateTrigger.manual && isNoConnection(e)) {
        AppLog.I.warning('No connection: $shortUrl was not downloaded. '
            'The app will try again');
        AppLog.I.debug('Fetch failed for $shortUrl: $e');
      } else {
        AppLog.I.error('Fetch failed for $shortUrl: $e');
      }
      entry.certCheckFailed = '$e'.contains('CERTIFICATE_VERIFY_FAILED');
      entry.status = entry.nodeCount > 0
          ? SubStatusUpdateFailed(entry.nodeCount, reason: humanizeError(e))
          : PrefixedMsg(ErrPrefix.error, RawMsg('$e'));
      // Записываем factual fail-статус: nodes/lastUpdated сохраняем
      // (последнее успешное состояние), но lastUpdateAttempt + status=failed
      // обновляем — чтобы AutoUpdater видел fail и считал в `_failCounts`.
      final current = entry.list;
      if (current is SubscriptionServers) {
        entry._replaceList(current.copyWith(
          lastUpdateAttempt: attemptAt,
          lastUpdateStatus: UpdateStatus.failed,
          consecutiveFails: current.consecutiveFails + 1,
        ));
        // §331 (ревью) — keepDirtyFlag: как в empty-parse ветке выше — фейл
        // пишет только метаданные, синяя плашка от него не законна.
        await _persist(keepDirtyFlag: true);
      }
      if (trigger == UpdateTrigger.manual) HapticService.I.onFetchError();
      usageEvent(1200, split: true); // статистика: подписка не обновилась
      // §047 — outgoing subscription event (gated, default OFF; throttled
      // 1/min на sub_id в эмиттере, чтобы network-outage не заспамил Tasker).
      AutomationEventEmitter.I
          .emitSubRefreshFailed(shortUrl, humanizeError(e).renderEn());
    }
    notifyListeners();
    if (timing != null) {
      timing.lap('notify');
      AppLog.I.debug(timing.render());
    }
    return compositionChanged;
  }

  Future<void> persistSources() async {
    configDirty = true;
    await _persist();
  }

  /// Задача 820 — единая точка правки свёртки папки или подписки. Новое имя
  /// группы переписывает все ссылки на прежнее (NODE_LINK §6); смена режима
  /// ссылок не трогает. Снятие свёртки (790, 27.12.2026) переводит правила,
  /// `route_final` и DNS с группы на [to]; включение ставит группу в
  /// Направления, где стояли серверы источника ([_includeReplaceGroup]).
  Future<void> setSourceReplace(SubscriptionEntry entry, SourceReplace? next,
      {String to = 'vpn-1'}) async {
    final before = entry.replace;
    if (before != null && next == null) {
      final gone = await replaceTagsAt(_entries.indexOf(entry));
      await _checkReplacement(gone, to);
      entry.replace = null;
      if (!stale) {
        await _retargetDeleted(gone, to);
        await _dropReplaceIncludes(gone);
      }
      await persistSources();
      notifyListeners();
      return;
    }
    // Имена серверов считаются до замены: в Направлениях стояли они.
    if (before == null && next != null && !stale && entry.enabled) {
      await _includeReplaceGroup(entry, next);
    }
    entry.replace = next;
    final moves = await _replaceMoves(entry, before, next);
    if (moves.isNotEmpty && !stale) {
      for (final e in _entries) {
        final healed = retargetDetourRefs(e.list, moves).healed;
        if (healed != null) e._replaceList(healed);
      }
      await SettingsStorage.retargetReplaceRefs(moves);
      _chainsRelinked = true;
      _replaceRenames.add(moves);
      AppLog.I.info('Source group renamed: ${moves.length} name(s), '
          'references follow');
    }
    await persistSources();
    notifyListeners();
  }

  /// Имена группы источника [entry], за которыми идут ссылки: старое → новое.
  /// `<tag>-auto` — только если режим both и до, и после. Не переписываются:
  /// прежнее имя, которое носит ещё кто-то (ссылки остаются ему), и новое,
  /// занятое другим корневым именем (ссылка ушла бы на чужую цель,
  /// NODE_LINK §6 п. 3). Сервер-тёзка имени не держит: сборка даёт ему
  /// суффикс.
  Future<Map<String, String>> _replaceMoves(SubscriptionEntry entry,
      SourceReplace? before, SourceReplace? after) async {
    if (before == null || after == null) return const {};
    final from = before.tag.trim();
    final to = after.tag.trim();
    if (from.isEmpty || to.isEmpty || from == to) return const {};
    final others = await _rootNamesExcept(entry);
    if (after.names.any(others.contains)) return const {};
    return {
      if (!others.contains(from)) from: to,
      if (before.mode == ReplaceMode.both &&
          after.mode == ReplaceMode.both &&
          !others.contains(before.autoTag))
        before.autoTag: after.autoTag,
    };
  }

  /// Переименования групп источников за жизнь контроллера, по порядку: экран
  /// с буфером, открытый до переименования, догоняет их от своей отметки
  /// [replaceRenameMark], иначе его запись вернула бы прежнее имя.
  final List<Map<String, String>> _replaceRenames = [];

  int get replaceRenameMark => _replaceRenames.length;

  Direction followReplaceRenames(Direction d, {required int since}) =>
      _replaceRenames.skip(since).fold(d, retargetDirectionNames);

  /// §439 (D-113) — префикс одиночного сервера — часть его корневого адреса
  /// (`{tag: префикс + тег}`): смена [oldPrefix] на текущий переписывает
  /// ссылки на его узлы. У папки и подписки префикс адрес не меняет
  /// (NODE_LINK §6 п. 2), но входит в финальный тег сервера папки: за ним идут
  /// правила и DNS (задача 790), а занятое имя сменяется свободным (§3,
  /// контракт 1.1.236). У подписки — no-op.
  Future<void> relinkServerTagPrefix(
      SubscriptionEntry entry, String oldPrefix) async {
    if (entry.list.tagPrefix == oldPrefix) return;
    final names = entry.list is FolderServers
        ? await _serverNamesNow(subscriptions: true)
        : null;
    // Пока читались корневые имена, запись могла сдвинуться или смениться.
    final index = _entries.indexOf(entry);
    if (index < 0) return;
    final before = _lists();
    var freed = const <NodeSpec, NodeSpec>{};
    switch (entry.list) {
      case SubscriptionServers():
        return;
      case final UserServer list:
        before[index] = list.copyWith(tagPrefix: oldPrefix);
      case final FolderServers list:
        before[index] = list.copyWith(tagPrefix: oldPrefix);
        freed = _freePrefixedNames(
            entry, list, names!((l, _) => l.id == list.id));
    }
    final change = await _relink(before, renamed: freed);
    if (change == null && freed.isEmpty) return;
    await _persist();
    notifyListeners();
  }

  /// Обновляет inline-узлы `UserServer` из нового списка URI/JSON строк.
  /// §456 — [nameHint]: переименование (поле Tag редактора); текст источника
  /// не меняется. `null` — имя берётся из изменённого текста или остаётся.
  ///
  /// §603 — источник, из которого не разобрался ни один узел, не пишется:
  /// запись остаётся прежней, возвращается ошибка (как у члена папки,
  /// [updateMemberAt]). `null` — записано.
  ///
  /// §722 — [dialect]: вид нового текста из классификации входа; не задан —
  /// вход, вид определяет движок.
  ///
  /// Имя занято другим своим сервером, папкой или корнем — запись не
  /// пишется, возвращается [ServerNameTaken] (NODE_LINK §3).
  @override
  Future<UiMsg?> updateConnectionAt(int index, List<String> connections,
      {String? nameHint, SourceDialect? dialect}) async {
    if (index < 0 || index >= _entries.length) {
      return const ErrMsg(ErrKey.serverNotFound);
    }
    final list = _entries[index].list;
    if (list is! UserServer) return const ErrMsg(ErrKey.serverNotFound);

    // §722 — источник своего сервера в своём диалекте (документ —
    // документом); вид пишется из классификации входа.
    final sources = [for (final c in connections) storedSourceOf(c)];
    final nodes = <NodeSpec>[];
    for (final c in sources) {
      final decoded = decode(c);
      nodes.addAll(parseAll(decoded, own: true));
    }
    if (nodes.isEmpty) return const ErrMsg(ErrKey.memberParseKeepCurrent);
    // §456 — имя записи: явное переименование, иначе новое имя из текста,
    // иначе прежнее.
    final name = nameHint ??
        nameWrittenByEdit(list.rawBody, sources.join('\n')) ??
        (list.nodes.isEmpty ? list.nameHint : list.nodes.first.tag);
    nodes.first.applyRecordName(name);
    final refused = await _nameTaken(list, nodes.first,
        except: (l, _) => l.id == list.id);
    if (refused != null) return refused;
    // Пока читались занятые имена, запись могла сдвинуться или смениться.
    index = _entries.indexWhere((e) => identical(e.list, list));
    if (index < 0) return const ErrMsg(ErrKey.serverNotFound);
    final before = _lists();
    // Фича 478 / PARSING_PRINCIPLES §9.4 п. 1 — человек правил тело ручного сервера:
    // вердикт ядра привязан к ТЕЛУ и на изменённом теле недействителен.
    // Запись стирается И узел включается обратно — тем же составом полей,
    // что у ручного включения (`enableNodeByCoreTag`). У `UserServer` узел
    // один, сравниваем первый: остальные — секции того же документа.
    final dropVerdictByEdit = verdictDroppedByEdit(
      warnings: list.warnings,
      before: list.nodes.isEmpty ? null : list.nodes.first,
      after: nodes.isEmpty ? null : nodes.first,
    );
    final next = list.copyWith(
      // §243 — displayName у UserServer name игнорирует (legacy v2.11.0 мог
      // записать туда имя файла); при пересохранении затираем совсем.
      name: '',
      rawBody: sources.join('\n'),
      dialect: dialect ?? sourceDialectOf(sources.join('\n')),
      nodes: nodes,
      enabled: dropVerdictByEdit ? true : null,
      warnings: dropVerdictByEdit ? dropVerdict(list.warnings) : null,
      // §575 — секции из документа в запись не пишутся; прежние секции
      // записи остаются как были.
    );
    _entries[index]._replaceList(next);
    _entries[index].nodeCount = nodes.length;
    _entries[index].status = const SubStatusJsonOutbound();
    // §439 (D-113) — переименование корневого узла правкой тела переписывает
    // ссылки на него; узлы сопоставляются по месту в теле.
    await _relink(before, renamed: {
      for (var k = 0; k < list.nodes.length && k < nodes.length; k++)
        list.nodes[k]: nodes[k],
    });
    await _persist();
    notifyListeners();
    return null;
  }

  /// §331 — отпечаток «состава» подписки: то и только то, от чего зависит
  /// собранный конфиг. Одинаковый отпечаток ⇒ пересборка дала бы тот же
  /// результат ⇒ поднимать `configDirty` не за что.
  ///
  /// Что входит:
  /// - контент-хеши узлов с тегом, **в порядке следования** — порядок значим:
  ///   от него зависят номера `allocateTag` (`X` / `X #2`) и порядок внутри
  ///   пулов `urltest`/`selector`. Провайдер переставил узлы — это изменение;
  /// - набор disable-отметок (§283) — при том же списке узлов снятая или
  ///   поставленная отметка меняет, что билдер эмитит. Сортируем: порядок
  ///   ключей map'а сам по себе ничего не значит.
  ///
  /// Что НЕ входит и не должно: `last_updated`, `last_update_attempt`,
  /// `lastUpdateStatus`, `meta` (HTTP-заголовки, трафик, срок), `name`,
  /// `consecutiveFails`, `updateIntervalHours` — билдер их не читает.
  ///
  /// Хеши считаются от УЖЕ пропатченных §302-правилами узлов (метод зовётся
  /// после `_applyRulesToNodes`) — то есть от той формы, которую увидит
  /// билдер.
  @visibleForTesting
  static String compositionKeyForTesting(
    List<NodeSpec> nodes,
    Iterable<String> disabledHashes,
  ) =>
      _compositionKey(nodes, disabledHashes);

  static String _compositionKey(
    List<NodeSpec> nodes,
    Iterable<String> disabledHashes,
  ) {
    // Длина каждого элемента в префиксе — иначе конкатенация склеивается
    // неоднозначно: две отметки `x`,`y` дали бы то же, что одна `x,y` (тест
    // §331 «разделитель не даёт коллизии»). Хеши узлов фиксированной длины, но
    // отметки приходят из storage и гарантий не дают.
    String lenPrefixed(Iterable<String> items) =>
        items.map((s) => '${s.length}:$s').join();
    // §400 — здесь нужен отпечаток СОДЕРЖИМОГО, а не идентичности: вопрос
    // «изменилось ли то, что уйдёт в конфиг». Идентичность-тег на смену
    // server/uuid под тем же именем не реагирует (в этом её смысл), поэтому
    // состав считаем контент-хешем — той же функцией, что до §400, плюс тег
    // отдельным полем (переименование узла билдер тоже эмитит иначе).
    final tags = lenPrefixed([
      for (final n in nodes) '${n.tag}\u0000${legacyNodeIdentityHash(n)}',
    ]);
    final disabled = lenPrefixed(disabledHashes.toList()..sort());
    return '$tags|$disabled';
  }

  /// Статистика использования (958): откуда первый сервер — отмечается в
  /// начале добавления, только пока список пуст; запоминается (один раз)
  /// при первом сохранении непустого списка.
  int? _usageFirstOrigin;
  void _usageOrigin(int code) {
    if (_entries.isEmpty) _usageFirstOrigin = code;
  }

  /// [keepDirtyFlag] — §331: записать на диск, НЕ поднимая `configDirty`.
  /// Единственный законный случай: успешный fetch, в котором состав узлов
  /// оказался тем же. На диск писать всё равно надо (`last_updated`,
  /// `last_update_attempt`, GC-отметки), но пересобирать конфиг не из чего —
  /// а синяя плашка «Settings changed» именно это и предлагала, раз в час, на
  /// подписке, которая не менялась.
  ///
  /// Для всех прочих вызовов дефолт неизменен: любая запись = pending changes.
  ///
  /// §360/§667 Р5 — гейта на «идёт пересборка» здесь НЕТ. Мутация, пришедшая
  /// из UI ПОКА летит пересборка (toggle подписки сразу после возврата на
  /// home), обязана поднять флаг: по поколению dirty `generateConfig` увидит,
  /// что под ним что-то менялось, и флаг не погасит. Сама пересборка
  /// `_persist` не зовёт; служебные записи (sweep, миграция) идут с явным
  /// `keepDirtyFlag: true`. Старый гейт по `_busy` ловил ещё и
  /// `addUserServer`/`addFromInput`/fetch — операции, которые обязаны быть
  /// dirty; они молча теряли флаг.
  ///
  /// §515 — первая строка: барьер поколения. Контроллер, переживший
  /// переключение пространства (или уже disposed'нутый), НЕ пишет: сцена на
  /// диске принадлежит другому слоту, а запись здесь заменяет весь набор
  /// контейнеров составом ЭТОГО контроллера. Один барьер в одной точке
  /// закрывает и летящий фетч, и `toggleAt`, и регидрацию кэша, и любую
  /// будущую мутацию. `configDirty` тоже не поднимаем — флаг глобальный, он
  /// заставил бы новый слот пересобирать конфиг из-за чужого хвоста.
  @override
  Future<void> _persist({bool keepDirtyFlag = false}) async {
    if (_usageFirstOrigin case final o? when _entries.isNotEmpty) {
      _usageFirstOrigin = null;
      SettingsStorage.afterCommit(() => usageFirstServer(o));
    }
    if (stale) {
      AppLog.I.warning('workspaces: persist skipped — controller from '
          'generation $_bornGeneration, current '
          '${WorkspaceController.I.generation}'
          '${_disposed ? ' (disposed)' : ''}');
      return;
    }
    if (!keepDirtyFlag) configDirty = true;
    await SettingsStorage.saveServerLists(_entries.map((e) => e.list).toList());
    // Бюджет узлов — запись источников могла сменить доли (включение
    // подписки, ручные серверы, члены папок, новый размер выдачи). Проба
    // правки его не считает: это сделает [adoptDraft].
    if (!SettingsStorage.inDraft) _scheduleNodeBudgetRebalance();
  }

  /// §248 — ресинк in-memory `_entries` после storage-heal detour-ссылок
  /// (снятие галки detour / disable / delete Направления): storage уже вылечен
  /// `updateDirection`/`deleteDirection`, но `_entries` живёт с init() — без
  /// зеркального сброса следующий `_persist()` (rename, toggle члена,
  /// авто-refresh подписки) воскресил бы ссылку на диске, а
  /// `generateConfig()` собирал бы конфиг с ней вопреки показанному юзеру
  /// уведомлению. Повторный `_persist` не нужен — на диске уже верно.
  void syncDetourDirectionRefsCleared(String tag) {
    var changed = false;
    for (final e in _entries) {
      final r = clearDetourDirectionRefs(e.list, tag);
      if (r.healed != null) {
        e._replaceList(r.healed!);
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  /// §609 — in-memory зеркало переписи detour-ссылок при переименовании
  /// цепочки (`SettingsStorage.renameChain`): тот же [retargetDetourRefs],
  /// что у storage, иначе следующий `_persist()` вернул бы старый тег.
  void syncDetourRefsRetargeted(Map<String, String> retarget) {
    var changed = false;
    for (final e in _entries) {
      final r = retargetDetourRefs(e.list, retarget);
      if (r.healed != null) {
        e._replaceList(r.healed!);
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  ServerList _renameList(ServerList l, String name) => switch (l) {
        SubscriptionServers() => l.copyWith(name: name),
        UserServer() => l.copyWith(name: name),
        FolderServers() => l.copyWith(name: name),
      };

  ServerList _toggleEnabled(ServerList l, bool enabled) => switch (l) {
        SubscriptionServers() => l.copyWith(enabled: enabled),
        UserServer() => l.copyWith(enabled: enabled),
        FolderServers() => l.copyWith(enabled: enabled),
      };
}

/// 801 — исход ручного обновления одной подписки (см.
/// [SubscriptionController.updateAt]).
enum SubscriptionUpdateOutcome { changed, unchanged, failed }
