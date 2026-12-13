import 'package:flutter/material.dart';

import '../../services/l10n/locale_controller.dart';
import '../../services/usage_stats/usage_identity.dart';
import '../../services/usage_stats/usage_sender.dart';
import '../usage_stats_screen.dart';

/// Разовый вопрос о статистике: не задан, статистика не включена и сервер её
/// не останавливал. Отметка «задан» — в файле статистики, вне настроек.
bool shouldAskUsageStats(UsageStatsState s) => !s.asked && !s.share && !s.stopped;

/// Статистика использования — разовый вопрос после вопроса об обновлениях.
/// Новая установка видит его на первом запуске, обновившаяся — на первом
/// запуске новой версии; «назад» = Skip.
Future<void> maybeShowUsageStatsPrompt(BuildContext context,
    {UsageSender? sender}) async {
  final u = sender ?? UsageSender.I;
  if (_usagePromptOpen) return;
  if (!shouldAskUsageStats(await u.state())) return;
  if (!context.mounted) return;
  // Отметка «задан» ставится после ответа: приложение, убитое с вопросом на
  // экране, задаст его при следующем запуске.
  _usagePromptOpen = true;
  bool? share;
  try {
    share = await _showUsageStatsPrompt(context);
  } finally {
    _usagePromptOpen = false;
  }
  if (!await u.markAsked()) return;
  if (share == true) await u.setShare(true);
}

bool _usagePromptOpen = false;

Future<bool?> _showUsageStatsPrompt(BuildContext context) {
  return showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog.adaptive(
      title: Text(getLocalText.s("Share usage statistics?")),
      content: Text(getLocalText.s("Once a day, while the VPN is on, L×Box sends the app version, Android version, language, which features are on and what failed. A random ID, not linked to you. No server addresses, no subscriptions, no sites.")),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).push(MaterialPageRoute<void>(
              builder: (_) => const UsageStatsScreen())),
          child: Text(getLocalText.s("See what is sent")),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(getLocalText.s("Skip")),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(getLocalText.s("Share")),
        ),
      ],
    ),
  );
}
