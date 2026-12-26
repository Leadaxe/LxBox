import 'package:flutter/material.dart';

import '../services/diagnostics/diagnostics_history.dart';
import '../services/format_utils.dart' show keepUnits;
import '../services/l10n/locale_controller.dart';
import 'banner_palette.dart';

/// §765/§778 — время записи истории: `ЧЧ:ММ`.
String historyTime(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// Строка истории для показа: что проверяли, итог, время, уровень итога.
class HistoryRowData {
  const HistoryRowData({
    required this.title,
    required this.summary,
    required this.at,
    required this.outcome,
  });

  final String title;
  final String summary;
  final DateTime at;
  final CheckOutcome outcome;
}

/// §765/§778 — блок History внизу вкладки Diagnostics: заголовок и строки,
/// новые сверху. Нажатие — [onTap] с индексом строки (показ сохранённого
/// результата без нового прогона); `null` — строки неактивны (идёт проверка).
class DiagnosticsHistoryBlock extends StatelessWidget {
  const DiagnosticsHistoryBlock({super.key, required this.rows, this.onTap});

  final List<HistoryRowData> rows;
  final ValueChanged<int>? onTap;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 24),
        Text(
          getLocalText.s("History"),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 4),
        for (var i = 0; i < rows.length; i++)
          _row(context, rows[i], onTap == null ? null : () => onTap!(i)),
      ],
    );
  }

  Widget _row(BuildContext context, HistoryRowData r, VoidCallback? tap) {
    final sev = switch (r.outcome) {
      CheckOutcome.success => BannerSeverity.success,
      CheckOutcome.warning => BannerSeverity.warning,
      CheckOutcome.error => BannerSeverity.error,
      CheckOutcome.stopped => BannerSeverity.info,
    };
    final color = bannerIconColor(context, sev);
    final theme = Theme.of(context);
    return InkWell(
      onTap: tap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Icon(
              switch (r.outcome) {
                CheckOutcome.success => Icons.check_circle,
                CheckOutcome.warning => Icons.warning_amber_rounded,
                CheckOutcome.error => Icons.error,
                CheckOutcome.stopped => Icons.stop_circle_outlined,
              },
              size: 20,
              color: color,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    r.title,
                    style: theme.textTheme.bodyMedium,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 2,
                  ),
                  Text(
                    // Время первым: длинный текст ошибки режется с конца.
                    keepUnits('${historyTime(r.at)} · ${r.summary}'),
                    style: theme.textTheme.bodySmall?.copyWith(color: color),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 3,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// §765/§778 — пометка над результатом, показанным из истории.
class SavedResultNote extends StatelessWidget {
  const SavedResultNote({super.key, required this.at, this.padding = EdgeInsets.zero});

  final DateTime at;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Padding(
        padding: padding,
        child: Text(
          getLocalText.s("Saved result from %s", historyTime(at)),
          key: const ValueKey('saved-result-note'),
          style: Theme.of(context)
              .textTheme
              .bodySmall
              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      );
}
