import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/l10n/locale_controller.dart';
import '../services/warp/masque_http.dart';
import '../services/warp/nat64_detour_hint.dart';
import '../services/warp/nat64_gateway.dart';
import '../services/warp/warp_server.dart';
import 'app_bottom_sheet.dart';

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
class WarpServerFields extends StatelessWidget {
  const WarpServerFields({
    super.key,
    required this.server,
    required this.lists,
    required this.onChanged,
    this.random,
  });

  final WarpServer server;
  final WarpServerLists lists;
  final void Function(WarpServer next) onChanged;
  final Random? random;

  @override
  Widget build(BuildContext context) {
    final gateway = lists.nat64.of(server.host);
    final dice = lists.random(server, random ?? Random.secure()) != null;
    return Row(
      children: [
        Expanded(
          flex: 5,
          child: _field(
            context,
            key: const ValueKey('warp-server'),
            label: getLocalText.s("Server"),
            onTap: () => _pickServer(context),
            child: gateway != null
                ? Nat64GatewayLabel(gateway)
                : Text(server.host,
                    maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 3,
          child: _field(
            context,
            key: const ValueKey('warp-port'),
            label: getLocalText.s("Port"),
            onTap: () => _pickPort(context),
            child: Text('${server.port}', maxLines: 1),
          ),
        ),
        IconButton(
          key: const ValueKey('warp-dice'),
          icon: const Icon(Icons.casino_outlined),
          tooltip: gateway != null
              ? getLocalText.s("Pick another random port")
              : getLocalText.s("Pick another random IP:port"),
          onPressed: dice
              ? () {
                  final next =
                      lists.random(server, random ?? Random.secure());
                  if (next != null) onChanged(next);
                }
              : null,
        ),
      ],
    );
  }

  Widget _field(BuildContext context,
          {required Key key,
          required String label,
          required VoidCallback onTap,
          required Widget child}) =>
      InkWell(
        key: key,
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        child: InputDecorator(
          decoration: InputDecoration(
            labelText: label,
            border: const OutlineInputBorder(),
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            suffixIcon: const Icon(Icons.arrow_drop_down),
            suffixIconConstraints:
                const BoxConstraints(minWidth: 28, minHeight: 24),
          ),
          child: child,
        ),
      );

  Future<void> _pickServer(BuildContext context) async {
    final host = await _sheet<String>(
      context,
      title: getLocalText.s("Server"),
      build: (context, pick) {
        final gateways = lists.gateways;
        return [
          _group(context, getLocalText.s("Direct")),
          for (final o in lists.rows)
            _option(context,
                title: WarpServerLabel(o),
                subtitle: warpServerNote(o),
                selected: o.host ==
                    (o.block ? lists.blockOf(server.host) : server.host),
                onTap: () => pick(o.block
                    ? lists.randomIn(o.host, random ?? Random.secure()) ??
                        server.host
                    : o.host)),
          if (gateways.isNotEmpty) ...[
            _group(context, getLocalText.s("Through a NAT64 gateway")),
            for (final o in gateways)
              _option(context,
                  title: Nat64GatewayLabel(o.gateway!),
                  subtitle: o.shown,
                  selected: lists.nat64.of(server.host)?.name == o.gateway!.name,
                  onTap: () => pick(o.host)),
            _note(context, nat64Note()),
          ],
          _option(context,
              title: Text(getLocalText.s("Enter your own address…")),
              onTap: () async {
            final v = await _ask(
              context,
              title: getLocalText.s("Server"),
              value: server.host,
              error: (s) => isValidWarpHost(s)
                  ? null
                  : getLocalText.s("Not a valid address."),
            );
            if (v != null) pick(v);
          }),
        ];
      },
    );
    if (host == null || host == server.host) return;
    onChanged((host: host, port: server.port));
  }

  Future<void> _pickPort(BuildContext context) async {
    final port = await _sheet<int>(
      context,
      title: getLocalText.s("Port"),
      build: (context, pick) {
        Widget row(int p) => _option(context,
            title: Text('$p'),
            subtitle: warpPortNote(lists, server.host, p),
            selected: p == server.port,
            onTap: () => pick(p));
        final extra = lists.extraPortsFor(server.host);
        return [
          for (final p in lists.portsFor(server.host)) row(p),
          if (extra.isNotEmpty) ...[
            _group(context, getLocalText.s("Fallback")),
            for (final p in extra) row(p),
          ],
          _option(context,
              title: Text(getLocalText.s("Enter your own port…")),
              onTap: () async {
            final v = await _ask(
              context,
              title: getLocalText.s("Port"),
              value: '${server.port}',
              digits: true,
              error: (s) => isValidPort(int.tryParse(s))
                  ? null
                  : getLocalText.s("Enter a port from 1 to 65535."),
            );
            if (v != null) pick(int.parse(v));
          }),
        ];
      },
    );
    if (port == null || port == server.port) return;
    onChanged((host: server.host, port: port));
  }

  static Future<T?> _sheet<T>(
    BuildContext context, {
    required String title,
    required List<Widget> Function(
            BuildContext context, void Function(T value) pick)
        build,
  }) =>
      showAppBottomSheet<T>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        useSafeArea: true,
        builder: (context) => ConstrainedBox(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.8),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: 12),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                child:
                    Text(title, style: Theme.of(context).textTheme.titleLarge),
              ),
              ...build(context, (v) => Navigator.pop(context, v)),
            ],
          ),
        ),
      );

  static Widget _group(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
        child: Text(text,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: Theme.of(context).colorScheme.primary,
                fontWeight: FontWeight.w600)),
      );

  static Widget _note(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
        child: Text(text, style: Theme.of(context).textTheme.bodySmall),
      );

  static Widget _option(BuildContext context,
          {required Widget title,
          String? subtitle,
          bool selected = false,
          required VoidCallback onTap}) =>
      ListTile(
        dense: true,
        visualDensity: VisualDensity.compact,
        contentPadding: const EdgeInsets.symmetric(horizontal: 20),
        title: DefaultTextStyle.merge(
            style: Theme.of(context).textTheme.bodyLarge, child: title),
        subtitle: subtitle == null ? null : Text(subtitle),
        selected: selected,
        selectedTileColor: Theme.of(context).colorScheme.secondaryContainer,
        trailing: selected ? const Icon(Icons.check, size: 20) : null,
        onTap: onTap,
      );

  static Future<String?> _ask(BuildContext context,
          {required String title,
          required String value,
          required String? Function(String) error,
          bool digits = false}) =>
      showDialog<String>(
        context: context,
        builder: (_) => _AskDialog(title, value, error, digits),
      );
}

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
    if (o.unreliable) getLocalText.s("unreliable"),
    if (o.http.length > 1)
      getLocalText.s("HTTP/3 and HTTP/2")
    else if (o.http.isNotEmpty) ...[
      o.http.single == MasqueHttp.h3
          ? getLocalText.s("HTTP/3 only")
          : getLocalText.s("HTTP/2 only"),
      o.handshakeUdpOnly
          ? getLocalText.s("handshake detour over UDP only")
          : getLocalText.s("no handshake detour"),
    ],
    if (o.block) getLocalText.s("random address"),
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

