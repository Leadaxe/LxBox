import 'dart:async';

import 'package:flutter/material.dart';

import '../../controllers/home_controller.dart';
import '../../services/diagnostics/connection_test.dart';
import '../../services/diagnostics/exit_scan.dart';
import '../../services/diagnostics/tool_runs.dart';
import '../../services/l10n/locale_controller.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/blocks.dart';
import '../../widgets/safe_bottom.dart';
import 'tool_parts.dart';
import 'url_check_tab.dart' show coreErrorText;

/// Задача 822 — через какой сервер открывается сайт. Выбор серверов не
/// меняется; пока идёт обход, готовое уже видно.
class ExitsTool extends StatefulWidget {
  const ExitsTool({super.key, required this.homeController});

  final HomeController homeController;

  @override
  State<ExitsTool> createState() => _ExitsToolState();
}

class _ExitsToolState extends State<ExitsTool> {
  final _text = TextEditingController();
  Map<String, String> _names = const {};
  String? _group;
  String? _error;
  ExitScan? _scan;
  ExitScanResult? _result;
  int _asked = 0;

  HomeController get _home => widget.homeController;

  @override
  void initState() {
    super.initState();
    _home.addListener(_onHome);
    unawaited(loadDirectionNames().then((n) {
      if (mounted) setState(() => _names = n);
    }));
  }

  @override
  void dispose() {
    _home.removeListener(_onHome);
    _scan?.stop();
    _text.dispose();
    super.dispose();
  }

  void _onHome() {
    if (!mounted) return;
    if (!_home.state.tunnelUp && _result?.results.isNotEmpty == true) {
      _scan?.stop();
    }
    setState(() {});
  }

  String get _groupTag => _group ?? _home.state.selectedGroup ?? '';
  String _name(String tag) => _names[tag] ?? tag;

  void _reset() {
    _scan?.stop();
    setState(() {
      _scan = null;
      _result = null;
      _error = null;
    });
  }

  Future<void> _start() async {
    final url = normalizeCheckUrl(_text.text);
    if (url == null) {
      setState(() => _error = getLocalText.s("Enter an http or https URL"));
      return;
    }
    FocusScope.of(context).unfocus();
    final s = _home.state;
    final exits =
        exitsOfGroup(s.activeModel, _groupTag, delayOf: s.delayOf);
    late final ExitScan scan;
    scan = exitScan(url, exits, vpnUp: s.tunnelUp, onProgress: (p) {
      if (mounted && identical(_scan, scan)) setState(() => _result = p);
    });
    setState(() {
      _error = null;
      _result = null;
      _asked = s.tunnelUp
          ? (exits.length < kExitScanLimit ? exits.length : kExitScanLimit)
          : 0;
      _scan = scan;
    });
    final r = await scan.run();
    if (!mounted || !identical(_scan, scan)) return;
    setState(() {
      _result = r;
      _scan = null;
    });
  }

  Future<void> _pickGroup() async {
    final groups = _home.state.groups;
    final picked = await showAppBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 16),
        children: [
          Block(children: [
            for (final g in groups)
              BlockPickRow(
                title: _name(g),
                selected: g == _groupTag,
                onTap: () => Navigator.of(ctx).pop(g),
              ),
          ]),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    _reset();
    setState(() => _group = picked);
  }

  /// Шаг отказа — словами.
  static String _stage(ExitCheckResult r) => switch (r.failedStage) {
        'dns' => getLocalText.s("The name was not found"),
        'route' => getLocalText.s("No way out"),
        'tunnel' => getLocalText.s("The server did not answer"),
        'connect' => getLocalText.s("No connection"),
        'tls' => getLocalText.s("The site broke off TLS"),
        'http' => getLocalText.s("The site sent no answer"),
        _ when r.outcome == 'timeout' => getLocalText.s("No answer in time"),
        _ => getLocalText.s("Failed"),
      };

