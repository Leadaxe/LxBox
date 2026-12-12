import 'dart:async';

import 'package:flutter/material.dart';

import '../../controllers/home_controller.dart';
import '../../services/diagnostics/diagnostic_check.dart';
import '../../services/diagnostics/network_quality.dart';
import '../../services/diagnostics/network_quality_checker.dart';
import '../../services/l10n/locale_controller.dart';
import '../../services/diagnostics/diagnostics_history.dart';
import '../../services/usage_stats/usage_events.dart';
import '../../widgets/picker_search.dart';
import '../../widgets/diagnostics_history_view.dart';
import '../../widgets/safe_bottom.dart';
import '../../widgets/template_var_list.dart';

/// §778 — вкладка Network Quality раздела Diagnostics: тест качества сети ядра
/// (задержка в покое, скорость вниз и вверх, RPM под нагрузкой) через узел или
/// группу. Устроена как вкладка STUN: путь, запуск, ход с цифрами, итог.
///
/// Пункт `Core: routing rules` — пустой тег: с ядра lx.44 (SPEC 139 §3.6) тест
/// идёт по правилам маршрутизации, как обычный трафик. Только при включённом
/// VPN; выключение VPN, Stop и уход с вкладки обрывают тест.
class NetworkQualityTab extends StatefulWidget {
  const NetworkQualityTab({super.key, required this.homeController, this.checker});

  final HomeController homeController;

  /// Тесты: свой тест вместо канала ядра.
  final NetworkQualityChecker? checker;

  @override
  State<NetworkQualityTab> createState() => _NetworkQualityTabState();
}