/// Что надо знать о шлюзах: одна строка в списке Server и в мастере.
String nat64Note() => getLocalText.s(
    "No IPv6 on your network? Set a WARP server in Detour. All traffic of this server goes through the gateway.");

class _AskDialog extends StatefulWidget {
  const _AskDialog(this.title, this.value, this.error, this.digits);

  final String title;
  final String value;
  final String? Function(String) error;
  final bool digits;

  @override
  State<_AskDialog> createState() => _AskDialogState();
}

class _AskDialogState extends State<_AskDialog> {
  late final _text = TextEditingController(text: widget.value);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  /// Скобки IPv6 люди вставляют вместе с адресом.
  String get _value =>
      _text.text.trim().replaceAll(RegExp(r'^\[|\]$'), '');

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _text,
        builder: (context, _) {
          final error = widget.error(_value);
          return AlertDialog(
            title: Text(widget.title),
            content: TextField(
              controller: _text,
              autofocus: true,
              keyboardType:
                  widget.digits ? TextInputType.number : TextInputType.url,
              inputFormatters: [
                if (widget.digits) FilteringTextInputFormatter.digitsOnly,
              ],
              decoration: InputDecoration(errorText: error),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(getLocalText.s("Cancel")),
              ),
              FilledButton(
                key: const ValueKey('warp-own-ok'),
                onPressed:
                    error != null ? null : () => Navigator.pop(context, _value),
                child: Text(getLocalText.s("OK")),
              ),
            ],
          );
        },
      );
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
        ? (theme.brightness == Brightness.dark
            ? Colors.orange.shade300
            : Colors.orange.shade900)
        : theme.colorScheme.onSurfaceVariant;
    final bridge = hint.bridge;
    return Padding(
      key: const ValueKey('nat64-detour-hint'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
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
                    Nat64HintKind.noIpv6 => getLocalText.s(
                        "Your network has no IPv6. Set a WARP server here."),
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
