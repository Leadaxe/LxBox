import 'package:flutter/material.dart';

import '../../../services/l10n/locale_controller.dart';

/// Бюджет узлов — пояснение обрезки подписки: одно и то же в строке сводки
/// экрана подписки и в подсказке значка в списке подписок.
/// [usedByManual] — ручные серверы заняли весь бюджет (тогда `kept == 0`).
String nodeBudgetCutText(
  ({int kept, int total}) cut, {
  required int budget,
  required bool usedByManual,
}) {
  if (cut.kept == 0 && usedByManual) {
    return getLocalText.s(
        "No nodes shown: manual servers use the whole node budget (%d)",
        budget);
  }
  return getLocalText.plural(
      "Showing %2\$d of %1\$d nodes: the node budget (%3\$d) is shared by all subscriptions",
      cut.total,
      cut.kept,
      budget);
}

/// Строка сводки на экране подписки — как «N entries dropped»: значок,
/// текст, шеврон; тап — [onTap] (переход к бюджету в настройках приложения).
class NodeBudgetCutRow extends StatelessWidget {
  const NodeBudgetCutRow({super.key, required this.text, this.onTap});

  final String text;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.error;
    return InkWell(
      key: const ValueKey('subscription-node-budget-cut'),
      borderRadius: BorderRadius.circular(4),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            Icon(Icons.warning_amber_rounded, size: 14, color: color),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                text,
                style: theme.textTheme.bodySmall?.copyWith(color: color),
              ),
            ),
            if (onTap != null)
              Icon(Icons.chevron_right, size: 16, color: color),
          ],
        ),
      ),
    );
  }
}
