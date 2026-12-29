import 'dart:async';
import 'dart:convert' show utf8;
import 'dart:io';

import 'package:file_picker/file_picker.dart' show FileType;
import 'package:flutter/foundation.dart' show listEquals, setEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../controllers/home_controller.dart';
import '../controllers/subscription_controller.dart';
import '../models/direction.dart';
import '../models/custom_rule.dart';
import '../models/dns_ref.dart';
import '../models/parser_config.dart';
import '../services/builder/preset_expand.dart' show PresetNode;
import '../services/builder/rule_order.dart';
import '../services/app_log.dart';
import '../services/pending_group_picks.dart';
import '../services/builder/direction_pool_preview.dart';
import '../services/direction_mutations.dart';
import '../services/dns/preset_full_names.dart';
import '../services/error_format.dart';
import '../services/file_export.dart';
import '../services/file_import.dart';
import '../widgets/template_aware_state.dart';
import '../services/preset_nodes_view.dart';
import '../services/preset_on_change.dart';
import '../services/rule_display_names.dart';
import '../services/rule_set_downloader.dart';
import '../services/rule_set_files.dart';
import '../services/storage_migration/rule_set_cache_ids.dart';
import '../services/rule_links.dart';
import '../services/rule_transfer.dart';
import '../services/selectable_to_custom.dart';
import '../services/settings_storage.dart';
import '../services/template_loader.dart';
import '../widgets/ui_helpers.dart';
import '../services/url_launcher.dart';
import '../services/utf8_decode.dart';
import '../widgets/export_action_sheet.dart';
import '../services/rule_target_servers.dart';
import '../widgets/outbound_picker.dart';
import 'direction_edit_screen.dart';
import 'custom_rule_edit_screen.dart';
import 'dns_settings_tab.dart';
import 'lazy_persist_mixin.dart';
import 'routing_screen/new_direction_dialog.dart';
import 'routing_screen/routing_screen_helpers.dart';
import 'routing_screen/routing_screen_menus.dart';
import 'routing_screen/rule_transfer_dialogs.dart';
import 'routing_screen/widgets/custom_rule_tile.dart';
import 'routing_screen/widgets/preset_catalog_tile.dart';
import 'routing_screen/widgets/route_final_tile.dart';
import 'routing_screen/widgets/routing_group_tile.dart';
import 'routing_screen/widgets/routing_tabs.dart';
import 'routing_screen/widgets/srs_status_button.dart';
import 'tun_apps_tab.dart';
import '../services/l10n/locale_controller.dart';
import '../widgets/focus_safe_tab_bar_view.dart';

part 'routing_screen/routing_srs_cache.dart';

/// §655 — вкладки экрана Routing в порядке полосы. Индекс = позиция в
/// `TabBar`: Rules = 2 (гейт меню ⋮ §396), DNS = 3.
enum RoutingTab { directions, presets, rules, dns, tunnelApps }

class RoutingScreen extends StatefulWidget {
  const RoutingScreen({
    super.key,
    required this.subController,
    required this.homeController,
    this.focusDirectionTag,
    this.initialTab = RoutingTab.directions,
    this.rulesLink,
  });

  final SubscriptionController subController;
  final HomeController homeController;

  /// §258 — при открытии показать Направление с этим тегом и мигнуть его тайлом
  /// (навигация «хоп рантайм-цепочки → Направление», openTagOwner). null = нет.
  final String? focusDirectionTag;

  /// Вкладка при открытии. §262 — Presets из листа DNS-health «Enable
  /// FakeIP» (юзер видит каталог, находит FakeIP); §655 — DNS из листа
  /// DNS-health и nudge-ссылок `route:dns`, `route:routing/dns`.
  final RoutingTab initialTab;

  /// Задача 819 — ссылка `lxbox://rules/…`, открытая снаружи: после загрузки
  /// экрана сразу идёт её импорт (предпросмотр с подтверждением).
  final String? rulesLink;

  @override
  State<RoutingScreen> createState() => _RoutingScreenState();
}

