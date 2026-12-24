import 'package:flutter/material.dart';

import '../config/consts.dart' show kBlockOutboundTag, kDirectOutboundTag;
import '../models/direction.dart';
import '../models/link_group.dart';
import '../models/node_link.dart';
import '../models/server_list.dart';
import '../models/source_chain.dart';
import '../services/builder/handshake_detour.dart';
import '../services/builder/node_link_pool.dart' show computeNodeLinkPool;
import '../services/detour_loops.dart';
import '../services/l10n/locale_controller.dart';
import 'banner_palette.dart';


/// Почему помощника у этого узла нет. [folder] — detour узлу даёт папка.
String handshakeConflictText(HandshakeConflict c, {bool folder = false}) =>
    switch (c) {
      HandshakeConflict.detour when folder =>
        getLocalText.s("Not available: the folder has a detour"),
      HandshakeConflict.detour =>
        getLocalText.s("Not available with a detour server"),
      HandshakeConflict.http2 => getLocalText.s("Works only over HTTP/3"),
      HandshakeConflict.ipv6 =>
        getLocalText.s("Needs an IPv4 server address"),
      HandshakeConflict.profile || HandshakeConflict.protocol =>
        getLocalText.s("Works only with Cloudflare WARP"),
    };

/// Помощник [link] сборке не годится: он удалён, выключен, ведёт обратно к узлу
/// [holder], это цепочка или в его составе есть прямой либо блокирующий выход.
/// Узел тогда остаётся вне VPN.
bool handshakeHelperMissing(
  NodeLink link, {
  required List<NodeLink> holder,
  required List<ServerList> lists,
  List<Direction> directions = const [],
  List<LinkGroup> linkGroups = const [],
  List<SourceChain> chains = const [],
}) {
  if (link.isEmpty) return false;
  if (chains.any((c) => c.tag == link.tag && c.folderId == link.folderId)) {
    return true;
  }
  if (link.isRoot &&
      _hasServiceExit(link.tag, directions, linkGroups, <String>{})) {
    return true;
  }
  final pool = computeNodeLinkPool(
    lists,
    directions: [
      for (final d in directions)
        if (d.enabled || d.isRequired) d,
    ],
    linkGroupTags: [
      for (final g in linkGroups)
        if (g.enabled) g.tag,
    ],
  );
  if (!pool.resolve(link).ok) return true;
  return detourNodeLoopCheck(holder: holder, lists: lists)(link) ||
      detourGroupLoops(link.tag,
          holder: holder,
          lists: lists,
          directions: directions,
          linkGroups: linkGroups,
          chains: chains);
}

/// То же правило, что у сборки (`sanitizeOutboundGraph`), по настройкам: в
/// составе [tag] вглубь есть Direct или Block.
bool _hasServiceExit(String tag, List<Direction> directions,
    List<LinkGroup> linkGroups, Set<String> seen) {
  if (tag == kDirectOutboundTag || tag == kBlockOutboundTag) return true;
  if (!seen.add(tag)) return false;
  bool deeper(String t) => _hasServiceExit(t, directions, linkGroups, seen);
  for (final d in directions) {
    if (d.tag != tag) continue;
    return d.includeDirect || d.includeBlock || d.include.any(deeper);
  }
  for (final g in linkGroups) {
    if (g.tag != tag) continue;
    return g.members.any((m) => m.link.isRoot && deeper(m.link.tag));
  }
  return false;
}

/// Строка Handshake detour экрана узла WARP и пояснение под ней.
class HandshakeDetourSection extends StatelessWidget {
  const HandshakeDetourSection({
    super.key,
    required this.helper,
    required this.onPick,
    this.conflict,
    this.missing = false,
    this.betterHost = '',
    this.onFixAddress,
  });

  /// Подпись выбранного помощника; пусто — не выбран.
  final String helper;

  /// Причина несовместимости (переведённая): без выбора строка приглушена, с
  /// выбором — красным под ней, иначе ключ было бы не снять.
  final String? conflict;

  /// Помощник выбран, но недоступен.
  final bool missing;

  /// Адрес узла с помощником не работает: каким его заменить. Пусто —
  /// подсказки нет.
  final String betterHost;

  final VoidCallback onPick;

  /// «Fix» после подсказки; `null` — исправить нечем, надписи нет.
  final VoidCallback? onFixAddress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final chosen = helper.isNotEmpty;
    final blocked = !chosen && conflict != null;
    final muted = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final error = !chosen
        ? null
        : conflict ??
            (missing
                ? getLocalText.s(
                    "%s is not available, so this server is left out of the VPN. Pick another server or None.",
                    helper)
                : null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          key: const ValueKey('handshake-detour-tile'),
          enabled: !blocked,
          leading: const Icon(Icons.handshake_outlined, size: 20),
          title: Text(getLocalText.s("Handshake detour")),
          subtitle: Text(blocked
              ? conflict!
              : chosen
                  ? helper
                  : getLocalText.s("None")),
          trailing: const Icon(Icons.chevron_right),
          onTap: blocked ? null : onPick,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (error != null)
                _note(
                  key: const ValueKey('handshake-detour-error'),
                  color: theme.colorScheme.error,
                  text: TextSpan(text: error),
                  style: muted,
                )
              else
                Text(
                  chosen
                      ? getLocalText.s(
                          "WARP opens through %s, then traffic goes directly. Websites see that server's country.",
                          helper)
                      : getLocalText.s(
                          "Open WARP through another server to exit in its country. Traffic then goes directly."),
                  style: muted,
                ),
              if (chosen && betterHost.isNotEmpty) ...[
                const SizedBox(height: 12),
                _note(
                  key: const ValueKey('handshake-detour-address'),
                  color: hintTextColor(context),
                  style: muted,
                  text: TextSpan(children: [
                    TextSpan(
                        text: getLocalText.s(
                            "This server address does not work with a handshake detour. Use %s.",
                            betterHost)),
                    if (onFixAddress != null)
                      WidgetSpan(
                        alignment: PlaceholderAlignment.baseline,
                        baseline: TextBaseline.alphabetic,
                        child: GestureDetector(
                          key: const ValueKey('handshake-detour-fix'),
                          behavior: HitTestBehavior.opaque,
                          onTap: onFixAddress,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(6, 2, 6, 2),
                            child: Text(
                              getLocalText.s("Fix"),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.primary,
                                decoration: TextDecoration.underline,
                                decorationStyle: TextDecorationStyle.dashed,
                                decorationColor: theme.colorScheme.primary,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ]),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _note({
    required Key key,
    required Color color,
    required InlineSpan text,
    TextStyle? style,
  }) =>
      Row(
        key: key,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(Icons.error_outline, size: 14, color: color),
          ),
          const SizedBox(width: 4),
          Expanded(
              child: Text.rich(text, style: style?.copyWith(color: color))),
        ],
      );
}
