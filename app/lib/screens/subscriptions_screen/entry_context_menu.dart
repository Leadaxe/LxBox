import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../controllers/subscription_controller.dart';
import '../../models/server_list.dart';
import '../../models/ui_msg.dart';
import '../../services/copy_names.dart';
import '../../services/subscription/auto_updater.dart';
import '../../services/subscription/input_helpers.dart';
import 'folder_picker.dart';
import 'update_result_snack.dart';
import '../../services/l10n/locale_controller.dart';
import '../../services/file_import.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/dpad_radio_group.dart';
import '../target_delete_confirm.dart';

/// Long-press bottom-sheet для записи подписки/сервера. Поведение 1:1 с
/// прежним `_showContextMenu` — копировать URL, share, update,
/// reset fail-count, delete-with-confirm. §234 — у папки своё меню
/// (rename/delete), у одиночного сервера + «Move to folder…».
void showEntryContextMenu(
  BuildContext context,
  int index,
  SubscriptionEntry entry, {
  required SubscriptionController subController,
  required AutoUpdater autoUpdater,
  Future<void> Function(String entryId)? onCopyAdded,
}) {
  if (entry.list is FolderServers) {
    _showFolderContextMenu(context, index, entry, subController,
        onCopyAdded: onCopyAdded);
    return;
  }
  final isServer = entry.list is UserServer;
  showAppBottomSheet(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.copy),
            title: Text(getLocalText.s("Copy URL")),
            onTap: () {
              final url = entry.url.isNotEmpty
                  ? entry.url
                  : entry.connections.isNotEmpty
                      ? entry.connections.first
                      : '';
              if (url.isNotEmpty) {
                Clipboard.setData(ClipboardData(text: url));
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(getLocalText.s("URL copied"))),
                );
              }
              Navigator.pop(ctx);
            },
          ),
          // §347 — сразу системный share-sheet с полным URL, без
          // промежуточного диалога masked/full. Для file-подписки (§129)
          // пункт скрыт: `file:<uuid>` — локальный ключ кэша, шарить нечего.
          if (entry.url.isNotEmpty && !isFileSubscription(entry.url))
            ListTile(
              leading: const Icon(Icons.ios_share),
              title: Text(getLocalText.s("Share URL…")),
              onTap: () async {
                Navigator.pop(ctx);
                await SharePlus.instance.share(ShareParams(
                    text: entry.url, subject: 'LxBox subscription'));
              },
            ),
          // §686 — «Update» и «Edit source…» — действия над источником
          // подписки; у одиночного сервера сети нет, правят в карточке (тап).
          if (!isServer)
          ListTile(
            leading: const Icon(Icons.refresh),
            title: Text(getLocalText.s("Update")),
            onTap: () {
              Navigator.pop(ctx);
              unawaited(() async {
                final outcome = await subController.updateAt(index);
                if (context.mounted) {
                  _showUpdateResult(context, entry, outcome, subController);
                }
              }());
            },
          ),
          // §129 — сменить источник подписки (online URL ↔ локальный файл).
          // Транзакционно: старый источник сбрасывается только после успеха
          // нового (см. updateSourceAt). Для file-подписки это ещё и «обновить»
          // (выбрать файл заново).
          if (!isServer)
          ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: Text(getLocalText.s("Edit source…")),
            onTap: () async {
              Navigator.pop(ctx);
              await showEditSourceDialog(context, index, entry, subController);
            },
          ),
          // Reset fail-count (night T8-1). Если провайдер вернулся в строй
          // после фриза (5 фейлов подряд → заморожено до app-restart),
          // юзер может руками разморозить без перезапуска.
          if (entry.url.isNotEmpty)
            ListTile(
              leading: const Icon(Icons.restart_alt),
              title: Text(getLocalText.s("Reset fail count & retry")),
              onTap: () async {
                Navigator.pop(ctx);
                autoUpdater.resetFailCount(entry.url);
                final outcome = await subController.updateAt(index);
                if (!context.mounted) return;
                _showUpdateResult(context, entry, outcome, subController);
              },
            ),
          // §234 — одиночный сервер можно перенести в папку (личные
          // prefix/detour при этом заменяются папочными).
          if (entry.list is UserServer)
            ListTile(
              leading: const Icon(Icons.drive_file_move_outline),
              title: Text(getLocalText.s("Move to folder…")),
              onTap: () async {
                Navigator.pop(ctx);
                final folderIndex =
                    await showFolderPicker(context, subController);
                if (folderIndex == null || !context.mounted) return;
                // Индекс сервера по ссылке — создание новой папки в пикере
                // добавляет entry, а reorder мог сместить исходный index.
                final serverIndex = subController.entries.indexOf(entry);
                if (serverIndex < 0) return;
                final err = await subController.moveServerToFolder(
                    serverIndex, folderIndex);
                if (err != null && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(err.render())));
                }
              },
            ),
          // Копия на месте, выключенная, «X #2» (решение владельца 21.12.2026).
          if (entry.list is UserServer)
            ListTile(
              leading: const Icon(Icons.copy_all_outlined),
              title: Text(getLocalText.s("Duplicate")),
              onTap: () async {
                Navigator.pop(ctx);
                final i = subController.entries.indexOf(entry);
                if (i < 0) return;
                final name = await subController.duplicateServerAt(i);
                if (name == null || !context.mounted) return;
                // Новое в списке подсвечивается и прокручивается в вид, как
                // запись из поля ввода; уведомление — после прокрутки.
                final src = subController.entries.indexOf(entry);
                final copy = src < 0
                    ? null
                    : subController.entries.elementAtOrNull(src + 1);
                if (copy != null) await onCopyAdded?.call(copy.id);
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text(getLocalText.s(
                        "Copy added below, turned off. Turn it on when it's ready."))));
              },
            ),
          ListTile(
            leading: Icon(Icons.delete_outline, color: Theme.of(context).colorScheme.error),
            title: Text(getLocalText.s("Delete"), style: TextStyle(color: Theme.of(context).colorScheme.error)),
            onTap: () async {
              Navigator.pop(ctx);
              // Задача 790 — на одиночный сервер указывают правила или DNS:
              // выбор цели замены, как у Направления и группы.
              final target =
                  await confirmSourceDelete(context, subController, entry);
              if (target != null) {
                final i = subController.entries.indexOf(entry);
                if (i >= 0) await subController.removeAt(i, to: target);
              }
            },
          ),
        ],
      ),
    ),
  );
}

