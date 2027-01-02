import 'dart:async';
import 'dart:convert' show JsonEncoder, jsonEncode;

import 'package:flutter/material.dart';

import '../config/consts.dart';
import '../controllers/group_status_poller.dart';
import '../controllers/home_controller.dart';
import '../services/contract/group_genus.dart';
import '../controllers/subscription_controller.dart';
import '../models/direction.dart';
import '../widgets/urltest_mode_picker.dart';
import '../models/body_address.dart';
import '../models/config_node.dart';
import '../models/dependency_graph.dart';
import '../models/handshake_block.dart' show handshakeDetourOf;
import '../services/probe/chain_layer_probe.dart';
import '../services/chains/chain_takeover.dart'
    show ChainDetourOverride, chainDetourOverrides, chainTagsOf;
import '../services/chains/chain_trouble_state.dart' show chainBodiesOfParsed;
import '../services/runtime_chain.dart';
import '../models/server_list.dart' show NodeRecordFlag;
import '../services/masque_tunnel_status.dart' show kMasqueClientType;
import '../services/settings_storage.dart';
import '../services/taildrop_tags_sync.dart' show taildropRecordForTag;
import '../vpn/cc_channel.dart';
import '../widgets/chain_positions_block.dart';
import '../widgets/lx_code_editor.dart';
import '../widgets/node_diagnostics_tab.dart';
import '../widgets/openconnect_status_tab.dart' show OpenConnectStatusSummary;
import '../widgets/path_mtu_island.dart';
import '../widgets/pool_view_dialog.dart';
import '../widgets/safe_bottom.dart';
import '../widgets/tailscale_network_tab.dart';
import '../widgets/masque_tunnel_section.dart';
import '../widgets/wg_peers_section.dart';
import 'home/node_actions.dart' show toggleEndpoint;
import 'node_settings/exit_node_store.dart';
import 'owner_navigation.dart';
import 'subscriptions_screen/entry_warnings.dart';
import '../services/l10n/locale_controller.dart';
import '../services/group_check_text.dart';
import '../widgets/focus_safe_tab_bar_view.dart';
import '../widgets/name_taken_dialog.dart';

/// §258 — экран деталей outbound'а («View details» из меню ноды): вкладки
/// **Overview** (основные параметры + рантайм-цепочка detour, хопы
/// кликабельны → экран владельца) и **JSON** (§761: узел у ядра —
/// `effective` / `original` и правки ядра; Copy-аффорданс в AppBar). §355 — третья вкладка **Dependents**
/// (кто зависит от этой ноды по detour/Направлениям) — видна только когда
/// зависимые есть; ⚠-метка мёртвого корня в списке нод открывает экран
/// сразу на ней ([openDependents]).
class OutboundViewScreen extends StatefulWidget {
  const OutboundViewScreen({
    super.key,
    required this.tag,
    required this.kind,
    required this.json,
    required this.detourCount,
    required this.onCopy,
    required this.config,
    required this.subController,
    required this.homeController,
    this.openDependents = false,
    this.openNetwork = false,
  });

  /// Задача 581 — открыть сразу вкладку Network (экран открыт из строки
  /// NETWORKS главного экрана). У узла не Tailscale вкладки нет — обычный
  /// Overview.
  final bool openNetwork;

  /// §355 — открыть сразу вкладку Dependents (тап по ⚠-метке). Если
  /// зависимых нет (вкладка скрыта) — обычный Overview.
  final bool openDependents;

  final String tag;
  final String kind;

  /// Тело узла из конфига приложения. §761: вкладка JSON его больше не
  /// показывает (узел берётся у ядра, `GetOutboundConfig`); копирование в
  /// AppBar идёт через [onCopy].
  final String json;

  /// §099 — число detour-хопов у ноды (0 = нет). Определяет вид Copy-аффорданса
  /// и лейбл «server + detour(s)».
  final int detourCount;

  /// Копирование JSON-варианта (перенесено из контекстного меню ноды, §099).
  /// `mode`: `'server'` | `'detour'` | `'both'` → `copyNodeJson`.
  final void Function(String mode) onCopy;

  /// §258 — распарсенный собранный конфиг (источник параметров и цепочки).
  final ParsedConfig config;

  /// §258 — навигация по хопам (openTagOwner) требует оба контроллера.
  final SubscriptionController subController;
  final HomeController homeController;

  @override
  State<OutboundViewScreen> createState() => _OutboundViewScreenState();
}

class _OutboundViewScreenState extends State<OutboundViewScreen> {
  /// Конфиг экрана: при открытии — переданный, дальше — рабочий конфиг
  /// приложения, пока узел в нём есть. Иначе после правки узла и перезапуска
  /// VPN открытый экран показывал бы прежний тип и адрес.
  late ParsedConfig _config = widget.config;
  late ParsedConfig _seenModel;

  void _followConfig() {
    final model = widget.homeController.state.activeModel;
    if (identical(model, _seenModel)) return;
    _seenModel = model;
    if (!mounted || model[widget.tag] == null) return;
    setState(() {
      _config = model;
      _detourOverrides = _readDetourOverrides();
      _effectiveConfig = null;
    });
    unawaited(_loadCoreJson());
    unawaited(_loadEffectiveConfig());
  }

  /// §761 — узел от ядра (`GetOutboundConfig`): вкладка JSON показывает его,
  /// а не тело из конфига приложения. `null` после загрузки — нет данных.
  CcOutboundConfig? _coreJson;
  bool _coreJsonLoaded = false;
  bool _showOriginal = false;

  // §258 — Направления: подпись Направлений хопов «⚙ label» + Направление-ветка
  // навигации.
  List<Direction> _directions = const [];

  /// §258 — цепочка считается на каждый build Route, не снимком при открытии:
  /// выбор группы на пути меняется и не с этого экрана (главная, Debug API,
  /// reselect urltest), Route слушает контроллер и читает свежий выбор ядра.
  List<RuntimeHop> get _hops => runtimeChainOf(
      widget.tag, _effectiveConfig ?? _config,
      directions: _directions);

