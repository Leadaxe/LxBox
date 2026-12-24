import 'dart:async';

import 'package:flutter/material.dart';

import '../controllers/home_controller.dart';
import '../models/parser_config.dart' show SpeedTestServer;
import '../services/diagnostics/speed_tester.dart';
import '../services/error_format.dart';
import '../services/format_utils.dart' show formatTimeHm;
import '../widgets/template_aware_state.dart';
import '../services/template_loader.dart';
import '../services/l10n/locale_controller.dart';
import '../services/usage_stats/usage_events.dart';
import '../widgets/safe_bottom.dart';

class SpeedTestScreen extends StatefulWidget {
  const SpeedTestScreen({
    super.key,
    required this.homeController,
    this.embedded = false,
  });

  final HomeController homeController;

  /// §687 — вкладка раздела Diagnostics: без своего Scaffold, состояние
  /// держится при переключении вкладок (идущий замер не обрывается).
  final bool embedded;

  @override
  State<SpeedTestScreen> createState() => _SpeedTestScreenState();
}

class _SpeedTestResult {
  _SpeedTestResult({
    required this.timestamp,
    required this.ping,
    required this.download,
    required this.upload,
    required this.proxy,
    required this.vpnEnabled,
    required this.server,
  });

  final DateTime timestamp;
  final double ping;
  final double download;

  /// §634 — null: у сервера нет проверяемого upload-endpoint (n/a);
  /// отрицательное: ни один запрос upload не принят сервером.
  final double? upload;

  /// Outbound, через который ядро провело запросы к серверу (§634), `Direct`
  /// без VPN; пусто — ядро маршрут не сообщило.
  final String proxy;
  final bool vpnEnabled;
  final String server;
}

/// Session-scoped history — survives screen close, cleared on app restart.
final _sessionHistory = <_SpeedTestResult>[];

