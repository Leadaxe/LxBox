import 'package:flutter/material.dart';

import '../services/l10n/locale_controller.dart';

// §504 — вид «новой записи» в списке: фон строки + метка New, держится
// [kNewEntryHighlightHold] и гаснет за [kNewEntryHighlightFade]. Общий для
// экрана Servers и экрана папки (правило владельца 21.12.2026: всё новое в
// списке подсвечивается и к нему прокручивается).

/// Сколько держится подсветка новой записи.
const kNewEntryHighlightHold = Duration(seconds: 7);

/// Плавное угасание подсветки новой записи.
const kNewEntryHighlightFade = Duration(milliseconds: 400);

/// Фон строки новой записи; [opacity] 1 → 0 при угасании.
BoxDecoration newEntryHighlightDecoration(ColorScheme cs, double opacity) =>
    BoxDecoration(color: cs.primaryContainer.withValues(alpha: 0.5 * opacity));

/// Метка «New» справа от имени новой записи.
class NewEntryBadge extends StatelessWidget {
  const NewEntryBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: cs.primaryContainer,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          child: Text(
            getLocalText.s('New'),
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: cs.onPrimaryContainer,
            ),
          ),
        ),
      ),
    );
  }
}