  /// §761 (доработка 29.11) — конфиг работающего ядра после перезаписи
  /// (`GetEffectiveConfig`): Route идёт по `detour`, с которым ядро запустило
  /// узлы, и через хопы цепочек. Снимается один раз при открытии (unary-RPC).
  /// `null` — ядро не ответило или узла в нём нет: Route по конфигу
  /// приложения, как раньше.
  ParsedConfig? _effectiveConfig;

  /// §761 (доработка 29.11) — цепочки, заменившие собственный `detour` этого
  /// узла или прописавшие его, когда своего нет (решения 30.11), по
  /// собранному конфигу приложения (от туннеля не зависит).
  late List<ChainDetourOverride> _detourOverrides = _readDetourOverrides();

  List<ChainDetourOverride> _readDetourOverrides() {
    final bodies = chainBodiesOfParsed(_config);
    return [
      for (final o in chainDetourOverrides(bodies, chainTagsOf(bodies),
          includeSet: true))
        if (o.node == widget.tag) o,
    ];
  }

  /// §344 — живой пул round_robin-группы (§208 `getPool`). `null` = ещё не
  /// спросили / клиент недоступен (туннель down, §209) — НЕ пустой пул.
  /// Снимается один раз при открытии: unary-RPC, дёргать на ребилд нельзя.
  List<CcPoolSlot>? get _pool => _poolState?.slots;

  /// §759 — пул вместе с состоянием самовосстановления (ядро SPEC 138).
  CcPoolState? _poolState;

  /// §344 — режим группы (§322 §6.1: round_robin-Направление или `balancer{}` в
  /// конфиге). Не-группа — всегда false.
  bool get _isBalancer =>
      _isGroupNode && widget.homeController.isRoundRobinAuto(widget.tag);

  bool get _isGroupNode {
    final t = _config[widget.tag]?.type;
    return t != null && GroupGenus.isKnown(t);
  }

  /// §565 — группа ручного рода: член выбирается вручную (`default`).
  bool get _isManualGroup =>
      _config[widget.tag]?.type == GroupGenus.manual;

  /// §565 — выбранный член ручной группы: живой выбор ядра, без туннеля —
  /// выбор из настроек (`default` следующей сборки: выбор вживую до
  /// пересборки в конфиг на диске ещё не попал), без него — `default`
  /// конфига.
  String? get _manualSelected {
    if (!_isManualGroup) return null;
    final picked = _pickedMember;
    if (picked != null) return picked;
    final live = widget.homeController.state.groupOf(widget.tag)?.selected;
    if (live != null && live.isNotEmpty) return live;
    final stored = widget.subController.storedGroupMember(widget.tag);
    if (stored != null) return stored;
    final def = _config[widget.tag]?.raw['default'];
    return def is String && def.isNotEmpty ? def : null;
  }

  /// §393F — позиции цепочки из СОБРАННОГО конфига (`null` = узел не цепочка).
  /// Оттуда, а не из списка источников: ядро запустило именно собранное, и
  /// послойная проба обязана мерить работающий маршрут.
  List<String>? get _chainHops =>
      chainHopsFromConfig(_config[widget.tag]?.raw);

  /// Задача 581 — узел Tailscale: у экрана вкладка Network.
  bool get _isTailscale => _config[widget.tag]?.type == 'tailscale';

  /// Задача 581 — тело узла для вкладки Network после записи с этого экрана.
  Map<String, dynamic>? _tailscaleBody;

  /// Задача 791 ч. 4 — запись узла по тегу через карту последней сборки.
  ExitNodeTarget? get _exitNodeTarget => exitNodeTargetForTag(
      widget.tag, widget.subController.entries,
      emittedTagMap: widget.subController.lastEmittedTagMap);

  /// §581 (28.11) — тело вкладки Network: у своего сервера и члена папки —
  /// из записи узла, как на экране узла (конфиг экрана — то, с чем работает
  /// ядро; `disable_taildrop` / `advertise_exit_node` оно берёт только при
  /// запуске VPN, и переключатели «сбрасывались» при повторном открытии).
  /// Узел подписки — из конфига экрана.
  Map<String, dynamic> get _networkBody =>
      _tailscaleBody ??
      _exitNodeTarget?.node.body ??
      _config[widget.tag]?.raw ??
      const {};

  /// Задача 581 — Save choice: только когда по тегу нашлась запись своего
  /// сервера или члена папки ([exitNodeTargetForTag]); подписка и узел без
  /// записи — `null`, кнопки нет.
  Future<void> Function(String?)? get _saveExitNode {
    if (_exitNodeTarget == null) {
      return null;
    }
    return _storeExitNode;
  }

  Future<void> _storeExitNode(String? value) => _storeTailscaleFields({
        'exit_node': value == null || value.isEmpty ? null : value,
      });

  /// §613 — переключатели Settings вкладки Network пишут тем же путём.
  Future<bool> Function(Map<String, Object?>)? get _saveTailscaleFields =>
      _saveExitNode == null ? null : _storeTailscaleFields;