/// §234 — long-press меню папки: rename / delete (с выбором судьбы серверов).
void _showFolderContextMenu(
  BuildContext context,
  int index,
  SubscriptionEntry entry,
  SubscriptionController subController, {
  Future<void> Function(String entryId)? onCopyAdded,
}) {
  final folder = entry.list as FolderServers;
  showAppBottomSheet<void>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: Text(getLocalText.s("Rename…")),
            onTap: () async {
              Navigator.pop(ctx);
              if (!context.mounted) return;
              final name = await showFolderNameDialog(context,
                  initial: entry.name, title: getLocalText.s("Rename folder"));
              if (name == null) return;
              await subController.renameAt(index, name);
            },
          ),
          // 806 — копия папки с серверами, выключенная, сразу под оригиналом.
          ListTile(
            leading: const Icon(Icons.copy_all_outlined),
            title: Text(getLocalText.s("Duplicate…")),
            onTap: () async {
              Navigator.pop(ctx);
              if (!context.mounted) return;
              // Имя и префикс копии сами: «X» → «X #2», «X #4» → «X #5» (решение
              // владельца 21.12.2026).
              final r = await showDuplicateFolderDialog(context,
                  initialName: nextCopyLabel(
                      entry.name.trim(),
                      subController.entries
                          .map((e) => e.name.trim())
                          .toSet()
                          .contains),
                  initialPrefix: nextFolderCopyPrefix(
                      folder.tagPrefix,
                      subController.entries.map((e) => e.list.tagPrefix)));
              if (r == null) return;
              final at = await subController.duplicateFolderAt(index, r.name,
                  tagPrefix: r.prefix);
              if (at == null || !context.mounted) return;
              final copy = subController.entries.elementAtOrNull(at);
              if (copy != null) await onCopyAdded?.call(copy.id);
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  content: Text(getLocalText.s(
                      "Copy added below, turned off. Turn it on when it's ready."))));
            },
          ),
          ListTile(
            leading: Icon(Icons.delete_outline,
                color: Theme.of(context).colorScheme.error),
            title: Text(getLocalText.s("Delete…"),
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
            onTap: () async {
              Navigator.pop(ctx);
              final choice = await showDeleteFolderDialog(
                  context, folder, entry.displayName);
              if (choice == null) return;
              if (choice == 'clear') {
                // Задача 799 — серверы удаляются, папка остаётся.
                if (!context.mounted) return;
                await confirmAndClearFolder(context, subController, index);
                return;
              }
              if (!context.mounted) return;
              final target = await confirmFolderTargets(
                  context, subController, entry,
                  keepServers: choice == 'keep');
              if (target == null) return;
              final at = subController.entries.indexOf(entry);
              if (at < 0) return;
              await subController.deleteFolderAt(at,
                  keepServers: choice == 'keep', to: target);
            },
          ),
        ],
      ),
    ),
  );
}

