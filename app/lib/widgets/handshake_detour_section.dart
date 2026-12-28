import 'package:flutter/material.dart';

import '../services/builder/handshake_detour.dart';
import '../services/l10n/locale_controller.dart';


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
      HandshakeConflict.ownIpv6 => getLocalText.s(
          "With an IPv6 server address, this server also needs its own IPv6 address"),
      HandshakeConflict.profile || HandshakeConflict.protocol =>
        getLocalText.s("Works only with Cloudflare WARP"),
    };

/// Строка Handshake detour экрана узла WARP и пояснение под ней.
class HandshakeDetourSection extends StatelessWidget {
  const HandshakeDetourSection({
    super.key,
    required this.helper,
    required this.onPick,
    this.conflict,
    this.missing = false,
    this.group = false,
    this.directNow = false,
    this.warmup = true,
    this.onWarmup,
  });

  /// Подпись выбранного помощника; пусто — не выбран.
  final String helper;

  /// Причина несовместимости (переведённая): без выбора строка приглушена, с
  /// выбором — красным под ней, иначе ключ было бы не снять.
  final String? conflict;

  /// Помощник выбран, но недоступен.
  final bool missing;

  /// Помощник — Направление или группа: сервер в нём выбирают.
  final bool group;

  /// В выбранном Направлении сейчас стоит Direct: со следующего открытия WARP
  /// выйдет в своей стране. Уже открытый туннель смены выбора не замечает.
  final bool directNow;

  final VoidCallback onPick;

  /// Прогрев прямой линии. Строка видна, только когда помощник выбран.
  final bool warmup;

  /// `null` — строки нет: в такую запись ключ не пишется.
  final ValueChanged<bool>? onWarmup;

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
                  !chosen
                      ? getLocalText.s(
                          "Open WARP through another server to exit in its country. Traffic then goes directly.")
                      : !group
                          ? getLocalText.s(
                              "WARP opens through %s, then traffic goes directly. Websites see that server's country.",
                              helper)
                          : [
                              directNow
                                  ? getLocalText.s(
                                      "Direct is selected: the next time WARP opens, it exits in your country.")
                                  : getLocalText.s(
                                      "WARP opens through the server chosen in %s, then traffic goes directly.",
                                      helper),
                              getLocalText.s(
                                  "A new choice takes effect the next time WARP opens, for example after a restart of the VPN."),
                            ].join(' '),
                  key: const ValueKey('handshake-detour-note'),
                  style: muted,
                ),
            ],
          ),
        ),
        if (chosen && onWarmup != null)
          SwitchListTile(
            key: const ValueKey('handshake-warmup'),
            secondary: const Icon(Icons.whatshot_outlined, size: 20),
            title: Text(getLocalText.s("Warm up the direct path")),
            subtitle: Text(getLocalText.s(
                "WARP first connects over the direct path. If that fails, it tries without the warm-up by itself. Turn off only if you do not need it at all.")),
            value: warmup,
            onChanged: onWarmup,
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
