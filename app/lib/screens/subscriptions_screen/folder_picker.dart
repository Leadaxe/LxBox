import 'package:flutter/material.dart';

import '../../controllers/subscription_controller.dart';
import '../../models/server_list.dart';
import '../../services/l10n/count_label.dart';
import '../../services/l10n/locale_controller.dart';
import '../../services/settings_storage.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../../services/link_groups/link_group_refs.dart';
import '../../services/node_link_address.dart' show folderMemberAddress;
import '../../models/link_group.dart' show GroupMemberType;
import '../target_delete_confirm.dart';

/// §234 — bottom-sheet выбора папки (для «Move to folder…»). Показывает все
/// папки кроме [excludeId] + пункт «New folder…» (создаёт и сразу выбирает).
/// Возвращает индекс выбранной папки в `controller.entries` или null (отмена).
/// [title] == null → локализованный заголовок по умолчанию.
Future<int?> showFolderPicker(
  BuildContext context,
  SubscriptionController controller, {
  String? excludeId,
  String? title,
}) async {
  final folders = <(int, FolderServers)>[];
  for (var i = 0; i < controller.entries.length; i++) {
    final list = controller.entries[i].list;
    if (list is FolderServers && list.id != excludeId) {
      folders.add((i, list));
    }
  }

  final chosenId = await showAppBottomSheet<String>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(title ?? getLocalText.s("Move to folder"),
                style: Theme.of(ctx).textTheme.titleMedium),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final (_, f) in folders)
                  ListTile(
                    leading: const Icon(Icons.folder_outlined),
                    title: Text(f.name),
                    subtitle:
                        Text(countLabel(
                            f.members.length,
                            getLocalText.plural("%d servers", f.members.length),
                            getLocalText.s("1 server"))),
                    onTap: () => Navigator.pop(ctx, f.id),
                  ),
                ListTile(
                  leading: const Icon(Icons.create_new_folder_outlined),
                  title: Text(getLocalText.s("New folder…")),
                  onTap: () => Navigator.pop(ctx, ''),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
  if (chosenId == null) return null;

  if (chosenId.isEmpty) {
    // «New folder…» — спросить имя, создать, выбрать её.
    if (!context.mounted) return null;
    final name = await showFolderNameDialog(context);
    if (name == null || name.isEmpty) return null;
    await controller.addFolder(name);
    return controller.entries.length - 1;
  }

  for (var i = 0; i < controller.entries.length; i++) {
    if (controller.entries[i].id == chosenId) return i;
  }
  return null;
}

/// §234 — диалог имени папки (создание/переименование).
/// [title] == null → локализованный заголовок по умолчанию («New folder»).
Future<String?> showFolderNameDialog(BuildContext context,
    {String initial = '', String? title}) async {
  final ctl = TextEditingController(text: initial);
  final name = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title ?? getLocalText.s("New folder")),
      content: TextField(
        controller: ctl,
        autofocus: true,
        decoration: InputDecoration(
          labelText: getLocalText.s("Folder name"),
          border: const OutlineInputBorder(),
        ),
        onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(getLocalText.s("Cancel"))),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
          child: Text(getLocalText.s("Save")),
        ),
      ],
    ),
  );
  ctl.dispose();
  return (name == null || name.isEmpty) ? null : name;
}

/// Окно «Duplicate folder»: имя копии и префикс тегов её серверов. Префикс
/// подставлен сам («X» → «X #2», решение владельца 21.12.2026), его можно
/// поправить. `null` — отмена.
Future<({String name, String prefix})?> showDuplicateFolderDialog(
    BuildContext context,
    {required String initialName,
    required String initialPrefix}) async {
  final nameCtl = TextEditingController(text: initialName);
  final prefixCtl = TextEditingController(text: initialPrefix);
  ({String name, String prefix})? result() {
    final name = nameCtl.text.trim();
    return name.isEmpty ? null : (name: name, prefix: prefixCtl.text.trim());
  }

  final r = await showDialog<({String name, String prefix})>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(getLocalText.s("Duplicate folder")),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: nameCtl,
            autofocus: true,
            decoration: InputDecoration(
              labelText: getLocalText.s("Folder name"),
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: prefixCtl,
            decoration: InputDecoration(
              labelText: getLocalText.s("Tag prefix"),
              border: const OutlineInputBorder(),
            ),
            onSubmitted: (_) => Navigator.pop(ctx, result()),
          ),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(getLocalText.s("Cancel"))),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, result()),
          child: Text(getLocalText.s("Save")),
        ),
      ],
    ),
  );
  nameCtl.dispose();
  prefixCtl.dispose();
  return r;
}

