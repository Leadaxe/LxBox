import 'package:flutter/material.dart';

import '../services/l10n/locale_controller.dart';
import '../services/warp/masque_http.dart';
import '../services/warp/warp_server.dart';

/// Совет, когда адрес не принимает выбранную версию HTTP или порта нет в списке
/// HTTP/2: сам адрес не меняется. Советовать нечего — пусто.
class WarpServerFixHint extends StatelessWidget {
  const WarpServerFixHint({
    super.key,
    required this.server,
    required this.lists,
    required this.onServer,
  });

  final WarpServer server;
  final WarpServerLists lists;
  final ValueChanged<WarpServer> onServer;

  @override
  Widget build(BuildContext context) {
    final fix = lists.serverFix(server);
    if (fix == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 4),
        Text(
          fix.host == server.host
              ? getLocalText.s(
                  "If it does not connect over HTTP/2, try another port.",
                )
              : lists.http == MasqueHttp.h2
              ? getLocalText.s("This address works only over HTTP/3.")
              : getLocalText.s("This address works only over HTTP/2."),
          key: const ValueKey('masque-http-fix'),
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        TextButton(
          key: const ValueKey('masque-http-use'),
          style: TextButton.styleFrom(padding: EdgeInsets.zero),
          onPressed: () => onServer(fix),
          child: Text(
            getLocalText.s(
              "Use %s",
              fix.port == server.port
                  ? fix.host
                  : hostPort(fix.host, fix.port),
            ),
          ),
        ),
      ],
    );
  }
}

/// Поле HTTP version сервера WARP по MASQUE и совет, когда адрес не
/// принимает выбранную версию или порта нет в списке HTTP/2.
class WarpHttpField extends StatelessWidget {
  const WarpHttpField({
    super.key,
    required this.http,
    required this.server,
    required this.lists,
    required this.handshake,
    required this.onChanged,
    required this.onServer,
  });

  final MasqueHttp http;
  final WarpServer server;
  final WarpServerLists lists;

  /// Выбран Handshake detour: он работает только по HTTP/3.
  final bool handshake;
  final ValueChanged<MasqueHttp> onChanged;
  final ValueChanged<WarpServer> onServer;

  /// Те же слова, что в Get WARP → Transport.
  static String label(MasqueHttp h) => switch (h) {
    MasqueHttp.auto => 'Auto (h3 → h2)', // l10n-exempt: protocol name
    MasqueHttp.h3 => 'HTTP/3 (QUIC)', // l10n-exempt: protocol name
    MasqueHttp.h2 => 'HTTP/2 (TCP)', // l10n-exempt: protocol name
  };

  static String note(MasqueHttp h) => switch (h) {
    MasqueHttp.auto => getLocalText.s(
      "HTTP/3 first, HTTP/2 if it does not connect.",
    ),
    MasqueHttp.h3 => getLocalText.s("Only HTTP/3, over UDP."),
    MasqueHttp.h2 => getLocalText.s(
      "Only HTTP/2, over TCP. Try it if UDP is blocked.",
    ),
  };

  @override
  Widget build(BuildContext context) {
    final small = Theme.of(context).textTheme.bodySmall?.copyWith(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InputDecorator(
          decoration: InputDecoration(
            labelText: getLocalText.s("HTTP version"),
            border: const OutlineInputBorder(),
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 12,
            ),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<MasqueHttp>(
              key: const ValueKey('masque-http'),
              value: http,
              isDense: true,
              isExpanded: true,
              // Пункт с причиной выше обычного.
              itemHeight: null,
              selectedItemBuilder: (_) => [
                for (final h in MasqueHttp.values)
                  Text(label(h), maxLines: 1, overflow: TextOverflow.ellipsis),
              ],
              items: [
                for (final h in MasqueHttp.values)
                  _item(context, h, blocked: handshake && h == MasqueHttp.h2),
              ],
              onChanged: (v) {
                if (v != null && v != http) onChanged(v);
              },
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(note(http), key: const ValueKey('masque-http-note'), style: small),
        WarpServerFixHint(server: server, lists: lists, onServer: onServer),
      ],
    );
  }

  DropdownMenuItem<MasqueHttp> _item(
    BuildContext context,
    MasqueHttp h, {
    required bool blocked,
  }) {
    final theme = Theme.of(context);
    return DropdownMenuItem(
      key: ValueKey('masque-http-${h.name}'),
      value: h,
      enabled: !blocked,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: !blocked
            ? Text(label(h))
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label(h), style: TextStyle(color: theme.disabledColor)),
                  Text(
                    getLocalText.s(
                      "Not available with a handshake detour: it works only over HTTP/3.",
                    ),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
