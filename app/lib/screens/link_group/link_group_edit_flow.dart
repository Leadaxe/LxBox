// Фича 033 (задача 782 W3) — поток «открыть экран группы и записать
// результат», по образцу цепочки (`chain_edit_flow.dart`): экранная часть
// (SnackBar'ы, перечитать список, пересборка) — у вызывающего.

import 'package:flutter/material.dart';

import '../../controllers/home_controller.dart';
import '../../controllers/subscription_controller.dart';
import '../../models/codec/link_group_record.dart';
import '../../models/link_group.dart';
import '../../models/server_list.dart';
import '../../services/builder/node_link_pool.dart';
import '../../services/outside_edits.dart';
import '../../services/settings_storage.dart';
import '../../services/tag_resolver.dart';
import '../chain_edit/chain_edit_flow.dart' show refreshChainEditorSnapshot;
import '../lazy_persist_mixin.dart' show tellRecordGone;
import '../link_group_edit_screen.dart';
import '../../services/l10n/locale_controller.dart';
import '../../widgets/app_bottom_sheet.dart';

/// Итог правки группы, уже записанный в хранение.
class LinkGroupEditOutcome {
  const LinkGroupEditOutcome({required this.deleted, this.healed});

  final bool deleted;

  /// Что удаление вылечило в хранении (только при [deleted]).
  final LinkGroupDeleteResult? healed;
}

/// Корневые теги, с которыми группа [selfTag] не вправе совпасть: цепочки,
/// другие группы, Направления, узлы одиночных серверов.
Future<List<String>> linkGroupTakenTags(
  SubscriptionController subController, {
  String selfTag = '',
}) async {
  final directions = await SettingsStorage.getDirections();
  final chains = await SettingsStorage.getChains();
  final groups = await SettingsStorage.getLinkGroups();
  return [
    for (final c in chains) c.tag,
    for (final g in groups)
      if (g.tag != selfTag) g.tag,
    for (final d in directions) d.tag,
    for (final e in subController.entries)
      if (e.list case final UserServer l)
        for (final n in l.nodes)
          if (n.tag.isNotEmpty) TagResolver.displayTag(l.tagPrefix, n.tag),
  ];
}

/// Открыть экран группы [group] и записать результат. null — ушли без
/// изменений.
Future<LinkGroupEditOutcome?> editLinkGroupAndPersist(
  BuildContext context,
  LinkGroup group, {
  required SubscriptionController subController,
  required HomeController homeController,
}) async {
  // ⚠ строк судят по последней сборке — она не старше источников (§731).
  await refreshChainEditorSnapshot(subController, homeController);
  if (!context.mounted) return null;
  final directions = await SettingsStorage.getDirections();
  final chains = await SettingsStorage.getChains();
  final groups = await SettingsStorage.getLinkGroups();
  // Реестр ссылок переписывает члены в хранении (переименование, перенос,
  // удаление узла), а буфер вызывающего об этом не знает: экран открывается
  // свежей записью, иначе Save вернул бы старые члены.
  final fresh = groups.where((g) => g.tag == group.tag).firstOrNull;
  if (fresh == null) {
    if (context.mounted) tellRecordGone(context, group.tag);
    return null;
  }
  group = fresh;
  final taken = await linkGroupTakenTags(subController, selfTag: group.tag);
  if (!context.mounted) return null;
  final lists = [for (final e in subController.entries) e.list];
  final result = await Navigator.push<LinkGroupEditResult>(
    context,
    MaterialPageRoute(
      builder: (_) => LinkGroupEditScreen(
        initial: group,
        entries: subController.entries,
        directions: directions,
        chains: chains,
        groups: groups,
        pool: computeNodeLinkPool(lists,
            directions: directions,
            linkGroupTags: [
              for (final g in groups)
                if (g.enabled) g.tag,
            ]),
        config: homeController.state.configModel,
        buildWarnings:
            subController.lastBuildWarningsByTag[group.tag] ?? const [],
        takenTags: taken,
        deleteImpact: () => SettingsStorage.linkGroupDeleteImpact(group.tag),
        hydrate: subController.ensureHydrated,
      ),
    ),
  );
  if (result == null) return null;
  if (result.wasDeleted) {
    return _deleteLinkGroupAndPersist(group.tag, result.deleteTarget,
        subController: subController);
  }
  final saved = result.saved;
  if (saved == null) return null;
  final edited = await _overCurrent(group, saved);
  if (edited == null) {
    if (context.mounted) tellRecordGone(context, group.tag);
    return null;
  }
  final written = await SettingsStorage.renameLinkGroup(group.tag, edited);
  // Переименование переписало detour в хранении — контроллер зеркалит, как
  // у цепочки (`syncDetourRefsRetargeted`).
  if (written.tag != group.tag) {
    subController.syncDetourRefsRetargeted({group.tag: written.tag});
  }
  return const LinkGroupEditOutcome(deleted: false);
}

/// Правка [edited], начатая с [opened], поверх записанной сейчас. `null` —
/// группы больше нет.
Future<LinkGroup?> _overCurrent(LinkGroup opened, LinkGroup edited) async {
  final now = (await SettingsStorage.getLinkGroups())
      .where((g) => g.tag == opened.tag)
      .firstOrNull;
  if (now == null) return null;
  final base = linkGroupToRecord(opened), theirs = linkGroupToRecord(now);
  if (sameStored(base, theirs)) return edited;
  final merged = mergeOutside(base, linkGroupToRecord(edited), theirs);
  return linkGroupFromRecord((merged! as Map).cast<String, dynamic>()).value ??
      edited;
}

/// Удаление группы после подтверждения — одно на экран группы и долгое
/// нажатие в Servers.
Future<LinkGroupEditOutcome> _deleteLinkGroupAndPersist(
  String tag,
  String target, {
  required SubscriptionController subController,
}) async {
  final healed = await SettingsStorage.removeLinkGroup(tag, to: target);
  // Зеркало контроллера: иначе следующий `_persist` вернул бы detour.
  if (healed.detours > 0) {
    subController.syncDetourDirectionRefsCleared(tag);
  }
  return LinkGroupEditOutcome(deleted: true, healed: healed);
}

/// Долгое нажатие на строку группы в Servers: меню с Delete, как у соседних
/// записей списка. Подтверждение и удаление — те же, что у меню экрана
/// группы. null — меню закрыто или удаление отменено.
Future<LinkGroupEditOutcome?> showLinkGroupContextMenu(
  BuildContext context,
  LinkGroup group, {
  required SubscriptionController subController,
  required HomeController homeController,
}) async {
  final delete = await showAppBottomSheet<bool>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: Icon(Icons.delete_outline,
                color: Theme.of(ctx).colorScheme.error),
            title: Text(getLocalText.s("Delete"),
                style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
            onTap: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    ),
  );
  if (delete != true || !context.mounted) return null;
  // Подтверждение называет Направления по последней сборке — она не старше
  // источников (§731), как при открытии экрана группы.
  await refreshChainEditorSnapshot(subController, homeController);
  if (!context.mounted) return null;
  final directions = await SettingsStorage.getDirections();
  final chains = await SettingsStorage.getChains();
  final groups = await SettingsStorage.getLinkGroups();
  if (!context.mounted) return null;
  final result = await confirmLinkGroupDelete(
    context,
    tag: group.tag,
    directions: directions,
    chains: chains,
    groups: groups,
    config: homeController.state.configModel,
    deleteImpact: () => SettingsStorage.linkGroupDeleteImpact(group.tag),
  );
  if (result == null) return null;
  return _deleteLinkGroupAndPersist(group.tag, result.deleteTarget,
      subController: subController);
}
