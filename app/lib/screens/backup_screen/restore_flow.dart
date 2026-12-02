import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/backup_service.dart';
import '../../services/l10n/locale_controller.dart';
import '../../services/workspaces/workspace_controller.dart';
import '../../vpn/box_vpn_client.dart';
import 'import_preview_dialog.dart';
import 'restore_summary.dart';

/// Восстановление разобранного бэкапа: предпросмотр → применение → пост-шаги
/// → итог с «Restart now».
///
/// Один путь для файла бэкапа (экран Backup) и для настроек, принятых с
/// телефона (§622, фича 031 P4), с экрана Backup и с пустой главной (781).
///
/// [fetchingSubscriptions] — строка итога говорит, что подписки
/// перекачиваются (их запускает новый `HomeScreen`, 781). Исключения
/// применения уходят вызывающему.
Future<void> restoreFromContents(
  BuildContext context,
  BackupContents contents, {
  bool fetchingSubscriptions = true,
}) async {
  final result = await showImportPreview(context, contents);
  if (result == null) return; // cancelled
  // §748 — remount закрывает экраны поверх главного и пересоздаёт главный,
  // и [context] уходит: итог показывает корневой messenger, взятый заранее.
  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);

  // §748/781 — restore пишет хранилище мимо контроллеров главного экрана.
  // Общий вход делает их `stale` до записи, поднимает `configDirty` и
  // пересоздаёт сцену: импортированное видно сразу, конфиг пересобирается,
  // старый контроллер не затрёт импорт. Remount перечитывает и язык (§279),
  // и автоматизацию (§605).
  final apply = await WorkspaceController.I.runExternalWrite(
    () => const BackupService().applyImport(
      contents,
      merge: result.merge,
      include: result.include,
    ),
  );
  // §607 — общий с главным экраном локализованный итог.
  final summary = restoreSummaryText(
    apply,
    fetchingSubscriptions: fetchingSubscriptions,
  );
  final appliedAnything = restoreAppliedAnything(apply);
  // §748 — контроллеры главного экрана уже перечитаны (remount выше).
  // «Restart now» остаётся: перезапуск процесса перечитывает
  // ещё и нативную сторону.
  messenger.showSnackBar(
    SnackBar(
      content: Text(summary),
      duration: const Duration(seconds: 6),
      action: !appliedAnything
          ? null
          : SnackBarAction(
              label: getLocalText.s("Restart now"),
              onPressed: () => unawaited(BoxVpnClient().quitApp()),
            ),
    ),
  );
}