  Future<bool> _storeTailscaleFields(Map<String, Object?> fields) async {
    final target = _exitNodeTarget;
    if (target == null) return false;
    var cancelled = false;
    final err = await storeTailscaleFields(
        widget.subController, target, fields, write: (store) async {
      if (!mounted) return store(null);
      final r = await saveWithFreeName(context, store);
      cancelled = !r.saved && r.error == null;
      return r.error;
    });
    if (!mounted) return err == null && !cancelled;
    if (cancelled) return false;
    if (err == null) {
      final body = Map<String, dynamic>.of(_networkBody);
      for (final f in fields.entries) {
        if (f.value == null) {
          body.remove(f.key);
        } else {
          body[f.key] = f.value;
        }
      }
      setState(() => _tailscaleBody = body);
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(err ?? getLocalText.s("Saved"))));
    return err == null;
  }

  /// §707 итер. 9 — запись узла (свой сервер или член папки) по тегу
  /// собранного конфига; `null` — узел подписки или без записи.
  ({int entryIndex, int? memberIndex, bool commandsOff, bool autosaveOff})?
      get _taildropRecord => taildropRecordForTag(
          widget.tag, [for (final e in widget.subController.entries) e.list],
          emitted: widget.subController.lastEmittedTagMap);

  Future<bool> _saveTaildropFlag(NodeRecordFlag flag, bool value) async {
    final r = _taildropRecord;
    if (r == null) return false;
    final err = await widget.subController
        .setNodeRecordFlag(r.entryIndex, r.memberIndex, flag, value);
    if (!mounted) return err == null;
    if (err != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(err.render())));
    }
    return err == null;
  }

  /// §565 / задача 570 — член, выбранный на этом экране, пока ядро (или
  /// пересборка) его не подтвердили.
  String? _pickedMember;

  /// Выбор на экране и пул живут в состоянии этого экрана: полный список
  /// участников ([_GroupMembersScreen]) — отдельный маршрут, он слушает это.
  final _membersChanged = ValueNotifier<int>(0);

  void _setMembersState(VoidCallback fn) {
    setState(fn);
    _membersChanged.value++;
  }

  /// §565 / задача 570 — выбор члена ручной группы прямо на экране узла:
  /// при туннеле — вживую через ядро (`selectOutbound`), выбор запоминается
  /// у своей группы папки/подписки наблюдателем Home; без туннеля — сразу в
  /// состояние, в конфиг он попадёт на следующей сборке.
  Future<void> _selectMember(String member) async {
    if (member == _manualSelected) {
      // Задача 811 — без VPN отмеченный член подтверждается: ядро на старте
      // могло бы взять другого из `cache.db`, пара отдаст ему этот.
      if (!widget.homeController.state.tunnelUp) {
        unawaited(widget.subController
            .rememberGroupMember(widget.tag, member, live: false));
      }
      return;
    }
    final prev = _pickedMember;
    _setMembersState(() => _pickedMember = member);
    final bool ok;
    if (widget.homeController.state.tunnelUp) {
      ok = await widget.homeController.selectInGroup(widget.tag, member);
    } else {
      ok = await widget.subController
          .rememberGroupMember(widget.tag, member, live: false);
    }
    if (!mounted) return;
    if (!ok) {
      _setMembersState(() => _pickedMember = prev);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(getLocalText.s("Could not select this server"))));
    }
  }

  @override
  void initState() {
    super.initState();
    _seenModel = widget.homeController.state.activeModel;
    widget.homeController.addListener(_followConfig);
    // §795 — авто-группа: живое состояние из getGroup, пока экран открыт.
    if (_config[widget.tag]?.type == kGenusFallbackAuto) {
      _statusPoller = GroupStatusPoller(
        tag: widget.tag,
        tunnelUp: () => widget.homeController.state.tunnelUp,
      )..start();
    }
    unawaited(_load());
    unawaited(_loadCoreJson());
    unawaited(_loadEffectiveConfig());
  }

  /// §795 — опрос `getGroup` авто-группы; `null` у остальных узлов.
  GroupStatusPoller? _statusPoller;

  @override
  void dispose() {
    widget.homeController.removeListener(_followConfig);
    _statusPoller?.dispose();
    _membersChanged.dispose();
    super.dispose();
  }

  Future<void> _loadEffectiveConfig() async {
    final raw = await CcChannel.instance.getEffectiveConfig();
    if (raw == null || !mounted) return;
    final parsed = ParsedConfig.parse(raw);
    if (parsed[widget.tag] == null) return;
    setState(() => _effectiveConfig = parsed);
  }

  Future<void> _loadCoreJson() async {
    final c = await CcChannel.instance.getOutboundConfig(widget.tag);
    if (!mounted) return;
    setState(() {
      _coreJson = c;
      _coreJsonLoaded = true;
    });
  }

  Future<void> _load() async {
    final directions = await SettingsStorage.getDirections();
    if (!mounted) return;
    setState(() => _directions = directions);
    // §344 — живой состав пула. Только для round_robin: у least_test пул
    // пуст по контракту ядра, спрашивать нечего.
    if (!_isBalancer) return;
    final pool = await widget.homeController.getPoolState(widget.tag);
    if (!mounted) return;
    _setMembersState(() => _poolState = pool);
  }

  void _onHopTap(RuntimeHop hop) => _onTagTap(hop.tag);

  void _onTagTap(String tag) {
    unawaited(openTagOwner(
      context,
      tag,
      subController: widget.subController,
      homeController: widget.homeController,
      directions: _directions,
      onOwnerNotFound: () {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(getLocalText.s("Source not found in your lists"))),
        );
      },
    ));
  }

  @override
  Widget build(BuildContext context) {
    // §099 — лейбл «both»: единственное «detour» или «detours(N)» при N>1.
    final bothLabel = widget.detourCount > 1
        ? getLocalText.s("Copy server + detours(%d)", widget.detourCount)
        : getLocalText.s("Copy server + detour");
    // §355 — вкладка Dependents: sick-срез (транзитивные жертвы мёртвого
    // корня) приоритетнее статического «кто через меня ходит». Пусто → нет
    // вкладки (не показываем пустую).
    final sickDependents =
        widget.homeController.state.sickRoots[widget.tag];
    final dependents = sickDependents ??
        widget.homeController.directDependentsOf(widget.tag);
    final hasDependents = dependents.isNotEmpty;
    // §505 — тот же источник, что главный экран и NodeSettingsScreen.
    final warnings = warningsForConfigTag(
      widget.tag,
      widget.subController.entries,
      emittedTagMap: widget.subController.lastEmittedTagMap,
      buildWarningsByTag: widget.subController.lastBuildWarningsByTag,
    );
    // Задача 581 — Network у узла Tailscale, перед Diagnostics.
    final tailscale = _isTailscale;
    final networkIndex = hasDependents ? 3 : 2;
    return DefaultTabController(
      // §392 — +1 вкладка Diagnostics; Dependents по-прежнему условная, и
      // индекс её открытия (openDependents) не меняется — она перед новой.
      length: 3 + (hasDependents ? 1 : 0) + (tailscale ? 1 : 0),
      initialIndex: (widget.openNetwork && tailscale)
          ? networkIndex
          : (widget.openDependents && hasDependents)
              ? 2
              : 0,
      child: Scaffold(
        appBar: AppBar(
          title: Text('${widget.kind} · ${widget.tag}',
              overflow: TextOverflow.ellipsis),
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: getLocalText.s("Overview")),
              // l10n-exempt: acronym, same in all locales
              const Tab(text: 'JSON'),
              if (hasDependents) Tab(text: getLocalText.s("Dependents")),
              if (tailscale) Tab(text: getLocalText.s("Network")),
              NodeDiagnosticsTabLabel(warnings: warnings),
            ],
          ),
          actions: [
            // §099 — без detour: простая кнопка Copy (JSON ноды). С detour:
            // выпадашка (Copy server JSON / Copy detour / Copy server + detour(s)).
            if (widget.detourCount > 0)
              PopupMenuButton<String>(
                tooltip: getLocalText.s("Copy"),
                icon: const Icon(Icons.content_copy),
                onSelected: widget.onCopy,
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'server',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.content_copy, size: 20),
                      title: Text(getLocalText.s("Copy server JSON")),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'detour',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.alt_route, size: 20),
                      title: Text(getLocalText.s("Copy detour")),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'both',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.copy_all, size: 20),
                      title: Text(bothLabel),
                    ),
                  ),
                ],
              )
            else
              IconButton(
                tooltip: getLocalText.s("Copy JSON"),
                icon: const Icon(Icons.content_copy),
                onPressed: () => widget.onCopy('server'),
              ),
          ],
        ),
        body: SafeArea(
          child: FocusSafeTabBarView(
            children: [
              _buildOverviewTab(context),
              _buildJsonTab(context),
              if (hasDependents)
                _buildDependentsTab(
                    context, dependents, sick: sickDependents != null),
              if (tailscale)
                TailscaleNetworkTab(
                  liveTag: widget.tag,
                  body: _networkBody,
                  onSaveExitNode: _saveExitNode,
                  onSaveFields: _saveTailscaleFields,
                  // §707 итер. 9 — поля Taildrop записи узла (по тегу).
                  taildropFlags: _taildropRecord == null
                      ? null
                      : (
                          commandsOff: _taildropRecord!.commandsOff,
                          autosaveOff: _taildropRecord!.autosaveOff,
                        ),
                  onSaveRecordFlag:
                      _taildropRecord == null ? null : _saveTaildropFlag,
                ),
              // §392 — экран знает узел ТОЛЬКО по тегу собранного конфига
              // (NodeSpec тут нет), поэтому probe-ветка недоступна: при
              // выключенном VPN вкладка объяснит, откуда проверять.
              // §393F — у цепочки сверху свой блок: послойная проба.
              NodeDiagnosticsTab(
                liveTag: widget.tag,
                // §779 — группа: без VPN текст про группу, не про подписку.
                isGroup: _isGroupNode,
                groupPerConnection: _isBalancer,
                warnings: warnings,
                header: _chainHops == null
                    ? null
                    : ChainPositionsBlock(
                        chainTag: widget.tag, hops: _chainHops!),
                // §725 — у direct под островом Check остров Path MTU: пробы
                // мимо туннеля, через прокси ICMP не ходит.
                footer: _config[widget.tag]?.type == 'direct'
                    ? const PathMtuIsland()
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ─── Dependents (§355) ─────────────────────────────────────────────────

  /// Список зависимых: при [sick] — транзитивные жертвы мёртвого корня
  /// (warning-тон), иначе — статический срез «кто через меня ходит».
  /// Тап по ноде — навигация к владельцу (как хопы Overview); DNS-серверы
  /// не кликабельны (у них нет экрана-владельца).
  Widget _buildDependentsTab(
    BuildContext context,
    List<DependentRef> dependents, {
    required bool sick,
  }) {
    final cs = Theme.of(context).colorScheme;
    // DNS-жертвы сверху — они самые коварные (§355: тихо не резолвятся).
    final sorted = [...dependents]
      ..sort((a, b) {
        if (a.isDns != b.isDns) return a.isDns ? -1 : 1;
        return a.tag.compareTo(b.tag);
      });
    String subtitleOf(DependentRef d) {
      // Задача 761 (доработка 30.11) — зависимость задала цепочка: подпись
      // называет её и позицию узла (с 1), как подпись хопа в Route.
      final chain = d.chain;
      final position = d.chainPosition;
      if (chain != null && position != null) {
        return getLocalText.s("Node — chain %s, position %d", chain, position + 1);
      }
      if (d.handshake) {
        return getLocalText.s("Node — opens through this server");
      }
      final via = d.via;
      if (via == null) {
        return d.isDns
            ? getLocalText.s("DNS server — direct detour")
            : getLocalText.s("Node — direct detour");
      }
      final label = _directions
          .where((c) => c.tag == via)
          .map((c) => c.label)
          .firstOrNull ??
          via;
      return d.isDns
          ? getLocalText.s('DNS server — via "%1\$s"', label)
          : getLocalText.s('Node — via "%1\$s"', label);
    }

    return ListView(
      padding: const EdgeInsets.only(bottom: 24), // bottom-inset: handled — body в SafeArea
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            children: [
              Icon(
                sick ? Icons.warning_amber_rounded : Icons.account_tree_outlined,
                size: 20,
                color: sick ? cs.error : cs.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  sick
                      ? getLocalText.s(
                          'These depend on dead node "%1\$s" and are not working:',
                          widget.tag)
                      : getLocalText.s("These route through this node:"),
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        for (final d in sorted)
          ListTile(
            dense: true,
            leading: Icon(
              d.isDns ? Icons.dns_outlined : Icons.lan_outlined,
              size: 20,
              color: sick ? cs.error : cs.onSurfaceVariant,
            ),
            title:
                Text(d.tag, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(subtitleOf(d),
                maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: d.isDns ? null : () => _onTagTap(d.tag),
          ),
      ],
    );
  }

  // ─── Overview ──────────────────────────────────────────────────────────

  Widget _buildOverviewTab(BuildContext context) {
    final node = _config[widget.tag];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), // bottom-inset: handled — body в SafeArea
      children: [
        _sectionHeader(context, getLocalText.s("Parameters")),
        ..._paramRows(context, node),
        if (node?.type == 'openconnect')
          OpenConnectStatusSummary(
            liveTag: widget.tag,
            row: (k, v, color) => _kvRow(context, k, v, color: color),
          ),
        const SizedBox(height: 16),
        for (final o in _detourOverrides) _detourOverrideRow(context, o),
        _sectionHeader(context, getLocalText.s("Route")),
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            getLocalText.s("Live path in packet order. Tap a hop to open its source."),
            style: TextStyle(
              fontSize: 12,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        ListenableBuilder(
          listenable: widget.homeController,
          builder: (context, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: _routeRows(context),
          ),
        ),
      ],
    );
  }

  /// §761 (доработка 29.11) — цепочка заменила собственный `detour` узла
  /// (warning) или прописала его узлу без своего (info, решения 30.11).
  /// Вид — как находки редактора цепочки (`_issueBanners`) того же уровня.
  Widget _detourOverrideRow(BuildContext context, ChainDetourOverride o) {
    final cs = Theme.of(context).colorScheme;
    final own = o.detour;
    return Container(
      key: ValueKey(own == null
          ? 'chain-detour-set-${o.chain}'
          : 'chain-detour-override-${o.chain}'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: own == null ? cs.surfaceContainerHighest : cs.tertiaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(own == null ? Icons.info_outline : Icons.warning_amber_outlined,
              size: 18, color: cs.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              own == null
                  ? getLocalText.s(
                      "Chain \"%s\" (position %d) sets this node's detour: traffic goes through \"%s\" on every route, not only in the chain.",
                      o.chain, o.position + 1, o.prev)
                  : getLocalText.s(
                      "Chain \"%s\" (position %d) replaces this node's detour \"%s\": traffic goes through \"%s\" on every route, not only in the chain.",
                      o.chain, o.position + 1, own, o.prev),
              style: TextStyle(fontSize: 12, color: cs.onSurface),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionHeader(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }

  /// Основные параметры из `ConfigNode` (§091/§102/§103): без ре-парса JSON.
  List<Widget> _paramRows(BuildContext context, ConfigNode? node) {
    if (node == null) {
      return [
        _kvRow(context, getLocalText.s("Type"),
            getLocalText.s("not in current config"))
      ];
    }
    final raw = node.raw;
    final (:server, :port) = bodyAddress(raw);
    final members = raw['outbounds'];
    final typeLabel =
        node.kind == 'endpoint' ? '${node.type} · endpoint' : node.type;
    // §344 — режим группы: least_test («один быстрейший») и round_robin
    // («пул») ведут себя противоположно, а выглядели одинаково. Параметры
    // балансировщика — из raw, они эмитятся только под round_robin (§208).
    final balancer = raw['balancer'];
    final pool = balancer is Map ? balancer['pool'] : null;
    final poolTolerance =
        balancer is Map ? balancer['pool_tolerance'] : null;
    // §614 — тип, транспорт и защита одной строкой (как в лаунчере),
    // пустые части опускаются; адрес — отдельной строкой.
    final kindLine = [
      typeLabel,
      if (node.transportLabel case final t? when t.isNotEmpty) t,
      if (node.securityLabel case final sec? when sec.isNotEmpty) sec,
    ].join(' · ');
    return [
      _kvRow(context, getLocalText.s("Type"), kindLine),
      if (server.isNotEmpty)
        _kvRow(context, getLocalText.s("Server"), addressText(server, port)),
      if (node.type == kMasqueClientType)
        ListenableBuilder(
          listenable: widget.homeController,
          builder: (context, _) => MasqueTunnelSection(
            tag: widget.tag,
            tunnelUp: widget.homeController.state.tunnelUp,
            jump: handshakeDetourOf(node.raw) ?? '',
          ),
        ),
      if (_isGroupNode)
        _kvRow(
            context,
            getLocalText.s("Mode"),
            // §773 — режим по телу группы, подписи как в выборе режима.
            _isManualGroup
                ? getLocalText.s("Manual")
                : urltestModeLabel(
                    UrltestMode.ofBody(_config[widget.tag]?.raw))),
      if (_isBalancer && pool != null) _kvRow(context, getLocalText.s("Pool"), '$pool'),
      if (_isBalancer && poolTolerance is int && poolTolerance > 0)
        _kvRow(context, getLocalText.s("Pool tolerance"),
            '$poolTolerance ms'),
      // §795 — строки проверки авто-группы (getGroup, тикают раз в секунду).
      if (_statusPoller case final poller?)
        ListenableBuilder(
          listenable: poller,
          builder: (context, _) => _checkRows(context, groupCheckStatus(poller.group)),
        ),
      // Галка выбранного участника — живой выбор ядра, как Route.
      if (members is List)
        ListenableBuilder(
          listenable: Listenable.merge(
              [widget.homeController, ?_statusPoller]),
          builder: (context, _) => _membersTile(context, members),
        ),
      // §557 — состояние и выключатель слушают контроллер: heartbeat и
      // ответ выключателя обновляют их без перехода на экран заново.
      if (node.type == 'wireguard' || node.type == 'awg')
        ListenableBuilder(
          listenable: widget.homeController,
          builder: (context, _) => _endpointBlock(context, node),
        ),
    ];
  }

  /// §795 — «Last check» / «Next check» авто-группы; без состояния (туннель
  /// опущен, ядро не ответило) строк нет.
  Widget _checkRows(BuildContext context, CcGroupCheckStatus? st) {
    if (st == null) return const SizedBox.shrink();
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final next = nextCheckText(now, st);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _kvRow(context, getLocalText.s("Last check"), lastCheckText(now, st)),
        if (next != null)
          _kvRow(context, getLocalText.s("Next check"), next,
              busy: st.checkRunning),
      ],
    );
  }

  bool _endpointToggleBusy = false;

  /// §557 (ядро SPEC 106) — строка состояния endpoint'а (§540) и выключатель
  /// узла. Выключатель есть, только пока туннель поднят и ядро отдало
  /// состояние узла. Выбранный в selector узел выключать можно (решение Б1).
  Widget _endpointBlock(BuildContext context, ConfigNode node) {
    final hs = widget.homeController.state;
    final st = hs.endpointStates[widget.tag] ?? '';
    final value = _endpointStateValue(node);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (value != null) _kvRow(context, getLocalText.s("Endpoint state"), value),
        if (hs.tunnelUp && st.isNotEmpty)
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(getLocalText.s("Node enabled")),
            subtitle: Text(getLocalText
                .s("Stays off until you turn it on or stop the VPN.")),
            value: st != CcEndpointState.disabled,
            onChanged: _endpointToggleBusy
                ? null
                : (_) => unawaited(_toggleEndpoint()),
          ),
        // §613 (ядро SPEC 114) — пиры узла: свой опрос статуса, пока
        // секция на экране; без туннеля секции нет.
        WgPeersSection(
          tag: widget.tag,
          tunnelUp: hs.tunnelUp,
          body: _config[widget.tag]?.raw,
        ),
      ],
    );
  }

  Future<void> _toggleEndpoint() async {
    setState(() => _endpointToggleBusy = true);
    await toggleEndpoint(context, widget.homeController, widget.tag);
    if (mounted) setState(() => _endpointToggleBusy = false);
  }

  /// §540 — полное состояние WG/AWG-endpoint'а (строка ядра, не переводится)
  /// и простой для `asleep`. Источник — та же карта `HomeState`, что кормит
  /// короткую подпись в строке списка (§535); второго pull'а нет.
  /// `null` = узел не WG/AWG либо ядро состояния не дало.
  String? _endpointStateValue(ConfigNode node) {
    if (node.type != 'wireguard' && node.type != 'awg') return null;
    final hs = widget.homeController.state;
    final st = hs.endpointStates[widget.tag];
    if (st == null || st.isEmpty) return null;
    // §557 — выключен вручную: своя подпись, простой не показываем.
    if (st == CcEndpointState.disabled) return getLocalText.s("off");
    final idle = hs.endpointIdleSince[widget.tag];
    if (st == CcEndpointState.asleep && idle != null && idle > 0) {
      return getLocalText.s("%s · idle for %d s", st, idle);
    }
    return st;
  }

  /// §344 — состав группы разворачиваемым списком (было мёртвое число).
  ///
  /// Источников ДВА и путать их нельзя (§322 §6.1): в конфиге весь состав,
  /// а в работе у round_robin только `pool` штук. Показываем состав из
  /// конфига и помечаем тех, кто сейчас в живом пуле (`getPool`) — показать
  /// одно вместо другого было бы враньём.
  Widget _membersTile(BuildContext context, List<dynamic> members) {
    final cs = Theme.of(context).colorScheme;
    final slots = _pool ?? const <CcPoolSlot>[];
    final rows = _memberRows();
    final tags = [for (final m in members) '$m'];
    // Длинный состав: в блоке первые [kBigMemberListThreshold] — сначала
    // те, кто в работе, затем остальные, оба куска в порядке группы; весь
    // состав — на отдельном экране ленивым списком.
    final long = tags.length > kBigMemberListThreshold;
    final shown = long
        ? [
            ...tags.where(rows.inWork),
            ...tags.where((t) => !rows.inWork(t)),
          ].take(kBigMemberListThreshold)
        : tags;
    return Theme(
      // убираем разделители ExpansionTile — раздел плотный, kv-строки рядом
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        // §565 / задача 570 — у ручной группы состав и есть переключатель.
        initiallyExpanded: _isManualGroup,
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(bottom: 4),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        title: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 90,
              child: Text(getLocalText.s("Members"),
                  style:
                      TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
            ),
            Expanded(
              child: Text(
                // под балансировщиком — «состав · сколько в работе»
                _isBalancer && slots.isNotEmpty
                    ? '${members.length} · '
                        '${getLocalText.plural("%d in pool", slots.length)}'
                    : '${members.length}',
                style: const TextStyle(fontSize: 13, fontFamily: 'monospace'),
              ),
            ),
          ],
        ),
        children: [
          for (final t in shown) rows.row(context, t),
          if (long)
            InkWell(
              key: const ValueKey('members-view-all'),
              onTap: () => _openAllMembers(tags),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    const SizedBox(width: 24),
                    Text(getLocalText.s("View all %d…", tags.length),
                        style: TextStyle(fontSize: 13, color: cs.primary)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Живое состояние участников на один build — общее у блока Members и
  /// полного списка: пул, `getGroup` (пинг, штрафы, выбор ядра), ручной выбор.
  _MemberRows _memberRows() {
    final slots = _pool ?? const <CcPoolSlot>[];
    final byTag = {for (final s in slots) s.tag: s};
    // §795 — живая группа из getGroup: пинг и штрафы участников, выбор ядра
    // (у балансера одного выбранного нет — там галка пула).
    final live = _statusPoller?.group;
    final liveByTag = {for (final o in live?.items ?? const <CcOutbound>[]) o.tag: o};
    final inUse = _isBalancer || live == null || live.selected.isEmpty
        ? null
        : live.selected;
    final manual = _manualSelected;
    final interval = live?.status?.intervalSeconds ?? 0;
    return _MemberRows(
      inWork: (t) => t == inUse || t == manual || byTag.containsKey(t),
      row: (context, t) => _memberRow(context, t,
          inPool: byTag[t],
          chosen: t == manual,
          live: liveByTag[t],
          inUse: t == inUse,
          interval: interval),
    );
  }

  void _openAllMembers(List<String> tags) {
    unawaited(Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => _GroupMembersScreen(
          title: widget.tag,
          members: tags,
          listenable: Listenable.merge(
              [widget.homeController, ?_statusPoller, _membersChanged]),
          rows: _memberRows,
        ),
      ),
    ));
  }

  /// Строка участника: галка «сейчас в пуле» + тег + delay живого слота.
  ///
  /// Номера слотов здесь НЕ показываем (решение юзера 02.08.2026) — слот
  /// это деталь ротации, она к месту в попапе «View pool», а в составе
  /// группы важно лишь «в работе или нет». Клик ведёт на владельца.
  Widget _memberRow(BuildContext context, String tag,
      {CcPoolSlot? inPool,
      bool chosen = false,
      CcOutbound? live,
      bool inUse = false,
      int interval = 0}) {
    final cs = Theme.of(context).colorScheme;
    // §795 — штрафы (только fastest / hold) и пинг из замера ядра.
    final penalties = live == null ? null : penaltiesText(live.penalties);
    final bad = (live?.penalties ?? 0) >= kBadNodePenalties;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return InkWell(
      onTap: () => _onTagTap(tag),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            // §565 / задача 570 — у ручной группы переключатель: тап по
            // кружку выбирает члена, тап по строке ведёт к его владельцу.
            if (_isManualGroup)
              InkResponse(
                key: ValueKey('member-select-$tag'),
                radius: 16,
                onTap: () => _selectMember(tag),
                child: SizedBox(
                  width: 24,
                  child: Icon(
                      chosen
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                      size: 18,
                      color: chosen ? cs.primary : cs.onSurfaceVariant),
                ),
              )
            else
              SizedBox(
                width: 24,
                child: inPool != null
                    ? Icon(Icons.check, size: 15, color: cs.onSurfaceVariant)
                    : inUse
                        ? Icon(Icons.circle, size: 9, color: cs.primary)
                        : null,
              ),
            Expanded(
              child: Text(tag,
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: inUse ? FontWeight.w600 : null,
                      color: bad
                          ? cs.error
                          : inPool == null && !inUse && live == null
                              ? cs.onSurfaceVariant
                              : cs.onSurface),
                  overflow: TextOverflow.ellipsis),
            ),
            if (penalties != null) ...[
              const SizedBox(width: 8),
              Text(penalties,
                  style: TextStyle(
                      fontSize: 12,
                      color: bad ? cs.error : cs.onSurfaceVariant)),
            ],
            if (live != null && live.urlTestTime > 0) ...[
              const SizedBox(width: 8),
              Opacity(
                opacity:
                    isStaleTest(now, live.urlTestTime, interval) ? 0.45 : 1,
                child: live.urlTestDelay > 0
                    // l10n-exempt: unit symbol, same in all locales
                    ? Text('${live.urlTestDelay} ms',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: poolDelayColor(context, live.urlTestDelay)))
                    // l10n-exempt: the failed-test mark of the main list
                    : Text('ERR',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: cs.error)),
              ),
            ] else if (inPool != null && inPool.delay > 0) ...[
              const SizedBox(width: 8),
              // l10n-exempt: unit symbol, same in all locales
              Text('${inPool.delay} ms',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: poolDelayColor(context, inPool.delay))),
            ],
          ],
        ),
      ),
    );
  }

  /// [busy] — маленький крутящийся кружок после значения (идёт проверка
  /// авто-группы, «Checking…»).
  Widget _kvRow(BuildContext context, String k, String v,
      {Color? color, bool busy = false}) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 90,
            child: Text(k,
                style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
          ),
          // §614 — значение выделяется (скопировать адрес, тип).
          Expanded(
            child: busy
                ? Row(children: [
                    Flexible(
                      child: SelectableText(v,
                          style: TextStyle(
                              fontSize: 13,
                              fontFamily: 'monospace',
                              color: color)),
                    ),
                    const SizedBox(width: 6),
                    SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                          strokeWidth: 1.5,
                          color: color ?? cs.onSurface),
                    ),
                  ])
                : SelectableText(v,
                    style: TextStyle(
                        fontSize: 13, fontFamily: 'monospace', color: color)),
          ),
        ],
      ),
    );
  }

  /// Цепочка «по ходу пакета»: Phone → хопы → Internet. Обрыв на
  /// неразрешённом селекторе (туннель down) / битом теге — строка-эллипсис
  /// сразу после Phone (обрыв всегда на глубоком, Phone-краю цепочки).
  /// Первый хоп-группа = выбор не разрешён: при известном выборе глубже
  /// лежал бы сам pick. Битый тег (`isUnknown`) эллипсиса не получает — его
  /// хоп-строка сама говорит «not in config» (и §172 такие detour лечит ещё
  /// при сборке).
  List<Widget> _routeRows(BuildContext context) {
    // §344 — у балансировщика одного выбранного НЕТ (§322 §6.3), поэтому
    // цепочка обрывается на самой группе, и это не «обрыв» в смысле §258:
    // эллипсис «подключитесь» тут был бы враньём — путь известен, он просто
    // не единственный. Вместо него — свёрнутый хоп пула.
    // §344 — под балансировщиком «выбранного» узла нет (§322 §6.3): хоп,
    // добытый через выбор группы, из цепочки убираем — иначе экран говорит
    // разом «трафик размазан по слотам» и «идёт вот через этот».
    final hops = _isBalancer
        ? [for (final h in _hops) if (!h.viaSelection) h]
        : _hops;
    final truncated = !_isBalancer && hops.isNotEmpty && hops.first.isGroup;
    return [
      _endpointRow(context, Icons.smartphone, getLocalText.s("Phone")),
      if (truncated) _ellipsisRow(context),
      for (var i = 0; i < hops.length; i++)
        _hopRow(context, hops[i], isSelf: i == hops.length - 1),
      // Пул — ПОСЛЕ группы: пакет идёт Phone → группа → её пул → Internet.
      if (_isBalancer) _poolHopTile(context),
      _endpointRow(context, Icons.public, getLocalText.s("Internet")),
    ];
  }

  /// §344 — пул как ОДНО звено пути с раскрытием (решение юзера 02.08.2026).
  ///
  /// Ветками слоты не рисуем: раздел обещает «живой путь в порядке следования
  /// пакета», а пакет идёт через ОДИН узел пула — ветвление ломало бы это
  /// обещание. Плюс на пулах в 20–30 узлов ветки растянули бы раздел на
  /// несколько экранов, а большие пулы — целевой сценарий §208.
  Widget _poolHopTile(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final slots = _pool;
    // Туннель down (§209 `null`) или пул пуст — состав неизвестен; звено
    // всё равно показываем, оно часть пути.
    final count = slots?.length ?? 0;
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(left: 28, bottom: 4),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        leading: Icon(Icons.account_tree_outlined,
            size: 20, color: cs.onSurfaceVariant),
        title: Text(
          count > 0
              ? getLocalText.plural("%d nodes in pool", count)
              : getLocalText.s("Pool"),
          style: const TextStyle(fontSize: 14),
        ),
        subtitle: Text(
          slots == null
              ? getLocalText.s("connect to see the live pool")
              : getLocalText.s("traffic is spread across slots"),
          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
        ),
        children: [
          // §759 — сдвинутые ключи, «проблемы в адресе», заморозка.
          if (_poolState != null) ?poolStateHeader(context, _poolState!),
          for (final s in slots ?? const <CcPoolSlot>[])
            poolSlotRow(context, s, onTap: () => _onTagTap(s.tag)),
        ],
      ),
    );
  }

  Widget _endpointRow(BuildContext context, IconData icon, String label) {
    final cs = Theme.of(context).colorScheme;
    return ListTile(
      dense: true,
      visualDensity: VisualDensity.compact,
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, size: 20, color: cs.onSurfaceVariant),
      title: Text(label,
          style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
    );
  }

  Widget _ellipsisRow(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListTile(
      dense: true,
      visualDensity: VisualDensity.compact,
      contentPadding: EdgeInsets.zero,
      leading: Icon(Icons.more_vert, size: 20, color: cs.onSurfaceVariant),
      title: Text(
        getLocalText.s("connect to see the full path"),
        style: TextStyle(
            fontSize: 12,
            fontStyle: FontStyle.italic,
            color: cs.onSurfaceVariant),
      ),
    );
  }

  Widget _hopRow(BuildContext context, RuntimeHop hop,
      {required bool isSelf}) {
    final cs = Theme.of(context).colorScheme;
    // §274 — ⚙ по флагу Направления (displayLabel), а не по факту «хоп — Направление»:
    // единый source-of-truth маркера.
    final ch = hop.direction;
    final title = ch != null ? ch.displayLabel : hop.tag;
    final subtitle = [
      if (hop.isUnknown) getLocalText.s("not in config") else hop.type,
      if (hop.viaSelection) getLocalText.s("current pick"),
      if (isSelf) getLocalText.s("this node"),
      if (hop.chainPosition case final cp?)
        getLocalText.s("chain %s, position %d", cp.chain, cp.position + 1),
    ].join(' · ');
    final icon = hop.isUnknown
        ? Icons.help_outline
        : hop.isGroup
            ? Icons.hub_outlined
            : Icons.dns_outlined;
    return ListTile(
      dense: true,
      visualDensity: VisualDensity.compact,
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, size: 20,
          color: isSelf ? cs.primary : cs.onSurfaceVariant),
      title: Text(
        title,
        style: TextStyle(
          fontSize: 14,
          fontWeight: isSelf ? FontWeight.w600 : FontWeight.w400,
        ),
      ),
      subtitle: Text(subtitle,
          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
      trailing: Icon(Icons.chevron_right, size: 18, color: cs.onSurfaceVariant),
      onTap: () => _onHopTap(hop),
    );
  }

  // ─── JSON ───────────────────────────────────────────────────────────────

  /// §761 (решение владельца) — JSON узла у ядра в рантайме: по умолчанию
  /// `effective` (каким ядро узел запустило), переключатель на `original`
  /// (как написан в конфиге) и список правок ядра. Туннель не поднят — «нет
  /// данных», свой конфиг вместо ответа ядра не подставляется.
  Widget _buildJsonTab(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (!_coreJsonLoaded) {
      return const Center(child: CircularProgressIndicator());
    }
    final c = _coreJson;
    if (c == null) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text(getLocalText.s("No data from the core: the tunnel is not running or the node is not in the running config."),
            style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
      );
    }
    final original = c.original;
    final showOriginal = _showOriginal && original != null;
    final body = showOriginal ? original : c.effective;
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (original != null) ...[
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(
                  value: false,
                  label: Text(getLocalText.s("Effective")),
                ),
                ButtonSegment(
                  value: true,
                  label: Text(getLocalText.s("Original")),
                ),
              ],
              selected: {showOriginal},
              showSelectedIcon: false,
              style: const ButtonStyle(
                visualDensity: VisualDensity.compact,
                textStyle: WidgetStatePropertyAll(TextStyle(fontSize: 12)),
              ),
              onSelectionChanged: (v) =>
                  setState(() => _showOriginal = v.first),
            ),
            const SizedBox(height: 8),
          ],
          if (c.changes.isNotEmpty) ...[
            _sectionHeader(context, getLocalText.s("Changed by the core")),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 160),
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final ch in c.changes)
                    _kvRow(context, ch.field, _changeLine(ch)),
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],
          Expanded(
            child: LxJsonView(
                text: const JsonEncoder.withIndent('  ').convert(body)),
          ),
        ],
      ),
    );
  }

  /// Строка правки: `было → стало · причина`. Нет `from` — поля не было,
  /// нет `to` — поле снято.
  String _changeLine(CcConfigChange ch) {
    String v(bool has, Object? x) => has ? jsonEncode(x) : '—';
    final by = ch.by;
    final why = switch (by.type) {
      CcConfigChangeBy.typeChain => getLocalText.s(
          "chain %s, position %d", by.chain, by.position + 1),
      CcConfigChangeBy.typeChainRewrite => getLocalText.s(
          "rewrite of chain %s, position %d", by.chain, by.position + 1),
      CcConfigChangeBy.typeMtuAlign => getLocalText.s(
          "MTU alignment (%s) under %s", by.mode, by.below),
      _ => by.type,
    };
    return '${v(ch.hasFrom, ch.from)} → ${v(ch.hasTo, ch.to)} · $why';
  }
}

/// Строки участников на один build: кто «в работе» (выбор ядра, слот пула,
/// ручной выбор) и построитель строки.
class _MemberRows {
  const _MemberRows({required this.inWork, required this.row});

  final bool Function(String tag) inWork;
  final Widget Function(BuildContext context, String tag) row;
}

/// Весь состав длинной группы (больше [kBigMemberListThreshold]) — ленивым
/// списком: строки те же, что в блоке Members; строятся только видимые.
class _GroupMembersScreen extends StatelessWidget {
  const _GroupMembersScreen({
    required this.title,
    required this.members,
    required this.listenable,
    required this.rows,
  });

  final String title;
  final List<String> members;
  final Listenable listenable;
  final _MemberRows Function() rows;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(title, overflow: TextOverflow.ellipsis)),
        body: ListenableBuilder(
          listenable: listenable,
          builder: (context, _) {
            final r = rows();
            return ListView.builder(
              padding:
                  const EdgeInsets.fromLTRB(16, 8, 16, 8).withSafeBottom(context),
              itemCount: members.length,
              itemBuilder: (context, i) => r.row(context, members[i]),
            );
          },
        ),
      );
}
