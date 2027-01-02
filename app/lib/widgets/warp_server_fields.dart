import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../services/l10n/locale_controller.dart';
import '../services/warp/masque_http.dart';
import '../services/warp/nat64_detour_hint.dart';
import '../services/warp/nat64_gateway.dart';
import '../services/warp/warp_server.dart';
import 'combo_field.dart';

/// Пометка «нужен IPv6» у шлюза NAT64.
class Ipv6Badge extends StatelessWidget {
  const Ipv6Badge({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: cs.tertiaryContainer,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text('IPv6', // l10n-exempt: protocol term
          style: TextStyle(fontSize: 11, color: cs.onTertiaryContainer)),
    );
  }
}

/// Шлюз строкой: флаг, город, пометка.
class Nat64GatewayLabel extends StatelessWidget {
  const Nat64GatewayLabel(this.gateway, {super.key, this.style});

  final Nat64Gateway gateway;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text('${gateway.flag} ${gateway.name}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
          ),
          const SizedBox(width: 6),
          const Ipv6Badge(),
        ],
      );
}

/// Адрес или блок строкой, у IPv6 — с пометкой.
class WarpServerLabel extends StatelessWidget {
  const WarpServerLabel(this.option, {super.key});

  final WarpServerOption option;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(child: Text(option.host)),
          if (option.ipv6) ...[const SizedBox(width: 6), const Ipv6Badge()],
        ],
      );
}

/// Server, Port и кубик сервера WARP. Любой выбор отдаёт адрес и порт вместе.
class WarpServerFields extends StatefulWidget {
  const WarpServerFields({
    super.key,
    required this.server,
    required this.lists,
    required this.onChanged,
    this.random,
  });

  final WarpServer server;
  final WarpServerLists lists;
  final Future<void> Function(WarpServer next) onChanged;
  final Random? random;

  @override
  State<WarpServerFields> createState() => _WarpServerFieldsState();
}

class _WarpServerFieldsState extends State<WarpServerFields> {
  String? _serverError, _portError;

  /// Уже этого IPv4 из 15 знаков обычным шрифтом в поле не помещается.
  static const _narrow = 290.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
      builder: (context, box) => _build(context, box.maxWidth < _narrow));

  Widget _build(BuildContext context, bool small) {
    final WarpServerFields(:server, :lists) = widget;
    final rng = widget.random ?? Random.secure();
    final gateway = lists.nat64.of(server.host);
    final dice = lists.random(server, rng) != null;
    final error = _serverError ?? _portError;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ComboField(
                key: const ValueKey('warp-server'),
                small: small,
                // Протокол у поля: на экране узла видно, чьи это адреса.
                label: '${getLocalText.s("Server")} · '
                    '${lists.masque ? 'MASQUE' : 'WireGuard'}',
                value: server.host,
                display: gateway == null ? null : Nat64GatewayLabel(gateway),
                items: _servers,
                error: (s) => isValidWarpHost(s)
                    ? null
                    : getLocalText.s("Not a valid address."),
                onError: (e) => setState(() => _serverError = e),
                onChanged: (s) => widget.onChanged((
                  host: lists.isBlock(s)
                      ? lists.randomIn(s, rng) ?? server.host
                      : s,
                  port: server.port,
                )),
              ),
            ),
            SizedBox(width: small ? 4 : 6),
            SizedBox(
              width: small ? 81 : 92,
              child: ComboField(
                key: const ValueKey('warp-port'),
                small: small,
                label: getLocalText.s("Port"),
                value: '${server.port}',
                digits: true,
                items: _ports,
                error: (s) => isValidPort(int.tryParse(s))
                    ? null
                    : getLocalText.s("Enter a port from 1 to 65535."),
                onError: (e) => setState(() => _portError = e),
                onChanged: (s) =>
                    widget.onChanged((host: server.host, port: int.parse(s))),
              ),
            ),
            IconButton(
              key: const ValueKey('warp-dice'),
              icon: const Icon(Icons.casino_outlined),
              style: IconButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: Size(small ? 32 : 36, 48),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              tooltip: lists.keepsHost(server.host)
                  ? getLocalText.s("Pick another random port")
                  : getLocalText.s("Pick another random IP:port"),
              onPressed: dice
                  ? () {
                      final next = lists.random(widget.server, rng);
                      if (next != null) unawaited(widget.onChanged(next));
                    }
                  : null,
            ),
          ],
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 0, 0),
            child: Text(error,
                key: const ValueKey('warp-server-error'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.error)),
          ),
      ],
    );
  }

  List<ComboItem> _servers() {
    final WarpServerFields(:server, :lists) = widget;
    final gateways = lists.gateways;
    return [
      ComboItem.header(Text(getLocalText.s("Direct"))),
      for (final o in lists.rows)
        ComboItem(
          o.host,
          title: WarpServerLabel(o),
          note: warpServerNote(o),
          selected: o.host ==
              (o.block ? lists.blockOf(server.host) : server.host),
        ),
      if (gateways.isNotEmpty)
        ComboItem.header(Text(getLocalText.s("Through a NAT64 gateway"))),
      for (final o in gateways)
        ComboItem(
          o.host,
          title: Nat64GatewayLabel(o.gateway!),
          note: o.shown,
          selected: lists.nat64.of(server.host)?.name == o.gateway!.name,
        ),
    ];
  }

  List<ComboItem> _ports() {
    final WarpServerFields(:server, :lists) = widget;
    final extra = lists.extraPortsFor(server.host);
    ComboItem row(int p) => ComboItem('$p',
        note: warpPortNote(lists, server.host, p), selected: p == server.port);
    return [
      for (final p in lists.portsFor(server.host)) row(p),
      if (extra.isNotEmpty)
        ComboItem.header(Text(getLocalText.s("Fallback"))),
      for (final p in extra) row(p),
    ];
  }
}

