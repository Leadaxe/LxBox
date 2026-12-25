import '../../models/server_list.dart';
import '../../services/ai_chat/batch_runner.dart';
import '../../services/debug/debug_registry.dart';
import '../../services/l10n/count_label.dart';
import '../../services/l10n/locale_controller.dart';

/// Что пропадёт с удалением [call]: папка или подписка и сколько в ней
/// серверов. Считает приложение: помощник мог про серверы не сказать. `null` —
/// удаляется другое или серверов нет.
String? aiDeleteLoss(AiCall call) {
  if (call.method != 'DELETE') return null;
  final uri = Uri.tryParse(call.api);
  if (uri == null || uri.pathSegments.length != 2) return null;
  final [kind, id] = uri.pathSegments;
  if (kind != 'folders' && kind != 'subs') return null;
  final entry =
      DebugRegistry.I.sub?.entries.where((e) => e.id == id).firstOrNull;
  if (entry == null) return null;
  final name = entry.displayName;
  switch (entry.list) {
    case final FolderServers folder:
      // Авто-узел — настройка папки, не сервер.
      final n = folder.members.where((m) => m.node?.isGroup != true).length;
      if (n == 0) return null;
      final keep = kind == 'folders' &&
          const ['true', '1', 'yes']
              .contains(uri.queryParameters['keep_servers']?.toLowerCase());
      return keep
          ? countLabel(
              n,
              getLocalText.plural(
                  "Folder “%2\$s”. %1\$d servers from it become standalone.",
                  n,
                  name),
              getLocalText.s(
                  "Folder “%s”. 1 server from it becomes standalone.", name))
          : countLabel(
              n,
              getLocalText.plural(
                  "Folder “%2\$s” and %1\$d servers in it", n, name),
              getLocalText.s("Folder “%s” and 1 server in it", name));
    case SubscriptionServers():
      final n = entry.nodeCount;
      if (n == 0) return null;
      return countLabel(
          n,
          getLocalText.plural(
              "Subscription “%2\$s” and its %1\$d servers", n, name),
          getLocalText.s("Subscription “%s” and its 1 server", name));
    default:
      return null;
  }
}
