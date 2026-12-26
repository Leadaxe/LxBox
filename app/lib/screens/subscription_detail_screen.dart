import 'dart:async';

import 'package:flutter/material.dart';

import '../services/node_link_address.dart';

import '../models/source_chain.dart';

import '../models/link_group.dart';
import 'package:flutter/services.dart';

import '../controllers/home_controller.dart';
import '../controllers/subscription_controller.dart';
import '../models/direction.dart';
import '../models/import_rule.dart'; // §388 — ImportRuleAction для варнинга
import '../models/node_link.dart';
import '../models/node_spec.dart';
import '../models/node_warning.dart';
import '../services/tag_resolver.dart';
import '../models/server_list.dart';
import '../models/ui_msg.dart';
import '../services/error_humanize.dart';
import '../services/node_hash.dart';
import '../services/parser/body_decoder.dart';
import '../services/probe/probe_controller.dart';
import '../services/probe/probe_detour.dart';
import '../services/probe/probe_runner.dart';
import '../services/settings_storage.dart';
import '../widgets/ui_helpers.dart';
import '../services/subscription/sources.dart';
import '../services/subscription/subscription_identity.dart'; // §289 — generateUuidV4
import '../widgets/detour_path_line.dart';
import '../widgets/detour_target_picker.dart';
import '../widgets/probe_detour_note.dart';
import '../widgets/user_agent_dialog.dart';
import '../services/url_launcher.dart';
import 'probe_gate_mixin.dart';
import 'subscriptions_screen/entry_context_menu.dart'
    show showEditSourceDialog, showFileRepickSnack;
import 'subscriptions_screen/update_result_snack.dart';
import 'subscription_detail_screen/detour_mode.dart';
import 'subscription_detail_screen/subscription_detail_format.dart';
import 'subscription_detail_screen/tag_prefix_cascade.dart';
import 'app_settings_screen.dart';
import 'subscription_detail_screen/widgets/subscription_meta.dart';
import 'subscription_detail_screen/widgets/subscription_filters_tab.dart';
import 'subscription_detail_screen/widgets/subscription_node_list.dart';
import 'subscription_detail_screen/widgets/subscription_settings_tab.dart';
import 'subscription_detail_screen/widgets/subscription_source_tab.dart';
import '../services/l10n/locale_controller.dart';
import '../services/telegram_link.dart'; // §657
import '../widgets/focus_safe_tab_bar_view.dart';
import 'home/home_header_mode.dart';
import 'home/home_menus.dart' show showPingSettings;
import 'target_delete_confirm.dart';

class SubscriptionDetailScreen extends StatefulWidget {
  const SubscriptionDetailScreen({
    super.key,
    required this.entry,
    required this.controller,
    this.homeController,
  });

  final SubscriptionEntry entry;
  final SubscriptionController controller;

  /// Главный экран держит общие ping-значения в памяти: после правки окном
  /// спидометра перечитывает их.
  final HomeController? homeController;

  @override
  State<SubscriptionDetailScreen> createState() =>
      _SubscriptionDetailScreenState();
}

