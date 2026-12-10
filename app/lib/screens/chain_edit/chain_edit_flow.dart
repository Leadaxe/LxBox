import 'package:flutter/material.dart';

import '../../controllers/home_controller.dart';
import '../../controllers/subscription_controller.dart';
import '../../models/source_chain.dart';
import '../../services/builder/node_link_pool.dart';
import '../../services/settings_storage.dart';
import '../chain_edit_screen.dart';
import '../../services/builder/link_group_build.dart' show linkGroupsReferencing;
import '../../services/link_groups/link_group_refs.dart';
import '../../services/l10n/locale_controller.dart';
import '../../widgets/app_bottom_sheet.dart';

/// Итог правки цепочки, уже записанный в storage.
class ChainEditOutcome {
  const ChainEditOutcome({
    required this.deleted,
    this.positionsRemoved = 0,
    this.linkGroups = const [],
  });

  final bool deleted;

  /// Фича 033 — группы из ссылок, потерявшие член-цепочку при удалении.
  final List<String> linkGroups;

  /// §393 D2 — сколько позиций этой цепочки снято у остальных при удалении.
  final int positionsRemoved;
}

/// §558 — общий поток «открыть редактор цепочки и записать результат». Им
/// пользуются Servers (`_editChain`) и переход к владельцу тега
/// (`openTagOwner`, View-экран узла, detour-cycle sheet). Экранная часть
/// (SnackBar'ы, перечитать список, пересборка) — у вызывающего.
///
/// null — пользователь ушёл без изменений.
Future<ChainEditOutcome?> editChainAndPersist(
  BuildContext context,
  SourceChain chain, {
  required SubscriptionController subController,
  required HomeController homeController,
}) async {
  // §731 — редактор судит о позициях по ПОСЛЕДНЕМУ СОБРАННОМУ конфигу
  // (кандидаты пикера, «позиция потеряна»). Правки состава на Servers
  // (добавили, переименовали, удалили узел в папке) конфиг не пересобирают —
  // и редактор показывал новый узел потерянным, а удалённый предлагал в
  // пикере до перезахода на экран (4PDA #2002). Источники менялись после
  // сборки → собираем заново тем же путём, что и после правки цепочки.
  await refreshChainEditorSnapshot(subController, homeController);
  if (!context.mounted) return null;
  final directions = await SettingsStorage.getDirections();
  final chains = await SettingsStorage.getChains();
  final linkGroups = await SettingsStorage.getLinkGroups();
  if (!context.mounted) return null;
  final lists = [for (final e in subController.entries) e.list];
  final result = await openChainEditor(
    context,
    initial: chain,
    // Последний собранный конфиг — источник ОКОНЧАТЕЛЬНЫХ тегов позиций
    // (префикс подписки приклеен, дубли уникализированы аллокатором).
    config: homeController.state.configModel,
    directions: directions,
    chains: chains,
    // §439 — пул ссылок: финальный тег позиции ↔ ссылка на узел.
    pool: computeNodeLinkPool(lists,
        directions: directions,
        linkGroupTags: [
          for (final g in linkGroups)
            if (g.enabled) g.tag,
        ]),
    lists: lists,
    // Фича 033 — группы из ссылок: позиция цепочки (секция Auto groups).
    linkGroups: linkGroups,
  );
  if (result == null) return null;
  if (result.wasDeleted) {
    return deleteChainAndPersist(chain, to: result.deleteTarget);
  }
  if (result.saved == null) return null;
  // §609 — тег редактируется: переименование переписывает ссылки на старый
  // тег в storage, контроллер зеркалит detour-ссылки.
  final saved = await SettingsStorage.renameChain(chain.tag, result.saved!);
  if (saved.tag != chain.tag) {
    subController.syncDetourRefsRetargeted({chain.tag: saved.tag});
  }
  return const ChainEditOutcome(deleted: false);
}

/// §731 — снимок целей редактора цепочки не старше источников: настройки
/// менялись после последней сборки (`SettingsStorage.configDirty`) → конфиг
/// пересобирается ([regenerateSourcesConfig], применение к туннелю — общим
/// гейтом). Чистый флаг — сборки нет: открытие редактора остаётся дешёвым.
Future<void> refreshChainEditorSnapshot(
  SubscriptionController subController,
  HomeController homeController,
) async {
  if (!SettingsStorage.configDirty) return;
  await regenerateSourcesConfig(subController, homeController);
}

/// §558 — пересобрать конфиг после правки источника и сохранить.
/// null — конфиг не собран; иначе true, если ушёл in-place reload.
///
/// Директива оператора 24.08 («поменял цепочку — конфиг не перестроился
/// сам»): правка источников доезжает до сборки сама. Применять ли её к
/// живому туннелю, решает не этот путь, а общий гейт §338/§667
/// (`HomeController.applyIfAutoReload`): галка, туннель up, §324-вердикт,
/// cooldown. До §667 reload здесь шёл безусловно — галку игнорировал и
/// занимал cooldown у следующего применения (решение владельца 19.10.2026:
/// дефект). При выключенной галке и живом туннеле остаётся обычная плашка
/// «restart VPN», как у всех прочих правок.
Future<bool?> regenerateSourcesConfig(
  SubscriptionController subController,
  HomeController homeController,
) async {
  final config = await subController.generateConfig();
  if (config == null) return null;
  await homeController.saveParsedConfig(config);
  return homeController.applyIfAutoReload();
}

/// Удаление цепочки после подтверждения — одно на редактор и долгое нажатие
/// в Servers. [to] — цель замены для правил и DNS, указывавших на цепочку.
Future<ChainEditOutcome> deleteChainAndPersist(
  SourceChain chain, {
  required String to,
}) async {
  // §393 D2 — каскад через цепочки-позиции: удаление этой цепочки снимает
  // её ПОЗИЦИЮ у остальных, но их самих не трогает.
  final linkGroups = linkGroupsReferencing(
      await SettingsStorage.getLinkGroups(), linkGroupHitsRoot(chain.tag));
  final healed = await SettingsStorage.deleteChain(chain.tag, to: to);
  return ChainEditOutcome(
      deleted: true,
      positionsRemoved: healed.positions,
      linkGroups: linkGroups);
}

/// Долгое нажатие на строку цепочки в Servers: меню с Delete, как у соседних
/// записей списка. Подтверждение и удаление — те же, что у корзины экрана
/// цепочки. null — меню закрыто или удаление отменено.
Future<ChainEditOutcome?> showChainContextMenu(
  BuildContext context,
  SourceChain chain,
) async {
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
  final linkGroups = await SettingsStorage.getLinkGroups();
  if (!context.mounted) return null;
  final target = await confirmChainDelete(context, chain.tag, linkGroups);
  if (target == null) return null;
  return deleteChainAndPersist(chain, to: target);
}
