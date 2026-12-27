import 'package:flutter/material.dart';

import '../../../controllers/subscription_controller.dart';
import '../../../models/node_warning.dart';
import '../../../models/server_list.dart';
import '../../../models/protocol_names.dart';
import '../../../models/ui_msg.dart';
import '../../../services/subscription/input_helpers.dart';
import '../../../services/l10n/locale_controller.dart';
import '../../../services/l10n/count_label.dart';
import '../../../services/settings_storage.dart';
import '../../subscription_detail_screen/subscription_detail_format.dart';
import '../../subscription_detail_screen/widgets/node_budget_cut_row.dart';
import '../../subscription_detail_screen/widgets/node_warning_row.dart';
import '../entry_warnings.dart';
import 'proxy_hint.dart';

/// Строка под именем подписки. Для SubscriptionServers показываем:
/// `{nodes} · 🔄 24h · 🕐 3h ago · (2 fails)`
/// где fail-часть только если consecutiveFails > 0.
///
/// Возвращает `null` если показывать нечего (как старый
/// `_buildEntrySubtitle`).
Widget? buildSubscriptionEntrySubtitle(
  BuildContext context,
  SubscriptionEntry entry,
  SubscriptionController subController, {
  int folderChains = 0,
  VoidCallback? onAddAsProxy,
}) {
  final scheme = Theme.of(context).colorScheme;
  final muted = entry.enabled ? scheme.onSurfaceVariant : scheme.onSurfaceVariant.withValues(alpha: 0.6);
  final parts = <Widget>[];
  final textStyle = TextStyle(fontSize: 12, color: muted);

  // UserServer всегда single-node — показываем протокол (VLESS/WG/...).
  // SubscriptionServers — нодcount + ⚙ если есть detour-цепочки.
  // FolderServers (§234) — счётчик членов + сколько выключено.
  final isUser = entry.list is UserServer;
  List<NodeWarning> userWarnings = const [];
  var hideUserProtocol = false;
  if (isUser) {
    final user = entry.list as UserServer;
    userWarnings = userServerWarnings(
      user,
      buildWarningsByTag: subController.lastBuildWarningsByTag,
      emittedTagMap: subController.lastEmittedTagMap,
    );
    hideUserProtocol = userServerHasCoreRejected(user);
  }

  String statusText;
  if (entry.list is FolderServers) {
    final folder = entry.list as FolderServers;
    final total = folder.members.length;
    final off = folder.disabledCount;
    // Цепочки папки — тоже её содержимое: папка с одной цепочкой не пуста.
    final chainsText = folderChains > 0
        ? countLabel(folderChains,
            getLocalText.plural("%d hop chains", folderChains),
            getLocalText.s("1 hop chain"))
        : '';
    final serversText = total == 0
        ? ''
        : off > 0
            ? getLocalText.plural("%1\$d servers · %2\$d off", total, off)
            : countLabel(total, getLocalText.plural("%d servers", total),
                getLocalText.s("1 server"));
    statusText = total == 0 && folderChains == 0
        ? getLocalText.s("Empty folder")
        : [serversText, chainsText].where((t) => t.isNotEmpty).join(' · ');
  } else if (isUser) {
    if (!hideUserProtocol) {
      final node = entry.list.nodes.isNotEmpty ? entry.list.nodes.first : null;
      statusText = node != null
          ? getLocalText.s("%s server", protocolCaps(node.shownProtocol))
          : '';
      // §722 D — запись из нескольких узлов (владелец + звенья): число
      // узлов, как «N hops» у строки цепочки.
      final count = recordNodesOf(entry.list.nodes).length;
      if (count > 1) {
        final nodesText = countLabel(count,
            getLocalText.plural("%d nodes", count), getLocalText.s("1 node"));
        statusText = statusText.isEmpty ? nodesText : '$statusText · $nodesText';
      }
    } else {
      statusText = '';
    }
  } else if (entry.status != null) {
    statusText = entry.status!.render();
  } else {
    statusText = entry.nodeCount > 0
        ? countLabel(entry.nodeCount,
            getLocalText.plural("%d nodes", entry.nodeCount),
            getLocalText.s("1 node"))
        : '';
  }
  // Бюджет узлов — выдача обрезана по доле подписки: «N of M nodes».
  final cut = entry.budgetCut;
  if (cut != null && (entry.status == null || entry.status is SubStatusNodes)) {
    statusText =
        getLocalText.plural("%2\$d of %1\$d nodes", cut.total, cut.kept);
  }
  if (statusText.isNotEmpty) {
    // §615 — узлы не загружены (тела в кэше нет): число — с прошлого
    // обновления, показываем его серым как устаревшее.
    parts.add(entry.nodesNotLoaded
        ? Text(statusText,
            key: const ValueKey('entry-node-count-stale'),
            style: textStyle.copyWith(color: scheme.outline))
        : Text(statusText, style: textStyle));
  }
  // §734 — файловая подписка без текста на устройстве: просим выбрать файл.
  if (entry.fileNeedsRepick) {
    parts.add(Text(getLocalText.s("Choose the file again"),
        key: const ValueKey('entry-file-repick'),
        style: textStyle.copyWith(color: scheme.error)));
  }

  if (entry.list is SubscriptionServers) {
    // §129 — файловая подписка: бейдж «file» вместо sync-интервала
    // (auto-update файл не читает; обновление вручную через Edit source).
    final isFile =
        isFileSubscription((entry.list as SubscriptionServers).url);
    if (isFile) {
      parts.add(Icon(Icons.insert_drive_file_outlined, size: 12, color: muted));
      parts.add(Text(getLocalText.s("file"), style: textStyle));
    } else {
      final intervalH = entry.effectiveIntervalHours; // §685
      if (intervalH > 0) {
        parts.add(Icon(Icons.sync, size: 12, color: muted));
        parts.add(Text(_compactHours(intervalH), style: textStyle));
      } else {
        // §129 — авто-обновление выключено (-1 «don't» / сервер прислал 0).
        parts.add(Icon(Icons.sync_disabled, size: 12, color: muted));
      }
    }

    final last = entry.lastUpdated;
    if (last != null) {
      parts.add(Icon(Icons.schedule, size: 12, color: muted));
      parts.add(Text(SubscriptionEntry.formatAgo(last), style: textStyle));
    } else if (entry.lastUpdateStatus == UpdateStatus.never) {
      parts.add(Icon(Icons.schedule, size: 12, color: muted));
      parts.add(Text(getLocalText.s("never"), style: textStyle));
    }

    final fails = entry.consecutiveFails;
    if (fails > 0) {
      final failColor = entry.enabled ? scheme.error : muted;
      parts.add(Text(
        countLabel(fails, getLocalText.plural("(%d fails)", fails),
            getLocalText.s("(1 fail)")),
        style: TextStyle(fontSize: 12, color: failColor),
      ));
    }

    // §561 — счётчик записей тела, не ставших узлами; причины — в сводке
    // на экране подписки.
    final dropped = entry.dropped.length;
    if (dropped > 0) {
      parts.add(Icon(Icons.error_outline, size: 12, color: muted));
      parts.add(Text(
        getLocalText.plural("%d dropped", dropped),
        style: textStyle,
      ));
    }

    // Бюджет узлов — значок обрезки; пояснение (то же, что строка на экране
    // подписки) — по короткому тапу, поле тапа шире значка. Доля 0 из-за
    // ручных серверов объясняется словами и рядом со значком.
    if (cut != null) {
      final usedByManual = subController.nodeBudgetUsedByManual;
      parts.add(Tooltip(
        key: const ValueKey('entry-node-budget-cut'),
        message: nodeBudgetCutText(cut,
            budget: SettingsStorage.nodeBudget.value,
            usedByManual: usedByManual),
        triggerMode: TooltipTriggerMode.tap,
        showDuration: const Duration(seconds: 5),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Icon(Icons.warning_amber_rounded,
              size: 12, color: entry.enabled ? scheme.error : muted),
        ),
      ));
      if (cut.kept == 0 && usedByManual) {
        parts.add(Text(getLocalText.s("Budget used by manual servers"),
            style: textStyle));
      }
    }
  }

  // Задача 812 — лимит трафика и срок подписки второй строкой, теми же
  // словами, что на экране подписки. Нет данных от провайдера — строки нет.
  final quotaParts = <Widget>[];
  if (entry.list is SubscriptionServers) {
    if (entry.totalBytes > 0) {
      quotaParts.add(Icon(Icons.data_usage, size: 12, color: muted));
      quotaParts.add(Text(
        getLocalText.s("%1\$s / %2\$s used",
            formatBytes(entry.uploadBytes + entry.downloadBytes),
            formatBytes(entry.totalBytes)),
        key: const ValueKey('entry-traffic-quota'),
        style: textStyle,
      ));
    }
    if (entry.expireTimestamp > 0) {
      quotaParts.add(Icon(Icons.event_outlined, size: 12, color: muted));
      quotaParts.add(Text(formatExpire(entry.expireTimestamp),
          key: const ValueKey('entry-expire'), style: textStyle));
    }
  }

  final warningRows = <Widget>[];
  if (isUser && userWarnings.isNotEmpty) {
    if (nodeHasActionableWarnings(userWarnings)) {
      warningRows.add(NodeWarningRow(userWarnings));
    } else {
      // §479 — только info: значок в строке протокола, третьей строки нет.
      if (statusText.isNotEmpty) {
        parts.insert(
            0, Padding(padding: const EdgeInsets.only(right: 2), child: NodeInfoBadge(userWarnings)));
      }
    }
  }

  // Задача 821 — подписка не загрузилась, а адрес похож на HTTP(S)-прокси.
  if (onAddAsProxy != null && entry.lastUpdateStatus == UpdateStatus.failed) {
    final link = entry.proxyLink;
    if (link != null) {
      warningRows.add(ProxyHintRow(link: link, onTap: onAddAsProxy));
    }
  }

  if (parts.isEmpty && quotaParts.isEmpty && warningRows.isEmpty) return null;
  return Padding(
    padding: const EdgeInsets.only(top: 2),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (parts.isNotEmpty)
          Wrap(
            spacing: 4,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: parts,
          ),
        if (quotaParts.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(top: parts.isNotEmpty ? 2 : 0),
            child: Wrap(
              spacing: 4,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: quotaParts,
            ),
          ),
        ...warningRows,
      ],
    ),
  );
}

String _compactHours(int hours) {
  if (hours <= 0) return '';
  if (hours < 24) return '${hours}h';
  final d = hours ~/ 24;
  final rem = hours % 24;
  if (rem == 0) return '${d}d';
  return '${d}d${rem}h';
}
