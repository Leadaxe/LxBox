import 'dart:async';

import 'package:flutter/material.dart';

import '../services/app_info_cache.dart';
import '../services/dns_feed.dart';
import '../services/format_utils.dart';
import '../services/rule_name_resolver.dart';
import '../services/traffic_profiler.dart';
import '../services/wg_peer_status.dart' show wgAgeLabel;
import '../vpn/cc_channel.dart';
import 'connection_detail/detail_sheet.dart';
import '../services/l10n/locale_controller.dart';

/// §153 — «однобокое» (зависшее) соединение: TCP, прожившее ≥
/// [oneWayMinAge], где трафик идёт строго в одну сторону (up>0/down=0 или
/// up=0/down>0). Сигнатура зависшего потока (напр. WhatsApp ↑517 ↓0 —
/// ClientHello ушёл, ответа нет). Порог по возрасту отсекает свежие conns
/// в процессе handshake. Закрытые соединения не маркируются.
///
/// Чистая функция (без BuildContext) — покрыта юнит-тестом на живой
/// фикстуре. [now] инъектируется для детерминизма в тестах.
const Duration oneWayMinAge = Duration(seconds: 3);

bool isOneWayStuck({
  required String network,
  required int upload,
  required int download,
  required DateTime? startTime,
  required bool closed,
  DateTime? now,
}) {
  if (closed) return false;
  if (network != 'tcp') return false;
  if (startTime == null) return false;
  final age = (now ?? DateTime.now()).difference(startTime);
  if (age < oneWayMinAge) return false;
  return (upload > 0 && download == 0) || (upload == 0 && download > 0);
}

/// §165 — человекочитаемое имя правила для Conns/Stats. Делегирует в
/// [RuleNameResolver]: справочник из `custom_rules` (нормализация + indexOf +
/// кэш), т.к. `rule.String()` ядра не несёт имени и обрезает списки >3. Кэш по
/// `c.rule` (вкл. промахи) — `ruleName` зовётся в цикле ×10/сек (FAST), без
/// кэша = фриз (§166).
String ruleName(String rule) => RuleNameResolver.I.resolve(rule);

/// Embeddable view: toolbar + список соединений. Без Scaffold, без AppBar —
/// сидит во вкладке StatsScreen.
///
/// §122 — источник = `CcChannel.instance.connections` (libbox CommandClient
/// push-стрим), а не Clash HTTP-pull. Native-аккумулятор отдаёт АКТИВНЫЕ
/// соединения; closed-историю (режим «закрытые не исчезают») ведёт ЭТОТ виджет
/// (`_accumulate`/`_closedIds`/`_closedAt`) — точно как раньше с Clash-pull.
class ConnectionsView extends StatefulWidget {
  const ConnectionsView({super.key, this.directionLabels = const {}});

  /// `tag Направления → label` (`HomeState.groupLabels`): Направления в
  /// routing-строке и карточке подписаны `label (tag)`.
  final Map<String, String> directionLabels;

  @override
  State<ConnectionsView> createState() => _ConnectionsViewState();
}

class _ConnectionsViewState extends State<ConnectionsView> {
  final _cc = CcChannel.instance;
  StreamSubscription<List<CcConnection>>? _sub;
  Timer? _expiryTimer;

  /// Последний снапшот живых соединений (id → conn), плюс — в режиме accumulate
  /// — недавно закрытые (помечены через [_closedIds]).
  final Map<String, CcConnection> _byId = {};
  final Set<String> _closedIds = {};
  final Map<String, DateTime> _closedAt = {};
  bool _accumulate = false;
  bool _loading = true;

  /// §122 — закрытые соединения держим [_closedWindow] (видно недавнюю историю,
  /// иначе при закрытии всё мгновенно исчезает и «ничего не ясно»). В режиме
  /// accumulate — без срока (до ручной очистки toggle'ом).
  static const _closedWindow = Duration(seconds: 30);

  /// §816 — что показывать в общей ленте. Не запоминается: вкладка открывается
  /// с соединениями и без DNS.
  bool _showConns = true;
  bool _showDns = false;

  /// DNS-запросы; подписка живёт, только пока [_showDns].
  final _dns = DnsFeed();
  StreamSubscription<List<CcDnsQuery>>? _dnsSub;

