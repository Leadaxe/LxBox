import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../controllers/home_controller.dart';
import '../../services/app_info_cache.dart';
import '../../services/diagnostics/connection_test.dart';
import '../../services/diagnostics/diagnostic_check.dart';
import '../../services/diagnostics/http_reply.dart';
import '../../services/diagnostics/url_check_history.dart';
import '../../services/l10n/locale_controller.dart';
import '../../services/subscription/user_agent.dart';
import '../../widgets/ui_helpers.dart';
import '../../vpn/cc_channel.dart';
import '../../widgets/banner_palette.dart';
import '../../widgets/connection_test_stages.dart';
import '../../widgets/http_reply_view.dart';
import '../../widgets/request_headers_field.dart';
import '../../widgets/safe_bottom.dart';
import '../app_picker_screen.dart';

/// §687 — вкладка URL Check: активный тест соединения ядра (kernel SPEC 139)
/// через роутер. Дерево стадий приходит потоком; один тест за раз.
class UrlCheckTab extends StatefulWidget {
  const UrlCheckTab({super.key, required this.homeController});

  final HomeController homeController;

  @override
  State<UrlCheckTab> createState() => _UrlCheckTabState();
}

class _UrlCheckTabState extends State<UrlCheckTab>
    with SnackHelper, AutomaticKeepAliveClientMixin {
  final _cc = CcChannel.instance;
  final _urlCtrl = TextEditingController();

  /// §774 — заголовки запроса (поле Headers): готовая запись ставит свои,
  /// свой адрес их не сбрасывает.
  final _headersCtrl = TextEditingController();
  StreamSubscription<ConnectionTestEvent>? _sub;

  String _packageName = '';
  ConnectionTestDepth _depth = ConnectionTestDepth.http;
  bool _fresh = false;
  String? _urlError;

  ConnectionTestTrace? _trace;
  String _runLink = '';
  ConnectionTestDepth _runDepth = ConnectionTestDepth.http;
  String _runApp = '';
  bool _runFresh = false;
  bool _running = false;

  /// §769 — отдельный запрос приложения на тот же адрес (глубина Full):
  /// ответ сервера как есть. В историю не пишется.
  /// Ответ, который сделал тест (Full); снят с итога до записи в историю.
  HttpReply? _reply;

  /// Показан сохранённый результат из истории: время той проверки.
  DateTime? _savedAt;

  final _scroll = ScrollController();

  /// Сбрасывает раскрытые вручную этапы: новый ключ [ConnectionTestStages].
  int _stagesEpoch = 0;

  /// Стадии находки, на которую нажали: подсвечены и раскрыты.
  Set<int> _focus = const {};

  @override
  bool get wantKeepAlive => true;

  bool get _tunnelUp => widget.homeController.state.tunnelUp;

  @override
  void initState() {
    super.initState();
    widget.homeController.addListener(_onHome);
    // §774 — готовые адреса из `diagnostics_targets.json`.
    unawaited(DiagnosticTargets.load().then((_) {
      if (mounted) setState(() {});
    }, onError: (_) {}));
  }

  @override
  void dispose() {
    widget.homeController.removeListener(_onHome);
    _stop();
    _urlCtrl.dispose();
    _headersCtrl.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onHome() {
    if (!mounted) return;
    // Туннель упал во время теста — тест прерван вместе с ядром.
    if (!_tunnelUp && _running) _stop();
    setState(() {});
  }

  Future<void> _run() async {
    final link = normalizeCheckUrl(_urlCtrl.text);
    if (link == null) {
      setState(() => _urlError = getLocalText.s("Enter an http or https URL"));
      return;
    }
    final headers = parseRequestHeaders(_headersCtrl.text);
    if (headers == null) return;
    FocusScope.of(context).unfocus();
    _stop();
    final trace = ConnectionTestTrace();
    setState(() {
      _urlError = null;
      _trace = trace;
      _runLink = link;
      _runDepth = _depth;
      _runApp = _packageName;
      _runFresh = _fresh;
      _running = true;
      _savedAt = null;
      _stagesEpoch++;
      _focus = const {};
    });
    _sub = _cc.connectionTest.listen((e) {
      if (!mounted || !identical(_trace, trace)) return;
      setState(() {
        trace.apply(e);
        if (trace.finished) {
          _running = false;
          final r = trace.result;
          if (r != null) {
            _reply = HttpReply.fromConnectionTest(r);
            // История тела и заголовков не хранит.
            trace.result = r.withoutReply();
          }
        }
      });
      if (trace.finished) {
        _sub?.cancel();
        _record(trace);
      }
    });
    final ok = await _cc.startConnectionTest(
      link: link,
      packageName: _packageName,
      depth: _depth,
      fresh: _fresh,
      userAgent: resolveAppUserAgent(),
      maxBytes: HttpReply.maxBytes,
      // §774 — заголовки из поля Headers.
      headers: headers,
    );
    if (!ok && mounted && identical(_trace, trace)) {
      setState(() {
        trace.transportError = getLocalText.s("VPN is not running");
        _running = false;
      });
      _sub?.cancel();
      _record(trace);
    }
  }

  void _stop() {
    _reply = null;
    _sub?.cancel();
    _sub = null;
    if (_running) {
      _cc.stopConnectionTest();
      _running = false;
      final t = _trace;
      if (t != null) _record(t);
    }
  }

  /// Закончившаяся проверка — в историю (только память процесса).
  void _record(ConnectionTestTrace t) {
    final (sev, text) = _summaryOf(t);
    UrlCheckHistory.instance.add(UrlCheckRecord(
      link: _runLink,
      depth: _runDepth,
      outcome: switch (sev) {
        BannerSeverity.success => UrlCheckOutcome.success,
        BannerSeverity.warning => UrlCheckOutcome.warning,
        BannerSeverity.error => UrlCheckOutcome.error,
        BannerSeverity.info => UrlCheckOutcome.stopped,
      },
      summary: text,
      at: DateTime.now(),
      packageName: _runApp,
      fresh: _runFresh,
      trace: t,
    ));
  }

  /// Адрес из ▾: только в поле, проверку запускает Run.
  void _pickLink(String link) {
    setState(() {
      _urlCtrl.text = link;
      _urlCtrl.selection = TextSelection.collapsed(offset: link.length);
      // §774 — готовая запись ставит свои заголовки; недавний адрес — нет.
      for (final c in DiagnosticTargets.cached?.urlChecks ??
          const <DiagnosticTarget>[]) {
        if (c.value == link) {
          _headersCtrl.text = formatRequestHeaders(c.headers);
          break;
        }
      }
      _urlError = null;
      _resetResult();
    });
    // Закрытие меню возвращает фокус полю и поднимает клавиатуру; печатать
    // нечего — снимаем фокус следующим кадром (как у полей с подсказками).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) FocusScope.of(context).unfocus();
    });
  }

  /// Строка истории: её результат и параметры наверху, без нового запроса.
  void _showSaved(UrlCheckRecord r) {
    FocusScope.of(context).unfocus();
    _stop();
    setState(() {
      _urlCtrl.text = r.link;
      _urlCtrl.selection = TextSelection.collapsed(offset: r.link.length);
      _urlError = null;
      _depth = r.depth;
      _packageName = r.packageName;
      _fresh = r.fresh;
      _trace = r.trace;
      _runLink = r.link;
      _runDepth = r.depth;
      _runApp = r.packageName;
      _runFresh = r.fresh;
      _stagesEpoch++;
      _focus = const {};
      _savedAt = r.at;
    });
    if (_scroll.hasClients) {
      _scroll.animateTo(0,
          duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    }
  }

  static String _hhmm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Widget? _urlSuffix() {
    final clear = _urlCtrl.text.isEmpty
        ? null
        : IconButton(
            tooltip: getLocalText.s("Clear"),
            icon: const Icon(Icons.clear),
            onPressed: () => setState(() {
              _urlCtrl.clear();
              _resetResult();
            }),
          );
    // §769 — комбобокс: ▾ всегда — готовые проверки, под чертой недавние.
    final recent = UrlCheckHistory.instance.links;
    final menu = PopupMenuButton<String>(
      tooltip: getLocalText.s("Presets"),
      icon: const Icon(Icons.arrow_drop_down),
      enabled: !_running,
      position: PopupMenuPosition.under,
      onSelected: _pickLink,
      itemBuilder: (ctx) => <PopupMenuEntry<String>>[
        for (final c in DiagnosticTargets.cached?.urlChecks ??
            const <DiagnosticTarget>[])
          PopupMenuItem<String>(
            value: c.value,
            child: Text(
              getLocalText.s(c.label),
              style: const TextStyle(fontSize: 13),
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
            ),
          ),
        if (recent.isNotEmpty) const PopupMenuDivider(),
        for (final link in recent)
          PopupMenuItem<String>(
            value: link,
            child: Text(
              link,
              style: const TextStyle(fontSize: 13),
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
            ),
          ),
      ],
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [?clear, menu],
    );
  }

  Widget _historyRow(BuildContext context, UrlCheckRecord r) {
    final sev = switch (r.outcome) {
      UrlCheckOutcome.success => BannerSeverity.success,
      UrlCheckOutcome.warning => BannerSeverity.warning,
      UrlCheckOutcome.error => BannerSeverity.error,
      UrlCheckOutcome.stopped => BannerSeverity.info,
    };
    final color = bannerIconColor(context, sev);
    final theme = Theme.of(context);
    return InkWell(
      onTap: _running ? null : () => _showSaved(r),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Icon(
              switch (r.outcome) {
                UrlCheckOutcome.success => Icons.check_circle,
                UrlCheckOutcome.warning => Icons.warning_amber_rounded,
                UrlCheckOutcome.error => Icons.error,
                UrlCheckOutcome.stopped => Icons.stop_circle_outlined,
              },
              size: 20,
              color: color,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    r.link,
                    style: theme.textTheme.bodyMedium,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                  Text(
                    // Время первым: длинный текст ошибки режется с конца.
                    '${_hhmm(r.at)} · ${r.summary}',
                    style: theme.textTheme.bodySmall?.copyWith(color: color),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Результат относится к параметрам своего прогона: смена любого из них
  /// снимает дерево и останавливает идущую проверку.
  void _resetResult() {
    _stop();
    _trace = null;
    _savedAt = null;
    _stagesEpoch++;
    _focus = const {};
  }

  Future<void> _pickApp() async {
    final res = await Navigator.of(context).push<AppPickerResult>(
      MaterialPageRoute(
        builder: (_) => AppPickerScreen(
          selected: {if (_packageName.isNotEmpty) _packageName},
        ),
      ),
    );
    if (res == null || !mounted) return;
    // Пикер множественный: берём добавленное, иначе единственное оставшееся.
    final added = res.packages.where((p) => p != _packageName).toList();
    final picked = added.isNotEmpty
        ? added.last
        : (res.packages.isEmpty ? '' : res.packages.first);
    if (picked == _packageName) return;
    setState(() {
      _packageName = picked;
      _resetResult();
    });
  }

  String _appLabel(String pkg) {
    AppInfoCache.ensure(pkg);
    final info = AppInfoCache.of(pkg);
    return (info == null || info.appName.isEmpty) ? pkg : info.appName;
  }

  Future<void> _copy() async {
    final t = _trace;
    if (t == null) return;
    await Clipboard.setData(
      ClipboardData(
        text: traceToText(t, link: _runLink, app: _runApp, depth: _runDepth),
      ),
    );
    showSnack(getLocalText.s("Copied to clipboard"));
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final cs = Theme.of(context).colorScheme;
    final trace = _trace;
    final history = UrlCheckHistory.instance.items;
    final savedAt = _savedAt;
    return ListView(
      controller: _scroll,
      padding: const EdgeInsets.all(16).withSafeBottom(context),
      children: [
        TextField(
          controller: _urlCtrl,
          keyboardType: TextInputType.url,
          autocorrect: false,
          textInputAction: TextInputAction.go,
          onSubmitted: (_) {
            if (_tunnelUp && !_running) _run();
          },
          onChanged: (_) => setState(() {
            _urlError = null;
            _resetResult();
          }),
          decoration: InputDecoration(
            suffixIcon: _urlSuffix(),
            labelText: getLocalText.s("URL"),
            hintText: getLocalText.s("example.com or https://…"),
            errorText: _urlError,
            border: const OutlineInputBorder(),
            isDense: true,
          ),
        ),
        RequestHeadersField(
          controller: _headersCtrl,
          enabled: !_running,
          padding: const EdgeInsets.only(top: 4),
          onChanged: () => setState(() {}),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Text(
              getLocalText.s("App"),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: _packageName.isEmpty
                    ? TextButton.icon(
                        onPressed: _running ? null : _pickApp,
                        icon: const Icon(Icons.apps, size: 18),
                        label: Text(getLocalText.s("Any app")),
                      )
                    : InputChip(
                        label: Text(
                          _appLabel(_packageName),
                          overflow: TextOverflow.ellipsis,
                        ),
                        onPressed: _running ? null : _pickApp,
                        onDeleted: _running
                            ? null
                            : () => setState(() {
                                  _packageName = '';
                                  _resetResult();
                                }),
                      ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        SegmentedButton<ConnectionTestDepth>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(
              value: ConnectionTestDepth.http,
              label: Text(getLocalText.s("Full")),
            ),
            ButtonSegment(
              value: ConnectionTestDepth.connect,
              label: Text(getLocalText.s("Connect")),
            ),
            ButtonSegment(
              value: ConnectionTestDepth.route,
              label: Text(getLocalText.s("Route")),
            ),
            ButtonSegment(
              value: ConnectionTestDepth.dns,
              label: Text(getLocalText.s("DNS")),
            ),
          ],
          selected: {_depth},
          onSelectionChanged: _running
              ? null
              : (s) => setState(() {
                    _depth = s.first;
                    _resetResult();
                  }),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(getLocalText.s("From scratch")),
          subtitle: Text(
            getLocalText.s("Bypass DNS cache and open new connections"),
          ),
          value: _fresh,
          onChanged: _running
              ? null
              : (v) => setState(() {
                    _fresh = v;
                    _resetResult();
                  }),
        ),
        const SizedBox(height: 4),
        FilledButton.icon(
          onPressed:
              _running
                  ? () => setState(_stop)
                  : (_tunnelUp && parseRequestHeaders(_headersCtrl.text) != null
                      ? _run
                      : null),
          icon: Icon(_running ? Icons.stop : Icons.play_arrow),
          label: Text(
            _running ? getLocalText.s("Stop") : getLocalText.s("Run"),
          ),
        ),
        if (!_tunnelUp && !_running)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              getLocalText.s("Start VPN to run a check"),
              textAlign: TextAlign.center,
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
          ),
        if (trace != null) ...[
          const SizedBox(height: 16),
          _summary(context, trace),
          if (savedAt != null)
            Padding(
              padding: const EdgeInsets.only(left: 32, bottom: 4),
              child: Text(
                getLocalText.s("Saved result from %s", _hhmm(savedAt)),
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
          for (final f in trace.result?.findings ?? const <TestFinding>[])
            _finding(context, f),
          const SizedBox(height: 8),
          ConnectionTestStages(
            key: ValueKey(_stagesEpoch),
            trace: trace,
            running: _running,
            focus: _focus,
          ),
          if (savedAt == null && _runDepth == ConnectionTestDepth.http)
            ..._replyBlock(context),
        ],
        if (history.isNotEmpty) ...[
          const SizedBox(height: 24),
          Text(
            getLocalText.s("History"),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 4),
          for (final r in history) _historyRow(context, r),
        ],
      ],
    );
  }

  /// §769 — блок Response: что ответил сервер на запрос самого теста.
  List<Widget> _replyBlock(BuildContext context) {
    final reply = _reply;
    if (reply == null) return const [];
    final theme = Theme.of(context);
    return [
      const SizedBox(height: 16),
      Text(
        getLocalText.s("Response"),
        key: const ValueKey('url-check-reply'),
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.primary,
          fontWeight: FontWeight.bold,
        ),
      ),
      const Divider(),
      HttpReplyView(reply: reply, collapseBody: true),
    ];
  }

  /// Уровень и текст строки итога; без контекста — пишется и в историю.
  (BannerSeverity, String) _summaryOf(ConnectionTestTrace t) {
    final r = t.result;
    final root = t.rootStage;
    late final BannerSeverity sev;
    late final String text;
    if (t.transportError.isNotEmpty) {
      sev = BannerSeverity.error;
      text = t.transportError;
    } else if (r == null) {
      sev = BannerSeverity.info;
      text = _running ? getLocalText.s("Running…") : getLocalText.s("Stopped");
    } else if (r.error.isNotEmpty) {
      sev = BannerSeverity.error;
      text = r.error == 'busy'
          ? getLocalText.s("Too many checks running, try again")
          : r.error;
    } else if (root != null) {
      sev = BannerSeverity.error;
      text = getLocalText.s(
        "Failed at %s: %s",
        '${root.kind} ${root.subject}'.trim(), // l10n-exempt: core identifiers
        root.error,
      );
    } else if (_runDepth == ConnectionTestDepth.http && r.httpStatus == 0) {
      // Путь не оборвался, а ответа сайта нет: ядро не довело обмен.
      sev = BannerSeverity.warning;
      text = getLocalText.s("No HTTP response · %d ms", r.elapsedMs);
    } else {
      sev = BannerSeverity.success;
      text = _runDepth == ConnectionTestDepth.http
          ? getLocalText.s("HTTP %d · %d ms", r.httpStatus, r.elapsedMs)
          : getLocalText.s("Completed · %d ms", r.elapsedMs);
    }
    return (sev, text);
  }

  Widget _summary(BuildContext context, ConnectionTestTrace t) {
    final r = t.result;
    final (sev, text) = _summaryOf(t);
    final truncated = r?.stagesTruncated == true;
    final color = bannerIconColor(context, sev);
    return Row(
      children: [
        Icon(
            switch (sev) {
              BannerSeverity.success => Icons.check_circle,
              BannerSeverity.error => Icons.error,
              BannerSeverity.warning => Icons.warning_amber_rounded,
              _ => _running ? Icons.hourglass_top : Icons.stop_circle_outlined,
            },
            color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            truncated ? '$text · ${getLocalText.s("trace truncated")}' : text,
            style: Theme.of(
              context,
            ).textTheme.titleSmall?.copyWith(color: color),
          ),
        ),
        IconButton(
          tooltip: getLocalText.s("Copy"),
          icon: const Icon(Icons.copy, size: 20),
          onPressed: t.isEmpty ? null : _copy,
        ),
      ],
    );
  }

  Widget _finding(BuildContext context, TestFinding f) {
    final sev = switch (f.level) {
      FindingLevel.problem => BannerSeverity.error,
      FindingLevel.warning => BannerSeverity.warning,
      FindingLevel.info => BannerSeverity.info,
    };
    final text = findingText(f.code);
    final attrs = f.attrs.map((a) => '${a.key}=${a.value}').join(', ');
    final ids = f.stages.toSet();
    final focused = ids.isNotEmpty &&
        _focus.length == ids.length &&
        _focus.containsAll(ids);
    return InkWell(
      onTap: ids.isEmpty
          ? null
          : () => setState(() => _focus = focused ? const {} : ids),
      child: Container(
        color: focused
            ? Theme.of(
                context,
              ).colorScheme.tertiaryContainer.withValues(alpha: 0.5)
            : null,
        padding: const EdgeInsets.only(top: 4, bottom: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              switch (sev) {
                BannerSeverity.error => Icons.report,
                BannerSeverity.warning => Icons.warning_amber,
                _ => Icons.info_outline,
              },
              size: 18,
              color: bannerIconColor(context, sev),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: text ?? f.code),
                    if (attrs.isNotEmpty)
                      TextSpan(
                        text: '\n$attrs',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

}


/// §687 — текст находки по коду ядра (SPEC 139 §6); null — код неизвестен,
/// показывается как есть.
String? findingText(String code) => switch (code) {
      'excluded_from_vpn' => getLocalText.s(
          "This app does not go through the VPN. The path shown is hypothetical",
        ),
      'resolve_via_rules_in_source_context' => getLocalText.s(
          "The server address is resolved by DNS rules for this app; for another app the path may differ",
        ),
      'dependency_outside_route' => getLocalText.s(
          "The path depends on a server that is not on the route",
        ),
      'resolve_cycle' => getLocalText.s(
          "Resolve cycle: a server address is resolved through itself",
        ),
      'ip_rules_not_evaluated' => getLocalText.s(
          "IP rules were not evaluated: the address is unknown",
        ),
      'fakeip_not_persisted' => getLocalText.s(
          "Fake IP is not kept across restarts: apps with cached addresses fail after a restart",
        ),
      'fakeip_pool_wrapped' => getLocalText.s(
          "The fake IP pool wraps faster than the answer TTL: an old address may now belong to another domain",
        ),
      'fakeip_unknown_address' => getLocalText.s(
          "The address is in the fake IP range but has no record",
        ),
      'fakeip_address_reassigned' => getLocalText.s(
          "The address now belongs to another domain",
        ),
      'fakeip_ipv6_without_tun_ipv6' => getLocalText.s(
          "IPv6 fake IP is returned, but the tunnel has no IPv6 address",
        ),
      'https_query_rejected' => getLocalText.s(
          "HTTPS DNS queries are rejected: no ECH and no ALPN hints for the app",
        ),
      'quic_rejected' => getLocalText.s(
          "UDP 443 is rejected: browsers fall back to TCP",
        ),
      'reality_not_recognized' => getLocalText.s(
          "The REALITY server did not recognize the client: check public key, short ID, server name",
        ),
      'failed_after_no_ack' => getLocalText.s(
          "The connection broke after an unconfirmed step: wrong UUID or password, the server cannot reach the target, or large packets are lost",
        ),
      'partially_reused' => getLocalText.s(
          "Some steps were reused: this does not prove the path comes up from scratch",
        ),
      _ => null,
    };