class _NetworkQualityTabState extends State<NetworkQualityTab>
    with AutomaticKeepAliveClientMixin {
  late final NetworkQualityChecker _nq = widget.checker ?? NetworkQualityChecker();

  String _config =
      DiagnosticTargets.cached?.networkQualityConfigs.firstOrNull?.value ??
          kDefaultNetworkQualityConfig;

  /// Выбранный узел; '' — активный узел группы.
  String _through = '';

  /// Выбран пункт `Core: routing rules` (тест с пустым тегом); по умолчанию —
  /// он, как у STUN и у лаунчера.
  bool _byRules = true;
  bool _running = false;

  /// Путь прошедшего теста; '' — по правилам.
  String _ranThrough = '';
  NetworkQualityReport? _progress;
  NetworkQualityReport? _result;
  String _error = '';
  StreamSubscription<NetworkQualityReport>? _sub;

  /// §778 — показан результат из истории: время той проверки.
  DateTime? _savedAt;
  final _scroll = ScrollController();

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
    if (_running) unawaited(_nq.stop());
    unawaited(_sub?.cancel());
    _scroll.dispose();
    super.dispose();
  }

  void _onHome() {
    if (!mounted) return;
    if (!_tunnelUp && _running) unawaited(_nq.stop());
    setState(() {});
  }

  /// Узел теста: выбранный, если он ещё в группе, иначе активный узел группы.
  String _effectiveThrough() {
    final s = widget.homeController.state;
    if (s.nodes.contains(_through)) return _through;
    final active = s.activeInGroup;
    if (active != null && active.isNotEmpty) return active;
    return s.nodes.isEmpty ? '' : s.nodes.first;
  }

  static bool _validUrl(String raw) {
    final u = Uri.tryParse(raw.trim());
    return u != null &&
        (u.scheme == 'http' || u.scheme == 'https') &&
        u.host.isNotEmpty;
  }

  Future<void> _run() async {
    if (_running) return;
    final tag = _byRules ? '' : _effectiveThrough();
    if (!_byRules && tag.isEmpty) return;
    usageEvent(2003); // статистика: запуск диагностики
    setState(() {
      _running = true;
      _savedAt = null;
      _ranThrough = tag;
      _progress = null;
      _result = null;
      _error = '';
    });
    _sub ??= _nq.progress.listen((p) {
      if (mounted && _running) setState(() => _progress = p);
    });
    final config = _config.trim();
    final r = await _nq.run(configUrl: config, tag: tag);
    // §778 — в историю: итог, ошибка или остановка.
    networkQualityHistory.add(NetworkQualityRecord(
      configUrl: config,
      through: tag,
      at: DateTime.now(),
      report: r.ok ? r : null,
      error: r.ok || r.cancelled ? '' : r.error,
      stopped: r.cancelled,
    ));
    if (!mounted) return;
    setState(() {
      _running = false;
      _progress = null;
      if (r.ok) {
        _result = r;
      } else if (!r.cancelled) {
        _error = r.error;
      }
    });
  }

  /// §778 — строка истории: её результат и параметры наверху, без нового прогона.
  void _showSaved(NetworkQualityRecord r) {
    setState(() {
      _config = r.configUrl;
      _byRules = r.through.isEmpty;
      _through = r.through;
      _ranThrough = r.through;
      _result = r.report;
      _error = r.error;
      _savedAt = r.at;
    });
    if (_scroll.hasClients) {
      _scroll.animateTo(0,
          duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    }
  }

  static HistoryRowData _historyRow(NetworkQualityRecord r) {
    final rep = r.report;
    return HistoryRowData(
      title: _throughLabel(r.through),
      summary: rep != null
          ? getLocalText.s("↓ %s · ↑ %s", NetworkQualityView.bitrate(rep.downloadBps),
              NetworkQualityView.bitrate(rep.uploadBps))
          : r.stopped
              ? getLocalText.s("Stopped")
              : r.error,
      at: r.at,
      outcome: rep != null
          ? (r.lowAccuracy ? CheckOutcome.warning : CheckOutcome.success)
          : r.stopped
              ? CheckOutcome.stopped
              : CheckOutcome.error,
    );
  }

  static String _throughLabel(String tag) =>
      tag.isEmpty ? getLocalText.s("Core: routing rules") : tag;

  Future<void> _pickThrough(List<String> nodes, String current) async {
    // 🔍 в шапке — поиск по имени узла ([SearchablePickerSheet]).
    PickerItem item(String tag) => PickerItem(
          search: [_throughLabel(tag)],
          build: (ctx) => ListTile(
            dense: true,
            selected: tag.isEmpty ? _byRules : !_byRules && tag == current,
            title: Text(_throughLabel(tag),
                overflow: TextOverflow.ellipsis, maxLines: 1),
            onTap: () => Navigator.of(ctx).pop(tag),
          ),
        );
    final picked = await showPickerSheet<String>(
      context: context,
      builder: (ctx) => SearchablePickerSheet(
        title: getLocalText.s("Through"),
        // Первый пункт — по правилам маршрутизации (пустой тег).
        sections: [
          PickerSection(items: [item(''), for (final n in nodes) item(n)]),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _byRules = picked.isEmpty;
      if (picked.isNotEmpty) _through = picked;
      _result = null;
      _error = '';
      _savedAt = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final nodes = widget.homeController.state.nodes;
    final through = _effectiveThrough();
    final configs =
        DiagnosticTargets.cached?.networkQualityConfigs ?? const <DiagnosticTarget>[];
    final configOk = _validUrl(_config);
    final caption = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final shown = _running ? _progress : _result;
    final history = networkQualityHistory.items;
    return ListView(
      controller: _scroll,
      padding: const EdgeInsets.all(16).withSafeBottom(context),
      children: [
        VarTextField(
          key: const ValueKey('nq-config'),
          value: _config,
          label: getLocalText.s("Config"),
          // Подпись в рамке и та же ширина, что у Through ниже.
          boxedLabel: true,
          suggestions: [for (final c in configs) c.value],
          suggestionLabels: [for (final c in configs) getLocalText.s(c.label)],
          errorText: configOk
              ? null
              : getLocalText.s("Enter an http:// or https:// address"),
          onChanged: (v) => setState(() {
            _config = v;
            if (!_running) {
              _result = null;
              _error = '';
              _savedAt = null;
            }
          }),
        ),
        const SizedBox(height: 12),
        // Узлов в группе бывают тысячи — выбор ленивым списком в листе.
        InkWell(
          key: const ValueKey('nq-through'),
          onTap: _running
              ? null
              : () => unawaited(_pickThrough(nodes, through)),
          child: InputDecorator(
            decoration: InputDecoration(
              labelText: getLocalText.s("Through"),
              border: const OutlineInputBorder(),
              isDense: true,
              enabled: !_running,
              suffixIcon: const Icon(Icons.arrow_drop_down),
            ),
            child: Text(_byRules ? _throughLabel('') : through,
                overflow: TextOverflow.ellipsis, maxLines: 1),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          getLocalText.s(
              "The test downloads and uploads for up to 20 s — noticeable on mobile data."),
          key: const ValueKey('nq-traffic-note'),
          style: caption,
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          key: const ValueKey('nq-run'),
          onPressed: _running
              ? () => unawaited(_nq.stop())
              : (_tunnelUp && configOk && (_byRules || through.isNotEmpty)
                  ? _run
                  : null),
          icon: Icon(_running ? Icons.stop : Icons.play_arrow),
          label: Text(_running ? getLocalText.s("Stop") : getLocalText.s("Run")),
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
              key: const ValueKey('nq-error'),
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.error),
            ),
          ),
        if (_running) ...[
          const SizedBox(height: 12),
          Text(
            switch (_progress?.phase) {
              NetworkQualityPhase.download =>
                getLocalText.s("Measuring download…"),
              NetworkQualityPhase.upload => getLocalText.s("Measuring upload…"),
              _ => getLocalText.s("Measuring idle latency…"),
            },
            key: const ValueKey('nq-phase'),
            style: caption,
          ),
        ],
        if (_savedAt case final at? when !_running) ...[
          const SizedBox(height: 12),
          SavedResultNote(at: at),
        ],
        if (shown != null) ...[
          const SizedBox(height: 12),
          NetworkQualityView(report: shown, isFinal: !_running),
          if (!_running)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(getLocalText.s("Through %s", _throughLabel(_ranThrough)), style: caption),
            ),
        ],
        // §778 — история проверок (общий блок с URL Check).
        DiagnosticsHistoryBlock(
          rows: [for (final r in history) _historyRow(r)],
          onTap: _running ? null : (i) => _showSaved(history[i]),
        ),
      ],
    );
  }
}

/// §778 — цифры теста: скорость вниз и вверх, RPM, задержка в покое; у цифры с
/// точностью low — пометка (только в итоге: по ходу точность ещё растёт).
/// По ходу нулевая цифра (ещё не измерена) не показывается; в итоге скорость и
/// RPM видны всегда, и 0 — тоже: ядро отдаёт 0, когда за фазу не набралось ни
/// одного замера (как у лаунчера, §786).
class NetworkQualityView extends StatelessWidget {
  const NetworkQualityView({super.key, required this.report, this.isFinal = true});

  final NetworkQualityReport report;
  final bool isFinal;

  static String bitrate(int bps) {
    final b = formatBitrate(bps);
    return b.giga
        ? getLocalText.s("%s Gbps", b.value)
        : getLocalText.s("%s Mbps", b.value);
  }

  @override
  Widget build(BuildContext context) {
    final r = report;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (r.downloadBps > 0 || isFinal)
          _row(context, getLocalText.s("Download speed"), bitrate(r.downloadBps),
              r.downloadBpsAccuracy),
        if (r.uploadBps > 0 || isFinal)
          _row(context, getLocalText.s("Upload speed"), bitrate(r.uploadBps),
              r.uploadBpsAccuracy),
        if (r.downloadRpm > 0 || isFinal)
          _row(context, getLocalText.s("Download RPM"), '${r.downloadRpm}',
              r.downloadRpmAccuracy),
        if (r.uploadRpm > 0 || isFinal)
          _row(context, getLocalText.s("Upload RPM"), '${r.uploadRpm}',
              r.uploadRpmAccuracy),
        if (r.idleLatencyMs > 0)
          _row(context, getLocalText.s("Idle latency"), '${r.idleLatencyMs} ms',
              NqAccuracy.high),
      ],
    );
  }

  Widget _row(BuildContext context, String key, String value, NqAccuracy acc) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(width: 130, child: Text(key, style: muted)),
          Expanded(child: SelectableText(value)),
          if (isFinal && acc == NqAccuracy.low)
            Text(
              getLocalText.s("low accuracy"),
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
        ],
      ),
    );
  }
}