class _RoutingScreenState extends State<RoutingScreen>
    with
        WidgetsBindingObserver,
        LazyPersistMixin<RoutingScreen>,
        _RoutingSrsCacheMixin,
        TemplateAwareState<RoutingScreen>,
        SnackHelper<RoutingScreen>,
        SingleTickerProviderStateMixin<RoutingScreen> {
  @override
  WizardTemplate? _template;
  // §534 — снимок глобального userVars (`SettingsStorage.getAllVars()`) для
  // гейта rule_set'ов пресетов на ref-переменной (§265): гейт на пути
  // скачивания/UI считается по тому же словарю, что у билдера. Обновляется в
  // начале каждого `_refreshSrsCache` (сейчас он зовётся из `_load` — на
  // открытии экрана). Может отстать, если глобальную переменную поменяли, не
  // покидая Routing; у наборов текущего шаблона ref-гейтов нет, а появится
  // такой — пересчёт на следующем `_refreshSrsCache`.
  @override
  Map<String, String> _userVars = const {};
  @override
  final _directions = <Direction>[]; // §125 — source-of-truth Направлений (storage)
  // §219 — кэш опций outbound: _outboundOptions() звался в itemBuilder на КАЖДЫЙ
  // custom-rule tile (N Направлений × M правил реконструкций/build). Инвалидируем
  // при любой мутации _directions (_invalidateOutboundOptions).
  List<RoutingOutboundOption>? _cachedOutboundOptions;

  /// Задача 790 — цели раздела Servers пикера Action (сервер, Tailscale,
  /// цепочка, группа). Пересчитывается после загрузки и правки источников.
  List<RuleTargetServer> _targetServers = const [];
  // §674 — пул кандидатов Направлений от сборщика (не снимок ядра): число
  // узлов в подписи и превью редактора работают без туннеля. null — ещё
  // считается; поколение отсекает устаревший ответ.
  List<String>? _nodePool;
  Future<List<String>>? _nodePoolFuture;
  int _nodePoolGen = 0;
  Timer? _nodePoolDebounce;
  @override
  String _routeFinal = '';
  @override
  final _customRules = <CustomRule>[];
  @override
  final _srsCached = <String>{}; // rule.id → файл есть в кэше
  @override
  final _srsDownloading = <String>{}; // rule.id → идёт загрузка
  @override
  bool _loading = true;
  // §076/§085 R4/§107: staging через LazyPersistMixin (markDirty/stageChanges).

  // §258 — подсветка Направления при focusDirectionTag (навигация из рантайм-цепочки
  // View-экрана). Ключи per-tag: таб Directions — нелениый ListView(children:),
  // тайл смонтирован с первого кадра, retry (§255) не нужен.
  final _directionKeys = <String, GlobalKey>{};
  String? _highlightedDirectionTag;
  Timer? _directionHighlightTimer;

  /// §673 — индекс перетаскиваемого Направления (подсветка запретных зон);
  /// null вне drag.
  int? _dragDirectionIndex;

  @override
  SubscriptionController get lazyController => widget.subController;

  // §279 — загрузка стартует из onLocaleTemplateFetch (TemplateAwareState):
  // первый вызов (до первого build) — полный _load(); смена локали — только
  // refetch локализованного шаблона (буферы Направлений/правил юзера не трогаем;
  // live-label'ы пресетов и каталог перерендерятся из нового _template).
  @override
  void onLocaleTemplateFetch({required bool first}) {
    if (first) {
      unawaited(_load().then((_) {
        _focusDirectionIfAny();
        return _refreshTargetServers();
      }).then((_) {
        final link = widget.rulesLink;
        if (link != null && mounted) {
          unawaited(_importRulesFromLink(link, fromOutside: true));
        }
      }));
    } else {
      unawaited(_refetchTemplate());
    }
  }

  Future<void> _refetchTemplate() async {
    final template = await TemplateLoader.load();
    if (!mounted) return;
    setState(() => _template = template);
  }

  late final TabController _tabController;

  /// §655 — индекс, с которого считается уход с вкладки DNS. Граница —
  /// смена `TabController.index`, а не `animation.value` (И4).
  late int _lastTabIndex;

  /// §655 — записи вкладки DNS (staging и прямые записи `custom_rules`/vars).
  final _dnsTabWrites = DnsTabWrites();

  /// §655 — перечитывание буферов после записей вкладки DNS: одно в работе,
  /// повторный запрос на это время копится флагом.
  Future<void>? _sharedResync;
  bool _sharedResyncAgain = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: RoutingTab.values.length,
      vsync: this,
      initialIndex: widget.initialTab.index,
    );
    _lastTabIndex = _tabController.index;
    _tabController.addListener(_onTabIndexChanged);
    _dnsTabWrites.addListener(_onDnsTabWrite);
    // §578 — правка узла при открытом Routing (редактор узла, Debug API,
    // toggle источника) меняет подпись пресета с `for_each_node`.
    widget.subController.addListener(_onSubControllerChanged);
    _replaceRenameMark = widget.subController.replaceRenameMark;
    _refreshNodePool();
    // §601 — файл набора скачало автообновление при открытом экране: строка
    // «ждёт скачивания» становится рабочей без переоткрытия.
    _ruleSetCacheSub = RuleSetDownloader.changes.listen((_) {
      if (!mounted || _loading) return;
      unawaited(_refreshSrsCache().then((_) {
        if (mounted) setState(() {});
      }));
    });
  }

  StreamSubscription<String>? _ruleSetCacheSub;

  /// Задача 820 — отметка переименований групп источников, до которой буферы
  /// экрана догнаны.
  int _replaceRenameMark = 0;

  void _followReplaceRenames() {
    final since = _replaceRenameMark;
    _replaceRenameMark = widget.subController.replaceRenameMark;
    if (since == _replaceRenameMark) return;
    final next = [
      for (final d in _directions)
        widget.subController.followReplaceRenames(d, since: since),
    ];
    _directions
      ..clear()
      ..addAll(next);
    _resyncSharedBuffers();
  }

  @override
  void dispose() {
    widget.subController.removeListener(_onSubControllerChanged);
    unawaited(_ruleSetCacheSub?.cancel());
    _directionHighlightTimer?.cancel();
    _nodePoolDebounce?.cancel();
    _tabController.removeListener(_onTabIndexChanged);
    _tabController.dispose();
    _dnsTabWrites.removeListener(_onDnsTabWrite);
    super.dispose();
  }

  /// §655 И2 — уход с вкладки DNS: дождаться её записей и перечитать буферы.
  void _onTabIndexChanged() {
    final index = _tabController.index;
    if (index == _lastTabIndex) return;
    final leftDns = _lastTabIndex == RoutingTab.dns.index;
    _lastTabIndex = index;
    if (leftDns) _resyncSharedBuffers();
  }

  /// §655 И4 — запись вкладки DNS завершилась, когда индекс уже ушёл с неё
  /// (тап по вкладке: индекс меняется в начале анимации, а вкладка DNS ещё
  /// видна и принимает правки). Пока индекс на DNS, перечитывать незачем:
  /// это сделает уход.
  void _onDnsTabWrite() {
    if (_tabController.index != RoutingTab.dns.index) _resyncSharedBuffers();
  }

  void _resyncSharedBuffers() {
    if (_sharedResync != null) {
      _sharedResyncAgain = true;
      return;
    }
    _sharedResync = () async {
      do {
        _sharedResyncAgain = false;
        await _reloadSharedBuffers();
      } while (_sharedResyncAgain && mounted);
    }()
        .whenComplete(() => _sharedResync = null);
    unawaited(_sharedResync);
  }

  /// §655 И2 — вкладка DNS пишет `custom_rules` (переименование сервера,
  /// DNS-аспект правила, `dns_enable` пресета) и vars (каскад §266) мимо
  /// буферов Routing. Перечитываем `custom_rules`, `route_final` и vars БЕЗ
  /// markDirty: только буферы и перерисовка. Иначе следующий staging
  /// Rules/Presets затёр бы правки вкладки DNS устаревшим буфером.
  Future<void> _reloadSharedBuffers() async {
    await _dnsTabWrites.settle();
    if (!mounted || _loading) return;
    final storedFinal = await SettingsStorage.getRouteFinal();
    final rules = await SettingsStorage.getCustomRules();
    if (!mounted) return;
    _routeFinal = storedFinal.isNotEmpty ? storedFinal : 'vpn-1';
    _customRules
      ..clear()
      ..addAll(rules);
    await rememberStored(only: const ['route_final', 'rules']);
    // vars (`_userVars`) и кэш наборов — по обновлённым правилам.
    await _refreshSrsCache();
    if (!mounted) return;
    setState(() {});
  }

  /// Задача 790 — пересчёт целей Servers из источников, цепочек и групп.
  Future<void> _refreshTargetServers() async {
    final chains = await SettingsStorage.getChains();
    final groups = await SettingsStorage.getLinkGroups();
    if (!mounted) return;
    final next = collectRuleTargetServers(
      lists: [for (final e in widget.subController.entries) e.list],
      chains: chains,
      groups: groups,
      directions: _directions,
    );
    if (listEquals(next, _targetServers)) return;
    setState(() => _targetServers = next);
  }

  void _onSubControllerChanged() {
    _followReplaceRenames();
    unawaited(_refreshTargetServers());
    // §674 — источники поменялись: пул пересчитать (с отсрочкой — контроллер
    // уведомляет пачками).
    _nodePoolDebounce?.cancel();
    _nodePoolDebounce =
        Timer(const Duration(milliseconds: 300), _refreshNodePool);
    if (!mounted || _loading) return;
    // §578/§643 — строка пресета с `for_each_node` показывает обслуживаемые
    // узлы: правка источника (включение, `skip_tailscale_presets`,
    // `allow_*`) её меняет.
    final types = presetLoopNodeTypes(_template?.selectableRules ?? const []);
    if (types == null || types.isNotEmpty) {
      setState(() {});
    }
  }

  /// §578/§643 — узлы источников для пресетов с обходом узлов (строка
  /// пресета и превью редактора), см. [presetNodesForView].
  List<PresetNode> _presetViewNodes() => presetNodesForView(
        [for (final e in widget.subController.entries) e.list],
        nodeTypes:
            presetLoopNodeTypes(_template?.selectableRules ?? const []),
        lastEmittedTagMap: widget.subController.lastEmittedTagMap,
      );

  /// §258 — после загрузки Направлений: скролл к focusDirectionTag + вспышка 2.2 с
  /// (зеркало _focusMember в folder_detail_screen, §255).
  void _focusDirectionIfAny() {
    final tag = widget.focusDirectionTag;
    if (tag == null || !mounted) return;
    if (!_directions.any((c) => c.tag == tag)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _highlightedDirectionTag = tag);
      final ctx = _directionKeys[tag]?.currentContext;
      if (ctx != null) {
        unawaited(
          Scrollable.ensureVisible(
            ctx,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOutCubic,
            alignment: 0.3,
          ),
        );
      }
      _directionHighlightTimer?.cancel();
      _directionHighlightTimer = Timer(const Duration(milliseconds: 2200), () {
        if (mounted) setState(() => _highlightedDirectionTag = null);
      });
    });
  }

  // §085 R4 — alias: сохраняет существующие call-sites `_markDirty()`.
  @override
  void _markDirty({Map<String, Object?>? since}) => markDirty(since: since);

  /// См. [RoutingHelpers.remoteRuleSetsOf].
  @override
  List<PresetRemoteRuleSet> _remoteRuleSetsOf(
    SelectableRule preset, [
    CustomRulePreset? rule,
  ]) => RoutingHelpers.remoteRuleSetsOf(preset, rule, _userVars);

  /// См. [RoutingHelpers.presetSrsKey].
  @override
  String _presetSrsKey(CustomRulePreset rule, String tag) =>
      RoutingHelpers.presetSrsKey(rule, tag);

  /// См. [RoutingHelpers.presetNeedsDownload].
  @override
  bool _presetNeedsDownload(CustomRulePreset rule, SelectableRule preset) =>
      RoutingHelpers.presetNeedsDownload(rule, preset, _srsCached,
          globalVars: _userVars);

  /// §219 — сбросить кэш опций после мутации `_directions`.
  @override
  void _invalidateOutboundOptions() => _cachedOutboundOptions = null;

  /// См. [RoutingHelpers.outboundOptions] (семантика списка — там). Глобальный
  /// ✨auto убран — каждое Направление имеет свой `<tag>-auto`, который опцией
  /// роутинга не выставляем (это внутренняя деталь Направления). Кэш §219
  /// инвалидируется на любой мутации Направлений.
  List<RoutingOutboundOption> _outboundOptions() =>
      _cachedOutboundOptions ??= RoutingHelpers.outboundOptions(_directions);

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Scaffold(
        appBar: AppBar(title: Text(getLocalText.s("Routing"))),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    final template = _template!;
    final bottomPad = MediaQuery.of(context).padding.bottom + 24;

    // §262/§655 — начальная вкладка задаётся в initState (`initialTab`).
    return Scaffold(
      appBar: AppBar(
        title: Text(getLocalText.s("Routing")),
        actions: [
          // §396 — меню экспорта/импорта правил. Живёт в AppBar (решение
          // владельца: «⋮ на самом верху, напротив Routing»), но видно
          // только на табе Rules (index 2) — на остальных табах меню про
          // правила сбивало бы с толку. animation (а не index) — чтобы
          // кнопка появлялась уже во время свайпа, а не по его завершении.
          AnimatedBuilder(
            animation: _tabController.animation!,
            builder: (_, _) {
              final onRulesTab =
                  _tabController.animation!.value.round() ==
                  RoutingTab.rules.index;
              if (!onRulesTab) return const SizedBox.shrink();
              return RulesMenuButton(
              // §398 — пресеты не экспортируются; при этом уйти на шаг
              // DNS можно и без правил, поэтому гейт снят до «есть хоть
              // какие-то настройки» (пустой storage — экран пуст в любом
              // случае).
              canExport: true,
                onExport: _exportRules,
                onImport: _importRules,
              );
            },
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: [
            Tab(text: getLocalText.s("Directions")),
            Tab(text: getLocalText.s("Presets")),
            Tab(text: getLocalText.s("Rules")),
            Tab(text: getLocalText.s("DNS")),
            Tab(text: getLocalText.s("Tunnel apps")),
          ],
        ),
      ),
      body: FocusSafeTabBarView(
        controller: _tabController,
        children: [
          // ─── Directions: Направления (CRUD) + Auto tuning ───
          RoutingDirectionsTab(
            bottomPad: bottomPad,
            directionCount: _directions.length,
            // §673 — перестановка тем же bulk-путём, что Debug API reorder.
            onReorder: _onReorderDirection,
            onReorderStart: (i) {
              listInHand = true;
              setState(() => _dragDirectionIndex = i);
            },
            onReorderEnd: (_) {
              listInHand = false;
              setState(() => _dragDirectionIndex = null);
            },
            itemKey: (i) => ValueKey('direction-${_directions[i].tag}'),
            itemBuilder: (i) => _buildDirectionTile(_directions[i], i),
            // §393 A3 — лимита на количество Направлений больше нет
            // (паритет с лаунчером); счётчик показывает, сколько их.
            onAddDirection: _addDirection,
          ),

          // ─── Presets: catalog of pre-built rules to copy into Rules ───
          RoutingPresetsTab(
            bottomPad: bottomPad,
            catalogTiles: template.selectableRules
                .map(_buildPresetCatalogTile)
                .toList(),
          ),

          // ─── Rules: unified custom routing (spec §030) ───
          RoutingRulesTab(
            bottomPad: bottomPad,
            itemCount: _customRules.length,
            onReorder: _onReorderCustomRule,
            onReorderStart: (_) => listInHand = true,
            onReorderEnd: (_) => listInHand = false,
            itemKey: (i) => ValueKey(_customRules[i].id),
            itemBuilder: _buildCustomRuleTile,
            onAdd: _addCustomRule,
            // §676 — route.final в хвосте Rules (последнее неявное правило).
            routeFinalTile: _buildRouteFinalTile(),
          ),

          // ─── DNS: серверы, правила, кэш (§655, бывший экран DNS Settings) ───
          // Без keep-alive: вход — свежая загрузка (И1), уход — dispose
          // со staging'ом; Routing ждёт записи и перечитывает буферы (И2).
          DnsSettingsTab(
            subController: widget.subController,
            homeController: widget.homeController,
            writes: _dnsTabWrites,
          ),

          // ─── Tunnel apps: §046 OS-level split-tunneling ───
          TunAppsTab(
            homeController: widget.homeController,
            subController: widget.subController,
          ),
        ],
      ),
    );
  }

  Widget _buildDirectionTile(Direction direction, int index) {
    // §258 — вспышка при focusDirectionTag (стиль как у члена папки, §255).
    final cs = Theme.of(context).colorScheme;
    final highlighted = _highlightedDirectionTag == direction.tag;
    // §673 — на время drag строки запретных зон подкрашены цветом ошибки
    // (та же форма, что у вспышки §258).
    final forbidden = _inForbiddenZone(index);
    return AnimatedContainer(
      key: _directionKeys.putIfAbsent(direction.tag, GlobalKey.new),
      duration: const Duration(milliseconds: 200),
      decoration: forbidden
          ? BoxDecoration(
              color: cs.error.withValues(alpha: 0.12),
              border: Border(left: BorderSide(color: cs.error, width: 3)),
            )
          : highlighted
              ? BoxDecoration(
                  color: cs.primaryContainer.withValues(alpha: 0.5),
                  border:
                      Border(left: BorderSide(color: cs.primary, width: 3)),
                )
              : null,
      child: RoutingDirectionTile(
        direction: direction,
        dragIndex: index,
        nodeCount: _nodeCountFor(direction),
        onToggle: (val) => unawaited(_toggleDirection(direction, val)),
        onTap: () => _editDirection(direction),
      ),
    );
  }

  /// §673 — строка [index] в запретной зоне перетаскиваемого Направления:
  /// Направление, включающее его, и всё ниже; цель его `include` и всё выше.
  bool _inForbiddenZone(int index) {
    final drag = _dragDirectionIndex;
    if (drag == null || index == drag || drag >= _directions.length) {
      return false;
    }
    final b = directionMoveBounds(_directions, drag);
    final below = b.includedBy;
    final above = b.includesAbove;
    if (below != null && index >= _directions.indexOf(below)) return true;
    if (above != null && index <= _directions.indexOf(above)) return true;
    return false;
  }

  /// §673 — перестановка Направлений. Запись — тот же
  /// [DirectionMutations.bulkReplace], что у `POST /directions/reorder` (bulk
  /// replace, без heal'ов). Правило 026 «Other directions — только выше»:
  /// сброс в запретную зону ([directionMoveBounds]) не меняет список и
  /// объясняется SnackBar'ом; та же проверка у Debug API отвечает 409.
  /// `vpn-1` переставляется, как и в Debug API. [newIndex] приходит из
  /// `onReorderItem` — уже в списке без перетаскиваемого элемента.
  Future<void> _onReorderDirection(int oldIndex, int newIndex) async {
    if (_dragDirectionIndex != null) {
      setState(() => _dragDirectionIndex = null);
    }
    if (oldIndex < 0 || oldIndex >= _directions.length) return;
    if (newIndex < 0 || newIndex > _directions.length - 1) return;
    if (oldIndex == newIndex) return;
    final b = directionMoveBounds(_directions, oldIndex);
    final moving = _directions[oldIndex];
    final String? blocked = newIndex > b.max
        ? getLocalText.s('Cannot move: "%s" includes "%s"',
            b.includedBy!.displayLabel, moving.displayLabel)
        : newIndex < b.min
            ? getLocalText.s('Cannot move: "%s" includes "%s"',
                moving.displayLabel, b.includesAbove!.displayLabel)
            : null;
    if (blocked != null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(blocked)));
      return;
    }
    setState(() {
      final moved = _directions.removeAt(oldIndex);
      _directions.insert(newIndex, moved);
      _invalidateOutboundOptions();
    });
    _markDirty();
    await flushNow();
    if (!mounted) return;
    await widget.homeController.refreshDirectionLabels();
  }

  /// Вкл/выкл Направления. §202/§248 — идёт через storage-API: disable лечит
  /// ссылки покинутых ролей (rules → vpn-1, detour-ссылки → None) и
  /// возвращает счётчики для SnackBar. Storage мутируем ДО локальных
  /// буферов: stageChanges (markDirty) тогда пишет в кэш уже вылеченные
  /// значения, а не затирает их устаревшим буфером экрана.
  Future<void> _toggleDirection(Direction direction, bool val) async {
    final next = await DirectionMutations.overCurrent(
        direction, direction.copyWith(enabled: val));
    if (next == null) {
      await followOutside();
      return tellGone(direction.displayLabel);
    }
    final healed = await DirectionMutations.update(next, widget.subController);
    if (!mounted) return;
    await _resyncHealedRefs(healed);
    if (!mounted) return;
    setState(() {
      final i = _directions.indexWhere((c) => c.tag == direction.tag);
      if (i >= 0) _directions[i] = next;
      _invalidateOutboundOptions();
      _markDirty();
    });
    // enable heal'ов не даёт (нулевые счётчики) — SnackBar молчит.
    _notifyHealed(next, healed, ruleLead: getLocalText.s('disabled'));
  }

  /// §248 — heal мог переписать route_final / custom-rule outbounds в storage
  /// (→ vpn-1); подтягиваем локальные буферы экрана, иначе следующий
  /// stageChanges затёр бы вылеченные значения устаревшим буфером.
  ///
  /// §275 — detour-ссылки живут в `_entries` контроллера (не в буферах
  /// экрана); их зеркальный ресинк делает `DirectionMutations` в той же
  /// операции, что и storage-heal — здесь только буферы экрана.
  Future<void> _resyncHealedRefs(DirectionHealResult healed) async {
    if (healed.rules == 0) return;
    final storedFinal = await SettingsStorage.getRouteFinal();
    _routeFinal = storedFinal.isNotEmpty ? storedFinal : 'vpn-1';
    _customRules
      ..clear()
      ..addAll(await SettingsStorage.getCustomRules());
    await rememberStored(only: const ['route_final', 'rules']);
  }

  /// §248 Q3 — heal молчаливым не бывает: SnackBar со счётчиками вылеченных
  /// ссылок после мутации Направления. [ruleLead] — вводная для rules-части
  /// («disabled»; §274 убрал flag-set-heal и его вводную, задача 783 —
  /// уведомление удаления: всё названо в подтверждении).
  /// Оба счётчика ненулевые → один суммарный SnackBar. Нулевые → тишина.
  void _notifyHealed(
    Direction direction,
    DirectionHealResult healed, {
    required String ruleLead,
  }) {
    if (healed.rules == 0 &&
        healed.detours == 0 &&
        healed.includes == 0 &&
        // §393 D2 — вычистка позиций цепочек тоже бывает одиночной: на
        // Направление могла ссылаться только цепочка. Без этого условия
        // укорачивание маршрута прошло бы молча.
        healed.chainPositions == 0 &&
        healed.dnsServers == 0) {
      return;
    }
    final label = direction.label.isNotEmpty ? direction.label : direction.tag;
    // §393 A3 — include-heal бывает ТОЛЬКО на удалении, а удаление с задачи
    // 783 сюда не приходит; условие держит общий форматтер счётчиков.
    final lead = healed.rules > 0 ||
            healed.includes > 0 ||
            healed.chainPositions > 0 ||
            healed.dnsServers > 0
        ? getLocalText.s('Direction "%1\$s" %2\$s', label, ruleLead)
        : getLocalText.s('Direction "%s" is no longer a detour target', label);
    // §292 — части сообщения из единого форматтера (общий с node_list).
    final parts = DirectionMutations.healMessageParts(healed);
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('$lead — ${parts.join(', ')}.')));
  }

  /// Кол-во нод Направления после regex-фильтра (для subtitle). -1 = пул ещё
  /// считается.
  int _nodeCountFor(Direction direction) {
    final all = _nodePool;
    if (all == null) return -1;
    // §604 — тот же фильтр, что у сборки (с инверсией «Exclude matching»).
    final own = direction.filterNodeTags(all).toSet();
    // 790 — и группы источников, взятые галкой мимо фильтра.
    return own.union({
      for (final t in all)
        if (direction.include.contains(t)) t,
    }).length;
  }

  /// §674 — пересчитать пул кандидатов Направлений по хранилищу (сборщик,
  /// без побочных эффектов). Возвращает тот же future, что получит редактор.
  @override
  Future<List<String>> _refreshNodePool() {
    final gen = ++_nodePoolGen;
    final f = directionPoolPreview(
        [for (final e in widget.subController.entries) e.list]);
    _nodePoolFuture = f;
    f.then(
      (v) {
        if (!mounted || gen != _nodePoolGen) return;
        setState(() => _nodePool = v);
      },
      onError: (Object e) =>
          AppLog.I.warning('Direction pool preview failed: $e'),
    );
    return f;
  }

  Future<void> _addDirection() async {
    // §393 A3 — спрашиваем тег ДО создания: после создания он immutable
    // (на него ссылаются правила/detour'ы). Поле преднаполнено первым
    // свободным `vpn-N`, так что «просто Create» = прежнее поведение.
    final req = await showNewDirectionDialog(
      context,
      existingTags: _directions.map((c) => c.tag).toList(),
    );
    if (req == null || !mounted) return;
    final Direction created;
    try {
      created = await DirectionMutations.add(
        tag: req.tag,
        label: req.label.isEmpty ? null : req.label,
      );
    } on StateError catch (e) {
      // Гонка со вторым источником мутаций (Debug API): форма считала тег
      // свободным, storage — уже нет. Показываем и не создаём.
      if (!mounted) return;
      showSnack(e.message);
      return;
    }
    if (!mounted) return;
    setState(() {
      // Экран следит за хранилищем ([followOutside]) и мог уже показать
      // запись, сделанную строкой выше.
      if (!_directions.any((d) => d.tag == created.tag)) {
        _directions.add(created);
      }
      _invalidateOutboundOptions();
    });
    _markDirty();
    // §674 — новый тег резервируется сборкой (узел-тёзка переименуется).
    _refreshNodePool();
    _editDirection(created);
  }

  Future<void> _editDirection(Direction direction) async {
    // §393 A3 — кандидаты для `include`: только Направления ВЫШЕ текущего по
    // списку. Порядок исключает циклы по построению, поэтому запрет живёт
    // прямо в наборе кандидатов, а не в проверке после выбора.
    final idx = _directions.indexWhere((c) => c.tag == direction.tag);
    final renameMark = widget.subController.replaceRenameMark;
    final opened = storedNow;
    final result = await openDirectionEditor(
      context,
      initial: direction,
      canDelete: !direction.isRequired,
      nodePool: _nodePoolFuture ?? _refreshNodePool(),
      directionsAbove: idx <= 0 ? const [] : _directions.sublist(0, idx),
      // §568 / задача 570 — свёртки источников тоже законные опции.
      foldCandidates: foldCandidatesOf([
        for (final e in widget.subController.entries)
          (name: e.displayName, replace: e.list.replace),
      ]),
    );
    if (result == null || !mounted) return;
    final edited = switch (result.saved) {
      null => null,
      final s => await DirectionMutations.overCurrent(
          direction,
          widget.subController.followReplaceRenames(s, since: renameMark)),
    };
    final gone = result.saved != null
        ? edited == null
        : await DirectionMutations.overCurrent(direction, direction) == null;
    if (!mounted) return;
    if (gone) {
      await followOutside();
      if (result.saved != null) tellGone(direction.displayLabel);
      return;
    }
    if (result.wasDeleted) {
      // deleteDirection в storage лечит ссылки: правила, route_final и DNS →
      // цель, выбранная в подтверждении (задача 783), detour-ссылки → None
      // (§248), include-ссылки вычеркнуты (§393 A3). Уведомления после
      // удаления нет: всё названо в подтверждении.
      final healed = await DirectionMutations.delete(
        direction.tag,
        widget.subController,
        to: result.deleteTarget,
      );
      if (!mounted) return;
      await _resyncHealedRefs(healed);
      if (!mounted) return;
      setState(() {
        _directions.removeWhere((c) => c.tag == direction.tag);
        // §393 A3 — include-heal зеркалим в буфер экрана. `_directions` —
        // не проекция storage, а рабочая копия, и хвост метода
        // безусловно пишет её обратно через `bulkReplace`: без зеркала
        // stale-буфер воскресил бы только что вычеркнутый тег на диске.
        if (healed.includes > 0) {
          final r = clearIncludeDirectionRefs(_directions, direction.tag);
          _directions
            ..clear()
            ..addAll(r.healed);
        }
        _invalidateOutboundOptions();
      });
      _markDirty();
      _refreshNodePool(); // §674 — тег Направления больше не зарезервирован
    } else if (edited != null) {
      final saved = edited;
      // §202/§248/§274 — persist Направления: disable лечит оба рода ссылок,
      // flag-unset — detour-ссылки; счётчики — в SnackBar ниже.
      // §275 — DirectionMutations зеркалит detour-heal в _entries контроллера.
      final healed = await DirectionMutations.update(saved, widget.subController);
      // Задача 811 — сервер по умолчанию сменился: ядро на старте держит
      // члена из `cache.db`, новый `default` ждёт старта ядра парой.
      unawaited(PendingGroupPicks.defaultFilterEdited(
          saved.tag, direction.defaultFilter, saved.defaultFilter));
      if (!mounted) return;
      await _resyncHealedRefs(healed);
      if (!mounted) return;
      setState(() {
        final i = _directions.indexWhere((c) => c.tag == direction.tag);
        if (i >= 0) _directions[i] = saved;
        _invalidateOutboundOptions();
      });
      _markDirty(since: opened);
      // §274 — rules-ссылки лечатся только при disable (flag-set больше не
      // heal-триггер: detour-флаг — разрешение, Направление остаётся целью
      // правил). ruleLead поэтому один; detours-часть (flag-unset) свою
      // вводную берёт в _notifyHealed.
      _notifyHealed(saved, healed, ruleLead: getLocalText.s('disabled'));
    }
    // §125 — обновить tag→label кеш для home-dropdown (label мог измениться,
    // Направление мог удалиться). stageChanges уже застейджила directions; здесь только
    // освежаем labels в HomeState. Persist Направления — flushToDisk на dispose.
    await flushNow();
    await widget.homeController.refreshDirectionLabels();
  }

  /// Каталог пресетов (read-only). Tap на "Copy" → клонирует в `_customRules`
  /// через `selectableRuleToCustom`, переходит на таб Rules. Если пресет уже
  /// есть по label (или конверсия неудачна) — показываем snackbar.
  Widget _buildPresetCatalogTile(SelectableRule rule) {
    final template = _template!;
    // Bundle-пресеты (spec §033) матчим по стабильному `presetId`, legacy —
    // по label (как было в 1.4). Юзер может переименовать CustomRule;
    // для bundle это не должно ломать "In Rules"-индикатор.
    // Identity-match по `presetId` (стабильный slug, не ломается при
    // переименовании CustomRule). Kind не фильтруем — для legacy-пресетов
    // CustomRule имеет `kind: inline|srs`, но presetId проставлен через
    // `selectableRuleToCustom` (spec §033). Пресет без `preset_id` → в
    // каталоге всегда кнопка "Add to Rules" (дубли на совести юзера:
    // по label не матчим, т.к. юзер может переименовать).
    final existing =
        rule.presetId.isNotEmpty &&
        _customRules.any((c) => c.presetId == rule.presetId);
    return PresetCatalogTile(
      rule: rule,
      existing: existing,
      onCopy: () => _copyPreset(rule, template),
    );
  }

  void _copyPreset(SelectableRule rule, WizardTemplate template) {
    CustomRule cr = selectableRuleToCustom(rule, template);
    // Правила нуждающиеся в SRS-файле добавляются disabled — юзер сначала
    // качает через ☁, потом включает switch (или toggle-on сам auto-
    // download'ит и enable на успехе).
    final needsSrs =
        cr.allRefs.isNotEmpty ||
        (cr is CustomRulePreset && _remoteRuleSetsOf(rule, cr).isNotEmpty);
    if (needsSrs) cr = cr.withEnabled(false);

    // §370 — пресет из каталога садится на свой шаблонный `num`; если тот
    // занят, соседи сдвигаются лениво. Позиция в списке — производная от оси.
    cr.orderNum = rule.num;
    setState(() {
      _customRules.add(cr);
      final sorted = sortRulesByNum(_customRules);
      _customRules
        ..clear()
        ..addAll(sorted);
      _markDirty();
    });
    // §266 — при создании пресета применяем on_change по начальному состоянию
    // (@rule_enable = cr.enabled). FakeIP добавлен включённым → resolve_enabled
    // сразу выставляется согласно положению (q2).
    if (cr is CustomRulePreset) {
      unawaited(applyPresetOnChange(rule, cr));
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          needsSrs
              ? getLocalText.s(
                  "Added \"%s\" — tap ☁ to download, then enable",
                  rule.label,
                )
              : getLocalText.s("Added \"%s\" to Rules", rule.label),
        ),
      ),
    );
  }

  // ─── §396 — экспорт/импорт правил файлом ───────────────────────────────

  Future<void> _exportRules() async {
    final template = _template;
    if (template == null) return;
    // §398 — пресеты вне обмена: они есть у каждого получателя (из шаблона
    // приложения), а вторая копия в списке ещё и неудаляема (seed §264
    // держит инвариант по presetId).
    final exportable = [
      for (final r in _customRules)
        if (r.kind != CustomRuleKind.preset) r,
    ];
    // Данные шага 2 (DNS): серверы без preset-refs (их резолвер §294
    // порождает сам), правила — только пользовательские inline/srs.
    final dnsServers = [
      for (final s in await SettingsStorage.getDnsServers())
        if (s is! DnsServerPreset) s
    ];
    final dnsRules = [
      for (final r in await SettingsStorage.getDnsRulesList())
        if (r is DnsRuleInline || r is DnsRuleSrs) r
    ];
    if (!mounted) return;
    final selected = await showRuleExportPicker(
      context,
      rules: exportable,
      displayNames: ruleDisplayNames(exportable, _template),
      dnsServers: dnsServers,
      dnsRules: dnsRules,
      templateServerTags: {
        for (final s in template.dnsOptionsModel.servers) s.tag
      },
    );
    // §398 — DNS-only экспорт допустим: правил может не быть вовсе. Пусто
    // целиком (ни правил, ни DNS) — выходим молча.
    if (selected == null || !mounted) return;
    if (selected.rules.isEmpty &&
        selected.dnsServers.isEmpty &&
        selected.dnsRules.isEmpty) {
      return;
    }

    try {
      // §374 — доступные способы выясняем до шита; обе проверки платформенные,
      // поэтому параллельно.
      final availability = await Future.wait([
        UrlLauncher.hasRealFilePicker(),
        UrlLauncher.canSaveToDownloads(),
      ]);
      String? appVersion;
      try {
        final info = await PackageInfo.fromPlatform();
        appVersion = '${info.version}+${info.buildNumber}';
      } catch (_) {
        // PackageInfo может упасть в test environment — graceful skip.
      }
      // Задача 819 — ссылка считается до шита: её длина решает, активен ли
      // пункт «Copy as link».
      final link = encodeRulesLink(buildRulesLinkJson(
        selected.rules,
        appVersion: appVersion,
        dnsServers: selected.dnsServers,
        dnsRules: selected.dnsRules,
      ));
      if (!mounted) return;
      final action = await showExportActionSheet(
        context,
        canSaveToFile: availability[0],
        canSaveToDownloads: availability[1],
        linkLength: link.length,
        linkMaxLength: kRulesLinkMaxLength,
      );
      if (action == null) return; // юзер закрыл шит
      if (action == ExportAction.copyLink) {
        await Clipboard.setData(ClipboardData(text: link));
        showSnack(getLocalText.s("Link copied"));
        return;
      }
      final json = buildRulesExport(
        selected.rules,
        appVersion: appVersion,
        dnsServers: selected.dnsServers,
        dnsRules: selected.dnsRules,
      );
      final filename = suggestedRulesFilename();
      // Размер в БАЙТАХ, а не code units (§374: String.length считает UTF-16,
      // на кириллице цифра расходилась с файлом на диске).
      final bytes = utf8.encode(json).length;

      final SaveOutcome outcome;
      switch (action) {
        case ExportAction.saveToFile:
          outcome = await saveFileSafely(fileName: filename, content: json);
        case ExportAction.saveToDownloads:
          outcome = await saveToDownloadsSafely(
            fileName: filename,
            content: json,
          );
        case ExportAction.share:
          // Share требует файл на диске: кэш подходит — получатель копирует
          // его себе, а очистка кэша системой нам не важна.
          final tmpDir = await getTemporaryDirectory();
          final path = '${tmpDir.path}/$filename';
          await File(path).writeAsString(json);
          await SharePlus.instance.share(ShareParams(
            files: [XFile(path, mimeType: 'application/json', name: filename)],
            subject: 'LxBox rules',
          ));
          showSnack(getLocalText.s("Rules exported"));
          return;
        case ExportAction.copyLink:
          return; // обработано выше, до сборки файла
      }

      final problem = saveProblemText(outcome);
      if (problem != null) {
        showSnack(problem);
        return;
      }
      switch (outcome) {
        case SavedToFile(:final name):
          showSnack(getLocalText.s("Saved as %s (%d bytes)", name, bytes));
        case SavedToDownloads(:final name):
          showSnack(
            getLocalText.s("Saved to Downloads: %s (%d bytes)", name, bytes),
          );
        case SaveCancelled():
          break; // юзер закрыл диалог сохранения — молчим
        case SaveNoTarget() || SaveFailed():
          break; // покрыто saveProblemText выше
      }
    } catch (e) {
      showSnack(
        getLocalText.s("Export failed: %s", formatUserError(e).render()),
      );
    }
  }

  /// Задача 819 — Import rules… спрашивает источник: файл или ссылка.
  Future<void> _importRules() async {
    if (_template == null) return;
    final source = await showRulesImportSourceSheet(context);
    if (source == null || !mounted) return;
    switch (source) {
      case RulesImportSource.file:
        await _importRulesFromFile();
      case RulesImportSource.link:
        final clip = await Clipboard.getData(Clipboard.kTextPlain);
        final clipText = clip?.text?.trim() ?? '';
        if (!mounted) return;
        final link = await showRulesLinkInputDialog(context,
            initial: looksLikeRulesLink(clipText) ? clipText : '');
        if (link == null || !mounted) return;
        await _importRulesFromLink(link, fromOutside: false);
    }
  }

  /// Задача 819 — импорт из ссылки: правила внутри или файл по адресу
  /// (https, с ходом загрузки и отменой). Дальше — тот же предпросмотр.
  Future<void> _importRulesFromLink(String link,
      {required bool fromOutside}) async {
    if (_template == null) return;
    final RulesLinkPayload payload;
    try {
      payload = parseRulesLink(link);
    } on RulesLinkException catch (e) {
      showSnack(rulesLinkErrorText(e.message));
      return;
    }
    final notes = <String>[
      if (fromOutside)
        getLocalText.s("Opened from a link. Check the rules before importing."),
    ];
    final String raw;
    switch (payload) {
      case RulesLinkInline(:final json):
        raw = json;
      case RulesLinkAddress(:final uri):
        final String? text;
        try {
          text = await downloadRulesWithProgress(context, uri);
        } on RulesLinkException catch (e) {
          showSnack(getLocalText.s(
              "Could not download rules: %s", rulesLinkErrorText(e.message)));
          return;
        }
        if (text == null || !mounted) return; // отменено
        raw = text;
        notes.add(getLocalText.s("Downloaded from %s", uri.host));
    }
    await _importRulesRaw(raw, notes: notes);
  }

  Future<void> _importRulesFromFile() async {
    try {
      // §372 — см. pickFileSafely: Android TV без DocumentsUI.
      final outcome = await pickFileSafely(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (outcome is! PickedFiles) {
        final problem = pickProblemText(outcome);
        if (problem != null) showSnack(problem);
        return; // cancelled / нет пикера / сбой
      }
      final file = outcome.single;
      final raw = utf8DecodeOrNull(file.bytes);
      if (raw == null) {
        showSnack(getLocalText.s("Could not read file."));
        return;
      }
      await _importRulesRaw(raw);
    } catch (e) {
      showSnack(
        getLocalText.s("Import failed: %s", formatUserError(e).render()),
      );
    }
  }

  /// Разбор, санация, предпросмотр и вставка — общие для файла и ссылки.
  /// [notes] — строки над списком предпросмотра (откуда пришли правила).
  Future<void> _importRulesRaw(String raw,
      {List<String> notes = const []}) async {
    final template = _template;
    if (template == null) return;
    try {
      final RulesImportContents contents;
      try {
        contents = parseRulesImport(raw);
      } on FormatException catch (e) {
        showSnack(e.message);
        return;
      }

      // Контекст санации: теги ВСЕХ Направлений (ссылку на выключенный лечит
      // существующая механика §274/§277) + DNS-теги как в дропдауне §117
      // (`edit_controller._loadDnsServerTags`: storage-refs ∪ template).
      // Задача 790 — цели Servers (сервер, Tailscale, цепочка, группа)
      // — тоже законные цели: правило на них не уходит на vpn-1.
      final directionTags = {
        for (final c in _directions) c.tag,
        for (final s in _targetServers) s.tag,
      };
      final existingServers = await SettingsStorage.getDnsServers();
      final existingServerTags = <String>{
        for (final s in existingServers)
          if (s.tag.isNotEmpty) s.tag,
      };
      final existingDnsRules = await SettingsStorage.getDnsRulesList();
      final templateServerTags = {
        for (final s in template.dnsOptionsModel.servers) s.tag,
      };

      // §5.3a — DNS-секции файла санируются до превью.
      final dnsServerItems = [
        for (final entry in contents.rawDnsServers)
          sanitizeImportedDnsServer(
            entry,
            existingTags: existingServerTags,
            templateServerTags: templateServerTags,
            format: contents.format,
          ),
      ];
      final names = (await PresetFullNames.load()).withServers({
        ...existingServerTags,
        for (final it in dnsServerItems)
          if (it.item case final server?) server.tag,
      });
      final dnsRuleItems = [
        for (final entry in contents.rawDnsRules)
          sanitizeImportedDnsRule(
            entry,
            existingRules: existingDnsRules,
            template: template,
            format: contents.format,
            names: names,
          ),
      ];

      // Правило и его сервер, приехавшие одним файлом, связываются без
      // лечения: теги импортируемых серверов — валидные ссылки (§5.3a).
      final dnsServerTags = <String>{
        ...existingServerTags,
        ...templateServerTags,
        for (final it in dnsServerItems)
          if (it.item case final server?) server.tag,
      };

      // Занятое видимое имя (§279) — правило приезжает как «X #2»; имена
      // уже принятых элементов файла тоже заняты (решение владельца 21.12).
      final items = sanitizeImportedRules(
        contents.rawRules,
        directionTags: directionTags,
        dnsServerTags: dnsServerTags,
        template: template,
        takenNames: visibleRuleNames(_customRules, template),
        format: contents.format,
        names: names,
      );
      if (!mounted) return;
      final picked = await showRuleImportPreview(
        context,
        items: items,
        dnsServers: dnsServerItems,
        dnsRules: dnsRuleItems,
        createdAt: contents.createdAt,
        sourceAppVersion: contents.sourceAppVersion,
        notes: notes,
      );
      if (picked == null || !mounted) return;

      final inserted = <CustomRule>[];
      var needsSrs = false;
      for (final item in picked.rules) {
        final rule = item.rule;
        if (rule == null) continue;
        inserted.add(
          insertImportedRule(_customRules, rule, template: template),
        );
        needsSrs = needsSrs || item.needsSrsDownload;
      }
      final dnsCount = picked.dnsServers.length + picked.dnsRules.length;
      if (inserted.isEmpty && dnsCount == 0) return;

      // DNS-сущности — прямо в хранение (append; санация уже разобрала их
      // в модели).
      if (picked.dnsServers.isNotEmpty) {
        await SettingsStorage.saveDnsServers(
            [...existingServers, ...picked.dnsServers]);
      }
      if (picked.dnsRules.isNotEmpty) {
        await SettingsStorage.saveDnsRulesList(
            [...existingDnsRules, ...picked.dnsRules]);
      }
      if (!mounted) return;

      if (inserted.isNotEmpty) {
        setState(() {
          final sorted = sortRulesByNum(_customRules);
          _customRules
            ..clear()
            ..addAll(sorted);
          _markDirty();
        });
        // §266 — как _copyPreset: on_change по начальному состоянию пресета.
        for (final cr in inserted) {
          if (cr is CustomRulePreset) {
            final preset = _presetFor(cr.presetId);
            if (preset != null) unawaited(applyPresetOnChange(preset, cr));
          }
        }
      }
      showSnack(switch ((inserted.length, dnsCount)) {
        (final n, 0) when needsSrs => getLocalText.plural(
            "Imported %d rules — tap ☁ to download rule-sets, then enable", n),
        (final n, 0) => getLocalText.plural("Imported %d rules", n),
        (0, final m) => getLocalText.s("Imported %d DNS entries", m),
        (final n, final m) => getLocalText.s(
            "Imported %1\$d rules and %2\$d DNS entries", n, m),
      });
    } catch (e) {
      showSnack(
        getLocalText.s("Import failed: %s", formatUserError(e).render()),
      );
    }
  }

  Widget _buildRouteFinalTile() {
    return RouteFinalTile(
      options: _outboundOptions(),
      routeFinal: _routeFinal,
      onChanged: (val) {
        setState(() {
          _routeFinal = val;
          _markDirty();
        });
      },
    );
  }

  // ─── Custom Rules (Routing, spec §030) ───

  /// §370 — drag: правило встаёт СРАЗУ ЗА тем, на чьё место его бросили,
  /// и получает `num = target.num + 1` (ленивый сдвиг соседей, см.
  /// `placeRuleAfter`). Порядок в списке — производная от оси, поэтому после
  /// пересчёта номеров список пересортировывается, а не переставляется руками.
  void _onReorderCustomRule(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= _customRules.length) return;
    if (newIndex < 0 || newIndex > _customRules.length - 1) return;
    final moved = _customRules[oldIndex];
    if (!_isSortable(moved)) return; // несортируемое не двигаем
    setState(() {
      // Приходит из `onReorderItem` (RoutingTabs) — newIndex уже приведён к
      // списку БЕЗ перетаскиваемого элемента, ручного сдвига «-1 при move
      // вниз» здесь быть не должно. Цель — правило, ЗА которым встаём, в
      // списке БЕЗ самого moved. Бросок в начало (newIndex 0) — «перед
      // первым»: target = null, `placeRuleAfter` уводит в начало сортируемой
      // части, несортируемая шапка при этом не двигается.
      final rest = [..._customRules]..removeAt(oldIndex);
      final target = newIndex == 0 ? null : rest[newIndex - 1];
      placeRuleAfter(_customRules, moved, target, isSortable: _isSortable);
      final sorted = sortRulesByNum(_customRules);
      _customRules
        ..clear()
        ..addAll(sorted);
      _markDirty();
    });
  }

  /// §370 — можно ли двигать правило drag'ом. Несортируемые
  /// (`traffic-processing`) держат позицию: они несут `sniff`, который обязан
  /// быть первым правилом `route.rules`, — пока пользователь не включил
  /// «Allow moving this rule» (814). Правило, которого нет в шаблоне
  /// (пользовательское inline/srs/json), сортируемо всегда.
  bool _isSortable(CustomRule rule) {
    return isRuleSortable(rule, _presetFor(rule.presetId));
  }

  Widget _buildCustomRuleTile(int index) {
    final rule = _customRules[index];
    final options = _outboundOptions();
    final preset = rule.kind == CustomRuleKind.preset
        ? _presetFor(rule.presetId)
        : null;
    // §578 — у пресета с `for_each_node` подпись — обслуживаемые узлы.
    final servedTags = rule is CustomRulePreset && preset != null
        ? presetServedTags(rule, preset, _presetViewNodes())
        : null;
    final subtitle = servedTags != null
        ? presetServedNodesLabel(servedTags)
        : RoutingHelpers.ruleSubtitle(rule, preset,
            targetLabel: (tag) => options
                .firstWhere((o) => o.tag == tag,
                    orElse: () => RoutingOutboundOption(label: tag, tag: tag))
                .label);
    final pickerValue = rule.kind == CustomRuleKind.preset
        ? _presetOut(rule, preset)
        : rule.outbound;
    // Правило из частей с `@outbound` без выбора Направления сборка не выпускает:
    // вместо пикера, который показал бы первый пункт как цель, — значок
    // предупреждения, выбор — в окне правила.
    final pickerDisabled = (rule.kind == CustomRuleKind.preset && preset == null) ||
        (rule is CustomRuleJson && rule.usesOut && rule.out.isEmpty);
    // json-правило и DNS-only пресет — без пикера (см. хелпер).
    final showOutbound = RoutingHelpers.showsOutboundPicker(rule, preset);
    // §231 — трогает ли правило DNS (для чипа «DNS»). Пресет → touchesDns
    // (dns_rule/dns_servers); inline/srs → dnsMirrorActive ИЛИ forceIpv4Active
    // (§256 — оба гейтятся так же, как билдер; не над-репортят при
    // ports/protocols).
    final touchesDns = rule.kind == CustomRuleKind.preset
        ? (preset?.touchesDns ?? false)
        : (rule.dnsMirrorActive ||
            rule.forceIpv4Active ||
            rule.dnsFixedActive || // §683 — Answer = Fixed IP
            rule.blockHttpsActive); // §755

    Widget? statusButton;
    if (rule is CustomRuleTree && rule.allRefs.isNotEmpty) {
      statusButton = _srsStatusButton(rule);
    } else if (rule is CustomRulePreset &&
        preset != null &&
        _remoteRuleSetsOf(preset, rule).isNotEmpty) {
      statusButton = _presetSrsStatusButton(rule, preset);
    }

    return CustomRuleTile(
      index: index,
      rule: rule,
      // §279 (§3.5.1) — live display-имя: label пресета из локализованного
      // шаблона + порядковый суффикс копий; fallback — сохранённый снапшот.
      displayName: ruleDisplayName(rule, _customRules, _template),
      options: options,
      targetServers: _targetServers,
      subtitle: subtitle,
      pickerValue: pickerValue,
      pickerDisabled: pickerDisabled,
      showOutbound: showOutbound,
      // Части с `@outbound` ведут в Направление: Reject — не Направление.
      allowReject: rule is! CustomRuleJson,
      touchesDns: touchesDns,
      locked: preset?.locked ?? false,
      sortable: _isSortable(rule),
      // §601 — состояние 2: включено, файла набора нет.
      waitingForDownload: RoutingHelpers.waitingForDownload(
          rule, preset, _srsCached,
          globalVars: _userVars),
      statusButton: statusButton,
      onTap: () => _openCustomRuleEditor(index),
      onLongPressStart: (pos) => _showRuleContextMenu(index, pos),
      onSwitchChanged: (v) {
        if (v &&
            rule.allRefs.isNotEmpty &&
            !_srsCached.contains(rule.id)) {
          unawaited(_enableAfterDownload(rule));
          return;
        }
        if (v &&
            rule is CustomRulePreset &&
            preset != null &&
            _presetNeedsDownload(rule, preset)) {
          unawaited(_enableAfterDownload(rule));
          return;
        }
        final at = _customRules.indexWhere((r) => r.id == rule.id);
        if (at < 0) return;
        setState(() {
          _customRules[at] = rule.withEnabled(v);
          _markDirty();
        });
        // §266 — toggle пресета меняет @rule_enable → каскад on_change
        // (напр. FakeIP вкл → resolve_enabled off).
        final updated = _customRules[at];
        if (updated is CustomRulePreset && preset != null) {
          unawaited(applyPresetOnChange(preset, updated));
        }
      },
      onOutboundChanged: (val) {
        final at = _customRules.indexWhere((r) => r.id == rule.id);
        if (at < 0) return;
        setState(() {
          _customRules[at] = rule.withOutbound(val);
          _markDirty();
        });
      },
    );
  }

  Widget _srsStatusButton(CustomRule rule) {
    return SrsStatusButton(
      rule: rule,
      downloading: _srsDownloading.contains(rule.id),
      cached: _srsCached.contains(rule.id),
      onPressed: () => unawaited(_downloadSrs(rule)),
    );
  }

  /// ☁-кнопка для preset-правил с remote rule_set'ами. "cached" = все
  /// remote rule_set'ы пресета имеют локальный `.srs` (spec §011 compliance,
  /// task 011).
  Widget _presetSrsStatusButton(CustomRulePreset rule, SelectableRule preset) {
    return PresetSrsStatusButton(
      rule: rule,
      preset: preset,
      downloading: _srsDownloading.contains(rule.id),
      cached: !_presetNeedsDownload(rule, preset),
      onTap: () => unawaited(_downloadSrsForPresetRule(rule)),
      onLongPress: () async {
        final pos = await _centerOf(context) ?? Offset.zero;
        if (!mounted) return;
        _showPresetCloudMenu(rule, preset, pos);
      },
    );
  }

  /// Грубое определение центра виджета для показа popup меню от long-press.
  /// BuildContext в момент long-press не доступен (InkWell.onLongPress без
  /// details), поэтому используем координаты текущего контекста экрана.
  Future<Offset?> _centerOf(BuildContext ctx) async {
    final box = ctx.findRenderObject() as RenderBox?;
    if (box == null) return null;
    return box.localToGlobal(box.size.center(Offset.zero));
  }

  /// Long-press меню у ☁ для preset-rule: Refresh / Clear. Refresh =
  /// повторный download всех remote rule_set'ов. Clear = удалить все cached
  /// файлы + disabled switch (правило не матчит без кэша).
  Future<void> _showPresetCloudMenu(
    CustomRulePreset rule,
    SelectableRule preset,
    Offset pos,
  ) async {
    final action = await showPresetCloudMenu(context, pos);
    if (!mounted) return;
    switch (action) {
      case 'refresh':
        unawaited(_downloadSrsForPresetRule(rule));
      case 'clear':
        for (final rs in _remoteRuleSetsOf(preset)) {
          await RuleSetDownloader.deleteForPreset(rule.presetId, rs.tag);
          _srsCached.remove(_presetSrsKey(rule, rs.tag));
        }
        if (!mounted) return;
        final i = _customRules.indexWhere((r) => r.id == rule.id);
        if (i >= 0) {
          setState(() {
            _customRules[i] = _customRules[i].withEnabled(false);
            _markDirty();
          });
        } else {
          setState(() {});
        }
    }
  }

  /// Контекстное меню по long-press на tile — только Delete. Refresh для
  /// srs живёт в редакторе (long-press на cloud ☁).
  Future<void> _showRuleContextMenu(int index, Offset pos) async {
    if (index < 0 || index >= _customRules.length) return;
    final id = _customRules[index].id;
    final action = await showRuleContextMenu(context, pos);
    if (!mounted) return;
    final at = _customRules.indexWhere((r) => r.id == id);
    if (action == 'delete' && at >= 0) {
      unawaited(_confirmDeleteCustomRule(at));
    }
  }

  Future<void> _confirmDeleteCustomRule(int index) async {
    final rule = _customRules[index];
    final ok = await showDeleteCustomRuleDialog(
      context,
      rule,
      displayName: ruleDisplayName(rule, _customRules, _template),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _customRules.removeWhere((r) => r.id == rule.id);
      _srsCached.remove(rule.id);
      _markDirty();
    });
    // Подчищаем cached-файлы, на которые больше никто не ссылается
    // (задача 792): свои — всегда, общие файлы пресета — когда не осталось
    // другой копии того же пресета. Composite-ключи — из _srsCached.
    final preset =
        rule is CustomRulePreset ? _presetFor(rule.presetId) : null;
    final removedTags = await deleteRuleSetFilesOfRemovedRule(
        rule, _customRules, preset);
    if (!mounted || rule is! CustomRulePreset) return;
    setState(() {
      for (final tag in removedTags) {
        _srsCached.remove(_presetSrsKey(rule, tag));
      }
    });
  }

  void _addCustomRule() async {
    // Новое пользовательское правило — inline (default). Juzer в редакторе
    // может переключить на srs; `preset` добавляется только через
    // каталог Presets.
    final fresh = CustomRuleTree.flat(
      name: _uniqueCustomRuleName('Rule ${_customRules.length + 1}', ''),
    );
    final result = await openCustomRuleEditor(
      context,
      initial: fresh,
      outboundOptions: _outboundOptions()
          .map((o) => OutboundOption(value: o.tag, label: o.label))
          .toList(),
      targetServers: _targetServers,
      // §279 — дедуп по ВИДИМЫМ именам: inline-правило не может взять
      // live-label пресета (display-резолв + снапшоты).
      existingNames: visibleRuleNames(_customRules, _template),
    );
    if (result == null) return;
    if (result.wasDeleted) return; // нечего удалять — только что создали
    if (result.saved != null && mounted) {
      final saved = result.saved!;
      // §370 — новое пользовательское правило уезжает в конец занятой части
      // зоны 1000..1100 (см. `nextUserRuleNum`).
      saved.orderNum = nextUserRuleNum(_customRules);
      setState(() {
        _customRules.add(saved);
        final sorted = sortRulesByNum(_customRules);
        _customRules
          ..clear()
          ..addAll(sorted);
        _markDirty();
      });
      // Save в окне правила — запись на диск сразу, не при уходе с экрана.
      unawaited(flushNow());
    }
  }

  Future<void> _openCustomRuleEditor(int index) async {
    if (index < 0 || index >= _customRules.length) return;
    final current = _customRules[index];
    final opened = storedNow;
    // §279 — дедуп по видимым именам (live-label'ы пресетов + снапшоты).
    final existing = visibleRuleNames(
      _customRules,
      _template,
      excludeId: current.id,
    );
    final result = await openCustomRuleEditor(
      context,
      initial: current,
      outboundOptions: _outboundOptions()
          .map((o) => OutboundOption(value: o.tag, label: o.label))
          .toList(),
      targetServers: _targetServers,
      existingNames: existing,
      preset: current.kind == CustomRuleKind.preset
          ? _presetFor(current.presetId)
          : null,
      // §578/§643 — превью пресета с обходом раскрывается по узлам.
      presetNodes: current.kind == CustomRuleKind.preset
          ? _presetViewNodes()
          : const [],
      // §279 — display-имя для read-only Name-поля preset-ветки редактора
      // (live-label + порядковый суффикс копии).
      displayName: current.kind == CustomRuleKind.preset
          ? ruleDisplayName(current, _customRules, _template)
          : null,
    );
    if (result == null || !mounted) return;
    // Список под окном могли изменить: правило ищем заново.
    final at = _customRules.indexWhere((r) => r.id == current.id);
    if (at < 0) {
      if (result.saved != null) tellGone(result.saved!.name);
      return;
    }
    if (result.wasDeleted) {
      setState(() {
        _customRules.removeAt(at);
        _markDirty();
      });
      unawaited(flushNow()); // удаление из окна правила — тоже явное действие
    } else if (result.saved != null) {
      final saved = result.saved!;
      // §757 — все ссылки дерева (кэш набора — по ссылке).
      final urlChanged =
          current.kind == CustomRuleKind.srs &&
          current.allRefs.join('\n') != saved.allRefs.join('\n');
      final kindChanged = current.kind != saved.kind;
      setState(() {
        // URL или kind поменялись → старый cached-файл невалидный, правило
        // выключаем до повторного Download.
        final next = (urlChanged || kindChanged)
            ? saved.withEnabled(false)
            : saved;
        _customRules[at] = next;
        // 814 — «Allow moving this rule» выключили: правило возвращается
        // наверх сразу, а не при следующем открытии экрана.
        if (pinRequiredRuleNums(
            _customRules, _template?.selectableRules ?? const [])) {
          final sorted = sortRulesByNum(_customRules);
          _customRules
            ..clear()
            ..addAll(sorted);
        }
        if (urlChanged || kindChanged) _srsCached.remove(current.id);
        _markDirty(since: opened);
      });
      // Save в окне правила — запись на диск сразу, не при уходе с экрана.
      unawaited(flushNow());
      if (urlChanged || kindChanged) {
        // ## 12 — старые файлы всех наборов прежнего правила.
        // §757 — файлы ссылок, которых в новом правиле нет (id кэша — по
        // ссылке, файл оставшейся ссылки валиден).
        final keep = saved.cacheIds.toSet();
        for (final cacheId in current.cacheIds) {
          if (!keep.contains(cacheId)) {
            unawaited(RuleSetDownloader.delete(cacheId));
          }
        }
      }
    }
  }

  /// Находит bundle-пресет по id в загруженном шаблоне. null если
  /// `_template == null` или пресет отсутствует (broken preset — show error
  /// card в редакторе + skip при сборке).
  @override
  SelectableRule? _presetFor(String presetId) {
    if (presetId.isEmpty) return null;
    final template = _template;
    if (template == null) return null;
    for (final p in template.selectableRules) {
      if (p.presetId == presetId) return p;
    }
    return null;
  }

  /// Текущий effective outbound для preset-правила — используется как
  /// value для OutboundPicker'а. Fallback-chain:
  ///
  /// 1. `rule.varsValues['outbound']` — explicit user override. Универсально
  ///    применяется в `preset_expand` независимо от формы template'а.
  /// 2. `preset.vars['outbound'].default_value` — если template объявил
  ///    outbound-var (Russian domains direct → `direct-out`).
  /// 3. `preset.terminalRule['action']` — template shorthand вроде Block Ads
  ///    (`action: reject`). Отдаём сам `action`; picker интерпретирует
  ///    `reject` как пункт "Reject". §246: terminalRule — терминальный
  ///    элемент rule-массива (промежуточные resolve/sniff пропускаются).
  /// 4. `preset.terminalRule['outbound']` — hardcoded literal (ru-inside →
  ///    `direct-out`).
  /// 5. Fallback `'direct-out'`.
  ///

  String _presetOut(CustomRule rule, SelectableRule? preset) =>
      RoutingHelpers.presetOut(rule, preset);

  String _uniqueCustomRuleName(String requested, String selfId) =>
      RoutingHelpers.uniqueCustomRuleName(
        requested,
        selfId,
        _customRules,
        _template,
      );
}
