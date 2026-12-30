import 'package:flutter/material.dart';

import 'clipboard_analysis.dart';
import '../subscription_detail_screen/widgets/node_warnings_sheet.dart'
    show showNodeWarningsSheet;
import '../../services/l10n/count_label.dart';
import '../../services/l10n/locale_controller.dart';
import '../../widgets/own_access_dialog.dart';

/// Dialog «Unknown format» — показывает обрезанный текст clipboard'а.
/// Поведение 1:1 с прежней inline-версией в `_pasteFromClipboard`.
/// [title] — заголовок, когда текст пришёл не из буфера (ссылка `lxbox://`).
void showUnknownFormatDialog(BuildContext context, String text,
    {String? title}) {
  showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title ?? getLocalText.s("Add from clipboard")),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.warning_amber, color: Theme.of(context).colorScheme.error),
              const SizedBox(width: 8),
              Text(getLocalText.s("Unknown format"),
                  style: const TextStyle(fontWeight: FontWeight.bold)),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            text.length > 100 ? '${text.substring(0, 100)}...' : text,
            style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx), child: Text(getLocalText.s("OK"))),
      ],
    ),
  );
}

/// Confirm-dialog «Add from clipboard» — детект + предпросмотр. Возвращает
/// `true` если юзер нажал «Add» (поведение 1:1 с прежней inline-версией).
/// [title] — заголовок для ссылки `lxbox://`; её содержимое бывает длинным, и
/// окно прокручивается. [input] — сам текст: настройки сервера, которые
/// открывают устройство, называются в этом же окне.
Future<bool?> showConfirmAddDialog(
    BuildContext context, ClipboardAnalysis analysis,
    {String? title, String input = ''}) {
  final access = ownAccessText(input);
  return showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: title != null || access.isNotEmpty,
      title: Text(title ?? getLocalText.s("Add from clipboard")),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(getLocalText.s("Detected: %s", analysis.title),
              style: const TextStyle(fontWeight: FontWeight.bold)),
          if (analysis.subtitle.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(analysis.subtitle, style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ],
          // §368 §8 — полный конфиг несёт больше, чем мы переносим. Молча взять
          // узлы и выбросить маршрутизацию нельзя: пользователь не должен
          // узнать о потере своих правил по факту.
          if (analysis.notImported.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              getLocalText.s(
                  "Not imported: %s", analysis.notImported.join(', ')),
              style: TextStyle(
                  fontSize: 13,
                  color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 2),
            Text(
              getLocalText.s("Routing and DNS are configured in the app."),
              style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ],
          // §561 / задача 570 — записи, которые не станут узлами: счётчик
          // и та же шторка причин, что в сводке источника.
          if (analysis.dropped.isNotEmpty) ...[
            const SizedBox(height: 12),
            InkWell(
              key: const ValueKey('paste-dropped-row'),
              onTap: () => showNodeWarningsSheet(ctx, analysis.dropped),
              child: Row(
                children: [
                  Icon(Icons.warning_amber_outlined,
                      size: 18, color: Theme.of(context).colorScheme.error),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      countLabel(
                          analysis.dropped.length,
                          getLocalText.plural("%d entries will be skipped",
                              analysis.dropped.length),
                          getLocalText.s("1 entry will be skipped")),
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                  const Icon(Icons.chevron_right, size: 18),
                ],
              ),
            ),
          ],
          if (access.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              access,
              key: const ValueKey('paste-own-access'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(getLocalText.s("Cancel"))),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(getLocalText.s("Add"))),
      ],
    ),
  );
}
