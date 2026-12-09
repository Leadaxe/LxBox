import 'package:flutter/material.dart';

import '../../services/format_utils.dart';
import '../../services/l10n/locale_controller.dart';
import '../../services/rule_hits.dart';
import '../../services/rule_name_resolver.dart';

/// §771 — карточка «All rules» по счётчикам ядра (SPEC 167): каждое
/// правило, через которое шёл трафик с запуска VPN, — срабатывания и объём,
/// а не только правила с открытыми сейчас соединениями. Фильтр «Never
/// matched» показывает правила, которые есть в работающем конфиге и не
/// сработали ни разу.
class RuleHitsCard extends StatefulWidget {
  const RuleHitsCard({super.key, required this.snapshot, this.since});

  final RuleHitsSnapshot snapshot;
  final DateTime? since;

  @override
  State<RuleHitsCard> createState() => _RuleHitsCardState();
}

class _RuleHitsCardState extends State<RuleHitsCard> {
  bool _neverOnly = false;

  /// Числа или доли: тап по числам любой строки переключает все строки.
  bool _percent = false;

  /// Суммы для долей: срабатывания, DNS-запросы и трафик всех показанных
  /// строк (правила и финал).
  int _sumHits = 0, _sumDns = 0, _sumTraffic = 0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final muted = TextStyle(fontSize: 12, color: cs.onSurfaceVariant);
    final snap = widget.snapshot;
    final names = RuleNameResolver.I;

    if (snap.status != RuleHitsStatus.ready) {
      return Card(
        key: const ValueKey('rule-hits-card'),
        child: ListTile(
          title: Text(getLocalText.s("All rules"),
              style: theme.textTheme.titleSmall),
          subtitle: Text(
            getLocalText.s(
                "Rule hits are counted for the config the VPN started with — reconnect to see them for the current rules."),
            key: const ValueKey('rule-hits-reconnect'),
            style: muted,
          ),
        ),
      );
    }

    final rows = <({String id, String title, RuleHits hits})>[
      for (final e in snap.byRule.entries)
        if (names.titleForRuleId(e.key) case final title?)
          (id: e.key, title: title, hits: e.value),
    ];
    final matched = [
      for (final r in rows)
        if (!r.hits.never) r,
    ]..sort((a, b) {
        final t = b.hits.traffic.compareTo(a.hits.traffic);
        return t != 0 ? t : b.hits.route.compareTo(a.hits.route);
      });
    final never = [
      for (final r in rows)
        if (r.hits.never && !names.isLockedRule(r.id)) r,
    ]..sort((a, b) => a.title.compareTo(b.title));
    final fin = snap.routeFinal;
    final since = widget.since;
    _sumHits = matched.fold(0, (s, r) => s + r.hits.route) + (fin?.route ?? 0);
    _sumDns = matched.fold(0, (s, r) => s + (r.hits.dns ?? 0));
    _sumTraffic =
        matched.fold(0, (s, r) => s + r.hits.traffic) + (fin?.traffic ?? 0);

    return Card(
      key: const ValueKey('rule-hits-card'),
      child: ExpansionTile(
        initiallyExpanded: true,
        title: Text(getLocalText.s("All rules"),
            style: theme.textTheme.titleSmall),
        subtitle: Text(
          since == null
              ? getLocalText.s("⚡ connections · while the VPN is on")
              : getLocalText.s("⚡ connections · since %s", formatTimeHm(since)),
          style: const TextStyle(fontSize: 11),
        ),
        tilePadding: const EdgeInsets.symmetric(horizontal: 16),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: FilterChip(
              key: const ValueKey('rule-hits-never-matched'),
              label: Text(
                  getLocalText.s("Never matched (%s)", '${never.length}')),
              selected: _neverOnly,
              visualDensity: VisualDensity.compact,
              onSelected: (v) => setState(() => _neverOnly = v),
            ),
          ),
          const SizedBox(height: 4),
          if (_neverOnly) ...[
            if (never.isEmpty)
              Text(getLocalText.s("Every rule has matched."), style: muted)
            else
              for (final r in never)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Text(r.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13)),
                ),
          ] else ...[
            for (final r in matched) _row(cs, r.title, r.hits),
            if (fin != null && (fin.route > 0 || fin.traffic > 0))
              _row(cs, getLocalText.s("Default traffic (no rule matched)"),
                  fin),
            if (matched.isEmpty && (fin == null || fin.route == 0))
              Text(getLocalText.s("No rule data"), style: muted),
          ],
        ],
      ),
    );
  }

  /// Доля [part] от [total] в процентах.
  static String _pct(int part, int total) {
    if (total <= 0) return '0%';
    final p = part * 100 / total;
    return p > 0 && p < 1 ? '<1%' : '${p.round()}%';
  }

  /// Строка правила: имя; срабатывания (и DNS-запросы) и трафик — числами
  /// или долями от суммы показанных строк.
  Widget _row(ColorScheme cs, String title, RuleHits h) {
    final small = TextStyle(fontSize: 11, color: cs.onSurfaceVariant);
    final hasDns = h.dns != null && h.dns! > 0;
    final hits = _percent
        ? '⚡${_pct(h.route, _sumHits)}${hasDns ? ' · DNS ${_pct(h.dns!, _sumDns)}' : ''}'
        : '⚡${compactCount(h.route)}${hasDns ? ' · DNS ${compactCount(h.dns!)}' : ''}';
    final traffic = _percent
        ? _pct(h.traffic, _sumTraffic)
        : '↑${formatBytes(h.upload)} ↓${formatBytes(h.download)}';
    return Padding(
      key: ValueKey('rule-hits-row-$title'),
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13)),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            key: ValueKey('rule-hits-values-$title'),
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _percent = !_percent),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // l10n-exempt: числа, доли, стрелки и акроним DNS
                Text(hits, style: small),
                const SizedBox(width: 8),
                SizedBox(
                  width: 120,
                  // l10n-exempt: объёмы трафика или доля
                  child: Text(traffic,
                      textAlign: TextAlign.right, style: small),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
