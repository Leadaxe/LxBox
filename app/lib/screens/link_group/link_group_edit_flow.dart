// Фича 033 (задача 782 W3) — поток «открыть экран группы и записать
// результат», по образцу цепочки (`chain_edit_flow.dart`): экранная часть
// (SnackBar'ы, перечитать список, пересборка) — у вызывающего.

import 'package:flutter/material.dart';

import '../../controllers/home_controller.dart';
import '../../controllers/subscription_controller.dart';
import '../../models/link_group.dart';
import '../../models/server_list.dart';
import '../../services/builder/node_link_pool.dart';
import '../../services/settings_storage.dart';
import '../../services/tag_resolver.dart';
import '../chain_edit/chain_edit_flow.dart' show refreshChainEditorSnapshot;
import '../link_group_edit_screen.dart';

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
  if (fresh == null) return null;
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
    final healed =
        await SettingsStorage.removeLinkGroup(group.tag, to: result.deleteTarget);
    // Зеркало контроллера: иначе следующий `_persist` вернул бы detour.
    if (healed.detours > 0) {
      subController.syncDetourDirectionRefsCleared(group.tag);
    }
    return LinkGroupEditOutcome(deleted: true, healed: healed);
  }
  final saved = result.saved;
  if (saved == null) return null;
  final written = await SettingsStorage.renameLinkGroup(group.tag, saved);
  // Переименование переписало detour в хранении — контроллер зеркалит, как
  // у цепочки (`syncDetourRefsRetargeted`).
  if (written.tag != group.tag) {
    subController.syncDetourRefsRetargeted({group.tag: written.tag});
  }
  return const LinkGroupEditOutcome(deleted: false);
}
