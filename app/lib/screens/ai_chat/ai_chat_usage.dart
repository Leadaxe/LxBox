import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show NumberFormat;

import '../../services/ai_chat/chat_controller.dart';
import '../../services/ai_chat/model_usage.dart';
import '../../services/ai_chat/own_model.dart';
import '../../services/l10n/count_label.dart';
import '../../services/l10n/locale_controller.dart';
import '../../services/url_launcher.dart' as ul;
import '../../widgets/app_bottom_sheet.dart';
import 'ai_chat_icons.dart';

/// «33 запроса · 1 млн токенов».
String aiUsedText(AiUsed u) {
  final requests = countLabel(u.requests,
      getLocalText.plural("%d requests", u.requests), getLocalText.s("1 request"));
  return u.tokens == 0 ? requests : '$requests · ${_tokens(u.tokens)}';
}

String _tokens(int n) {
  if (n < 1000) return getLocalText.plural("%d tokens", n);
  final millions = n >= 999500;
  final v = n / (millions ? 1000000 : 1000);
  final s = NumberFormat(v >= 10 ? '#,##0' : '0.#',
          LocaleController.I.effectiveTag)
      .format(v);
  return millions
      ? getLocalText.s("%sM tokens", s)
      : getLocalText.s("%sK tokens", s);
}

/// Строка над полем ввода; нажатие открывает подробности.
class AiUsageLine extends StatelessWidget {
  const AiUsageLine({super.key, required this.chat});

  final AiChatController chat;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => showAppBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => ListenableBuilder(
            listenable: chat, builder: (_, _) => _Details(chat: chat)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Text(
          getLocalText.s("Today: %s", aiUsedText(chat.usedToday)),
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.primary),
        ),
      ),
    );
  }
}

class _Details extends StatelessWidget {
  const _Details({required this.chat});

  final AiChatController chat;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final models = chat.usedTodayByModel;
    final provider = chat.ownModel?.provider;
    Widget row(String title, AiUsed u) =>
        ListTile(title: Text(title), subtitle: Text(aiUsedText(u)));
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              leading: AiOwnModelIcon(provider ?? aiProviders.first),
              title: Text(getLocalText.s("Model usage"),
                  style: theme.textTheme.titleMedium),
            ),
            row(getLocalText.s("This conversation"), chat.usedInConversation),
            row(getLocalText.s("Today"), chat.usedToday),
            if (models.isNotEmpty) ...[
              const Divider(),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(getLocalText.s("Today by model"),
                    style: theme.textTheme.labelLarge
                        ?.copyWith(color: cs.primary)),
              ),
              for (final e in models.entries) row(e.key, e.value),
            ],
            if (provider != null) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Text(
                    getLocalText.s("Only this chat is counted here. The numbers in your %s account may differ.", provider.title),
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: cs.onSurfaceVariant)),
              ),
              if (provider.limitsPage.isNotEmpty) Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.open_in_new, size: 18),
                  label: Text(
                      getLocalText.s("Your limits at %s", provider.name)),
                  onPressed: () => ul.UrlLauncher.open(provider.limitsPage),
                ),
              ),
            ],
          ]),
    );
  }
}