/// §129 — диалог смены источника подписки: online URL ↔ локальный файл.
/// Переключатель режима; online → текст-поле URL, file → picker. Save зовёт
/// `updateSourceAt` (транзакционно: старый источник живёт, пока новый не удался).
Future<void> showEditSourceDialog(
  BuildContext context,
  int index,
  SubscriptionEntry entry,
  SubscriptionController subController,
) async {
  final wasFile = isFileSubscription(entry.url);
  var fileMode = wasFile;
  final urlCtl = TextEditingController(text: wasFile ? '' : entry.url);
  String? pickedBody; // тело выбранного файла (file-режим)
  String pickedName = wasFile ? entry.displayName : '';
  var busy = false;

  await showDialog<void>(
    context: context,
    builder: (dCtx) => StatefulBuilder(
      builder: (dCtx, setLocal) => AlertDialog(
        title: Text(getLocalText.s("Edit source")),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DpadRadioGroup<bool>(
              groupValue: fileMode,
              onChanged: (v) => setLocal(() => fileMode = v ?? false),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  RadioListTile<bool>(
                    value: false,
                    title: Text(getLocalText.s("Online URL")),
                    contentPadding: EdgeInsets.zero,
                  ),
                  RadioListTile<bool>(
                    value: true,
                    title: Text(getLocalText.s("Local file")),
                    contentPadding: EdgeInsets.zero,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            if (!fileMode)
              TextField(
                controller: urlCtl,
                decoration: InputDecoration(
                  labelText: getLocalText.s("Subscription URL"),
                  // l10n-exempt: URL scheme hint, locale-invariant
                  hintText: 'https://…',
                ),
                keyboardType: TextInputType.url,
                autocorrect: false,
              )
            else
              Row(
                children: [
                  Expanded(
                    child: Text(
                      pickedBody == null
                          ? (pickedName.isEmpty
                              ? getLocalText.s("No file chosen")
                              : pickedName)
                          : pickedName,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  TextButton(
                    onPressed: () async {
                      // §372 — нет пикера (Android TV): подсказываем перейти
                      // в режим «Online URL», он тут же в диалоге.
                      final outcome = await pickFileSafely();
                      if (outcome is! PickedFiles) {
                        final problem = pickProblemText(outcome);
                        if (problem != null && dCtx.mounted) {
                          ScaffoldMessenger.of(dCtx)
                              .showSnackBar(SnackBar(content: Text(problem)));
                        }
                        return;
                      }
                      final zip = zipArchiveRefusalText(outcome.files);
                      if (zip != null) {
                        if (dCtx.mounted) {
                          ScaffoldMessenger.of(dCtx)
                              .showSnackBar(SnackBar(content: Text(zip)));
                        }
                        return;
                      }
                      final f = outcome.single;
                      setLocal(() {
                        pickedBody = f.text;
                        pickedName = f.name;
                      });
                    },
                    child: Text(getLocalText.s("Choose…")),
                  ),
                ],
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: busy ? null : () => Navigator.pop(dCtx),
            child: Text(getLocalText.s("Cancel")),
          ),
          FilledButton(
            onPressed: busy
                ? null
                : () async {
                    setLocal(() => busy = true);
                    UiMsg? err;
                    if (fileMode) {
                      if (pickedBody == null) {
                        // file-режим без нового файла: если и было file — просто
                        // переоткрыть текущий кэш нельзя, требуем выбор.
                        setLocal(() => busy = false);
                        ScaffoldMessenger.of(dCtx).showSnackBar(
                          SnackBar(content: Text(getLocalText.s("Choose a file first"))),
                        );
                        return;
                      }
                      // file: контроллер сам сгенерит свежий file:<uuid>.
                      err = await subController.updateSourceAt(
                        index,
                        fileBody: pickedBody,
                      );
                    } else {
                      final url = urlCtl.text.trim();
                      if (!isSubscriptionUrl(url)) {
                        setLocal(() => busy = false);
                        ScaffoldMessenger.of(dCtx).showSnackBar(
                          SnackBar(content: Text(getLocalText.s("Enter a valid http(s):// URL"))),
                        );
                        return;
                      }
                      err = await subController.updateSourceAt(index,
                          httpUrl: url);
                    }
                    if (!dCtx.mounted) return;
                    if (err == null) {
                      Navigator.pop(dCtx);
                    } else {
                      setLocal(() => busy = false);
                      ScaffoldMessenger.of(dCtx).showSnackBar(
                          SnackBar(content: Text(err.render())));
                    }
                  },
            child: busy
                ? const SizedBox(
                    width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : Text(getLocalText.s("Save")),
          ),
        ],
      ),
    ),
  );
  urlCtl.dispose();
}

/// 801 — итог ручного Update из меню. §734 — файловой подписке без файла
/// обновить нечем: вместо итога говорим, что делать.
void _showUpdateResult(BuildContext context, SubscriptionEntry entry,
    SubscriptionUpdateOutcome outcome, SubscriptionController subController) {
  if (entry.fileNeedsRepick) {
    showFileRepickSnack(context);
    return;
  }
  showSubscriptionUpdateSnack(context,
      single: true,
      changed: outcome == SubscriptionUpdateOutcome.changed ? 1 : 0,
      failed: outcome == SubscriptionUpdateOutcome.failed ? 1 : 0,
      servers: entry.nodeCount);
}

/// §734 (issue #219) — снекбар после Update файловой подписки, чьего файла на
/// устройстве нет: бэкап хранит настройки, а не содержимое, и Android не даёт
/// перечитать файл — выбрать его заново через Edit source.
void showFileRepickSnack(BuildContext context) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(getLocalText.s(
        "The file of this subscription is not on this device. Choose it again in Edit source")),
  ));
}
