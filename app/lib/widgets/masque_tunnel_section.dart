import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/l10n/locale_controller.dart';
import '../services/masque_tunnel_status.dart';
import 'app_bottom_sheet.dart';

/// Секция Tunnel окна узла WARP по MASQUE: состояние туннеля из
/// `GetMasqueStatus`. Вид — строка секции Peers узла WireGuard.
///
/// Опрос идёт, пока секция на экране (не под другим экраном), VPN поднят и
/// приложение на переднем плане; туннель он не будит. Без ответа ядра секции
/// нет, ошибки в UI нет.
class MasqueTunnelSection extends StatefulWidget {
  const MasqueTunnelSection({
    super.key,
    required this.tag,
    required this.tunnelUp,
    this.jump = '',
    this.fetch,
  });

  /// Тег узла в работающем конфиге.
  final String tag;

  final bool tunnelUp;

  /// Тег jump-сервера (Handshake detour) там же; пусто — без него.
  final String jump;

  /// Тесты: свой источник вместо CcChannel.getMasqueStatus.
  @visibleForTesting
  final MasqueStatusFetch? fetch;

  @override
  State<MasqueTunnelSection> createState() => _MasqueTunnelSectionState();
}

class _MasqueTunnelSectionState extends State<MasqueTunnelSection> {
  late MasqueTunnelPoller _poller = _newPoller();
  late final AppLifecycleListener _lifecycle;
  bool _foreground = true;
  bool _onScreen = true;

  MasqueTunnelPoller _newPoller() =>
      MasqueTunnelPoller(widget.tag,
          fetch: widget.fetch, jump: widget.jump.isNotEmpty);

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onStateChange: (s) {
        _foreground = s == AppLifecycleState.resumed;
        _sync();
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Под другим экраном навигатор тикеры выключает.
    _onScreen = TickerMode.valuesOf(context).enabled;
    _sync();
  }

  @override
  void didUpdateWidget(MasqueTunnelSection old) {
    super.didUpdateWidget(old);
    if (old.tag != widget.tag) {
      _poller.dispose();
      _poller = _newPoller();
    }
    _poller.jump = widget.jump.isNotEmpty;
    _sync();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _poller.dispose();
    super.dispose();
  }

  void _sync() => _poller.update(
    tunnelUp: widget.tunnelUp,
    foreground: _foreground && _onScreen,
  );

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _poller,
    builder: (context, status, _) {
      final view = status == null
          ? null
          : masqueTunnelView(
              status,
              nowUnix: DateTime.now().millisecondsSinceEpoch ~/ 1000,
              jump: widget.jump,
            );
      if (view == null) return const SizedBox.shrink();
      return _section(context, view);
    },
  );

  Widget _section(BuildContext context, MasqueTunnelView v) {
    final theme = Theme.of(context);
    final color = switch (v.dot) {
      MasqueTunnelDot.green => Colors.green,
      MasqueTunnelDot.orange => Colors.orange,
      MasqueTunnelDot.grey => theme.disabledColor,
    };
    final row = [v.title, for (final l in v.lines) l.text].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 2),
          child: Text(
            getLocalText.s("Tunnel"),
            style: TextStyle(
              fontSize: 13,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.circle, size: 10, color: color),
          minLeadingWidth: 10,
          title: Text(v.title),
          subtitle: v.lines.isEmpty
              ? null
              : Text.rich(
                  TextSpan(
                    children: [
                      for (final (i, l) in v.lines.indexed)
                        TextSpan(
                          text: i == 0 ? l.text : '\n${l.text}',
                          style: l.kind == MasqueTunnelLineKind.earlierError
                              ? TextStyle(color: theme.disabledColor)
                              : null,
                        ),
                    ],
                  ),
                  style: theme.textTheme.bodySmall,
                ),
          onLongPress: () => unawaited(_menu(row)),
          trailing: IconButton(
            icon: const Icon(Icons.more_horiz),
            tooltip: getLocalText.s("More"),
            onPressed: () => unawaited(_menu(row)),
          ),
        ),
      ],
    );
  }

  Future<void> _menu(String row) async {
    final copy = await showAppBottomSheet<bool>(
      context: context,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.copy_all),
            title: Text(getLocalText.s("Copy row")),
            onTap: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );
    if (!mounted || copy != true) return;
    await Clipboard.setData(ClipboardData(text: row));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(getLocalText.s("Copied"))));
  }
}
