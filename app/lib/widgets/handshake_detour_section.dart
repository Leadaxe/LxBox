import 'dart:async';

import 'package:flutter/material.dart';

import '../services/builder/handshake_detour.dart';
import '../services/l10n/locale_controller.dart';
import 'dpad_radio_group.dart';

/// Почему помощника у этого узла нет. [folder] — detour узлу даёт папка.
String handshakeConflictText(HandshakeConflict c, {bool folder = false}) =>
    switch (c) {
      HandshakeConflict.detour when folder =>
        getLocalText.s("Not available: the folder has a detour"),
      HandshakeConflict.detour =>
        getLocalText.s("Not available with a detour server"),
      HandshakeConflict.http2 => getLocalText.s(
          "Works only over HTTP/3. Choose Auto or HTTP/3 in HTTP version."),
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
    this.warmup = HandshakeWarmup.auto,
    this.onWarmup,
    this.mode = HandshakeMode.auto,
    this.modeSupported = true,
    this.onMode,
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
  final HandshakeWarmup warmup;

  /// `null` — строки нет: в такую запись ключ не пишется.
  final ValueChanged<HandshakeWarmup>? onWarmup;

  /// Путь через jump-сервер. Строка видна там же, где прогрев.
  final HandshakeMode mode;

  /// Ядро режим знает; иначе строка серая и называет нужную версию.
  final bool modeSupported;

  /// `null` — строки нет, как у [onWarmup].
  final ValueChanged<HandshakeMode>? onMode;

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
          ListTile(
            key: const ValueKey('handshake-warmup'),
            leading: const Icon(Icons.whatshot_outlined, size: 20),
            title: Text(getLocalText.s("Warm up the direct path")),
            subtitle: Text(
                '${warmupLabel(warmup)} — ${warmupNote(warmup)}'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => unawaited(_pick(
              context,
              title: getLocalText.s("Warm up the direct path"),
              keyPrefix: 'handshake-warmup',
              values: HandshakeWarmup.values,
              now: warmup,
              label: warmupLabel,
              note: warmupNote,
              onPicked: onWarmup!,
            )),
          ),
        if (chosen && onMode != null)
          ListTile(
            key: const ValueKey('handshake-mode'),
            enabled: modeSupported,
            leading: const Icon(Icons.alt_route, size: 20),
            title: Text(getLocalText.s("Mode")),
            subtitle: Text(modeSupported
                ? '${modeLabel(mode)} — ${modeNote(mode)}'
                : getLocalText.s(
                    "Needs VPN core %s or newer.", kHandshakeBlockMinCore)),
            trailing: const Icon(Icons.chevron_right),
            onTap: !modeSupported
                ? null
                : () => unawaited(_pick(
                      context,
                      title: getLocalText.s("Mode"),
                      keyPrefix: 'handshake-mode',
                      values: HandshakeMode.values,
                      now: mode,
                      label: modeLabel,
                      note: modeNote,
                      onPicked: onMode!,
                    )),
          ),
      ],
    );
  }

  static String warmupLabel(HandshakeWarmup w) => switch (w) {
        HandshakeWarmup.auto => getLocalText.s("Auto"),
        HandshakeWarmup.always => getLocalText.s("Always"),
        HandshakeWarmup.never => getLocalText.s("Never"),
      };

  static String warmupNote(HandshakeWarmup w) => switch (w) {
        HandshakeWarmup.auto =>
          getLocalText.s("Tries with and without the warm-up in turn."),
        HandshakeWarmup.always => getLocalText.s(
            "Warms up on every connect. Try it if the tunnel opens and then goes silent."),
        HandshakeWarmup.never =>
          getLocalText.s("Connects without the warm-up."),
      };

  static String modeLabel(HandshakeMode m) => switch (m) {
        HandshakeMode.auto => getLocalText.s("Auto"),
        HandshakeMode.h3 => getLocalText.s("UDP only"),
        HandshakeMode.h2 => getLocalText.s("Over HTTP/2"),
      };

  static String modeNote(HandshakeMode m) => switch (m) {
        HandshakeMode.auto => getLocalText.s(
            "First over UDP; if that does not work, through a temporary HTTP/2 tunnel."),
        HandshakeMode.h3 => getLocalText.s(
            "Without UDP through the jump server the node does not open."),
        HandshakeMode.h2 => getLocalText.s(
            "Through a temporary HTTP/2 tunnel at once. A jump server with TCP only is enough."),
      };

  /// Диалог того же вида, что у строк TLS этого экрана.
  Future<void> _pick<T extends Enum>(
    BuildContext context, {
    required String title,
    required String keyPrefix,
    required List<T> values,
    required T now,
    required String Function(T) label,
    required String Function(T) note,
    required ValueChanged<T> onPicked,
  }) async {
    final picked = await showDialog<T>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(title),
        children: [
          DpadRadioGroup<T>(
            groupValue: now,
            onChanged: (v) => Navigator.pop(ctx, v),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final v in values)
                  RadioListTile<T>(
                    key: ValueKey('$keyPrefix-${v.name}'),
                    value: v,
                    title: Text(label(v)),
                    subtitle: Text(note(v)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (picked != null && picked != now) onPicked(picked);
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
