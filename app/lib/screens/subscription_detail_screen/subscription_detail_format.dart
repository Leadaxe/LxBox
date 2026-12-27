import 'package:flutter/material.dart';

import '../../controllers/subscription_controller.dart';
import '../../models/server_list.dart';
import '../../services/format_utils.dart' as fmt;
import '../../services/l10n/count_label.dart';
import '../../services/l10n/locale_controller.dart';
import '../../services/subscription/sources.dart'
    show kDefaultSubscriptionUpdateIntervalHours;

/// Pure formatting/status helpers for [SubscriptionDetailScreen].
///
/// Extracted verbatim from the screen — no behaviour change. Grouped here as
/// top-level pure functions to keep the screen file focused on widgets/state.
/// Словесные хелперы рендерят через getLocalText (по локали в момент показа).
String statusLabel(SubscriptionServers list) {
  switch (list.lastUpdateStatus) {
    case UpdateStatus.ok:
      return getLocalText.s(1, "OK");
    case UpdateStatus.failed:
      final n = list.consecutiveFails;
      return n > 1 ? getLocalText.plural("Failed (%d in a row)", n) : getLocalText.s(1, "Failed");
    case UpdateStatus.inProgress:
      return getLocalText.s("Refreshing…");
    case UpdateStatus.never:
      return getLocalText.s("Never updated");
  }
}

Color statusColor(SubscriptionServers list, ColorScheme cs) {
  switch (list.lastUpdateStatus) {
    case UpdateStatus.ok:
      return cs.primary;
    case UpdateStatus.failed:
      return cs.error;
    case UpdateStatus.inProgress:
      return cs.secondary;
    case UpdateStatus.never:
      return cs.onSurfaceVariant;
  }
}

IconData statusIcon(SubscriptionServers list) {
  switch (list.lastUpdateStatus) {
    case UpdateStatus.ok:
      return Icons.check_circle_outline;
    case UpdateStatus.failed:
      return Icons.error_outline;
    case UpdateStatus.inProgress:
      return Icons.hourglass_empty;
    case UpdateStatus.never:
      return Icons.schedule;
  }
}

String subscriptionStatusSubtitle(SubscriptionServers list) {
  final parts = <String>[];
  if (list.lastUpdated != null) {
    parts.add(
        getLocalText.s("Last success: %s", SubscriptionEntry.formatAgo(list.lastUpdated!)));
  }
  if (list.lastUpdateAttempt != null &&
      list.lastUpdateAttempt != list.lastUpdated) {
    parts.add(getLocalText.s("Last attempt: %s", SubscriptionEntry.formatAgo(list.lastUpdateAttempt!)));
  }
  if (list.lastNodeCount > 0) {
    parts.add(countLabel(
        list.lastNodeCount,
        getLocalText.plural("%d nodes", list.lastNodeCount),
        getLocalText.s("1 node")));
  }
  return parts.isEmpty ? '—' : parts.join(' · ');
}

/// §685 — действующий интервал режима «As subscription» в скобках пункта
/// диалога: серверное значение, `off` при серверном 0, без заголовка — 24 ч.
String asSubscriptionIntervalLabel(int? server) {
  final h = server ?? kDefaultSubscriptionUpdateIntervalHours;
  return h <= 0
      ? getLocalText.s("As subscription (off)")
      : getLocalText.s("As subscription (%s)", intervalHuman(h));
}

/// §685 — подпись строки «Update interval» в режиме «As subscription».
String asSubscriptionIntervalSubtitle(int? server) => switch (server) {
      null => getLocalText.s("As subscription — server sets none, every %s",
          intervalHuman(kDefaultSubscriptionUpdateIntervalHours)),
      <= 0 => getLocalText.s("As subscription — server disables auto-update"),
      final int h =>
        getLocalText.s("As subscription — every %s", intervalHuman(h)),
    };

String intervalHuman(int hours) {
  // Суффиксы h/d — латиница в обеих локалях (граница единиц, спека §5).
  if (hours < 24) return '${hours}h';
  final d = hours ~/ 24;
  final rem = hours % 24;
  if (rem == 0) {
    return countLabel(
        d, getLocalText.plural("%d days", d), getLocalText.s("1 day"));
  }
  return '${d}d ${rem}h';
}

/// §090 A2 — делегирует канону (`format_utils.formatBytes`, spaced:true).
/// Прежний локальный вариант был внутренне непоследователен (`500B` без
/// пробела, но `1.5 KB` с пробелом, `0` вместо `0 B`) — теперь консистентно
/// `0 B` / `500 B` / `1.5 KB` / `2.34 GB`.
String formatBytes(int bytes) => fmt.formatBytes(bytes, spaced: true);

String formatExpire(int timestamp) {
  if (timestamp <= 0) return getLocalText.s("Unlimited");
  final dt = DateTime.fromMillisecondsSinceEpoch(timestamp * 1000);
  final diff = dt.difference(DateTime.now());
  if (diff.isNegative) return getLocalText.s("Expired");
  if (diff.inDays > 0) {
    return countLabel(
        diff.inDays,
        getLocalText.plural("%d days left", diff.inDays),
        getLocalText.s("1 day left"));
  }
  return countLabel(
      diff.inHours,
      getLocalText.plural("%d hours left", diff.inHours),
      getLocalText.s("1 hour left"));
}