  /// Перерисовка ленты с DNS раз в секунду: запросов бывает много, а строки
  /// должны стареть и без новых событий.
  Timer? _dnsTick;

  void _setShowDns(bool on) {
    if (on == _showDns) return;
    setState(() => _showDns = on);
    if (on) {
      // Сначала приёмник, потом клиент ядра (как у connectScreen).
      _dnsSub = _cc.dnsQueries.listen((q) => _dns.add(q, DateTime.now()));
      unawaited(_cc.acquireScreenDns());
      _startDnsTick();
      // В фоне ядро DNS не шлёт (пауза клиента) — и таймер не тикает.
      _dnsLifecycle = AppLifecycleListener(
        onHide: () => _dnsTick?.cancel(),
        onShow: _startDnsTick,
      );
    } else {
      _stopDns();
    }
  }

  AppLifecycleListener? _dnsLifecycle;

  void _startDnsTick() {
    _dnsTick?.cancel();
    _dnsTick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!_accumulate) _dns.prune(DateTime.now(), _closedWindow);
      setState(() {});
    });
  }

  void _stopDns() {
    if (_dnsSub == null) return;
    _dnsLifecycle?.dispose();
    _dnsLifecycle = null;
    _dnsTick?.cancel();
    _dnsTick = null;
    _dnsSub?.cancel();
    _dnsSub = null;
    _dns.clear();
    unawaited(_cc.releaseScreenDns());
  }

  @override
  void initState() {
    super.initState();
    _sub = _cc.connections.listen(_onConnections);
    // 605 — без трафика снапшотов нет, а срок закрытых всё равно истекает.
    _expiryTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _expireClosed(DateTime.now())) setState(() {});
    });
  }

  void _onConnections(List<CcConnection> conns) {
    if (!mounted) return;
    // §176 — ядро отдаёт FilterState(All): живые + closed (closedAt>0) до 5 мин.
    // liveIds строим ТОЛЬКО из живых (closedAt==0) — иначе closed-conn попал бы в
    // liveIds и «пропал из снапшота»-детект ниже его не закрыл бы (завис как
    // живой). Закрытие теперь и явное (closedAt>0), и по исчезновению (diff).
    final liveIds = conns
        .where((c) => c.closedAt == 0)
        .map((c) => c.id)
        .where((id) => id.isNotEmpty)
        .toSet();
    final now = DateTime.now();

    // §176 — явная closed-дельта от ядра: closedAt>0 → метим closed сразу.
    for (final c in conns) {
      if (c.closedAt > 0 && c.id.isNotEmpty && _closedIds.add(c.id)) {
        // 605 — срок считаем от закрытия в ядре: оно отдаёт закрытое ещё 5 мин,
        // и отсчёт от `now` возвращал бы убранную строку на новые 30 с.
        _closedAt[c.id] = DateTime.fromMillisecondsSinceEpoch(c.closedAt);
      }
    }
    // Соединения, пропавшие из снапшота вообще (без closed-дельты) → тоже
    // закрыты (подстраховка: ядро могло эвиктнуть до того как мы увидели close).
    for (final id in _byId.keys.toList()) {
      if (id.isNotEmpty && !liveIds.contains(id) && _closedIds.add(id)) {
        _closedAt[id] = now;
      }
    }
    // Свежие данные поверх (живые перетирают; закрытые остаются с прежними
    // байтами — у CcConnection.closedAt>0 они и так помечены).
    for (final c in conns) {
      if (c.id.isNotEmpty) _byId[c.id] = c;
    }
    _expireClosed(now);

    // §166 — аккумуляция (closed-tracking выше) идёт КАЖДЫЙ тик (иначе пропустим
    // закрытие), но ребилд (setState + ruleName/_appIcon по всему списку) —
    // троттлим: снапшоты на FAST 0.2с=5/сек, без троттла вкладка ВИСЛА.
    if (!_loading &&
        _rebuildAt != null &&
        now.difference(_rebuildAt!) < _rebuildThrottle) {
      return;
    }
    _rebuildAt = now;
    setState(() => _loading = false);
  }

  /// Истечение закрытых: в обычном режиме — старше окна; в accumulate — никогда.
  /// `true` — что-то убрано.
  bool _expireClosed(DateTime now) {
    if (_accumulate) return false;
    final before = _closedIds.length;
    _closedIds.removeWhere((id) {
      final at = _closedAt[id];
      final expired = at == null || now.difference(at) > _closedWindow;
      if (expired) {
        _byId.remove(id);
        _closedAt.remove(id);
      }
      return expired;
    });
    return _closedIds.length != before;
  }

  // §166 — троттл ребилда (см. _onConnections).
  static const _rebuildThrottle = Duration(milliseconds: 700);
  DateTime? _rebuildAt;

  /// Отсортированный список: новейшие сверху (по createdAt epoch ms).
  List<CcConnection> get _sorted {
    final list = _byId.values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return list;
  }

  @override
  void dispose() {
    _stopDns();
    _expiryTimer?.cancel();
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _closeConnection(String id) async {
    if (id.isEmpty) return;
    await _cc.closeConnection(id);
  }

  Future<void> _closeAll() async {
    // Число живых ДО закрытия (closedAt==0) — для snackbar и мгновенной пометки.
    final liveNow = _byId.values
        .where((c) => c.closedAt == 0 && c.id.isNotEmpty)
        .map((c) => c.id)
        .toList();
    final ok = await _cc.closeConnections();
    if (!mounted) return;
    if (ok) {
      // §044 — мгновенный отклик: помечаем живые как закрытые локально, не ждём
      // снапшота (иначе «старые висят» до 700мс-троттла + тика стрима). Следующий
      // снапшот от ядра подтвердит (closedAt>0). В обычном режиме закрытые
      // доживут _closedWindow и уйдут; в accumulate — останутся серыми.
      final now = DateTime.now();
      setState(() {
        for (final id in liveNow) {
          if (_closedIds.add(id)) _closedAt[id] = now;
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(liveNow.isEmpty
              ? getLocalText.s("No active connections to close")
              : getLocalText.plural("Closed %d connections", liveNow.length)),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(getLocalText.s("Failed to close connections (tunnel down?)")),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final list = _sorted;
    final feed = _feed(list);
    return Column(
      children: [
        _filterChips(),
        Container(
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            border: Border(bottom: BorderSide(color: cs.outlineVariant)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              // Toggle: 30s-история (закрытые серым ~30с) ↔ Accumulate (навсегда).
              IconButton(
                tooltip: _accumulate
                    ? getLocalText.s("Keeping all closed (tap for 30s window)")
                    : getLocalText.s("Closed kept 30s (tap to keep all)"),
                icon: Icon(
                  _accumulate ? Icons.history_toggle_off : Icons.history,
                ),
                onPressed: () {
                  setState(() {
                    _accumulate = !_accumulate;
                    if (!_accumulate) {
                      // Выключили accumulate → убираем закрытые из набора.
                      _byId.removeWhere((id, _) => _closedIds.contains(id));
                      _closedIds.clear();
                      _closedAt.clear();
                      _dns.prune(DateTime.now(), _closedWindow);
                    }
                  });
                },
              ),
              Text(
                _accumulate ? getLocalText.s("all") : getLocalText.s("30s"),
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
              const Spacer(),
              // §194 — «N активных / M всего»: активные = живые (closedAt==0, не
              // в _closedIds), всего = весь набор (живые + закрытая история).
              // Снимает путаницу разных счётчиков между экранами.
              Text(
                getLocalText.s("%1\$d active / %2\$d total", list
                        .where((c) =>
                            c.closedAt == 0 && !_closedIds.contains(c.id))
                        .length, list.length),
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
              if (list.isNotEmpty)
                IconButton(
                  tooltip: getLocalText.s("Close all"),
                  icon: const Icon(Icons.close_rounded),
                  onPressed: _closeAll,
                ),
            ],
          ),
        ),
        Expanded(
          child: feed.isNotEmpty
              ? ListView.separated(
                  itemCount: feed.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, i) => switch (feed[i]) {
                    final DnsFeedRow row => _buildDnsTile(row),
                    final CcConnection conn => _buildTile(conn),
                    _ => const SizedBox.shrink(),
                  },
                )
              : _loading && _showConns
                  ? const Center(child: CircularProgressIndicator())
                  : Center(child: Text(_emptyText)),
        ),
      ],
    );
  }

  /// Лента: включённые виды строк вперемешку, новые сверху.
  List<Object> _feed(List<CcConnection> conns) {
    if (!_showDns) return _showConns ? conns : const [];
    final rows = <(int, Object)>[
      if (_showConns)
        for (final c in conns) (c.createdAt, c),
      for (final r in _dns.rows) (r.lastAt.millisecondsSinceEpoch, r),
    ]..sort((a, b) => b.$1.compareTo(a.$1));
    return [for (final r in rows) r.$2];
  }

  String get _emptyText => _showConns
      ? getLocalText.s("No active connections")
      : _showDns
          ? getLocalText.s("No recent DNS queries")
          : getLocalText.s("Nothing to show");

  /// §816 — каждый чип включает свой вид строк независимо от остальных.
  Widget _filterChips() => Align(
        alignment: AlignmentDirectional.centerStart,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          child: Wrap(
            spacing: 8,
            children: [
              FilterChip(
                key: const ValueKey('conns-filter-connections'),
                label: Text(getLocalText.s("Connections")),
                selected: _showConns,
                visualDensity: VisualDensity.compact,
                onSelected: (v) => setState(() => _showConns = v),
              ),
              FilterChip(
                key: const ValueKey('conns-filter-dns'),
                label: Text(getLocalText.s("DNS")),
                selected: _showDns,
                visualDensity: VisualDensity.compact,
                onSelected: _setShowDns,
              ),
            ],
          ),
        ),
      );

  /// §816 — строка DNS-запроса: имя и тип, ответ (или причина сбоя), сервер,
  /// сколько раз и когда последний. Карточка — та же, что в профайлере.
  Widget _buildDnsTile(DnsFeedRow row) {
    final cs = Theme.of(context).colorScheme;
    final q = row.query;
    final event = TrafficProfiler.dnsEvent(q, row.lastAt);
    final small = TextStyle(fontSize: 10, color: cs.onSurfaceVariant);
    final cached = q.source == 'cached' || q.source == 'optimistic';
    final answer = q.rcodeName.isNotEmpty
        ? q.rcodeName
        : event.ip ?? event.extra?['answer']?.toString() ?? '';
    final info = [
      if (!q.failed && answer.isNotEmpty) answer,
      if (cached) getLocalText.s("cached") else if (q.dnsServer.isNotEmpty) q.dnsServer,
    ].join(' · ');
    return InkWell(
      onTap: () => unawaited(showTrafficEventDetailSheet(context, event,
          directionLabels: widget.directionLabels)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _appIcon(q.packageName, network: 'udp', closed: false),
                const SizedBox(width: 6),
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          q.domain,
                          style: const TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w500),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding:
                            const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(3),
                        ),
                        child: Text(event.dnsRecordType ?? '', style: small),
                      ),
                    ],
                  ),
                ),
                if (row.count > 1) ...[
                  const SizedBox(width: 6),
                  Text('×${row.count}',
                      style:
                          TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                ],
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(left: 22, top: 2),
              child: Row(
                children: [
                  Expanded(
                    child: Text.rich(
                      TextSpan(children: [
                        if (q.failed)
                          TextSpan(
                            text: getLocalText.s("failed: %s", q.failReason),
                            style: TextStyle(color: cs.error),
                          ),
                        if (q.failed && info.isNotEmpty)
                          const TextSpan(text: ' · '),
                        TextSpan(text: info),
                      ]),
                      style: TextStyle(fontSize: 11, color: cs.primary),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                      wgAgeLabel(
                          DateTime.now().difference(row.lastAt).inSeconds),
                      style: small),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // §219 — _portOf/_hostOf вынесены в format_utils (portOf/hostOf).

  Widget _buildTile(CcConnection conn) {
    final network = conn.network;
    final destPort = portOf(conn.destination);
    // host: domain, иначе host-часть destination (IP-соединения без домена).
    final host = conn.domain.isNotEmpty ? conn.domain : hostOf(conn.destination);
    final display = destPort.isNotEmpty ? '$host:$destPort' : host;

    final upload = conn.uplink;
    final download = conn.downlink;
    final id = conn.id;
    final closed = conn.isClosed || _closedIds.contains(id);

    final startTime = conn.createdAt > 0
        ? DateTime.fromMillisecondsSinceEpoch(conn.createdAt)
        : null;
    final endTime = closed
        ? (conn.closedAt > 0
            ? DateTime.fromMillisecondsSinceEpoch(conn.closedAt)
            : (_closedAt[id] ?? DateTime.now()))
        : DateTime.now();
    final duration = startTime != null ? endTime.difference(startTime) : null;

    final oneWay = isOneWayStuck(
      network: network,
      upload: upload,
      download: download,
      startTime: startTime,
      closed: closed,
    );

    final cs = Theme.of(context).colorScheme;
    final rule = ruleName(conn.rule);

    return Container(
      // §153 — розовый фон у однобоких (зависших) TCP; закрытые — без подсветки.
      color: oneWay && !closed
          ? Color.alphaBlend(Colors.pink.withValues(alpha: 0.16), cs.surface)
          : null,
      child: Opacity(
        opacity: closed ? 0.5 : 1.0,
        child: InkWell(
          onTap: () => unawaited(showConnectionDetailSheet(
            context,
            conn,
            oneWay: oneWay,
            closed: closed,
            onClose: (cid) => unawaited(_closeConnection(cid)),
            directionLabels: widget.directionLabels,
          )),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Row 1: app-иконка (по getProcessInfo.package) + host:port +
                // traffic + close. §122 — иконка вернулась (ProcessInfo есть в
                // Connection); fallback на стрелку tcp/udp если pkg нет.
                Row(
                  children: [
                    _appIcon(conn.packageName, network: network, closed: closed),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        display,
                        style: const TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w500),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text(
                      '↑${formatBytes(upload)} ↓${formatBytes(download)}',
                      style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                    ),
                    const SizedBox(width: 4),
                    SizedBox(
                      width: 24,
                      height: 24,
                      child: IconButton(
                        icon: const Icon(Icons.close, size: 14),
                        padding: EdgeInsets.zero,
                        tooltip: getLocalText.s("Close"),
                        onPressed: (closed || id.isEmpty)
                            ? null
                            : () => _closeConnection(id),
                      ),
                    ),
                  ],
                ),
                // §204 — Row 2: единая routing-строка (как ряд профайлера):
                // `rule ⇒ группы : вход → … → выход → dest` (§252, compact). Слева в
                // Expanded (ellipsis), duration/closed — ОТДЕЛЬНО справа, фикс.
                // (решение D: таймер важен и не должен дёргаться внутри строки).
                Padding(
                  padding: const EdgeInsets.only(left: 22, top: 2),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          conn.routingLineOf(
                            compact: true,
                            ruleLabel: rule,
                            labels: widget.directionLabels,
                          ),
                          style: TextStyle(fontSize: 11, color: cs.primary),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (closed) ...[
                        const SizedBox(width: 6),
                        Text(getLocalText.s("closed"),
                            style: TextStyle(
                                fontSize: 10, color: cs.onSurfaceVariant)),
                      ],
                      if (duration != null) ...[
                        const SizedBox(width: 6),
                        Text(formatDurationCoarse(duration),
                            style: TextStyle(
                                fontSize: 10, color: cs.onSurfaceVariant)),
                      ],
                    ],
                  ),
                ),
                // §661 — Row 3: `source / inbound`, только если вход не tun-in
                // (соединение пришло через эндпоинт или локальный прокси).
                if (conn.sourceLabel.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(left: 22, top: 1),
                    child: Text(
                      conn.sourceLabel,
                      style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// §154/§122 — launcher-иконка приложения по package name (из `getProcessInfo`).
  /// 16×16, перерисовывается через `AppInfoCache.revision` когда иконка
  /// дотянулась из native асинхронно. Fallback (нет pkg/иконки) — стрелка
  /// tcp/udp (как до §154), а для закрытых — галочка.
  Widget _appIcon(String pkg, {required String network, required bool closed}) {
    const double size = 16;
    final cs = Theme.of(context).colorScheme;
    final fallback = Icon(
      closed
          ? Icons.check_circle_outline
          : (network == 'udp' ? Icons.swap_horiz : Icons.arrow_forward),
      size: size,
      color: closed ? cs.primary : cs.onSurfaceVariant,
    );
    if (pkg.isEmpty) return fallback;
    AppInfoCache.ensure(pkg);
    return AnimatedBuilder(
      animation: AppInfoCache.revision,
      builder: (context, _) {
        final icon = AppInfoCache.of(pkg)?.icon;
        if (icon == null) return fallback;
        return ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: Image.memory(icon,
              width: size, height: size, gaplessPlayback: true),
        );
      },
    );
  }

  // §279 Phase 5 — _formatDuration слит в format_utils.formatDurationCoarse.
}