class _SpeedTestScreenState extends State<SpeedTestScreen>
    with TemplateAwareState<SpeedTestScreen>, AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => widget.embedded;

  bool _running = false;

  /// §279 — пусто = idle-подсказка (speedStatusIdle); локализованные статусы
  /// пишутся в момент присвоения (эфемерные, не переживают смену локали).
  String _status = '';
  double _downloadMbps = 0;
  double _uploadMbps = 0;
  double _ping = 0;
  double _progress = 0;
  List<_SpeedTestResult> get _history => _sessionHistory;
  int _streams = 4;

  /// §279 — server selection is keyed by the stable template `id`, not by
  /// list index (order/names may change between template versions).
  String? _selectedServerId;

  // Loaded from wizard_template (§279 — typed SpeedTestOptionsModel).
  var _servers = <SpeedTestServer>[];
  var _streamOptions = <int>[1, 4, 10];

  /// Index of the selected server; unknown/absent id falls back to the
  /// default (first) server.
  int get _selectedServer {
    final i = _servers.indexWhere((s) => s.id == _selectedServerId);
    return i >= 0 ? i : 0;
  }

  String _serverId(int i) => _servers[i].id.isNotEmpty ? _servers[i].id : '$i';

  /// §279 — fetch через TemplateAwareState: первый вызов — полная загрузка,
  /// смена локали — refetch имён серверов (выбор/`_streams` юзера не трогаем).
  @override
  void onLocaleTemplateFetch({required bool first}) {
    unawaited(_loadConfig(seedDefaults: first));
  }

  Future<void> _loadConfig({required bool seedDefaults}) async {
    final template = await TemplateLoader.load();
    final opts = template.speedTestOptionsModel;

    if (mounted) {
      setState(() {
        if (opts.servers.isNotEmpty) _servers = opts.servers;
        if (opts.streamOptions.isNotEmpty) _streamOptions = opts.streamOptions;
        if (seedDefaults && opts.defaultStreams != null) {
          _streams = opts.defaultStreams!;
        }
      });
    }
  }

  bool get _vpnEnabled => widget.homeController.state.tunnelUp;

  // §634 — маршрут к тестовому серверу решают правила маршрутизации (например,
  // пресет Ru internet segment уводит `.ru` в direct-out), а не активный узел.
  // Поэтому «Via» берётся из ядра: на время теста подписка на CommandClient
  // connections (profilerClient, refcount §259), outbound соединения к хосту
  // сервера. До теста и без ответа ядра узел не называем.
  final _tester = const SpeedTester();
  final _route = SpeedTestRoute();
  String? _observedRouteServerId;

  /// Значение для истории: `Direct` без VPN, outbound из ядра, пусто — неизвестно.
  String get _routeForHistory {
    if (!_vpnEnabled) return 'Direct'; // l10n-exempt: outbound tag-like label
    return _route.observed ?? '';
  }

  String get _routeLabel {
    if (!_vpnEnabled) return getLocalText.s("Direct (no VPN)");
    // §666 — первый кадр идёт до `_loadConfig`: `_servers` пуст, `_serverId`
    // звать нельзя (RangeError при открытии экрана с поднятым туннелем).
    final tested = !_running &&
        _servers.isNotEmpty &&
        _observedRouteServerId == _serverId(_selectedServer);
    if (!tested) {
      return getLocalText.s("Route depends on your rules, shown after the test");
    }
    final route = _route.observed;
    if (route != null) return getLocalText.s("Via: %s", route);
    return getLocalText.s("Route depends on your rules");
  }

  bool _serverHasUpload(int i) =>
      _servers.isNotEmpty && _servers[i].hasUpload;

  @override
  void dispose() {
    _route.stop();
    super.dispose();
  }

  Future<void> _runTest() async {
    // §666 — до загрузки шаблона серверов нет: индексировать нечего.
    if (_running || _servers.isEmpty) return;
    usageEvent(2000); // статистика: тест скорости
    setState(() {
      _running = true;
      _status = getLocalText.s("Testing ping...");
      _downloadMbps = 0;
      _uploadMbps = 0;
      _ping = 0;
      _progress = 0;
    });
    final selected = _selectedServer;
    final hasUpload = _serverHasUpload(selected);
    _observedRouteServerId = _serverId(selected);
    _route.start(_serverDownloadUrl(selected), vpnUp: _vpnEnabled);

    try {
      // Ping — 5 attempts, trimmed mean
      final pingResult = await _tester.ping(_servers[selected]);
      if (!mounted) return;
      setState(() {
        _ping = pingResult;
        _progress = 0.15;
        _status = getLocalText.s("Testing download...");
      });

      // Download — 4 parallel streams
      final dlSpeed = await _testDownload();
      if (!mounted) return;
      setState(() {
        _downloadMbps = dlSpeed > 0 ? dlSpeed : -1;
        _progress = hasUpload ? 0.65 : 1.0;
        if (hasUpload) _status = getLocalText.s("Testing upload...");
      });

      // Upload — только у сервера с проверяемым endpoint (§634).
      final double? ulSpeed = hasUpload ? await _tester.upload(_servers[selected]) : null;
      if (!mounted) return;
      _route.stop();
      setState(() {
        if (ulSpeed != null) _uploadMbps = ulSpeed;
        _progress = 1.0;
        _status = getLocalText.s("Complete");
      });

      // Save to session history
      _history.insert(
        0,
        _SpeedTestResult(
          timestamp: DateTime.now(),
          ping: _ping,
          download: _downloadMbps,
          upload: ulSpeed,
          proxy: _routeForHistory,
          vpnEnabled: _vpnEnabled,
          server: _serverName(selected),
        ),
      );
      if (_history.length > 10) _history.removeLast();
    } catch (e) {
      if (mounted) {
        setState(() =>
            _status = getLocalText.s("Error: %s", formatUserError(e).render()));
      }
    } finally {
      _route.stop();
      if (mounted) setState(() => _running = false);
    }
  }

  Future<double> _testDownload() => _tester.download(
        _servers,
        _selectedServer,
        _streams,
        onProgress: (mbps) {
          if (!mounted || !_running) return;
          setState(() => _downloadMbps = mbps);
        },
      );

  String _serverName(int i) =>
      _servers[i].name.isNotEmpty ? _servers[i].name : getLocalText.s("Server %d", i);
  String _serverDownloadUrl(int i) => _servers[i].downloadUrl;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final cs = Theme.of(context).colorScheme;
    final theme = Theme.of(context);

    final body = ListView(
        padding: const EdgeInsets.all(24).withSafeBottom(context),
        children: [
          // Proxy indicator
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Icon(
                  _vpnEnabled ? Icons.vpn_key : Icons.public,
                  size: 16,
                  color: _vpnEnabled ? cs.primary : cs.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _routeLabel,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),

          // Ping
          _buildGauge(
            getLocalText.s("Ping"),
            _ping < 0
                ? getLocalText.s("Failed")
                : '${_ping.toStringAsFixed(0)} ms',
            Icons.network_ping,
            cs.primary,
          ),
          const SizedBox(height: 24),

          // Download
          _buildGauge(
            getLocalText.s("Download"),
            _downloadMbps < 0
                ? getLocalText.s("Failed")
                : '${_downloadMbps.toStringAsFixed(1)} Mbps',
            Icons.arrow_downward,
            cs.tertiary,
          ),
          const SizedBox(height: 24),

          // Upload
          _buildGauge(
            getLocalText.s("Upload"),
            !_serverHasUpload(_selectedServer)
                ? getLocalText.s("n/a")
                : _uploadMbps < 0
                    ? getLocalText.s("Failed")
                    : '${_uploadMbps.toStringAsFixed(1)} Mbps',
            Icons.arrow_upward,
            cs.secondary,
          ),
          const SizedBox(height: 32),

          if (_running) LinearProgressIndicator(value: _progress),
          const SizedBox(height: 8),
          Text(_status.isEmpty ? getLocalText.s("Tap Start to begin") : _status,
              style: theme.textTheme.bodyMedium, textAlign: TextAlign.center),
          const SizedBox(height: 24),

          // Settings
          if (!_running) ...[
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue:
                        _servers.isEmpty ? null : _serverId(_selectedServer),
                    decoration: InputDecoration(
                      labelText: getLocalText.s("Server"),
                      isDense: true,
                      border: const OutlineInputBorder(),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                    ),
                    style: TextStyle(fontSize: 13, color: cs.onSurface),
                    items: List.generate(_servers.length, (i) =>
                      DropdownMenuItem(value: _serverId(i), child: Text(_serverName(i))),
                    ),
                    onChanged: (v) { if (v != null) setState(() => _selectedServerId = v); },
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 100,
                  child: DropdownButtonFormField<int>(
                    initialValue: _streams,
                    decoration: InputDecoration(
                      labelText: getLocalText.s("Streams"),
                      isDense: true,
                      border: const OutlineInputBorder(),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                    ),
                    style: TextStyle(fontSize: 13, color: cs.onSurface),
                    items: _streamOptions.map((n) =>
                      DropdownMenuItem(value: n, child: Text('$n')),
                    ).toList(),
                    onChanged: (v) { if (v != null) setState(() => _streams = v); },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
          ],

          // Start button
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _running || _servers.isEmpty ? null : _runTest,
              icon: Icon(_running ? Icons.hourglass_top : Icons.speed),
              label: Text(_running
                  ? getLocalText.s("Testing...")
                  : getLocalText.s("Start Test")),
            ),
          ),

          // History
          if (_history.isNotEmpty) ...[
            const SizedBox(height: 32),
            Text(getLocalText.s("Session History"), style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            ..._history.map((r) => _buildHistoryTile(r, theme, cs)),
          ],
        ],
    );
    if (widget.embedded) return body;
    return Scaffold(
      appBar: AppBar(title: Text(getLocalText.s("Speed Test"))),
      body: body,
    );
  }

  Widget _buildGauge(String label, String value, IconData icon, Color color) {
    return Row(
      children: [
        Icon(icon, size: 32, color: color),
        const SizedBox(width: 16),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
            Text(value, style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: color)),
          ],
        ),
      ],
    );
  }

  Widget _buildHistoryTile(_SpeedTestResult r, ThemeData theme, ColorScheme cs) {
    final time = formatTimeHm(r.timestamp);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(
            width: 44,
            child: Text(time, style: theme.textTheme.bodySmall),
          ),
          Icon(
            r.vpnEnabled ? Icons.vpn_key : Icons.public,
            size: 12,
            color: cs.onSurfaceVariant,
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  r.proxy.isNotEmpty ? r.proxy : '—', // l10n-exempt: no route reported
                  style: theme.textTheme.bodySmall,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  r.server,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 10,
                    color: cs.onSurfaceVariant,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          Text(
            // l10n-exempt: latency value + unit suffix
            '${r.ping.toStringAsFixed(0)}ms',
            style: theme.textTheme.bodySmall?.copyWith(color: cs.primary),
          ),
          const SizedBox(width: 12),
          Text(
            r.download < 0
                ? '↓—' // l10n-exempt: nothing was downloaded
                : '↓${r.download.toStringAsFixed(1)}',
            style: theme.textTheme.bodySmall?.copyWith(color: cs.tertiary),
          ),
          const SizedBox(width: 8),
          Text(
            r.upload == null
                ? '↑${getLocalText.s("n/a")}'
                : r.upload! < 0
                    ? '↑—' // l10n-exempt: upload rejected by the server
                    : '↑${r.upload!.toStringAsFixed(1)}',
            style: theme.textTheme.bodySmall?.copyWith(color: cs.secondary),
          ),
        ],
      ),
    );
  }
}
