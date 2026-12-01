import 'dart:async';

import 'package:flutter/material.dart';

import '../../controllers/home_controller.dart';
import '../../services/diagnostics/connection_test.dart';
import '../../services/diagnostics/diagnostic_check.dart';
import '../../services/diagnostics/stun_checker.dart';
import '../../services/diagnostics/stun_test.dart';
import '../../services/l10n/locale_controller.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/connection_test_stages.dart';
import '../../widgets/safe_bottom.dart';
import '../../widgets/stun_check_view.dart';

/// §774 — вкладка STUN [UDP] раздела Diagnostics, как у лаунчера: STUN-проверка
/// ядром по правилам маршрутизации (ядро lx.42+) или через узел выбранной группы.
/// Только при включённом VPN (боевое ядро); выключение VPN обрывает проверку.
class StunTab extends StatefulWidget {
  const StunTab({super.key, required this.homeController, this.checker});

  final HomeController homeController;

  /// Тесты: своя проверка вместо канала ядра.
  final StunChecker? checker;

  @override
  State<StunTab> createState() => _StunTabState();
}

class _StunTabState extends State<StunTab> with AutomaticKeepAliveClientMixin {
  late final StunChecker _cc = widget.checker ?? StunChecker();

  String _server = kDefaultStunServer;

  /// Тег исходящего; '' — по правилам маршрутизации ядра.
  String _through = '';
  bool _running = false;
  StunProgress? _progress;
  StunResult? _result;
  String _error = '';
  StreamSubscription<StunProgress>? _sub;

  /// Этапы проверки по правилам маршрутизации; null — не было проверки.
  ConnectionTestTrace? _trace;
  StreamSubscription<TestStage>? _stagesSub;

  @override
  bool get wantKeepAlive => true;

  bool get _tunnelUp => widget.homeController.state.tunnelUp;

  @override
  void initState() {
    super.initState();
    widget.homeController.addListener(_onHome);
    if (DiagnosticTargets.cached == null) {
      unawaited(DiagnosticTargets.load().then((_) {
        if (mounted) setState(() {});
      }, onError: (_) {}));
    }
  }

  @override
  void dispose() {
    widget.homeController.removeListener(_onHome);
    if (_running) unawaited(_cc.stop());
    unawaited(_sub?.cancel());
    unawaited(_stagesSub?.cancel());
    super.dispose();
  }

  void _onHome() {
    if (!mounted) return;
    if (!_tunnelUp && _running) unawaited(_cc.stop());
    setState(() {});
  }

  Future<void> _run() async {
    if (_running) return;
    final server = _server.trim();
    final tag =
        widget.homeController.state.nodes.contains(_through) ? _through : '';
    StunRecentServers.instance.remember(server);
    setState(() {
      _running = true;
      _progress = null;
      _result = null;
      _error = '';
      _trace = ConnectionTestTrace();
    });
    _sub ??= _cc.progress.listen((p) {
      if (mounted && _running) setState(() => _progress = p);
    });
    _stagesSub ??= _cc.stages.listen((st) {
      if (mounted && _running) setState(() => _trace?.applyStage(st));
    });
    final r = await _cc.run(server: server, tag: tag);
    if (!mounted) return;
    setState(() {
      _running = false;
      _progress = null;
      // Итог для дерева этапов: корневая причина выделяется, как в URL Check.
      _trace?.result = TestResult(
          rootCause: r.rootCause, stagesTruncated: r.stagesTruncated);
      if (r.ok) {
        _result = r;
      } else if (r.noAnswer) {
        // §774 — сервер молчит: это не отказ ядра, своя строка без обёртки.
        _error = StunResultView.errorText(r);
      } else if (!r.cancelled) {
        final through =
            tag.isEmpty ? getLocalText.s("Core: routing rules") : tag;
        _error = getLocalText.s(
            "The core could not run the STUN test through %s: %s",
            through,
            StunResultView.errorText(r));
      }
    });
  }

  Future<void> _pickThrough(List<String> nodes) async {
    final picked = await showAppBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => ConstrainedBox(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.7),
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: nodes.length + 1,
            itemBuilder: (ctx, i) {
              final tag = i == 0 ? '' : nodes[i - 1];
              return ListTile(
                dense: true,
                selected: tag == _through,
                title: Text(
                  i == 0 ? getLocalText.s("Core: routing rules") : tag,
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                ),
                onTap: () => Navigator.of(ctx).pop(tag),
              );
            },
          ),
        ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _through = picked;
      _result = null;
      _trace = null;
      _error = '';
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final nodes = widget.homeController.state.nodes;
    // Узел пропал из группы (сменили группу) — назад к исходящему по умолчанию.
    final through = nodes.contains(_through) ? _through : '';
    final serverOk = validStunServer(_server);
    return ListView(
      padding: const EdgeInsets.all(16).withSafeBottom(context),
      children: [
        StunServerField(
          value: _server,
          onChanged: (v) => setState(() {
            _server = v;
            if (!_running) {
              _result = null;
              _trace = null;
              _error = '';
            }
          }),
        ),
        const SizedBox(height: 12),
        // Узлов в группе бывают тысячи: закрытый DropdownButton раскладывает
        // все пункты сразу, поэтому выбор — ленивым списком в листе.
        InkWell(
          key: const ValueKey('stun-through'),
          onTap: _running ? null : () => unawaited(_pickThrough(nodes)),
          child: InputDecorator(
            decoration: InputDecoration(
              labelText: getLocalText.s("Through"),
              border: const OutlineInputBorder(),
              isDense: true,
              enabled: !_running,
              suffixIcon: const Icon(Icons.arrow_drop_down),
            ),
            child: Text(
              through.isEmpty
                  ? getLocalText.s("Core: routing rules")
                  : through,
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
            ),
          ),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          key: const ValueKey('stun-tab-run'),
          onPressed: !_running && _tunnelUp && serverOk ? _run : null,
          icon: _running
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.play_arrow),
          label: Text(
              _running ? getLocalText.s("Running…") : getLocalText.s("Run")),
        ),
        if (!_tunnelUp && !_running)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              getLocalText.s("Start VPN to run a check"),
              textAlign: TextAlign.center,
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
        if (_error.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              _error,
              key: const ValueKey('stun-tab-error'),
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.error),
            ),
          ),
        if (_running || _result != null) ...[
          const SizedBox(height: 16),
          StunResultView(
            progress: _running
                ? (_progress ?? const StunProgress(phase: StunPhase.binding))
                : null,
            result: _running ? null : _result,
          ),
        ],
        // Этапы маршрута — только у проверки по правилам (пустой тег).
        if (_trace case final t? when !t.isEmpty && t.rows().isNotEmpty) ...[
          const SizedBox(height: 12),
          ConnectionTestStages(
            key: const ValueKey('stun-stages'),
            trace: t,
            running: _running,
          ),
        ],
      ],
    );
  }
}
