import 'dart:async';
import 'dart:convert' show jsonDecode;

import 'package:flutter/material.dart';

import '../controllers/home_controller.dart';
import '../controllers/subscription_controller.dart';
import '../models/config_node.dart';
import '../services/format_utils.dart';
import '../services/rule_hits_poller.dart';
import '../services/traffic_profiler.dart';
import '../widgets/banner_palette.dart';
import '../vpn/box_vpn_client.dart';
import '../vpn/cc_channel.dart';
import 'connections_screen.dart';
import 'live_events_tab.dart';
import 'stats_screen/network_merge_stats.dart';
import 'stats_screen/overview_models.dart';
import 'stats_screen/overview_tab.dart';
import '../services/l10n/locale_controller.dart';
import '../widgets/focus_safe_tab_bar_view.dart';

/// §044/§048: enum для start-tab выбора в StatsScreen. Передаётся при
/// `Navigator.push(StatsScreen(initialTab: StatsTab.live))`. Порядок значений
/// = порядок вкладок TabBar (используется как `initialTab.index`).
/// §288 — вкладка `App` (per-app trace) удалена: дублировала Profiler.
enum StatsTab { overview, connections, live }

/// §122 — Statistics-экран на libbox `CommandClient` (push-стримы), а не
/// Clash HTTP-pull. `CcChannel.instance` даёт status/connections-стримы;
/// `connectScreen()`/`disconnectScreen()` управляют screen-клиентом ядра.
class StatsScreen extends StatefulWidget {
  const StatsScreen({
    super.key,
    this.configRaw = '',
    this.initialTab = StatsTab.overview,
    this.subController,
    this.homeController,
  });

  final String configRaw;
  final StatsTab initialTab;

  // §262 — прокидываются в Live-таб → DNS-health баннер для навигационных
  // кнопок (Open DNS settings / Enable FakeIP). null → лист без кнопок.
  final SubscriptionController? subController;
  final HomeController? homeController;

