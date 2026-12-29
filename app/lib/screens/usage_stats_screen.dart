import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/l10n/locale_controller.dart';
import '../services/usage_stats/usage_sender.dart';
import '../services/usage_stats/usage_stats_service.dart';
import '../widgets/safe_bottom.dart';

/// Статистика использования — «See what is sent»: отчёт, который ушёл бы
/// сейчас. Сверху расшифровка по словарю, ниже точный JSON. Ничего не
/// отправляется.
class UsageStatsScreen extends StatefulWidget {
  const UsageStatsScreen({super.key});

  @override
  State<UsageStatsScreen> createState() => _UsageStatsScreenState();
}

class _UsageStatsScreenState extends State<UsageStatsScreen> {
  late final Future<UsageStatsView> _view = buildCurrentUsageStatsView();

  Future<void> _copy(String json) async {
    await Clipboard.setData(ClipboardData(text: json));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(getLocalText.s("Copied to clipboard"))),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<UsageStatsView>(
      future: _view,
      builder: (context, snap) {
        final view = snap.data;
        return Scaffold(
          appBar: AppBar(
            title: Text(getLocalText.s("See what is sent")),
            actions: [
              if (view != null)
                IconButton(
                  icon: const Icon(Icons.copy),
                  tooltip: getLocalText.s("Copy JSON"),
                  onPressed: () => _copy(view.json),
                ),
            ],
          ),
          body: view == null
              ? Center(
                  child: snap.hasError
                      ? Text('${snap.error}')
                      : const CircularProgressIndicator(),
                )
              : _body(context, view),
        );
      },
    );
  }

  Widget _body(BuildContext context, UsageStatsView view) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(16).withSafeBottom(context),
      children: [
        if (!view.hasFullDays)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              getLocalText.s("No full day counted yet"),
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
        // Язык и регион телефона и регион приложения — из шапки отчёта.
        for (final (label, value) in [
          (getLocalText.s("Phone language"), view.report['sys_lang']),
          (getLocalText.s("Phone region"), view.report['region']),
          (
            getLocalText.s("Usage region"),
            view.report['app_region'] == ''
                ? getLocalText.s("Not set")
                : view.report['app_region'],
          ),
        ])
          if (value is String)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child:
                  Text('$label — $value', style: theme.textTheme.bodyMedium),
            ),
        for (final line in view.lines)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Text(line, style: theme.textTheme.bodyMedium),
          ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(8),
          ),
          child: SelectableText(
            view.json,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          ),
        ),
      ],
    );
  }
}
