import 'package:flutter/material.dart';

import '../../services/l10n/count_label.dart';
import '../../services/l10n/locale_controller.dart';

/// 801 — короткая всплывашка после ручного обновления подписок (⟳ всех на
/// Servers, Update одной), 5 с с крестиком. Автообновление показывает плашку
/// на home (`SourceUpdateNotice`), а при авто-reload'е — свою всплывашку.
///
/// [changed] — сколько подписок сменили состав, [failed] — сколько не
/// загрузилось; [single] — обновлялась одна подписка. [servers] — узлов
/// после обновления. Хвост «применится на следующем старте» убран по слову
/// владельца (длинный текст не нужен).
void showSubscriptionUpdateSnack(
  BuildContext context, {
  required bool single,
  required int changed,
  required int failed,
  required int servers,
}) {
  final String text;
  if (changed > 0) {
    final count = countLabel(servers,
        getLocalText.plural("%d servers", servers), getLocalText.s("1 server"));
    text = single
        ? getLocalText.s("Subscription updated: %s", count)
        : getLocalText.s("Subscriptions updated: %s", count);
  } else if (failed > 0) {
    text = single
        ? getLocalText.s("Could not update the subscription")
        : getLocalText.s("Could not update subscriptions");
  } else {
    text = single
        ? getLocalText.s("Subscription is up to date")
        : getLocalText.s("Subscriptions are up to date");
  }
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(text),
    duration: const Duration(seconds: 5),
    showCloseIcon: true,
  ));
}
