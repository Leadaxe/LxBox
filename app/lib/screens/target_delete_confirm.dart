import 'package:flutter/material.dart';

import '../controllers/subscription_controller.dart';
import '../models/direction.dart' show deleteReplacementTags;
import '../models/link_group.dart' show GroupMemberType;
import '../services/builder/link_group_build.dart' show linkGroupsReferencing;
import '../services/l10n/locale_controller.dart';
import '../services/link_groups/link_group_refs.dart';
import '../services/settings_storage.dart';
import '../widgets/delete_retarget_dialog.dart';
import '../widgets/outbound_picker.dart' show OutboundOption;
import '../widgets/ui_helpers.dart' show showDeleteConfirmDialog;
import 'routing_screen/routing_screen_helpers.dart' show RoutingHelpers;
import 'subscriptions_screen/entry_delete_title.dart';

/// Задача 790 — подтверждение удаления цели Servers (одиночный сервер,
/// Tailscale-узел, цепочка), на которую могут ссылаться правила и DNS.
///
/// На цель [tags] указывают правила, `route_final` или DNS-серверы — то же
/// подтверждение с выбором одной цели замены, что у Направления и группы
/// (задача 783); иначе — простое подтверждение с [message] или своё [plain].
/// Возвращает цель замены (vpn-1, если выбора не было) или null на отмену.
Future<String?> confirmTargetDelete(
  BuildContext context, {
  required String title,
  required String lead,
  required String message,
  required Iterable<String> tags,
  List<String> lossGroups = const [],
  List<String> lossChains = const [],
  Future<bool> Function()? plain,
  String? confirmLabel,
  List<String> replaceTags = const [],
}) async {
  final list = tags.toList();
  // 790 — уходит группа источника: detour, цепочки и группы через неё теряют
  // ссылку, и это называется даже без правил (detour снимется молча).
  final loss = await _replaceLoss(replaceTags);
  if (!context.mounted) return null;
  final impact = list.isEmpty
      ? null
      : await SettingsStorage.outboundRefImpact(list);
  if (!context.mounted) return null;
  final hasLoss = loss.links.isNotEmpty || loss.groups.isNotEmpty;
  if (impact != null &&
      (hasLoss ||
          impact.rules.isNotEmpty ||
          impact.routeFinal ||
          impact.dnsServers.isNotEmpty)) {
    final directions = await SettingsStorage.getDirections();
    if (!context.mounted) return null;
    final allowed = deleteReplacementTags(directions, '').toSet();
    return showDeleteRetargetDialog(
      context,
      title: title,
      lead: lead,
      confirmLabel: confirmLabel,
      refs: DeleteRefs(
        rules: impact.rules,
        routeFinal: impact.routeFinal,
        dnsServers: impact.dnsServers,
        detoursAndChains: [...lossChains, ...loss.links],
        groups: {...lossGroups, ...loss.groups}.toList(),
      ),
      options: [
        for (final o in RoutingHelpers.outboundOptions(directions))
          if (allowed.contains(o.tag))
            OutboundOption(value: o.tag, label: o.label),
      ],
    );
  }
  if (plain != null) return await plain() ? 'vpn-1' : null;
  final confirmed = await showDeleteConfirmDialog(
    context,
    title: title,
    message: message,
  );
  return confirmed == true ? 'vpn-1' : null;
}

Future<({List<String> links, List<String> groups})> _replaceLoss(
    List<String> replaceTags) async {
  if (replaceTags.isEmpty) return (links: const <String>[], groups: const <String>[]);
  final tags = replaceTags.toSet();
  return (
    links: {
      for (final t in tags)
        ...(await SettingsStorage.linkGroupDeleteImpact(t)).detours,
      for (final c in await SettingsStorage.getChains())
        if (c.hops.any((h) => h.isRoot && tags.contains(h.tag))) c.tag,
    }.toList(),
    groups: linkGroupsReferencing(
      await SettingsStorage.getLinkGroups(),
      (m) =>
          m.type == GroupMemberType.node &&
          m.link.isRoot &&
          tags.contains(m.link.tag),
    ),
  );
}

/// 790 (27.12.2026) — замена источника [entry] группой выключается: если на
/// группу ведут правила, `route_final` или DNS, спросить цель замены. Ссылок
/// нет — без вопроса (vpn-1); null — отмена, замена остаётся.
Future<String?> confirmReplaceOff(
  BuildContext context,
  SubscriptionController controller,
  SubscriptionEntry entry,
) async {
  final tags = await controller.replaceTagsAt(controller.entries.indexOf(entry));
  if (!context.mounted) return null;
  return confirmTargetDelete(
    context,
    title: getLocalText.s("Turn off the group?"),
    lead: getLocalText.s(
        "\"%s\" will no longer be one group.", entry.displayName),
    message: '',
    tags: tags,
    replaceTags: tags,
    plain: () async => true,
    confirmLabel: getLocalText.s("Turn off"),
  );
}

/// Подтверждение удаления источника [entry] (меню записи и экран сервера).
/// У одиночного сервера, на чьи узлы указывают правила или DNS, — выбор цели
/// замены (задача 790); у остальных — прежнее подтверждение. Цель замены или
/// null на отмену.
Future<String?> confirmSourceDelete(
  BuildContext context,
  SubscriptionController controller,
  SubscriptionEntry entry,
) async {
  final lead = getLocalText.s("Remove \"%s\"?", entry.displayName);
  final hit = linkGroupHitsSource(entry.list);
  // Фича 033 — группы из ссылок, теряющие член.
  final message = await withLinkGroupLoss(lead, hit);
  final index = controller.entries.indexOf(entry);
  final tags = index < 0
      ? const <String>[]
      : await controller.serverTargetTagsAt(index);
  final replaceTags = index < 0
      ? const <String>[]
      : await controller.replaceTagsAt(index);
  var lossGroups = const <String>[];
  var lossChains = const <String>[];
  if (tags.isNotEmpty) {
    lossGroups = linkGroupsReferencing(
      await SettingsStorage.getLinkGroups(),
      hit,
    );
    // Цепочки, где сервер — позиция: позиция уйдёт, короткая цепочка
    // перестанет собираться (QA 790).
    final t = tags.toSet();
    lossChains = [
      for (final c in await SettingsStorage.getChains())
        if (c.hops.any((h) => h.isRoot && t.contains(h.tag))) c.tag,
    ];
  }
  if (!context.mounted) return null;
  return confirmTargetDelete(
    context,
    title: deleteEntryTitle(entry.list), // §603
    lead: lead,
    message: message,
    tags: tags,
    lossGroups: lossGroups,
    lossChains: lossChains,
    replaceTags: replaceTags,
  );
}