/// Под адресом сервера WARP: в сети телефона нет IPv6, а он нужен, и куда
/// идёт трафик через шлюз. Сказать нечего — пусто.
class WarpServerNotes extends StatelessWidget {
  const WarpServerNotes({
    super.key,
    required this.host,
    required this.nat64,
    required this.ipv6,
    this.detour = false,
    this.handshake = false,
  });

  final String host;
  final Nat64Pool nat64;

  /// IPv6 в сети телефона; `null` — неизвестно.
  final bool? ipv6;

  /// У узла действует Detour: до сервера идут через него.
  final bool detour;

  /// Задан Handshake detour: обычный Detour с ним недоступен.
  final bool handshake;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final gateway = nat64.of(host) != null;
    final noIpv6 =
        WarpServerLists.needsIpv6(host) && ipv6 == false && !detour;
    final color = _warningColor(theme);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (noIpv6)
          Padding(
            key: const ValueKey('warp-no-ipv6'),
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.warning_amber, size: 16, color: color),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    handshake
                        ? getLocalText.s(
                            "No IPv6 on your network. This address will not open with a handshake detour.")
                        : getLocalText.s(
                            "No IPv6 on your network. Add an IPv4 WARP server in Detour to connect to this IPv6 server."),
                    style: theme.textTheme.bodySmall?.copyWith(color: color),
                  ),
                ),
              ],
            ),
          ),
        if (gateway)
          Padding(
            key: const ValueKey('warp-gateway-note'),
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              getLocalText.s(
                  "All traffic of this server goes through the gateway, which a third party runs."),
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
      ],
    );
  }
}

Color _warningColor(ThemeData theme) => theme.brightness == Brightness.dark
    ? Colors.orange.shade300
    : Colors.orange.shade900;

/// Пометка порта в списке. `null` — сказать нечего.
String? warpPortNote(WarpServerLists lists, String host, int port) {
  final reliable = lists.reliablePortsFor(host);
  if (port == reliable.firstOrNull) return getLocalText.s("most reliable");
  if (reliable.contains(port)) return getLocalText.s("reliable");
  return lists.h3NotEverywhere(host, port)
      ? getLocalText.s("HTTP/3 not on every network")
      : null;
}

/// Пометки адреса или блока в списке: рекомендуемый, версии HTTP, Handshake
/// detour. `null` — сказать нечего.
String? warpServerNote(WarpServerOption o) {
  final parts = [
    if (o.recommended) getLocalText.s("recommended"),
    if (o.http.length > 1)
      getLocalText.s("HTTP/3 and HTTP/2")
    else if (o.http.isNotEmpty) ...[
      o.http.single == MasqueHttp.h3
          ? getLocalText.s("HTTP/3 only")
          : getLocalText.s("HTTP/2 only"),
      if (o.handshakeUdpOnly)
        getLocalText.s("handshake detour over UDP only")
      else if (!o.handshakeDetour)
        getLocalText.s("no handshake detour"),
    ],
    if (o.zeroTrust)
      o.masque
          ? getLocalText.s("Zero Trust only")
          : getLocalText.s("for Zero Trust"),
    if (o.block) getLocalText.s("random address"),
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

/// Подсказка под Detour у сервера за шлюзом NAT64.
class Nat64DetourHint extends StatelessWidget {
  const Nat64DetourHint({super.key, required this.hint, required this.onUse});

  final Nat64Hint hint;
  final void Function(Nat64Bridge bridge) onUse;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = hint.warning
        ? _warningColor(theme)
        : theme.colorScheme.onSurfaceVariant;
    final bridge = hint.bridge;
    return Padding(
      key: const ValueKey('nat64-detour-hint'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Об IPv6, которого нет в сети, уже сказано под адресом сервера.
          if (hint.kind != Nat64HintKind.noIpv6)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (hint.warning) ...[
                Icon(Icons.warning_amber, size: 16, color: color),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Text(
                  switch (hint.kind) {
                    Nat64HintKind.network =>
                      getLocalText.s("The gateway is reached over IPv6."),
                    Nat64HintKind.noIpv6 => '',
                    Nat64HintKind.detour =>
                      getLocalText.s("IPv6 comes from %s.", hint.server),
                    Nat64HintKind.detourNoIpv6 => getLocalText.s(
                        "%s has no IPv6 address, the gateway will not answer. Choose another server.",
                        hint.server),
                  },
                  style: theme.textTheme.bodySmall?.copyWith(color: color),
                ),
              ),
            ],
          ),
          if (bridge != null)
            TextButton(
              key: const ValueKey('nat64-use-bridge'),
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: () => onUse(bridge),
              child: Text(getLocalText.s("Use %s as detour", bridge.name)),
            ),
        ],
      ),
    );
  }
}