/// §234 — подтверждение удаления папки: `'keep'` — вынести серверы одиночными,
/// `'clear'` — очистить папку (задача 799: дальше [confirmAndClearFolder] со
/// своим подтверждением — текст этого диалога про удаление папки), `'all'` — удалить вместе с серверами, null —
/// отмена. Авто-узлы роспуск не
/// переживают (см. `SubscriptionController.deleteFolderAt`): диалог их
/// называет, а папке из одних авто-узлов «Keep servers» не предлагает.
Future<String?> showDeleteFolderDialog(
    BuildContext context, FolderServers folder, String displayName) async {
  // Фича 033 — группы из ссылок, теряющие член «вся папка» или её узлы.
  final linkNote = await withLinkGroupLoss('', linkGroupHitsSource(folder));
  // Цепочки папки удаление переживают: уходят в корень (не вместе с папкой).
  final hasChains = (await SettingsStorage.getChains())
      .any((c) => c.folderId == folder.id);
  if (!context.mounted) return null;
  final members = folder.members;
  final groups = [
    for (final m in members)
      if (m.node case final n? when n.isGroup) n.label.isNotEmpty ? n.label : n.tag,
  ];
  final summary = members.isEmpty
      ? getLocalText.s("Remove \"%s\"?", displayName)
      : getLocalText.plural(
          "Folder \"%2\$s\" contains %1\$d servers.", members.length, displayName);
  final groupsNote = groups.isEmpty
      ? null
      : getLocalText.s("Auto nodes are deleted with the folder: %s", groups.join(', '));
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(getLocalText.s("Delete folder?")),
      content: Text([
        summary,
        ?groupsNote,
        if (hasChains) getLocalText.s("Hop chains in it move to the top level."),
        if (linkNote.trim().isNotEmpty) linkNote.trim(),
      ].join('\n\n')),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(getLocalText.s("Cancel"))),
        if (members.length > groups.length)
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'keep'),
            child: Text(getLocalText.s("Keep servers")),
          ),
        if (members.length > groups.length)
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'clear'),
            child: Text(getLocalText.s("Clear folder")),
          ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, 'all'),
          style: TextButton.styleFrom(
              foregroundColor: Theme.of(ctx).colorScheme.error),
          child: Text(members.isEmpty
              ? getLocalText.s("Delete")
              : getLocalText.s("Delete folder & servers")),
        ),
      ],
    ),
  );
}

/// Задача 799 — члены, которых удаляет очистка папки: все, кроме авто-узлов
/// (авто-узел — настройка папки, его пул — серверы, добавленные следом).
/// Удаление — `SubscriptionController.removeMembersAt` (как Delete
/// unreachable), ссылки гаснут по D-114.
Set<int> clearFolderMemberIndexes(FolderServers folder) => {
      for (var i = 0; i < folder.members.length; i++)
        if (folder.members[i].node?.isGroup != true) i,
    };

/// Задача 790 — папка удаляется с серверами, а на них ведут правила или DNS:
/// выбор цели замены. Ссылок нет — vpn-1 без второго окна; null — отмена.
Future<String?> confirmFolderTargets(BuildContext context,
    SubscriptionController controller, SubscriptionEntry entry,
    {bool keepServers = false}) async {
  final index = controller.entries.indexOf(entry);
  if (index < 0) return null;
  // Серверы остаются одиночными — уходит только группа папки (565F).
  final replaceTags = await controller.replaceTagsAt(index);
  final tags = keepServers
      ? replaceTags
      : await controller.serverTargetTagsAt(index);
  if (!context.mounted) return null;
  return confirmTargetDelete(
    context,
    title: getLocalText.s("Delete folder?"),
    lead: getLocalText.s("Remove \"%s\"?", entry.displayName),
    message: '',
    tags: tags,
    replaceTags: replaceTags,
    plain: () async => true,
  );
}

/// Вопрос очистки папки: сколько серверов уходит.
String clearFolderQuestion(FolderServers folder, String displayName) {
  final count = clearFolderMemberIndexes(folder).length;
  return countLabel(
      count,
      getLocalText.plural(
          "Delete all %1\$d servers from \"%2\$s\"? The folder, its settings and auto nodes stay.",
          count,
          displayName),
      getLocalText.s(
          "Delete 1 server from \"%s\"? The folder, its settings and auto nodes stay.",
          displayName));
}

/// Задача 799 — подтверждение очистки папки (пункт «Clear folder…» меню ⋮
/// экрана папки). Абзац о группах из ссылок — только по узлам, которые
/// уходят: член «вся папка» не теряется, папка остаётся. true — удалить.
Future<bool> showClearFolderDialog(
    BuildContext context, FolderServers folder, String displayName) async {
  final gone = clearFolderMemberIndexes(folder);
  final addresses = {
    for (final i in gone) ?folderMemberAddress(folder, i),
  };
  final message = await withLinkGroupLoss(
    clearFolderQuestion(folder, displayName),
    (m) => m.type == GroupMemberType.node && addresses.contains(m.link),
  );
  if (!context.mounted) return false;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(getLocalText.s("Clear folder?")),
      content: Text(message),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(getLocalText.s("Cancel"))),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: TextButton.styleFrom(
              foregroundColor: Theme.of(ctx).colorScheme.error),
          child: Text(getLocalText.s("Delete servers")),
        ),
      ],
    ),
  );
  return confirmed == true;
}

/// Задача 799 — подтвердить ([showClearFolderDialog]) и очистить папку
/// [index]: оба входа (меню ⋮ экрана папки и кнопка Clear folder диалога
/// удаления). true — серверы удалены.
Future<bool> confirmAndClearFolder(BuildContext context,
    SubscriptionController controller, int index) async {
  if (index < 0 || index >= controller.entries.length) return false;
  final entry = controller.entries[index];
  final folder = entry.list;
  if (folder is! FolderServers) return false;
  // Задача 790 — правила и DNS на этих серверах: выбор цели замены.
  final tags = await controller.serverTargetTagsAt(index,
      members: clearFolderMemberIndexes(folder));
  if (!context.mounted) return false;
  final target = await confirmTargetDelete(
    context,
    title: getLocalText.s("Clear folder?"),
    lead: clearFolderQuestion(folder, entry.displayName),
    message: '',
    tags: tags,
    plain: () => showClearFolderDialog(context, folder, entry.displayName),
  );
  if (target == null) return false;
  // Индекс мог съехать, пока диалог был открыт.
  final now = controller.entries.indexOf(entry);
  if (now < 0) return false;
  final current = controller.entries[now].list;
  if (current is! FolderServers) return false;
  await controller.removeMembersAt(now, clearFolderMemberIndexes(current),
      to: target);
  return true;
}