  Widget _row(String title, ExitCheckResult r) => BlockRow(
        title: title,
        subtitle: r.refused
            ? siteRefusalText(r.httpStatus ?? 0)
            : r.opened
                ? getLocalText.s("Answer %d", r.httpStatus ?? 0)
                : [
                    _stage(r),
                    if (r.error.isNotEmpty) coreErrorText(r.error),
                  ].join(': '),
        trailing: r.opened || r.refused
            ? ToneText(getLocalText.s("%d ms", r.elapsedMs ?? 0),
                r.refused ? BlockTone.warning : BlockTone.ok)
            : ToneText(getLocalText.s("no"), BlockTone.error),
      );

  @override
  Widget build(BuildContext context) {
    final up = _home.state.tunnelUp;
    final running = _scan != null;
    final r = _result;
    final direct = r?.direct;
    final checked = r?.results.length ?? 0;
    return ListView(
      padding: const EdgeInsets.only(bottom: 16).withSafeBottom(context),
      children: [
        const SizedBox(height: 8),
        Block(children: [
          ToolField(
            controller: _text,
            label: getLocalText.s("Site"),
            hint: 'example.com', // l10n-exempt: sample address
            error: _error,
            onChanged: (_) => _reset(),
            onSubmitted: running ? null : _start,
          ),
          BlockValueRow(
            title: getLocalText.s("Servers"),
            value: _groupTag.isEmpty ? '—' : _name(_groupTag),
            subtitle: up
                ? getLocalText.s(
                    "Up to %d: the selected one, then the fastest", kExitScanLimit)
                : getLocalText.s("Start VPN to try the servers"),
            onTap: running || !up ? null : _pickGroup,
          ),
        ]),
        if (up) const PastVpnNote(),
        if (r != null || running) ...[
          if (r != null && !running && !r.complete)
            BlockTitle(_asked == 0
                ? getLocalText.s("Stopped")
                : getLocalText.s("Stopped, checked %d of %d", checked, _asked))
          else if (r != null && r.opened > 0)
            ToolVerdict(
                r.refused > 0
                    ? getLocalText.s("Opens through %d of %d, refused: %d",
                        r.opened, checked, r.refused)
                    : getLocalText.s(
                        "Opens through %d of %d", r.opened, checked),
                BlockTone.ok)
          else if (r != null && checked > 0 && !running)
            ToolVerdict(
                r.refused > 0
                    ? getLocalText.s(
                        "Does not open through any server, refused: %d",
                        r.refused)
                    : getLocalText.s("Does not open through any server"),
                BlockTone.error)
          else
            BlockTitle(getLocalText.s("Result")),
          if (running && _asked > 0) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: LinearProgressIndicator(value: checked / _asked),
            ),
            const SizedBox(height: 8),
            BlockNote(getLocalText.s("Checked %d of %d", checked, _asked)),
          ],
          if (running || direct != null || checked > 0)
            Block(children: [
            if (direct == null) ...[
              if (running)
                BlockRow(
                  title: getLocalText.s("Directly, without a server"),
                  trailing: const ToolSpinner(),
                ),
            ] else
              _row(getLocalText.s("Directly, without a server"), direct),
            for (final x in r?.results ?? const <ExitCheckResult>[])
              _row(x.exit, x),
          ]),
          if (!running && r != null && up && r.notChecked.isNotEmpty) ...[
            const SizedBox(height: 8),
            BlockNote(getLocalText.s(
                "Servers not checked: %d.", r.notChecked.length)),
          ],
        ],
        BlockMainButton(
          label: running
              ? getLocalText.s("Stop the check")
              : r == null
                  ? getLocalText.s("Check the site")
                  : getLocalText.s("Check again"),
          onPressed: running ? () => _scan?.stop() : _start,
        ),
        const SizedBox(height: 12),
        BlockNote(getLocalText.s(
            "The selected server does not change. A check takes a few kilobytes per server.")),
      ],
    );
  }
}
