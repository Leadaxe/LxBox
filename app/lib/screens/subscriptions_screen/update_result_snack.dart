import 'package:flutter/material.dart';

import '../../services/l10n/count_label.dart';
import '../../services/l10n/locale_controller.dart';

/// 801 — короткая всплывашка после ручного обновления подписок (⟳ всех на
/// Servers, Update одной). Автообновление её не показывает.
///
/// [changed] — сколько подписок сменили состав, [failed] — сколько не
/// загрузилось; [single] — обновлялась одна подписка. [servers] — узлов
/// после обновления. [waitsForNextStart] — туннель поднят, новый состав
/// применится на следующем старте VPN.
void showSubscriptionUpdateSnack(
  BuildContext context, {
  required bool single,
  required int changed,
  required int failed,
  required int servers,
  required bool waitsForNextStart,
}) {
  final String text;
  if (changed > 0) {
    final count = countLabel(servers,
        getLocalText.plural("%d servers", servers), getLocalText.s("1 server"));
    final updated = single
        ? getLocalText.s("Subscription updated: %s", count)
        : getLocalText.s("Subscriptions updated: %s", count);
    text = waitsForNextStart
        ? getLocalText.s("%s — applies on next VPN start", updated)
        : updated;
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
    duration: const Duration(seconds: 4),
  ));
}
