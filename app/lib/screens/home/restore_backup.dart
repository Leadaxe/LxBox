import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../services/app_log.dart';
import '../../services/backup_service.dart';
import '../../services/error_format.dart';
import '../../services/l10n/locale_controller.dart';
import '../../services/file_import.dart';
import '../../services/workspaces/workspace_controller.dart';
import '../backup_screen/restore_flow.dart';
import '../backup_screen/restore_summary.dart';
import '../transfer_receive_screen.dart';

/// Empty-state quick-restore flow.
///
/// Open SAF file picker → parse backup file → `applyImport(merge: false,
/// include: all)` → snackbar + restart hint. Без preview dialog'а (юзер в
/// empty state, явно хочет restore целиком — никаких категорий снимать не
/// надо). Polished restore через `Settings → Backup` остаётся для merge-flow
/// и selective import'а.
Future<void> restoreFromBackup(BuildContext context) async {
  try {
    // §372 — Android TV без DocumentsUI: подсказка вместо тихого выхода.
    final outcome = await pickFileSafely(
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    if (outcome is! PickedFiles) {
      final problem = pickProblemText(outcome);
      if (problem != null && context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(problem)));
      }
      return;
    }
    final file = outcome.single;
    String? raw;
    try {
      raw = const Utf8Decoder(allowMalformed: false).convert(file.bytes);
    } catch (e) {
      AppLog.I.warning('[restore] backup bytes not valid UTF-8: $e');
    }
    if (raw == null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(getLocalText.s("Could not read file."))),
        );
      }
      return;
    }

    const service = BackupService();
    final BackupContents contents;
    try {
      contents = await service.parseImport(raw);
    } on FormatException catch (e) {
      if (!context.mounted) return;
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(getLocalText.s("Invalid backup")),
          content: Text(e.message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(getLocalText.s("OK")),
            ),
          ],
        ),
      );
      return;
    }

    final include = contents.availableCategories();
    // 781 — главный экран пересоздаётся, и [context] уходит: итог показывает
    // корневой messenger, взятый до записи.
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    // 781 — общий вход внешней записи, как у экрана Backup: старые
    // контроллеры главной `stale` до записи, `configDirty` поднят до неё,
    // после — пересоздание сцены (язык §279, автоматизация §605, контроллеры
    // главной). Новый `HomeScreen` пересоберёт конфиг (и с ручными
    // серверами, и при пустом списке) и принудительно скачает подписки:
    // бэкап хранит только URL/name/meta, узлы — нет.
    final apply = await WorkspaceController.I.runExternalWrite(
      () => service.applyImport(contents, merge: false, include: include),
    );

    // §607 — тот же локализованный итог, что на экране Backup, с ошибками.
    final summary =
        restoreSummaryText(apply, fetchingSubscriptions: true);
    messenger.showSnackBar(
      SnackBar(
        content: Text(summary),
        duration: const Duration(seconds: 6),
      ),
    );
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(getLocalText.s(
                "Restore failed: %s", formatUserError(e).render()))),
      );
    }
  }
}

/// §622 — пустой главный экран на TV: приём настроек с телефона.
///
/// В отличие от [restoreFromBackup] предпросмотр показывается: содержимое
/// пришло по сети, и без подтверждения на TV ничего не применяется (фича 031
/// P4). Применение — общим путём restore (781): сцена пересоздаётся, подписки
/// скачивает новый `HomeScreen`.
Future<void> receiveFromPhone(BuildContext context) async {
  final contents = await openTransferReceiveScreen(context);
  if (contents == null || !context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  try {
    await restoreFromContents(context, contents);
  } catch (e) {
    messenger.showSnackBar(
      SnackBar(
          content: Text(getLocalText.s(
              "Restore failed: %s", formatUserError(e).render()))),
    );
  }
}
