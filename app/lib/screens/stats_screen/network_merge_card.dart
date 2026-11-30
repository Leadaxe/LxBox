import 'package:flutter/material.dart';

import '../../services/format_utils.dart';
import '../../services/l10n/locale_controller.dart';
import 'network_merge_stats.dart';

/// Задача 774 — карточка «Wi-Fi + мобильная сеть» на вкладке Stats: по
/// строке на сеть, как `net-merge status`. Состояние проверки, скорость
/// сейчас и пиковая, трафик и доля, активные / всего соединений.
class NetworkMergeCard extends StatelessWidget {
  const NetworkMergeCard({
    super.key,
    required this.wifi,
    required this.cellular,
    this.weights,
  });

  final MergeNetStats wifi;
  final MergeNetStats cellular;

  /// Веса Wi-Fi : мобильная из конфига; `null` — не показывать.
  final (int, int)? weights;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final totalBytes = wifi.bytes + cellular.bytes;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              getLocalText.s("Wi-Fi + mobile data"),
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            _NetRow(
              icon: Icons.wifi,
              label: getLocalText.s("Wi-Fi"),
              weight: weights?.$1,
              weightTotal: weights == null ? null : weights!.$1 + weights!.$2,
              stats: wifi,
              totalBytes: totalBytes,
            ),
            const Divider(height: 20),
            _NetRow(
              icon: Icons.signal_cellular_alt,
              label: getLocalText.s("Mobile data"),
              weight: weights?.$2,
              weightTotal: weights == null ? null : weights!.$1 + weights!.$2,
              stats: cellular,
              totalBytes: totalBytes,
            ),
          ],
        ),
      ),
    );
  }
}

class _NetRow extends StatelessWidget {
  const _NetRow({
    required this.icon,
    required this.label,
    required this.stats,
    required this.totalBytes,
    this.weight,
    this.weightTotal,
  });

  final IconData icon;
  final String label;
  final MergeNetStats stats;
  final int totalBytes;

  /// Вес сети и сумма весов: доля новых соединений, как `w` у net-merge.
  final int? weight;
  final int? weightTotal;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final small = TextStyle(fontSize: 11, color: cs.onSurfaceVariant);
    final share = totalBytes == 0 ? 0.0 : stats.bytes / totalBytes;
    final (stateText, stateColor) = _state(cs);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 18, color: cs.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(fontWeight: FontWeight.w500),
              ),
            ),
            Text(stateText, style: TextStyle(fontSize: 12, color: stateColor)),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: Text(
                '↓ ${_mbps(stats.rateDown)}  ↑ ${_mbps(stats.rateUp)}',
                style: const TextStyle(fontSize: 13),
              ),
            ),
            Text(
              getLocalText.s("peak %s", _mbps(stats.peakDown)),
              style: small,
            ),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            SizedBox(
              width: 70,
              child: LinearProgressIndicator(
                value: share,
                minHeight: 6,
                backgroundColor: cs.surfaceContainerHighest,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '${(share * 100).toStringAsFixed(0)}% · '
                '↓ ${formatBytes(stats.down, spaced: true)} '
                '↑ ${formatBytes(stats.up, spaced: true)}',
                style: small,
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          [
            getLocalText.s(
              "%1\$d active · %2\$d total",
              stats.active,
              stats.total,
            ),
            if (weight != null && weightTotal != null)
              getLocalText.s("weight %1\$d of %2\$d", weight, weightTotal),
          ].join(" · "), // l10n-exempt: separator
          style: small,
        ),
      ],
    );
  }

  /// Состояние сети по проверкам копий: все копии живы — «работает» с лучшей
  /// задержкой, часть — «частично», ни одной — «не отвечает».
  (String, Color) _state(ColorScheme cs) {
    if (stats.members == 0) {
      return (getLocalText.s("not checked yet"), cs.onSurfaceVariant);
    }
    if (stats.alive == 0) return (getLocalText.s("not responding"), cs.error);
    final delay = getLocalText.s("%d ms", stats.bestDelay);
    if (stats.alive < stats.members) {
      return (
        getLocalText.s(
          "%1\$d of %2\$d up · %3\$s",
          stats.alive,
          stats.members,
          delay,
        ),
        cs.tertiary,
      );
    }
    return (getLocalText.s("up · %s", delay), cs.primary);
  }
}

/// Байт/с → Мбит/с, как у net-merge.
String _mbps(double bytesPerSecond) =>
    '${(bytesPerSecond * 8 / 1e6).toStringAsFixed(1)} Mbps'; // l10n-exempt: unit, as on the speed test screen
