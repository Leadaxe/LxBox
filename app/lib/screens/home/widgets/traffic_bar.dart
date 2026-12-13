import 'dart:async';

import 'package:flutter/material.dart';

import '../../../controllers/home_controller.dart';
import '../../../controllers/subscription_controller.dart';
import '../../../models/home_state.dart';
import '../../../services/format_utils.dart';
import '../../../services/settings_storage.dart';
import '../../../services/traffic_profiler.dart';
import '../../stats_screen.dart';

/// Полоса трафика под статус-чипом на главном экране: ↑/↓ накопленный объём за
/// сессию или текущая скорость (§800), число активных соединений,
/// global-recording индикатор профайлера (§044) и uptime.
/// §800 — короткий тап по левой части (↑/↓) переключает объём ↔ скорость
/// (режим сохраняется); короткий тап по правой части (соединения, серверы,
/// время — всё правее ↓) и долгий по всей полосе открывают [StatsScreen]
/// (Overview).
///
/// Перерисовывается на `TrafficProfiler.I` (recording-флаг) через внутренний
/// `AnimatedBuilder`; трафик/uptime приходят из переданного [state].
class TrafficBar extends StatefulWidget {
  const TrafficBar({
    super.key,
    required this.state,
    required this.controller,
    this.subController,
  });

  final HomeState state;
  final HomeController controller;

  // §262 — прокидывается в StatsScreen → Live-таб для навигационных кнопок
  // DNS-health листа. null → кнопки навигации не показываются.
  final SubscriptionController? subController;

  @override
  State<TrafficBar> createState() => _TrafficBarState();
}

class _TrafficBarState extends State<TrafficBar> {
  /// §800 — `true`: ↑/↓ показывают скорость, `false`: объём (по умолчанию).
  bool _showSpeed = false;

  @override
  void initState() {
    super.initState();
    unawaited(SettingsStorage.getHomeShowSpeed().then((v) {
      if (mounted && v != _showSpeed) setState(() => _showSpeed = v);
    }));
  }

  void _toggleMode() {
    setState(() => _showSpeed = !_showSpeed);
    unawaited(SettingsStorage.setHomeShowSpeed(_showSpeed));
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final controller = widget.controller;
    final subController = widget.subController;
    final cs = Theme.of(context).colorScheme;
    final uptime = state.connectedSince != null
        ? formatDuration(
            DateTime.now().difference(state.connectedSince!),
            daysRollup: true,
          )
        : '';
    void openStats() {
      // §288 — вкладка Per-app удалена; всегда открываем Overview.
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => StatsScreen(
            configRaw: controller.state.activeConfigRaw, // §311 — срез ядра
            initialTab: StatsTab.overview,
            subController: subController,
            homeController: controller,
          ),
        ),
      );
    }

    // §800 — полоса делится на две зоны короткого тапа: левая (отступ + ↑/↓)
    // переключает режим, правая (всё правее ↓ до края) открывает Statistics.
    // Отступы полосы разнесены по зонам, вид не меняется.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: openStats,
      child: AnimatedBuilder(
        animation: TrafficProfiler.I,
        builder: (_, _) {
          final profiler = TrafficProfiler.I;
          return Row(
            children: [
              GestureDetector(
                key: const ValueKey('traffic-bar-mode-zone'),
                behavior: HitTestBehavior.opaque,
                onTap: _toggleMode,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 0, 0),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _chip(
                        context,
                        Icons.arrow_upward,
                        _showSpeed
                            ? state.traffic.uploadSpeedFormatted
                            : state.traffic.uploadFormatted,
                        cs.primary,
                      ),
                      const SizedBox(width: 8),
                      _chip(
                        context,
                        Icons.arrow_downward,
                        _showSpeed
                            ? state.traffic.downloadSpeedFormatted
                            : state.traffic.downloadFormatted,
                        cs.tertiary,
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: GestureDetector(
                  key: const ValueKey('traffic-bar-stats-zone'),
                  behavior: HitTestBehavior.opaque,
                  onTap: openStats,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(0, 8, 16, 0),
                    child: Row(
                      children: [
                        if (state.traffic.activeConnections > 0) ...[
                          const SizedBox(width: 8),
                          // §194 — РАЗДЕЛЬНО: connectionsIn = соединения
                          // приложений (трафик-трекер ядра = то, что в списке
                          // на Stats); connectionsOut = физические соединения
                          // наружу к серверам (route-менеджер). Раньше
                          // показывали сумму «13», путавшую с числом активных
                          // в списке на Stats (≈connectionsIn).
                          _chip(
                            context,
                            Icons.link,
                            '${state.traffic.connectionsIn}',
                            cs.secondary,
                          ),
                          const SizedBox(width: 8),
                          _chip(
                            context,
                            Icons.dns_outlined,
                            '${state.traffic.connectionsOut}',
                            cs.secondary,
                          ),
                        ],
                        if (profiler.isGlobalRecording) ...[
                          const SizedBox(width: 8),
                          _chip(context, Icons.podcasts, 'Live', cs.error),
                        ],
                        const Spacer(),
                        if (uptime.isNotEmpty)
                          Text(
                            uptime,
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(color: cs.onSurfaceVariant),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  static Widget _chip(
    BuildContext context,
    IconData icon,
    String label,
    Color color,
  ) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 2),
        Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
      ],
    );
  }
}