class _SubscriptionDetailScreenState extends State<SubscriptionDetailScreen>
    with SingleTickerProviderStateMixin, ProbeGateMixin {
  late final TabController _tabCtrl;
  List<NodeSpec>? _nodes;
  bool _loading = true;
  UiMsg? _error;
  bool _editing = false;
  late TextEditingController _nameCtrl;
  String _rawSource = '';
  Map<String, String> _rawHeaders = const {};
  bool _sourceLoaded = false;
  bool _sourceLoading = false;
  UiMsg? _sourceError;
  bool _showAllHeaders = false;

  /// §302 — Source-вкладка: показывать тело раскодированным из base64.
  /// Многие провайдеры отдают подписку одной base64-простынёй; в таком виде
  /// не видно ни строк-нод, ни того, с чем работают import-rules. Галка
  /// прогоняет тело тем же декодером, что и парсер (`decode`), — вид
  /// совпадает с тем, что видят правила.
  ///
  /// `null` = пользователь галку не трогал → действует дефолт «включено»
  /// (галка вообще показывается только когда тело закодировано, значит
  /// раскрытый вид — то, ради чего её показали). Явный выбор пользователя
  /// перекрывает дефолт и живёт до ухода с экрана.
  bool? _decodeSource;

  // §248 — Направления: секция Directions в detour-пикере + подпись «⚙ <label>»
  // Направления override-цели в Settings-вкладке.
  List<Direction> _directions = const [];

  /// Фича 033 — группы из ссылок и цепочки: секция Auto groups пикера
  /// detour и проверка кольца.
  List<LinkGroup> _linkGroups = const [];
  List<SourceChain> _chains = const [];

  /// §393 A6 — префикс, под который написаны фильтры Направлений: значение
  /// поля на момент последнего КОММИТА (заход на экран / уход фокуса).
  /// Каскад считается от него, а не от предыдущего нажатия клавиши.
  late String _committedTagPrefix;

  /// §338 — глобальная галка перекрывает per-subscription «On update»: строку
  /// не рисуем. Читаем в `initState`: App Settings открываются с home, а не
  /// отсюда, поэтому попасть сюда с несвежим значением можно только заново
  /// зайдя на экран — и тогда `initState` отработает снова.
  bool _autoReloadOnChange = false;

  // Задача 780 — блок над узлами уезжает вместе со списком, когда под ним
  // помещается меньше строк, чем велит [HomeHeaderMode] (правило главной).
  // Вид блока в обоих режимах один, поэтому до замера он в прокрутке: при
  // нуле смещения разницы не видно.
  final HomeHeaderMode _headerMode = HomeHeaderMode();
  bool _headerScrolls = true;
  bool _headerMeasureScheduled = false;
  final GlobalKey _headerKey = GlobalKey(debugLabel: 'subscription-header');
  final GlobalKey _nodeRowKey = GlobalKey(debugLabel: 'subscription-node-row');
  final ScrollController _nodesScroll = ScrollController();
  double _headerHeight = 0;
  // Две строки текста и разделитель; уточняется по настоящей строке.
  double _nodeRowHeight = 65;
  Size? _lastScreenSize;

  // §283/§400 — per-node disable. Идентичность узла зависит от соседей по
  // источнику (уникализация тёзок), поэтому карта считается целиком на
  // список и кэшируется до его подмены.
  Map<NodeSpec, String> _identityCache = Map.identity();
  Set<NodeSpec> _togglableNodes = Set.identity();
  Set<NodeSpec> _disabledNodes = Set.identity();
  /// §404 — строки, которые являются ЗВЕНОМ цепочки, а не самостоятельным
  /// узлом. Раньше это читалось по префиксу `⚙ ` в теге; D-085 велел тегу
  /// звена быть собственным тегом релея из конфига провайдера, так что
  /// признак переехал сюда, а `⚙` остался украшением на отрисовке.
  Set<NodeSpec> _chainHops = Set.identity();

  // ─── §339 — Test servers (зеркало папки §236, минус per-list опции) ───
  // Результаты эфемерны; ключ = идентичность узла (§326: переживает refresh —
  // инстансы нод подменяются, идентичность нет).
  final Map<String, ProbeResult> _probe = {};
  Timer? _probeFlushTimer;
  bool _testing = false;
  // §669 — Stop нажат, прогон ещё доходит до finally (как в папке):
  // кнопка неактивна, подпись «Stopping…».
  bool _stopping = false;
  ProbeRunner? _probeRunner;
  ProbeThresholds _probeThresholds = ProbeThresholds.defaults;

  // §326-кэш ключей текущего состава нод (identity-маркер списка).
  List<NodeSpec?>? _probeKeysFor;
  List<String> _probeKeysCache = const [];
  List<String> _nodeProbeKeys(List<NodeSpec?> nodes) {
    if (!identical(_probeKeysFor, nodes)) {
      _probeKeysFor = nodes;
      _probeKeysCache = ProbeController.probeKeysForNodes(nodes);
    }
    return _probeKeysCache;
  }

  // От какого List<NodeSpec> построена карта идентичностей (identity-маркер):
  // refresh подменяет и список, и инстансы → карта протухает целиком;
  // toggle идёт через copyWith с тем же List → карта живёт (не пересчитываем
  // 10k нод заново на каждый toggle).
  List<NodeSpec>? _hashedNodesList;

  /// §283 (ревью) — строки, togglable- и disabled-set'ы пересобираются от
  /// ЖИВЫХ инстансов entry.list.nodes одним местом. Иначе refresh мимо
  /// _loadNodes (фоновый AutoUpdater, «Refresh now» из Settings-вкладки,
  /// смена источника) подменял инстансы, identity-set'ы расходились со
  /// строками — и все тогглы исчезали.
  void _rebuildRowsFromEntry() {
    final nodes = widget.entry.list.nodes;
    if (!identical(nodes, _hashedNodesList)) {
      _identityCache = sourceDisableKeys(nodes);
      _hashedNodesList = nodes;
    }
    // §404 — цепочка разворачивается РЕКУРСИВНО: у Xray-`dialerProxy` релей
    // сам может звонить через следующий релей, и раньше второй хоп в списке
    // не показывался вовсе.
    final expanded = <NodeSpec>[];
    final hops = Set<NodeSpec>.identity();
    for (final node in nodes) {
      expanded.add(node);
      for (var hop = node.chained; hop != null; hop = hop.chained) {
        expanded.add(hop);
        hops.add(hop);
      }
    }
    _nodes = expanded;
    _chainHops = hops;
    _togglableNodes = widget.entry.list is SubscriptionServers
        ? (Set<NodeSpec>.identity()..addAll(nodes))
        : Set<NodeSpec>.identity();
    _recomputeDisabled();
  }

  /// Derived-set выключенных нод от `disabledHashes` подписки. Ключи —
  /// [sourceDisableKeys]: у группы §322 — сырой тег; безымянный узел отметки
  /// иметь не может — состояние строки считается отсюда.
  void _recomputeDisabled() {
    final list = widget.entry.list;
    final next = Set<NodeSpec>.identity();
    if (list is SubscriptionServers && list.disabledHashes.isNotEmpty) {
      for (final n in list.nodes) {
        final identity = _identityCache[n];
        if (identity != null && list.disabledHashes.containsKey(identity)) {
          next.add(n);
          // chained-ребёнок рисуется отдельной строкой — глушим вместе с
          // родителем (он и не эмитится: родитель пропущен целиком). §404 —
          // по всей цепочке, а не только по первому звену.
          for (var hop = n.chained; hop != null; hop = hop.chained) {
            next.add(hop);
          }
        }
      }
    }
    _disabledNodes = next;
  }

  void _onEntryChanged() {
    if (!mounted) return;
    setState(_rebuildRowsFromEntry);
  }

  Future<void> _toggleNode(NodeSpec node) async {
    // §219 — index по ссылке (список мог сместиться от reorder).
    final idx = widget.controller.entries.indexOf(widget.entry);
    if (idx < 0) return;
    await widget.controller.toggleSubscriptionNode(idx, node);
    // Пересборку строк/set'ов делает listener entry (_onEntryChanged).
  }

  /// Копия узла подписки одиночным сервером под подпиской, выключенная,
  /// «X #2» (решение владельца 21.12.2026).
  Future<void> _duplicateNode(NodeSpec node) async {
    final idx = widget.controller.entries.indexOf(widget.entry);
    if (idx < 0) return;
    final name = await widget.controller.duplicateSubscriptionNode(idx, node);
    if (name == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(getLocalText.s(
            "Copy added below the subscription, turned off: %s", name))));
  }

  /// §332 — bulk вкл/выкл всех нод подписки (кнопка в SubscriptionMeta).
  Future<void> _toggleAllNodes(bool enable) async {
    final idx = widget.controller.entries.indexOf(widget.entry);
    if (idx < 0) return;
    await widget.controller.setAllSubscriptionNodes(idx, enabled: enable);
  }

  /// Headers, которые нам реально нужны — подписочные метаданные.
  /// Остальное (server, date, cookies, content-length, ddos-guard, etc.) —
  /// под раскрывашкой.
  static const _importantHeaders = {
    'profile-title',
    'profile-update-interval',
    'profile-web-page-url',
    'support-url',
    'subscription-userinfo',
    'content-type',
    'announce', // §648
  };

  @override
  void initState() {
    super.initState();
    // §302 — 4-я вкладка «Filters» (import-rules). Порядок Nodes/Settings/
    // Source/Filters сохраняет index Source=2 (слушатель ниже не меняется).
    _tabCtrl = TabController(length: 4, vsync: this);
    _nameCtrl = TextEditingController(text: widget.entry.name);
    _committedTagPrefix = widget.entry.tagPrefix; // §393 A6
    // §283 — entry.list может смениться мимо _loadNodes (см.
    // _rebuildRowsFromEntry); _replaceList нотифицирует entry.
    widget.entry.addListener(_onEntryChanged);
    widget.controller.addListener(_onBuildChanged);
    unawaited(_loadNodes());
    unawaited(_loadDirections());
    unawaited(_loadProbeThresholds()); // §339
    unawaited(_loadAutoReloadOnChange()); // §338
    // При первом заходе на Source — живой GET.
    _tabCtrl.addListener(() {
      if (_tabCtrl.index == 2 && !_sourceLoaded && !_sourceLoading) {
        unawaited(_fetchSourceLive());
      }
    });
  }

  @override
  void dispose() {
    widget.entry.removeListener(_onEntryChanged); // §283
    widget.controller.removeListener(_onBuildChanged);
    // §669 — как в папке: отмена доводит run() до finally → probeStop.
    _probeRunner?.cancel();
    _probeFlushTimer?.cancel(); // §339/§286
    _probeFlushTimer = null;
    _tabCtrl.dispose();
    _nameCtrl.dispose();
    _nodesScroll.dispose();
    super.dispose();
  }

  // ─────────────────────── §339 — Test servers ───────────────────────

  Future<void> _loadProbeThresholds() async {
    final t = await ProbeController.loadThresholds();
    if (mounted) setState(() => _probeThresholds = t);
  }

  /// §286 — коалесцированный ребилд результатов (как в папке): onResult пишет
  /// в [_probe], setState — не чаще раза в 120мс.
  void _scheduleProbeFlush() {
    if (_probeFlushTimer != null) return;
    _probeFlushTimer = Timer(const Duration(milliseconds: 120), () {
      _probeFlushTimer = null;
      if (mounted) setState(() {});
    });
  }

  Future<void> _toggleProbeTest() async {
    if (_stopping) return;
    if (_testing) {
      // §669 — `_testing` гасит только сам прогон, дойдя до конца (см. папку).
      _probeRunner?.cancel();
      setState(() => _stopping = true);
      return;
    }
    if (widget.entry.list.nodes.isEmpty) return;
    // §296-гейт: probe-сессия не поднимается поверх живого туннеля.
    if (await ensureVpnStoppedForProbe()) {
      await _runProbe();
    }
  }

  /// «Test enabled only» (обращение 256) — тот же прогон без выключенных
  /// узлов: у них вердикта нет, прошлый стирается, как при обычном тесте.
  Future<void> _testEnabledOnly() async {
    if (_testing || _stopping || !_hasEnabledNodes) return;
    if (await ensureVpnStoppedForProbe()) {
      await _runProbe(enabledOnly: true);
    }
  }

  /// Есть ли включённый узел для «Test enabled only».
  bool get _hasEnabledNodes =>
      _togglableNodes.isNotEmpty &&
      _disabledNodes.length < _togglableNodes.length;

  /// #257 — то же окно, что у спидометра главного экрана, с общими
  /// значениями: своих у подписки нет.
  Future<void> _showPingSettings() async {
    final shared = await ProbeController.resolvePingOptions();
    if (!mounted) return;
    await showPingSettings(context, widget.homeController, shared: shared);
  }

  Future<void> _runProbe({bool enabledOnly = false}) async {
    // §296 — top-level ноды как есть; выключенные (§283) тестируются тоже
    // (probe отвечает «жив ли сервер», не «в конфиге ли он»), группы §322
    // получают вердикт group (§336). Ping-опции — глобальные: per-list
    // override'а у подписки нет. [enabledOnly] — выключенные пропускаются.
    final nodes = ProbeController.probeNodesOf(widget.entry.list);
    if (nodes.isEmpty) return;
    final (:url, :timeoutMs) = await ProbeController.resolvePingOptions();
    if (!mounted) return;
    final probeKeys = _nodeProbeKeys(nodes);
    final skip = <int>{
      if (enabledOnly)
        for (var i = 0; i < nodes.length; i++)
          if (nodes[i] != null && _disabledNodes.contains(nodes[i])) i,
    };
    setState(() {
      _testing = true;
      _probe
        ..clear()
        ..addEntries([
          for (var i = 0; i < probeKeys.length; i++)
            if (!skip.contains(i))
              MapEntry(probeKeys[i], const ProbeResult(ProbeStatus.pending)),
        ]);
    });
    final runner = ProbeRunner();
    _probeRunner = runner;
    final err = await runner.run(
      nodes,
      skip: skip,
      // §636 — проба фрагментирует так же, как туннель.
      tlsByIndex: ProbeController.probeTlsOf(widget.entry.list),
      // §730 — статический detour источника и в пробе.
      detourPlan: _probeDetourPlan(),
      url: url,
      timeoutMs: timeoutMs,
      onResult: (i, r) {
        if (!mounted) return;
        if (!identical(_probeRunner, runner)) return; // §669 — вытеснен
        if (i < probeKeys.length) _probe[probeKeys[i]] = r;
        _scheduleProbeFlush();
      },
    );
    // §669 — состояние экрана гасит только активный прогон.
    if (!identical(_probeRunner, runner)) return;
    _probeRunner = null;
    _probeFlushTimer?.cancel();
    _probeFlushTimer = null;
    if (!mounted) return;
    setState(() {
      _testing = false;
      _stopping = false;
    });
    // §236-гонка — VPN стартовал между гейтом и probeStart: тот же попап.
    if (err == kProbeVpnRunning) {
      if (mounted && await onProbeVpnRaceGate()) {
        await _runProbe(enabledOnly: enabledOnly);
      }
      return;
    }
    if (err.isNotEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(err)));
    }
  }

  /// Сводка завершённых тестов для контрол-бара (как в папке).
  ({int ok, int dead, int broken}) _probeSummary() {
    var ok = 0, dead = 0, broken = 0;
    for (final r in _probe.values) {
      switch (r.status) {
        case ProbeStatus.ok:
          ok++;
        case ProbeStatus.failed:
          dead++;
        case ProbeStatus.broken:
        case ProbeStatus.invalid:
          broken++;
        case ProbeStatus.pending:
        case ProbeStatus.needsVpn:
        case ProbeStatus.group: // §336 — не тестируется, не считаем
          break;
      }
    }
    return (ok: ok, dead: dead, broken: broken);
  }

  /// §388 — проекция результатов на позиции top-level нод (граница
  /// «ключ → индекс», паттерн `_probeByIndex` папки §326): bulk-решения
  /// остаются чистыми index-хелперами `ProbeController`, их выход маппится
  /// обратно в `NodeSpec` через [_nodesAtIndexes] для мутатора контроллера.
  Map<int, ProbeResult> _probeByIndex() {
    final nodes = ProbeController.probeNodesOf(widget.entry.list);
    final keys = _nodeProbeKeys(nodes);
    return {
      for (var i = 0; i < keys.length; i++) i: ?_probe[keys[i]],
    };
  }

  List<NodeSpec> _nodesAtIndexes(Set<int> indexes) {
    final nodes = ProbeController.probeNodesOf(widget.entry.list);
    return [
      for (final i in indexes)
        if (i < nodes.length && nodes[i] != null) nodes[i]!,
    ];
  }

  /// §389 — есть хотя бы один ЗАВЕРШЁННЫЙ вердикт теста. Гейт пунктов меню
  /// «Test actions»: разблокируем, как только пришёл первый результат, не
  /// дожидаясь конца прогона (`pending`/`group` вердиктами не считаются —
  /// первый ещё не тестировался, второй не тестируется вовсе, §336).
  bool get _hasProbeVerdict =>
      _probe.values.any((r) => r.status != ProbeStatus.pending &&
          r.status != ProbeStatus.group &&
          r.status != ProbeStatus.needsVpn);

  /// §388 — у подписки есть usable ENABLE-правило фильтров: следующий refresh
  /// снимет ручные отметки §283 (§332 — правило источник истины), поэтому
  /// bulk-действия предупреждают перед простановкой.
  bool get _hasEnableRules {
    final list = widget.entry.list;
    return list is SubscriptionServers &&
        list.activeImportRules
            .any((r) => r.action == ImportRuleAction.enable);
  }

  Future<void> _showProbeError(String err) async {
    if (err.isEmpty || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
  }

  /// §388 — выключить недоступные по последнему тесту (параллель
  /// `_disableUnreachable` папки §284; вместо позиционного мутатора — отметки
  /// §283). Без ENABLE-правил действие мгновенное, как в папке.
  Future<void> _disableUnreachable() async {
    final dead = ProbeController.unreachableIndexes(_probeByIndex());
    if (dead.isEmpty) {
      await _showProbeError(
          getLocalText.s("No unreachable or broken servers in last test"));
      return;
    }
    if (_hasEnableRules) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(getLocalText.s("Disable unreachable")),
          content: Text([
            getLocalText.plural(
                "Disable %d servers that failed the test?", dead.length),
            getLocalText.s(
                "Enable rules in Filters will turn these nodes back on at the next update."),
          ].join('\n\n')),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(getLocalText.s("Cancel"))),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(getLocalText.s("Disable")),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    final idx = widget.controller.entries.indexOf(widget.entry);
    if (idx < 0) return;
    await widget.controller
        .setSubscriptionNodesEnabled(idx, _nodesAtIndexes(dead), enabled: false);
    // Серые строки/каунтер перестроит listener entry (_onEntryChanged).
  }

  /// §388 — выключить медленнее порога (параллель `_disableSlowerThan` папки).
  Future<void> _disableSlowerThan() async {
    final ctl = TextEditingController(text: '${_probeThresholds.orangeMs}');
    final ms = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(getLocalText.s("Disable slow servers")),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: ctl,
              autofocus: true,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: getLocalText.s("Slower than, ms"),
                border: const OutlineInputBorder(),
              ),
            ),
            if (_hasEnableRules) ...[
              const SizedBox(height: 12),
              Text(
                getLocalText.s(
                    "Enable rules in Filters will turn these nodes back on at the next update."),
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(getLocalText.s("Cancel"))),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, int.tryParse(ctl.text.trim())),
            child: Text(getLocalText.s("Disable")),
          ),
        ],
      ),
    );
    ctl.dispose();
    if (ms == null || !mounted) return;
    final slow = ProbeController.slowerThan(_probeByIndex(), ms);
    if (slow.isEmpty) {
      await _showProbeError(
          getLocalText.s("No tested servers slower than %d ms", ms));
      return;
    }
    final idx = widget.controller.entries.indexOf(widget.entry);
    if (idx < 0) return;
    await widget.controller
        .setSubscriptionNodesEnabled(idx, _nodesAtIndexes(slow), enabled: false);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
          content: Text(getLocalText.plural(
              "Disabled %1\$d servers > %2\$d ms", slow.length, ms))),
    );
  }

  /// §339 — identity-map «нода → результат» для строк списка. Ключи считаны
  /// от top-level нод (`probeNodesOf`); chained-дети в map не попадают.
  Map<NodeSpec, ProbeResult> _probeByNode() {
    if (_probe.isEmpty) return const {};
    final nodes = ProbeController.probeNodesOf(widget.entry.list);
    final keys = _nodeProbeKeys(nodes);
    return {
      for (var i = 0; i < keys.length; i++)
        if (nodes[i] != null && _probe[keys[i]] != null)
          nodes[i]!: _probe[keys[i]]!,
    };
  }

  /// §730 — detour источника в пробе: по текущим записям всех источников
  /// (цель ссылки может лежать в любом).
  ProbeDetourPlan _probeDetourPlan() => probeDetourPlanOf(
      widget.entry.list, [for (final e in widget.controller.entries) e.list]);

  /// Обратная карта последней сборки «узел → тег в конфиге»; кэш до
  /// подмены карты контроллером.
  Map<String, NodeSpec>? _configTagsFrom;
  Map<NodeSpec, String> _configTags = Map.identity();

  /// Имя узла подписки, как в конфиге и группах (решение владельца
  /// 21.12.2026, как в лаунчере): повтор «QX» — «QX #2». Тег — из обратной
  /// карты последней сборки; узла в ней нет (выключен, сборки ещё не было) —
  /// его идентичность в подписке, она нумерует повторы так же.
  String? _configTagOf(NodeSpec node) {
    final map = widget.controller.lastEmittedTagMap;
    if (!identical(map, _configTagsFrom)) {
      _configTagsFrom = map;
      _configTags = configTagsByNode(map);
    }
    return _configTags[node] ?? _identityCache[node];
  }

  /// Новая сборка — новые имена узлов в списке ([_configTagOf]).
  void _onBuildChanged() {
    if (!mounted ||
        widget.entry.list is! SubscriptionServers ||
        identical(widget.controller.lastEmittedTagMap, _configTagsFrom)) {
      return;
    }
    setState(() {});
  }

  /// §730 — маршрут одного узла верхнего уровня (по ссылке на узел).
  /// §739 итер. 2 — предупреждения последней сборки по узлу для его карточки:
  /// config-тег — из обратной карты сборки по самому узлу (суффикс дедупа),
  /// иначе display-тег с префиксом подписки.
  List<NodeWarning> _buildWarningsOfNode(NodeSpec node) {
    final byTag = widget.controller.lastBuildWarningsByTag;
    if (byTag.isEmpty) return const [];
    String? tag;
    for (final e in widget.controller.lastEmittedTagMap.entries) {
      if (identical(e.value, node)) {
        tag = e.key;
        break;
      }
    }
    tag ??= TagResolver.displayTag(widget.entry.list.tagPrefix, node.tag);
    return byTag[tag] ?? const [];
  }

  ProbeDetourRoute? _probeDetourOfNode(NodeSpec node) {
    final i = widget.entry.list.nodes.indexWhere((n) => identical(n, node));
    return i < 0 ? null : _probeDetourPlan().at(i);
  }

  /// §339 — полоса теста над списком (паттерн `_buildControlBar` папки):
  /// слева инфо, справа кнопка старт/отмена.
  Widget _buildProbeBar(ThemeData theme) {
    final muted = theme.colorScheme.onSurfaceVariant;
    final s = _probeSummary();
    final String? info;
    if (_stopping) {
      info = getLocalText.s("Stopping…"); // §669
    } else if (_testing) {
      info = getLocalText.s("Testing… %d done", s.ok + s.dead);
    } else if (_probe.isNotEmpty) {
      info = [
        getLocalText.s("%d ok", s.ok),
        getLocalText.plural("%d err", s.dead),
        if (s.broken > 0) getLocalText.plural("%d broken", s.broken),
      ].join(' · ');
    } else {
      info = null;
    }
    final hasNodes = widget.entry.list.nodes.isNotEmpty;
    // §391 — bulk вкл/выкл всех нод: только подписки с загруженными узлами
    // (у UserServer тогглов нет, без узлов выключать нечего).
    final canToggleAll =
        widget.entry.list is SubscriptionServers && hasNodes;
    // §391 — ВСЕ ноды выключены = переключатель выключен. Раньше иконка
    // выбиралась по будущему действию (`offCount > 0 ? toggle_on : …`) и
    // читалась как состояние — получалась противофаза с тогглами строк:
    // все ноды включены → серый «выключено».
    final allOff = hasNodes && _disabledNodes.length >= _togglableNodes.length;
    return Padding(
      // Левый отступ 12 — как у ListView нод (`subscription_node_list`), чтобы
      // bulk-Switch встал в один столбец с per-node Switch.
      padding: const EdgeInsets.fromLTRB(12, 0, 4, 0),
      child: Row(
        children: [
          // §391 — bulk вкл/выкл всех нод: тот же `SizedBox(40)` + Switch,
          // что и leading строки узла (§283). В простое слева только он;
          // сводка теста — по центру, только во время/после прогона.
          if (canToggleAll) ...[
            SizedBox(
              width: 40,
              child: Switch(
                value: !allOff,
                onChanged: (v) => unawaited(_toggleAllNodes(v)),
              ),
            ),
            // Switch шире своих 40 и вылезает вправо; в строке узла его
            // прикрывает зазор ListTile (horizontalTitleGap 16) — тот же
            // зазор здесь, иначе сводка теста наезжает на переключатель,
            // и текст встаёт в один столбец с названиями узлов.
            const SizedBox(width: 16),
          ] else
            const SizedBox(width: 12),
          Expanded(
            child: info != null
                ? Text(info, style: TextStyle(fontSize: 12, color: muted))
                : const SizedBox.shrink(),
          ),
          // §669 — на время «Stopping…» кнопка неактивна (как без узлов).
          GestureDetector(
            onTap: hasNodes && !_stopping
                ? () => unawaited(_toggleProbeTest())
                : null,
            onLongPress: () => unawaited(_showPingSettings()),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Icon(
                _testing ? Icons.stop_circle_outlined : Icons.speed,
                size: 22,
                color: hasNodes && !_stopping ? null : theme.disabledColor,
              ),
            ),
          ),
          // §388 — bulk-действия по результатам теста (паритет с меню папки;
          // Delete/Sort не переносятся — см. spec).
          // §389 — кнопка на месте ВСЕГДА; без завершённого теста пункты серые
          // и некликабельные (то же и в `_buildControlBar` папки).
          PopupMenuButton<String>(
            tooltip: getLocalText.s("Test actions"),
            icon: const Icon(Icons.more_vert, size: 20),
            onSelected: (v) {
              if (v == 'test_enabled') unawaited(_testEnabledOnly());
              if (v == 'disable_slow') unawaited(_disableSlowerThan());
              if (v == 'disable_dead') unawaited(_disableUnreachable());
            },
            itemBuilder: (menuCtx) {
              final ready = _hasProbeVerdict;
              return [
                // Обращение 256 — не ждёт прошлого теста, в отличие от
                // пунктов ниже. Только у подписки: выключать узлы можно в ней.
                if (canToggleAll) ...[
                  PopupMenuItem(
                      value: 'test_enabled',
                      enabled: !_testing && !_stopping && _hasEnabledNodes,
                      child: Text(getLocalText.s("Test enabled only"))),
                  const PopupMenuDivider(),
                ],
                PopupMenuItem(
                    value: 'disable_slow',
                    enabled: ready,
                    child: Text(getLocalText.s("Disable slower than…"))),
                PopupMenuItem(
                    value: 'disable_dead',
                    enabled: ready,
                    child: Text(getLocalText.s("Disable unreachable"))),
              ];
            },
          ),
        ],
      ),
    );
  }

  List<MapEntry<String, String>> _filteredHeaders({required bool important}) {
    final entries = _rawHeaders.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return entries
        .where((e) => _importantHeaders.contains(e.key.toLowerCase()) == important)
        .toList();
  }

  Future<void> _fetchSourceLive() async {
    if (widget.entry.url.isEmpty) return;
    setState(() {
      _sourceLoading = true;
      _sourceError = null;
    });
    try {
      // §289 — сырой ответ отражает реальную идентичность фетча (per-sub/глоб.).
      // §603 — файловая: снапшот из кэша, без HTTP к `file:…`.
      final r = await fetchSourceSnapshot(widget.entry.url,
          identity: widget.entry.identity);
      if (!mounted) return;
      setState(() {
        _rawSource = r.body;
        _rawHeaders = r.headers;
        _sourceLoaded = true;
        _sourceLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sourceError = humanizeError(e);
        _sourceLoading = false;
      });
    }
  }

  Future<void> _loadNodes({bool cacheOnly = true}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (!cacheOnly) {
        // §219 — index по ссылке (список мог сместиться от reorder).
        final idx = widget.controller.entries.indexOf(widget.entry);
        if (idx >= 0) {
          final outcome = await widget.controller.updateAt(idx);
          if (mounted) _showUpdateResult(outcome);
        }
      } else {
        // §652 (г) — выключенная подписка на старте не разбиралась: узлы
        // догружаются из кэша здесь, пока идёт индикатор (вместо «No nodes
        // found»). Вкладки Nodes / Filters и сводка `dropped` читают тот же
        // entry.list.
        await widget.controller.ensureHydrated(widget.entry);
        if (!mounted) return;
      }
      // v2: узлы уже распарсены в entry.list.nodes. Детоур-узлы показываем
      // отдельной строкой под родителем.
      _rebuildRowsFromEntry(); // §283 — строки + togglable/disabled set'ы
      // Source-вкладка теперь подтягивается живым GET при переключении туда.
      // Для UserServer (connections) показываем сразу что есть.
      if (widget.entry.connections.isNotEmpty) {
        _rawSource = widget.entry.connections.join('\n');
        _sourceLoaded = true;
      }
      if (mounted) setState(() => _loading = false);
    } catch (e) {
      if (mounted) setState(() { _error = humanizeError(e); _loading = false; });
    }
  }

  Future<void> _delete() async {
    // Задача 790 — на одиночный сервер указывают правила или DNS: выбор цели
    // замены, как у Направления и группы.
    final target =
        await confirmSourceDelete(context, widget.controller, widget.entry);
    if (target == null || !mounted) return;
    // §219 — index по ссылке: список мог переупорядочиться (drag-reorder) пока
    // открыт экран → removeAt снёс бы не ту подписку.
    final idx = widget.controller.entries.indexOf(widget.entry);
    if (idx < 0) {
      if (mounted) Navigator.pop(context);
      return;
    }
    await widget.controller.removeAt(idx, to: target);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _openUrl(String url) async {
    final opened =
        await UrlLauncher.open(url, fallbackUrl: telegramWebFallback(url));
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(getLocalText.s("Copied: %s", url))),
      );
    }
  }

  void _toggleEdit() {
    if (_editing) {
      // Save
      final name = _nameCtrl.text.trim();
      // §219 — index по ссылке (список мог сместиться от reorder).
      final idx = widget.controller.entries.indexOf(widget.entry);
      if (idx >= 0) unawaited(widget.controller.renameAt(idx, name));
    }
    setState(() => _editing = !_editing);
  }

  /// §626 — Back (системный, жест, стрелка AppBar) при открытом
  /// переименовании с изменённым именем: общий диалог Discard / Keep / Save
  /// (§219). Остальные правки экрана пишутся сразу.
  Future<void> _handleBack() async {
    final dirty =
        _editing && _nameCtrl.text.trim() != widget.entry.name.trim();
    if (!dirty) {
      Navigator.pop(context);
      return;
    }
    final action = await showUnsavedChangesDialog(context); // §219
    if (!mounted) return;
    if (action == 'save') {
      _toggleEdit();
      Navigator.pop(context);
    } else if (action == 'discard') {
      Navigator.pop(context);
    }
    // 'keep' / null (dismiss) — остаёмся.
  }

  /// Список узлов на экране есть — блоку есть с чем уезжать.
  bool get _showsNodes => _error == null && (_nodes?.isNotEmpty ?? false);

  /// Задача 780 — после кадра: сколько строк поместилось бы под блоком, будь
  /// он закреплён. [barsHeight] — заголовок с вкладками и статус-бар.
  void _scheduleHeaderMeasure(double barsHeight) {
    if (_headerMeasureScheduled) return;
    _headerMeasureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _headerMeasureScheduled = false;
      if (mounted) _measureHeader(barsHeight);
    });
  }

  void _measureHeader(double barsHeight) {
    // Открыта другая вкладка или списка нет — мерить нечего.
    final header = _headerKey.currentContext?.findRenderObject();
    if (!_showsNodes || header is! RenderBox || !header.hasSize) return;
    final row = _nodeRowKey.currentContext?.findRenderObject();
    if (row is RenderBox && row.hasSize) _nodeRowHeight = row.size.height + 1;
    final grown = header.size.height - _headerHeight;
    _headerHeight = header.size.height;
    // Блок над видимой частью списка вырос или сжался (обновление подписки) —
    // строки остаются на месте.
    if (_headerScrolls &&
        grown != 0 &&
        _nodesScroll.hasClients &&
        _nodesScroll.offset > _headerHeight - grown) {
      _nodesScroll.jumpTo(_nodesScroll.offset + grown);
    }
    // Ужатой раскладки у блока нет — каждый замер это замер обычной.
    _headerMode.reset();
    final scrolls = _headerMode.update(
      // Высота окна: клавиатура (поле имени) режим не меняет.
      screenHeight: MediaQuery.sizeOf(context).height,
      overhead: barsHeight,
      measuredHeader: _headerHeight,
      rowHeight: _nodeRowHeight,
    );
    if (scrolls != _headerScrolls) setState(() => _headerScrolls = scrolls);
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final theme = Theme.of(context);
    final screenSize = MediaQuery.sizeOf(context);
    if (_lastScreenSize != screenSize) {
      // Поворот, split-screen: до замера блок в прокрутке, чтобы высокий блок
      // не упёрся в низкое окно.
      _lastScreenSize = screenSize;
      _headerScrolls = true;
    }
    final appBar = AppBar(
      title: _editing
          ? TextField(
              controller: _nameCtrl,
              autofocus: true,
              style: theme.textTheme.titleLarge,
              decoration: InputDecoration(
                border: InputBorder.none,
                hintText: getLocalText.s("Display name"),
              ),
              onSubmitted: (_) => _toggleEdit(),
            )
          : Text(
              entry.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
      actions: [
        IconButton(
          tooltip: _editing ? getLocalText.s("Save") : getLocalText.s("Rename"),
          icon: Icon(_editing ? Icons.check : Icons.edit_outlined),
          onPressed: _toggleEdit,
        ),
        IconButton(
          tooltip: getLocalText.s("Refresh"),
          icon: const Icon(Icons.refresh),
          onPressed: _loading ? null : () => _loadNodes(cacheOnly: false),
        ),
        IconButton(
          tooltip: getLocalText.s("Delete"),
          icon: const Icon(Icons.delete_outline),
          onPressed: _delete,
        ),
      ],
      bottom: TabBar(
        controller: _tabCtrl,
        isScrollable: true,
        tabs: [
          Tab(text: getLocalText.s("Nodes")),
          Tab(text: getLocalText.s("Settings")),
          Tab(text: getLocalText.s("Source")),
          Tab(text: getLocalText.s("Filters")),
        ],
      ),
    );
    final barsHeight =
        MediaQuery.paddingOf(context).top + appBar.preferredSize.height;
    _scheduleHeaderMeasure(barsHeight);
    final headerScrolls = _headerScrolls && _showsNodes;
    // Ключ сохраняет состояние блока (раскрытое описание) при переносе между
    // закреплённым местом и прокруткой.
    final nodesHeader = NotificationListener<SizeChangedLayoutNotification>(
      key: _headerKey,
      onNotification: (_) {
        _scheduleHeaderMeasure(barsHeight);
        return true;
      },
      child: SizeChangedLayoutNotifier(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            SubscriptionMeta(
              entry: entry,
              onOpenUrl: _openUrl,
              offCount: _disabledNodes.length, // §283
              controller: widget.controller, // §739 итер. 2
              onOpenNodeBudget: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                      builder: (_) => const AppSettingsScreen())),
            ),
            _buildProbeBar(theme), // §339 — Test servers
            // §730 — учтён ли detour источника в тесте; видна всегда,
            // когда detour задан, а не только после прогона.
            ProbeDetourNote(
              plan: _probeDetourPlan(),
              padding: const EdgeInsets.fromLTRB(24, 0, 16, 6),
            ),
            const Divider(height: 1),
            if (_showsNodes) NodeWarningsStrip(nodes: _nodes!),
          ],
        ),
      ),
    );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        unawaited(_handleBack());
      },
      child: Scaffold(
      appBar: appBar,
      body: FocusSafeTabBarView(
        controller: _tabCtrl,
        children: [
          // Tab 1: Nodes
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_loading) const LinearProgressIndicator(),
              if (!headerScrolls) nodesHeader,
              // Ключ — тот же список при смене режима: место сохраняется.
              Expanded(
                key: const ValueKey('nodes'),
                child: SubscriptionNodeList(
                  scrollController: _nodesScroll,
                  scrollHeader: headerScrolls ? nodesHeader : null,
                  rowKey: _nodeRowKey,
                  nodes: _nodes,
                  configTagOf:
                      entry.list is SubscriptionServers ? _configTagOf : null,
                  // §730 — разбор узла: диагностика без VPN через detour.
                  probeDetourOf: _probeDetourOfNode,
                  buildWarningsOf: _buildWarningsOfNode, // §739 итер. 2
                  loading: _loading,
                  error: _error,
                  // §283 — toggle только у top-level нод подписки; chained-
                  // дети управляются родителем, UserServer — без тогглов.
                  // Set'ы — поля, пересобираемые _rebuildRowsFromEntry
                  // синхронно со строками (одни инстансы — нет рассинхрона).
                  togglableNodes: _togglableNodes,
                  disabledNodes: _disabledNodes,
                  chainHops: _chainHops, // §404
                  onToggleNode:
                      entry.list is SubscriptionServers ? _toggleNode : null,
                  onDuplicateNode:
                      entry.list is SubscriptionServers ? _duplicateNode : null,
                  probe: _probeByNode(), // §339
                  probeThresholds: _probeThresholds,
                  // §392 — экран разбора адресует узел display-тегом, когда
                  // диагностика идёт через боевое ядро.
                  tagPrefix: entry.tagPrefix,
                  // §615 — тела в кэше нет: Update вместо «No nodes found».
                  notLoaded: entry.nodesNotLoaded,
                  onUpdate: _refreshNow,
                  // §734 — файла на устройстве нет: выбрать заново.
                  fileMissing: entry.fileNeedsRepick,
                  onChooseFile: _editSource,
                ),
              ),
            ],
          ),
          // Tab 2: Settings
          _buildSettingsTab(theme),
          // Tab 3: Source
          _buildSourceTab(theme),
          // Tab 4: Filters (§302 — import-rules)
          SubscriptionFiltersTab(
            entry: widget.entry,
            controller: widget.controller,
          ),
        ],
      ),
      ),
    );
  }

  Widget _buildSettingsTab(ThemeData theme) {
    final hasDetour = (_nodes ?? const []).any((n) => n.chained != null);
    return SubscriptionSettingsTab(
      entry: widget.entry,
      directions: _directions, // §248 — подпись Направления override-цели
      // §252 — разворот цели в цепочку «как пакет пойдёт» для превью.
      detourPathHopsOf: (stored) => detourPathHops(stored,
          controller: widget.controller, directions: _directions),
      // §752 — detour подписки снят сборкой у её узлов (цель недоступна).
      buildResults: widget.controller,
      overrideDetourRemoved: () {
        for (final n in widget.entry.list.nodes) {
          final w = detourRemovedWarning(_buildWarningsOfNode(n));
          if (w != null) return w;
        }
        return null;
      },
      hasDetour: hasDetour,
      detourMode: _detourMode,
      onTagPrefixChanged: (val) {
        widget.entry.tagPrefix = val.trim();
        unawaited(widget.controller.persistSources());
      },
      // Фича 565 фаза B — свёртка источника в группу (§74).
      // §568 / задача 570 — занятые имена для редактора свёртки.
      otherSources: [for (final e in widget.controller.entries) e.list],
      onReplaceChanged: (r) async {
        final done = widget.controller.setSourceReplace(widget.entry, r);
        setState(() {}); // значение уже в записи, до первого await
        await done;
      },
      // §393 A6 — каскад на regex-фильтры Направлений, написанные под
      // СТАРЫЙ префикс: считается на коммите поля, не на каждой клавише.
      onTagPrefixCommitted: (_) => unawaited(_commitTagPrefix()),
      onSetDetourMode: _setDetourMode,
      onRegisterDetourServersChanged: (val) {
        setState(() => widget.entry.registerDetourServers = val);
        unawaited(widget.controller.persistSources());
      },
      onRegisterDetourInAutoChanged: (val) {
        setState(() => widget.entry.registerDetourInAuto = val);
        unawaited(widget.controller.persistSources());
      },
      onShowOverrideDetourPicker: () => _showOverrideDetourPicker(),
      // §636 — TLS-политика источника: запись сразу, как у detour.
      onTlsChanged: (v) {
        setState(() => widget.entry.tls = v);
        unawaited(widget.controller.persistSources());
      },
      onDetourChainModeChanged: (val) => unawaited(_setDetourChainMode(val)),
      onCopyUrl: () async {
        final list = widget.entry.list as SubscriptionServers;
        await Clipboard.setData(ClipboardData(text: list.url));
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(getLocalText.s("URL copied")),
              duration: const Duration(seconds: 1)),
        );
      },
      onShowIntervalPicker: _showIntervalPicker,
      onShowOnUpdateActionPicker: _showOnUpdateActionPicker, // §323
      autoReloadOnChange: _autoReloadOnChange, // §338 — перекрытие выбора
      onRefreshNow: _refreshNow,
      onEditSource: _editSource, // §129
      // §289 — per-subscription fetch identity (Default/Custom override).
      onToggleCustomIdentity: (on) {
        setState(() {
          if (on) {
            widget.entry.enableCustomIdentity();
          } else {
            widget.entry.disableCustomIdentity();
          }
        });
        unawaited(widget.controller.persistSources());
      },
      onEditIdentityUserAgent: () => unawaited(_editIdentityUserAgent()),
      onIdentitySendHwidChanged: (v) {
        final id = widget.entry.identity;
        if (id == null) return;
        // §289 — как глобальный _setSendHwid: при первом включении с пустым
        // HWID лениво генерим UUIDv4 (иначе x-hwid не положится — гейт по
        // непустому hwid), device-meta берём как есть из слепка.
        final next = v && id.hwid.isEmpty
            ? id.copyWith(sendHwid: v, hwid: generateUuidV4())
            : id.copyWith(sendHwid: v);
        setState(() => widget.entry.updateIdentity(next));
        unawaited(widget.controller.persistSources());
      },
      onEditIdentityHwid: () => unawaited(_editIdentityField(
            title: 'HWID',
            initial: widget.entry.identity?.hwid ?? '',
            monospace: true,
            apply: (id, v) => id.copyWith(hwid: v.trim()),
          )),
      onRegenerateIdentityHwid: () {
        final id = widget.entry.identity;
        if (id == null) return;
        setState(() =>
            widget.entry.updateIdentity(id.copyWith(hwid: generateUuidV4())));
        unawaited(widget.controller.persistSources());
      },
      onEditIdentityDeviceOs: () => unawaited(_editIdentityField(
            title: 'x-device-os',
            initial: widget.entry.identity?.deviceOs ?? '',
            apply: (id, v) => id.copyWith(deviceOs: v.trim()),
          )),
      onEditIdentityVerOs: () => unawaited(_editIdentityField(
            title: 'x-ver-os',
            initial: widget.entry.identity?.verOs ?? '',
            apply: (id, v) => id.copyWith(verOs: v.trim()),
          )),
      onEditIdentityDeviceModel: () => unawaited(_editIdentityField(
            title: 'x-device-model',
            initial: widget.entry.identity?.deviceModel ?? '',
            apply: (id, v) => id.copyWith(deviceModel: v.trim()),
          )),
    );
  }

  /// §289 — правка UA слепка: пусто = дефолт (брендированный UA). §610 —
  /// общий диалог с пресетами популярных клиентов (см. [showUserAgentDialog]).
  Future<void> _editIdentityUserAgent() async {
    final v = await showUserAgentDialog(
      context,
      initial: widget.entry.identity?.userAgent ?? '',
    );
    if (v == null || !mounted) return;
    final id = widget.entry.identity;
    if (id == null) return;
    setState(() => widget.entry.updateIdentity(id.copyWith(userAgent: v)));
    await widget.controller.persistSources();
  }

  /// §289 — общий edit-диалог одного поля слепка идентичности (зеркало
  /// глобального `_editIdentityText`). Открывает однострочный ввод, применяет
  /// [apply] к текущему слепку и персистит. No-op если Custom не активен.
  Future<void> _editIdentityField({
    required String title,
    required String initial,
    required SubscriptionIdentityOverride Function(
            SubscriptionIdentityOverride id, String value)
        apply,
    bool monospace = false,
  }) async {
    final ctl = TextEditingController(text: initial);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctl,
          autofocus: true,
          maxLines: null,
          style: monospace
              ? const TextStyle(fontFamily: 'monospace', fontSize: 13)
              : null,
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            isDense: true,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(getLocalText.s("Cancel")),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, ctl.text),
            child: Text(getLocalText.s("Save")),
          ),
        ],
      ),
    );
    ctl.dispose();
    if (result == null || !mounted) return;
    final id = widget.entry.identity;
    if (id == null) return;
    setState(() => widget.entry.updateIdentity(apply(id, result)));
    await widget.controller.persistSources();
  }

  /// §129 — сменить источник подписки (online↔file). Переиспользует общий
  /// диалог; index берём по ссылке (мог сместиться от reorder/delete).
  Future<void> _editSource() async {
    final idx = widget.controller.entries.indexOf(widget.entry);
    if (idx < 0) return;
    await showEditSourceDialog(context, idx, widget.entry, widget.controller);
    if (mounted) setState(() {}); // подхватить смену url/имени
  }

  Future<void> _showIntervalPicker() async {
    final list = widget.entry.list as SubscriptionServers;
    // §129/§685 — 0 = «As subscription» (серверный интервал, первым пунктом);
    //             -1 = «Don't auto-update»; дальше ручные значения — сервер
    //             их не перезаписывает.
    final presets = <int>[0, -1, 1, 3, 6, 12, 24, 48, 72, 168];
    final chosen = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(getLocalText.s("Update interval")),
        children: [
          for (final h in presets)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, h),
              child: Row(
                children: [
                  if (h == list.updateIntervalHours)
                    const Icon(Icons.check, size: 18)
                  else
                    const SizedBox(width: 18),
                  const SizedBox(width: 8),
                  Text(switch (h) {
                    < 0 => getLocalText.s("Don't auto-update"),
                    0 => asSubscriptionIntervalLabel(
                        list.meta?.updateIntervalHours),
                    _ => getLocalText.s("%1\$dh (%2\$s)", h, intervalHuman(h)),
                  }),
                ],
              ),
            ),
        ],
      ),
    );
    if (chosen == null || !mounted) return;
    setState(() {
      widget.entry.updateIntervalHours = chosen;
    });
    await widget.controller.persistSources();
  }

  /// §323 — что делать после успешного АВТО-обновления этой подписки.
  /// Ручной ⟳ («Refresh now») режимом не управляется: там юзер на экране,
  /// видит плашку и применяет сам.
  Future<void> _showOnUpdateActionPicker() async {
    final list = widget.entry.list as SubscriptionServers;
    final chosen = await showDialog<SubscriptionOnUpdateAction>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(getLocalText.s("On update")),
        children: [
          for (final a in SubscriptionOnUpdateAction.values)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, a),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (a == list.onUpdateAction)
                    const Icon(Icons.check, size: 18)
                  else
                    const SizedBox(width: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(switch (a) {
                          SubscriptionOnUpdateAction.rebuild =>
                            getLocalText.s("Rebuild config"),
                          SubscriptionOnUpdateAction.reload =>
                            getLocalText.s("Rebuild and reload core"),
                          SubscriptionOnUpdateAction.none =>
                            getLocalText.s("Do nothing"),
                        }),
                        Text(
                          switch (a) {
                            SubscriptionOnUpdateAction.rebuild => getLocalText.s(
                                "New nodes go into the config; apply the change yourself"),
                            SubscriptionOnUpdateAction.reload => getLocalText.s(
                                "New nodes apply at once; the connection drops for a few seconds"),
                            SubscriptionOnUpdateAction.none => getLocalText.s(
                                "Nodes update in the list only; the config waits for the next rebuild"),
                          },
                          style: Theme.of(ctx).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
    if (chosen == null || !mounted) return;
    setState(() {
      widget.entry.onUpdateAction = chosen;
    });
    await widget.controller.persistSources();
  }

  Future<void> _refreshNow() async {
    final idx = widget.controller.entries.indexOf(widget.entry);
    if (idx < 0) return;
    final outcome = await widget.controller.updateAt(idx);
    if (!mounted) return;
    setState(() {});
    _showUpdateResult(outcome);
  }

  /// 801 — итог ручного Update. §734 — файловой подписке без файла обновить
  /// нечем: вместо итога говорим, что делать.
  void _showUpdateResult(SubscriptionUpdateOutcome outcome) {
    if (widget.entry.fileNeedsRepick) {
      showFileRepickSnack(context);
      return;
    }
    showSubscriptionUpdateSnack(context,
        single: true,
        changed: outcome == SubscriptionUpdateOutcome.changed ? 1 : 0,
        failed: outcome == SubscriptionUpdateOutcome.failed ? 1 : 0,
        servers: widget.entry.nodeCount);
  }

  /// §393 A6 — префикс допечатан: переписать литеральные вхождения старого
  /// префикса в фильтрах Направлений, про неоднозначные предупредить.
  Future<void> _commitTagPrefix() async {
    final oldPrefix = _committedTagPrefix;
    final newPrefix = widget.entry.tagPrefix;
    if (oldPrefix == newPrefix) return;
    _committedTagPrefix = newPrefix;
    // §439 (D-113) — префикс одиночного сервера входит в его корневой адрес:
    // ссылки на его узлы переписываются (у подписки — no-op).
    await widget.controller.relinkServerTagPrefix(widget.entry, oldPrefix);
    if (!mounted) return;
    // Свежий список: Направления могли поменяться, пока экран открыт.
    await _loadDirections();
    if (!mounted) return;
    final outcome = await applyTagPrefixCascade(
      directions: _directions,
      oldPrefix: oldPrefix,
      newPrefix: newPrefix,
      sub: widget.controller,
      containerId: widget.entry.list.id,
    );
    if (!mounted || outcome.isEmpty) return;
    await _loadDirections(); // переписанные фильтры — в буфер экрана
    if (!mounted) return;
    showTagPrefixCascadeSnackBar(context, outcome);
  }

  /// §248 — загрузка Направлений (initState + refresh перед пикером).
  Future<void> _loadDirections() async {
    final directions = await SettingsStorage.getDirections();
    final linkGroups = await SettingsStorage.getLinkGroups();
    final chains = await SettingsStorage.getChains();
    if (!mounted) return;
    setState(() {
      _directions = directions;
      _linkGroups = linkGroups;
      _chains = chains;
    });
  }

  /// §338 — галка «автоперезапуск при смене настроек» (App Settings). Включена
  /// → строка «On update» скрыта: выбор перекрыт глобально.
  Future<void> _loadAutoReloadOnChange() async {
    final v = await SettingsStorage.getAutoReloadOnChange();
    if (!mounted || v == _autoReloadOnChange) return;
    setState(() => _autoReloadOnChange = v);
  }

  /// Replace existing ведёт через выбранный и те серверы, что шли своим
  /// detour: главное Направление могло держаться только на них. Отказ — как
  /// при выборе цели, прежний вариант остаётся. Прочие варианты новых серверов
  /// через Направление не ведут.
  Future<void> _setDetourChainMode(DetourChainMode mode) async {
    final entry = widget.entry;
    if (mode == DetourChainMode.replace) {
      final before = entry.detourPolicy;
      final err = await widget.controller.mainDirectionDetourCheck(
          entry.withDetourPolicy(entry.detourPolicy.copyWith(chainMode: mode)),
          [entry.overrideDetour]);
      // За время проверки выбрали другое — действует последний выбор.
      if (!mounted || entry.detourPolicy != before) return;
      if (err != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(err.render())));
        return;
      }
    }
    setState(() => entry.detourChainMode = mode);
    await widget.controller.persistSources();
  }

  Future<void> _showOverrideDetourPicker() async {
    // §239 — единый пикер; для подписки кандидаты — «свободные» одиночки и
    // члены включённых папок (ветка на папку, ссылка — пара «папка + тег»).
    // §248 — свежие Направления (могли измениться, пока экран открыт).
    await _loadDirections();
    if (!mounted) return;
    final chosen = await showDetourTargetPicker(
      context,
      controller: widget.controller,
      directions: _directions,
      linkGroups: _linkGroups,
      chains: _chains,
      holder: sourceNodeAddresses(widget.entry.list),
      selfSourceId: widget.entry.list.id,
    );
    if (chosen == null || !mounted) return;
    // Главное Направление не должно остаться без серверов: отказ —
    // SnackBar'ом, прежнее значение остаётся.
    final entry = widget.entry;
    final err = await widget.controller.mainDirectionDetourCheck(
        entry.withDetourPolicy(entry.detourPolicy.copyWith(
            overrideDetour: chosen.link,
            useDetourServers: chosen.link.isNotEmpty ? true : null)),
        [chosen.link]);
    if (!mounted) return;
    if (err != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(err.render())));
      return;
    }
    setState(() {
      widget.entry.overrideDetour = chosen.link;
      // §111: leftover useDetourServers=false (mode был None) молча гасит
      // override в builder'е. Для полного UI идемпотентно.
      if (chosen.link.isNotEmpty) widget.entry.useDetourServers = true;
    });
    unawaited(widget.controller.persistSources());
  }

  /// §302 — тело, раскрытое из base64 (тот же путь, что у парсера: `decode`).
  /// `UriLines` склеиваем обратно построчно — это ровно тот список строк, по
  /// которому работают import-rules. INI/Amnezia/JSON отдаём как текст. Если
  /// декодировать нечего (тело и так plain) — вернём его без изменений, а
  /// галку в UI покажем неактивной через [_sourceIsBase64].
  String get _decodedSource {
    if (_rawSource.isEmpty) return '';
    final d = decode(_rawSource);
    return switch (d) {
      UriLines(lines: final l) => l.join('\n'),
      IniConfig(text: final t) || ProfileConfig(text: final t) => t,
      AmneziaConfig(iniTexts: final ts) => ts.join('\n\n'),
      JsonConfig() => _rawSource,
      DecodeFailure() => _rawSource,
    };
  }

  /// Тело реально закодировано (raw ≠ decoded) — только тогда галка имеет
  /// смысл. Для plain-подписок она неактивна: раскрывать нечего.
  bool get _sourceIsBase64 =>
      _rawSource.isNotEmpty && _decodedSource.trim() != _rawSource.trim();

  Widget _buildSourceTab(ThemeData theme) {
    final entry = widget.entry;
    final decodable = _sourceIsBase64;
    // Дефолт — раскрытый вид: галка показывается только когда есть что
    // раскрывать, так что показ ⇒ включено. Явный выбор юзера важнее.
    final showDecoded = decodable && (_decodeSource ?? true);
    return SubscriptionSourceTab(
      hasUrl: entry.url.isNotEmpty,
      sourceLoading: _sourceLoading,
      sourceError: _sourceError,
      rawHeaders: _rawHeaders,
      rawSource: showDecoded ? _decodedSource : _rawSource,
      showAllHeaders: _showAllHeaders,
      importantHeaders: _filteredHeaders(important: true),
      moreHeaders: _filteredHeaders(important: false),
      onRefetch: () => unawaited(_fetchSourceLive()),
      onToggleShowAll: () =>
          setState(() => _showAllHeaders = !_showAllHeaders),
      canDecode: decodable,
      decoded: showDecoded,
      onToggleDecode: (v) => setState(() => _decodeSource = v),
    );
  }

  // ─── Detour mode (тернарный radio over {useDetourServers, overrideDetour})
  // Mapping см. в comment у RadioListTile блока в _buildSettingsTab.

  DetourMode get _detourMode {
    if (!widget.entry.useDetourServers) return DetourMode.none;
    if (widget.entry.overrideDetour.isNotEmpty) return DetourMode.override;
    return DetourMode.use;
  }

  void _setDetourMode(DetourMode mode) {
    setState(() {
      switch (mode) {
        case DetourMode.use:
          widget.entry.useDetourServers = true;
          widget.entry.overrideDetour = NodeLink.none;
        case DetourMode.override:
          widget.entry.useDetourServers = true;
          // overrideDetour сохраняем — может уже выбран ранее. Если пусто —
          // открываем picker сразу (юзер хочет Override, надо его сконфигурить).
          if (widget.entry.overrideDetour.isEmpty) {
            unawaited(_showOverrideDetourPicker());
          }
        case DetourMode.none:
          widget.entry.useDetourServers = false;
          widget.entry.overrideDetour = NodeLink.none;
      }
    });
    unawaited(widget.controller.persistSources());
  }
}
