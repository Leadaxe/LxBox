import 'dart:async';

import 'package:flutter/material.dart';

import '../services/l10n/locale_controller.dart';
import '../services/warp/masque_http.dart';
import '../services/warp/warp_server.dart';
import 'dpad_radio_group.dart';

/// Строка HTTP version сервера WARP по MASQUE и подсказка, когда выбран
/// HTTP/2, а адрес или порт отвечает только по HTTP/3.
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

  static String label(MasqueHttp h) => switch (h) {
        MasqueHttp.auto => getLocalText.s("Auto"),
        MasqueHttp.h3 => 'HTTP/3', // l10n-exempt: protocol name
        MasqueHttp.h2 => 'HTTP/2', // l10n-exempt: protocol name
      };

  static String note(MasqueHttp h) => switch (h) {
        MasqueHttp.auto =>
          getLocalText.s("HTTP/3 first, HTTP/2 if it does not connect."),
        MasqueHttp.h3 => getLocalText.s("Only HTTP/3, over UDP."),
        MasqueHttp.h2 => getLocalText
            .s("Only HTTP/2, over TCP. Try it if UDP is blocked."),
      };

  @override
  Widget build(BuildContext context) {
    final fix = http == MasqueHttp.h2 ? lists.http2Server(server) : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          key: const ValueKey('masque-http'),
          leading: const Icon(Icons.swap_vert, size: 20),
          title: Text(getLocalText.s("HTTP version")),
          subtitle: Text('${label(http)} — ${note(http)}'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => unawaited(_pick(context)),
        ),
        if (fix != null) _fixHint(context, fix),
      ],
    );
  }

  Widget _fixHint(BuildContext context, WarpServer fix) {
    final theme = Theme.of(context);
    final color = theme.brightness == Brightness.dark
        ? Colors.orange.shade300
        : Colors.orange.shade900;
    final samePort = fix.port == server.port;
    return Padding(
      key: const ValueKey('masque-http-fix'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.warning_amber, size: 16, color: color),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  fix.host == server.host
                      ? getLocalText.s(
                          "Port %s answers only over HTTP/3.", '${server.port}')
                      : getLocalText.s(
                          "%s answers only over HTTP/3.", server.host),
                  style: theme.textTheme.bodySmall?.copyWith(color: color),
                ),
              ),
            ],
          ),
          TextButton(
            key: const ValueKey('masque-http-use'),
            style: TextButton.styleFrom(padding: EdgeInsets.zero),
            onPressed: () => onServer(fix),
            child: Text(getLocalText.s("Use %s",
                samePort ? fix.host : hostPort(fix.host, fix.port))),
          ),
        ],
      ),
    );
  }

  Future<void> _pick(BuildContext context) async {
    final picked = await showDialog<MasqueHttp>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(getLocalText.s("HTTP version")),
        children: [
          DpadRadioGroup<MasqueHttp>(
            groupValue: http,
            onChanged: (v) => Navigator.pop(ctx, v),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final h in MasqueHttp.values)
                  _option(h, blocked: handshake && h == MasqueHttp.h2),
              ],
            ),
          ),
        ],
      ),
    );
    if (picked != null && picked != http) onChanged(picked);
  }

  Widget _option(MasqueHttp h, {required bool blocked}) =>
      RadioListTile<MasqueHttp>(
        key: ValueKey('masque-http-${h.name}'),
        value: h,
        enabled: !blocked,
        title: Text(label(h)),
        subtitle: Text(blocked
            ? getLocalText.s(
                "Not available with a handshake detour: it works only over HTTP/3.")
            : note(h)),
      );
}