  @override
  State<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends State<StatsScreen> {
  Map<String, OutboundGroup> _groups = {};
  int _totalUp = 0;
  int _totalDown = 0;
  int _totalConns = 0;
  int _memory = 0;
  int _memoryRuntime = 0; // §705 — память рантайма ядра (lx.29+), 0 = нет
  int _goroutines = 0;
  int _connsIn = 0;
  int _connsOut = 0;
  Map<String, int> _byRule = const {};
  bool _loading = true;

  // §166 — троттл тяжёлого пересчёта connections (byRule/perRule + ruleName в
  // цикле + setState всего дерева). Снапшоты идут на FAST 0.1с = 10/сек → без
  // троттла Stats ВИСЛА (10 полных пересборок/ребилдов в секунду на N conns).
  // 700мс — плавно глазу, но не захлёбывается.
  static const _connRecalc = Duration(milliseconds: 700);
  DateTime? _connRecalcAt;

  final _cc = CcChannel.instance;
  StreamSubscription<CcStatus>? _statusSub;
  StreamSubscription<List<CcConnection>>? _connSub;
  StreamSubscription<List<CcGroup>>? _groupsSub;

  /// Задача 774 — статистика по сетям («Wi-Fi + мобильная сеть вместе»).
  final _netMeter = NetworkMergeMeter();

  /// Задача 774 — веса Wi-Fi : мобильная из конфига (для карточки).
  late final (int, int)? _netWeights = () {
    try {
      return mergeWeightsOf(jsonDecode(widget.configRaw));
    } on FormatException {
      return null;
    }
  }();

  // §091 — структурные запросы к конфигу через ParsedConfig.
  late final ParsedConfig _intro = ParsedConfig.parse(widget.configRaw);

  /// §069 — runtime applied значение `allowBypass()` от последнего
  /// `establish()`. Показывается warning icon в AppBar если true.
  bool _currentSessionAllowBypass = false;
  final _vpn = BoxVpnClient();

  @override
  void initState() {
    super.initState();
    // §122 ПОРЯДОК: сперва подписки (ставят native sink через EventChannel
    // .onListen), ПОТОМ connectScreen() — иначе разовый снапшот может уйти до
    // установки sink. См. home_controller._startCcStreams.
    _statusSub = _cc.status.listen(_onStatus);
    _connSub = _cc.connections.listen(_onConnections);
    _groupsSub = _cc.groups.listen((groups) => _netMeter.updateGroups([
          for (final g in groups)
            for (final o in g.items) (tag: o.tag, delay: o.urlTestDelay),
        ]));
    // §2.8 — поднимаем screen-клиент ядра на время видимости экрана.
    unawaited(_cc.connectScreen());
    // §164 — Stats открыт → статистика на FAST 0.1с (плавные счётчики).
    // dispose вернёт NORMAL 0.5с (главному экрану 0.1с не нужна).
    unawaited(_cc.setStatusFast(true));
    unawaited(_refreshAllowBypass());
    // §771 — счётчики правил ядра (срабатывания и трафик с запуска VPN).
    final home = widget.homeController;
    if (home != null) {
      _ruleHits = RuleHitsPoller(home)
        ..addListener(_onRuleHits)
        ..setActive(true);
    }
  }

  RuleHitsPoller? _ruleHits;

  void _onRuleHits() {
    if (mounted) setState(() {});
  }

  List<String> _detourChain(String tag) => _intro.detourChain(tag);

  @override
  void dispose() {
    _statusSub?.cancel();
    _connSub?.cancel();
    _groupsSub?.cancel();
    unawaited(_cc.disconnectScreen());
    // §164 — Stats закрыт → возвращаем status-стрим на NORMAL 0.5с.
    unawaited(_cc.setStatusFast(false));
    _ruleHits?.dispose();
    super.dispose();
  }

  void _onStatus(CcStatus s) {
    if (!mounted) return;
    // §164 — память обновляем КАЖДЫЙ тик (как totals). Троттл 3с убран — пусть
    // идёт с частотой стрима (FAST 0.1с на Stats), чтобы частота тика была видна
    // визуально (память мельтешит от GC — это и есть индикатор живого стрима).
    setState(() {
      _totalUp = s.uplinkTotal;
      _totalDown = s.downlinkTotal;
      _memory = s.memory;
      _memoryRuntime = s.memoryRuntime;
      _goroutines = s.goroutines;
      _connsIn = s.connectionsIn;
      _connsOut = s.connectionsOut;
    });
  }

  void _onConnections(List<CcConnection> conns) {
    // §166/§170 — троттл: тяжёлый пересчёт не чаще _connRecalc. Окно мерим от
    // КОНЦА отработанного пересчёта (метка ставится после setState), НЕ от
    // старта — иначе на медленном железе, где сам пересчёт длится дольше
    // _connRecalc, следующий тик видел бы «окно истекло» сразу и наслаивал
    // пересчёты, не разгребая очередь. Первый снапшот (_loading) — сразу.
    final now = DateTime.now();
    if (!_loading &&
        _connRecalcAt != null &&
        now.difference(_connRecalcAt!) < _connRecalc) {
      return;
    }

    // §069 — bypass warning обновляем на каждом снапшоте (без отдельного таймера).
    unawaited(_refreshAllowBypass());

    // §176 — Stats = срез АКТИВНЫХ. Ядро теперь отдаёт FilterState(All) (живые +
    // closed до 5 мин) — closed нужны Conns/профайлеру, но не статистике.
    // Фильтруем closedAt>0, иначе _totalConns и byRule/perRule раздулись бы
    // закрытыми строками.
    // Задача 774 — по сетям считаем все соединения, включая закрытые:
    // трафик копится приростами по id.
    _netMeter.updateConnections([
      for (final c in conns)
        (
          id: c.id,
          chains: c.chains,
          uplink: c.uplink,
          downlink: c.downlink,
          closed: c.closedAt > 0,
          createdAt: c.createdAt,
          closedAt: c.closedAt,
        ),
    ], now);

    final live = conns.where((c) => c.closedAt == 0).toList();
    _totalConns = live.length;

    final byRule = <String, int>{};
    final perRule = <String, OutboundGroup>{};
    for (final c in live) {
      // §165 — имя правила через резолвер (справочник из custom_rules + кэш).
      // Пустой/ненайденный rule → 'final' (резолвер сам). Кэш снимает фриз.
      final rule = ruleName(c.rule);
      byRule[rule] = (byRule[rule] ?? 0) + 1;

      // destination = "host:port" — порт = часть после последнего ':'.
      // host: domain (если есть), иначе host-часть destination (IP-соединения
      // без resolved-домена приходят с пустым domain).
      final destPort = portOf(c.destination);
      final host = c.domain.isNotEmpty ? c.domain : hostOf(c.destination);

      final conn = Connection(
        host: host,
        destPort: destPort,
        network: c.network,
        rule: c.rule,
        upload: c.uplink,
        download: c.downlink,
        start: c.createdAt,
        sourceLabel: c.sourceLabel,
      );

      final existing = perRule[rule];
      if (existing != null) {
        existing.upload += c.uplink;
        existing.download += c.downlink;
        existing.connections.add(conn);
      } else {
        perRule[rule] = OutboundGroup(
          name: rule,
          upload: c.uplink,
          download: c.downlink,
          connections: [conn],
        );
      }
    }

    if (!mounted) return;
    setState(() {
      _byRule = byRule;
      _groups = perRule;
      _loading = false;
    });
    // §170 — метка ставится ПОСЛЕ пересчёта: следующее окно _connRecalc
    // отсчитывается от конца этой работы, а не от старта.
    _connRecalcAt = DateTime.now();
  }

  // §219 — _portOf/_hostOf вынесены в format_utils (portOf/hostOf).

  Future<void> _refreshAllowBypass() async {
    final v = await _vpn.getCurrentSessionAllowBypass();
    if (!mounted) return;
    if (v != _currentSessionAllowBypass) {
      setState(() => _currentSessionAllowBypass = v);
    }
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      initialIndex: widget.initialTab.index,
      child: Builder(
        builder: (innerCtx) => Scaffold(
          appBar: AppBar(
            title: Text(getLocalText.s("Statistics")),
            actions: [
              // §069 — warning если bypass реально applied в текущей VPN-сессии
              // (runtime, не persisted). Видимо на всех 4 tabs.
              if (_currentSessionAllowBypass)
                Tooltip(
                  message:
                      'VPN bypass is on in this session: apps that call '
                      'bindProcessToNetwork() (banking apps, WhatsApp, system '
                      'services) send their traffic outside the tunnel.\n\n'
                      'To keep all traffic in the tunnel, turn off '
                      'VPN Settings → Mode → Tunnel options → Allow VPN bypass '
                      'and reload the VPN.',
                  triggerMode: TooltipTriggerMode.tap,
                  showDuration: const Duration(seconds: 12),
                  waitDuration: const Duration(milliseconds: 100),
                  preferBelow: true,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Icon(
                      Icons.warning_amber,
                      size: 22,
                      color: bannerIconColor(innerCtx, BannerSeverity.warning),
                    ),
                  ),
                ),
            ],
            bottom: TabBar(
              // §048/§288: 3 tab'а делят width поровну. «Connections» → «Conns»
              // чтобы влезли без horizontal scroll'а на 360dp экранах.
              tabs: [
                Tab(
                    icon: const Icon(Icons.dashboard_outlined),
                    text: getLocalText.s("Stats")),
                Tab(icon: const Icon(Icons.link), text: getLocalText.s("Conns")),
                Tab(
                  icon: const Icon(Icons.podcasts),
                  child: AnimatedBuilder(
                    animation: TrafficProfiler.I,
                    builder: (_, _) => Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(getLocalText.s("Profiler")),
                        if (TrafficProfiler.I.unattributedBannerActive) ...[
                          const SizedBox(width: 4),
                          Icon(
                            Icons.warning_amber,
                            size: 14,
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          body: FocusSafeTabBarView(
            children: [
              OverviewTab(
                loading: _loading,
                groups: _groups,
                totalUp: _totalUp,
                totalDown: _totalDown,
                totalConns: _totalConns,
                memory: _memory,
                memoryRuntime: _memoryRuntime,
                goroutines: _goroutines,
                connectionsIn: _connsIn,
                connectionsOut: _connsOut,
                byRule: _byRule,
                ruleHits: _ruleHits?.snapshot,
                ruleHitsSince: _ruleHits?.since,
                networkMergeWeights: _netWeights,
                networkMerge: _netMeter.hasData
                    ? (
                        _netMeter.statsOf(MergeNet.wifi),
                        _netMeter.statsOf(MergeNet.cellular),
                      )
                    : null,
                detourChain: _detourChain,
              ),
              ConnectionsView(
                directionLabels:
                    widget.homeController?.state.groupLabels ?? const {},
              ),
              LiveEventsTab(
                subController: widget.subController,
                homeController: widget.homeController,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
