import 'package:flutter/material.dart';

import '../models/direction.dart';
import '../services/l10n/locale_controller.dart';

/// Чипы «Sticky session by» балансировщика и под ними, пока включён чип
/// «domain», галочка «+»: с ней чип пишет `base_domain|process|dest_ip` и
/// читается «domain+», без неё — `base_domain` и «domain». Включённый заново
/// чип «domain» приходит с галочкой. Вид и тексты — решение владельца
/// 21.12.2026; один виджет на все формы балансировщика.
class StickyHashChips extends StatelessWidget {
  const StickyHashChips({
    super.key,
    required this.keys,
    required this.onChanged,
    this.wrap = false,
    this.below,
  });

  /// Включённые ключи. Виджет его не меняет: новый набор — в [onChanged].
  final Set<StickyHashKey> keys;
  final ValueChanged<Set<StickyHashKey>> onChanged;

  /// Перенос чипов на следующую строку вместо прокрутки вбок.
  final bool wrap;

  /// Строка между чипами и галочкой «+» (подпись формы под чипами).
  final Widget? below;

  bool get _siteOn => keys.any(kStickySiteKeys.contains);
  bool get _plus => keys.contains(StickyHashKey.siteChain);

  void _setSite(bool on, {required bool plus}) {
    final next = {...keys}..removeAll(kStickySiteKeys);
    if (on) {
      next.add(plus ? StickyHashKey.siteChain : StickyHashKey.baseDomain);
    }
    onChanged(next);
  }

  void _toggle(StickyHashKey k, bool sel) {
    if (k == StickyHashKey.baseDomain) {
      _setSite(sel, plus: true);
      return;
    }
    final next = {...keys};
    sel ? next.add(k) : next.remove(k);
    onChanged(next);
  }

  static String _label(StickyHashKey k, bool plus) => switch (k) {
        StickyHashKey.process => 'process', // l10n-exempt: ключ ядра
        StickyHashKey.domain ||
        StickyHashKey.baseDomain ||
        StickyHashKey.siteChain =>
          plus ? 'domain+' : 'domain', // l10n-exempt: ключ ядра
        StickyHashKey.sourceIp => 'source ip', // l10n-exempt: ключ ядра
        StickyHashKey.destIp => 'dest ip', // l10n-exempt: ключ ядра
        StickyHashKey.destPort => 'dest port', // l10n-exempt: ключ ядра
      };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final chips = [
      for (final k in kStickyChips)
        FilterChip(
          key: ValueKey('sticky-chip-${k.wire}'),
          label: Text(_label(k, _plus), style: const TextStyle(fontSize: 12)),
          selected: k == StickyHashKey.baseDomain ? _siteOn : keys.contains(k),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          onSelected: (sel) => _toggle(k, sel),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (wrap)
          Wrap(spacing: 6, runSpacing: 6, children: chips)
        else
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (final c in chips)
                Padding(padding: const EdgeInsets.only(right: 6), child: c),
            ]),
          ),
        ?below,
        if (_siteOn)
          InkWell(
            key: const ValueKey('sticky-site-plus'),
            onTap: () => _setSite(true, plus: !_plus),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 32,
                    height: 24,
                    child: Checkbox(
                      value: _plus,
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      onChanged: (v) => _setSite(true, plus: v ?? false),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          getLocalText
                              .s("+ no domain → by app, no app → by address"),
                          style: const TextStyle(fontSize: 13),
                        ),
                        Text(
                          // l10n-exempt: имена ключей ядра
                          '+ = |process|dest_ip',
                          style: TextStyle(
                              fontSize: 11, color: cs.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
