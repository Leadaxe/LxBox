import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../config/consts.dart' show kDirectOutboundTag;
import '../../controllers/home_controller.dart';
import '../../services/app_info_cache.dart';
import '../../services/diagnostics/connection_test.dart';
import '../../services/diagnostics/diagnostic_check.dart';
import '../../services/diagnostics/http_reply.dart';
import '../../services/diagnostics/route_check.dart';
import '../../services/diagnostics/url_check_history.dart';
import '../../services/format_utils.dart' show formatSize;
import '../../services/l10n/locale_controller.dart';
import '../../services/rule_name_resolver.dart';
import '../../services/subscription/user_agent.dart';
import '../../services/usage_stats/usage_events.dart';
import '../../widgets/ui_helpers.dart';
import '../../vpn/cc_channel.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/banner_palette.dart';
import '../../widgets/blocks.dart';
import '../../widgets/connection_test_stages.dart';
import '../../widgets/diagnostics_history_view.dart';
import '../../widgets/http_reply_view.dart';
import '../../widgets/request_headers_field.dart';
import '../../widgets/safe_bottom.dart';
import '../app_picker_screen.dart';
import 'tool_parts.dart';

/// §687, задача 822 — проверка адреса: по кнопке — куда он пойдёт
/// (`MatchRoute` ядра) и, если глубина велит, открывается ли (активный тест
/// ядра, SPEC 139). Дерево стадий приходит потоком; один тест за раз.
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

  /// Куда пойдёт адрес, по ответу ядра; `null` — не спрашивали.
  RouteCheck? _route;

  /// Каким путём пошло соединение теста; `null` — ядро его не выбрало.
  RouteCheck? _went;
  bool _routing = false;

  /// Номер проверки: ответ прежней не показывается.
  int _runNo = 0;
  Map<String, String> _names = const {};

  /// Что человек сам раскрыл (`true`) или свернул: до новой проверки это
  /// главнее раскрытия из-за причины отказа.
  final Map<UrlCheckStep, bool> _userOpen = {};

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
    _wasUp = _tunnelUp;
    widget.homeController.addListener(_onHome);
    unawaited(loadDirectionNames().then((n) {
      if (mounted) setState(() => _names = n);
    }));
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

  bool _wasUp = false;

  void _onHome() {
    if (!mounted) return;
    // Туннель упал во время теста — тест прерван вместе с ядром.
    if (!_tunnelUp && _running) _stop();
    if (_wasUp != _tunnelUp) {
      _wasUp = _tunnelUp;
      if (_savedAt == null) _route = _went = null;
    }
    setState(() {});
  }

  Future<void> _run() async {
    final link = normalizeCheckUrl(_urlCtrl.text);
    if (link == null) {
      setState(() => _urlError = getLocalText.s("Enter an http or https URL"));
      return;
    }
    final headers = parseRequestHeaders(_headersCtrl.text);
    if (headers == null || !_tunnelUp || _running) return;
    FocusScope.of(context).unfocus();
    usageEvent(2003); // статистика: запуск диагностики
    final depth = _depth;
    setState(() {
      _resetResult();
      _urlError = null;
      _runLink = link;
      _runDepth = depth;
      _runApp = _packageName;
      _runFresh = _fresh;
      _running = true;
      _routing = depth != ConnectionTestDepth.dns;
    });
    final run = _runNo;
    if (_routing) {
      final route = await findRoute(link,
          app: _runApp, config: widget.homeController.state.activeModel);
      if (!mounted || run != _runNo) return;
      setState(() {
        _routing = false;
        _route = route;
      });
      if (depth == ConnectionTestDepth.route) {
        setState(() {
          _running = false;
          if (route == null) {
            _trace = ConnectionTestTrace()
              ..transportError = getLocalText.s("VPN is not running");
          }
        });
        _record(_trace);
        return;
      }
    }
    final trace = ConnectionTestTrace();
    setState(() => _trace = trace);
    _sub = _cc.connectionTest.listen((e) {
      if (!mounted || !identical(_trace, trace)) return;
      setState(() {
        trace.apply(e);
        if (_runDepth != ConnectionTestDepth.dns) {
          _went = routeOfTrace(trace,
              planned: _route, config: widget.homeController.state.activeModel);
        }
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
      packageName: _runApp,
      depth: depth,
      fresh: _runFresh,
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
    _runNo++;
    _routing = false;
    if (_running) {
      _running = false;
      final t = _trace;
      if (t != null) {
        _cc.stopConnectionTest();
        _record(t);
      }
    }
  }

  /// Закончившаяся проверка — в историю (только память процесса).
  void _record(ConnectionTestTrace? t) {
    final (sev, text) = t == null ? _routeSummary(_route!) : _summaryOf(t);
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
      route: _route,
      went: _went,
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
    setState(() {
      _resetResult();
      _urlCtrl.text = r.link;
      _urlCtrl.selection = TextSelection.collapsed(offset: r.link.length);
      _urlError = null;
      _depth = r.depth;
      _packageName = r.packageName;
      _fresh = r.fresh;
      _trace = r.trace;
      _route = r.route;
      _went = r.went;
      _runLink = r.link;
      _runDepth = r.depth;
      _runApp = r.packageName;
      _runFresh = r.fresh;
      _savedAt = r.at;
    });
    if (_scroll.hasClients) {
      _scroll.animateTo(0,
          duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    }
  }

  Widget _presets() {
    // §769 — комбобокс: ▾ всегда — готовые проверки, под чертой недавние.
    final recent = UrlCheckHistory.instance.links;
    return PopupMenuButton<String>(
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
  }

  /// Результат относится к параметрам своего прогона: смена любого из них
  /// снимает дерево и останавливает идущую проверку.
  void _resetResult() {
    _stop();
    _trace = null;
    _route = _went = null;
    _savedAt = null;
    _stagesEpoch++;
    _focus = const {};
    _userOpen.clear();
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
        text: traceToText(t,
            link: _runLink,
            app: _runApp,
            depth: _runDepth,
            note: routeDifference(_route, _went)),
      ),
    );
    showSnack(getLocalText.s("Copied to clipboard"));
  }

  String _name(String tag) => tag == kDirectOutboundTag
      ? getLocalText.s("Directly")
      : _names[tag] ?? tag;

  static String _depthName(ConnectionTestDepth d) => switch (d) {
        ConnectionTestDepth.http => getLocalText.s("Full"),
        ConnectionTestDepth.connect => getLocalText.s("Connection only"),
        ConnectionTestDepth.route => getLocalText.s("Route"),
        ConnectionTestDepth.dns => getLocalText.s("DNS"),
      };

  static String _depthAbout(ConnectionTestDepth d) => switch (d) {
        ConnectionTestDepth.http =>
          getLocalText.s("Opens the site and shows its answer"),
        ConnectionTestDepth.connect =>
          getLocalText.s("Does not open the site: only connects to the server"),
        ConnectionTestDepth.route =>
          getLocalText.s("Does not open the site: only the rule and the server"),
        ConnectionTestDepth.dns =>
          getLocalText.s("Does not open the site: only the DNS answer"),
      };

  Future<void> _pickDepth() async {
    final picked = await showAppBottomSheet<ConnectionTestDepth>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (ctx) => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 16),
        children: [
          BlockTitle(getLocalText.s("Depth")),
          Block(children: [
            for (final d in const [
              ConnectionTestDepth.http,
              ConnectionTestDepth.connect,
              ConnectionTestDepth.route,
              ConnectionTestDepth.dns,
            ])
              BlockPickRow(
                title: _depthName(d),
                subtitle: _depthAbout(d),
                selected: d == _depth,
                onTap: () => Navigator.of(ctx).pop(d),
              ),
          ]),
        ],
      ),
    );
    if (picked == null || picked == _depth || !mounted) return;
    setState(() {
      _depth = picked;
      _resetResult();
    });
  }

  Future<void> _editHeaders() async {
    await showAppBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (_) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: RequestHeadersField(
            controller: _headersCtrl, initiallyOpen: true),
      ),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final trace = _trace;
    final history = UrlCheckHistory.instance.items;
    final headers = parseRequestHeaders(_headersCtrl.text);
    return ListView(
      controller: _scroll,
      padding: const EdgeInsets.only(bottom: 16).withSafeBottom(context),
      children: [
        const SizedBox(height: 8),
        Block(children: [
          ToolField(
            controller: _urlCtrl,
            label: getLocalText.s("Site"),
            hint: getLocalText.s("example.com or https://…"),
            error: _urlError,
            suffix: _presets(),
            onSubmitted: _run,
            onChanged: (_) => setState(() {
              _urlError = null;
              _resetResult();
            }),
          ),
          BlockValueRow(
            title: getLocalText.s("App"),
            value: _packageName.isEmpty
                ? getLocalText.s("Any app")
                : _appLabel(_packageName),
            subtitle: getLocalText.s("Rules may depend on the app"),
            onTap: _running ? null : _pickApp,
          ),
          if (_packageName.isNotEmpty && !_running)
            BlockRow(
              title: getLocalText.s("Any app"),
              titleColor: Theme.of(context).colorScheme.primary,
              onTap: () => setState(() {
                _packageName = '';
                _resetResult();
              }),
            ),
        ]),
        if (_routing || _route != null || _went != null)
          ..._whereItGoes(context, trace),
        if (trace != null)
          ..._result(context, trace)
        else if (_savedAt case final at?)
          SavedResultNote(
              at: at, padding: const EdgeInsets.fromLTRB(24, 8, 24, 0)),
        BlockTitle(getLocalText.s("Check")),
        Block(children: [
          BlockValueRow(
            title: getLocalText.s("Depth"),
            value: _depthName(_depth),
            onTap: _running ? null : _pickDepth,
          ),
          BlockValueRow(
            title: getLocalText.s("Headers"),
            value: '${headers?.length ?? '!'}', // l10n-exempt: a number
            subtitle: RequestHeadersField.errorFor(_headersCtrl.text),
            onTap: _running ? null : _editHeaders,
          ),
          BlockSwitchRow(
            title: getLocalText.s("From scratch"),
            subtitle:
                getLocalText.s("Bypass DNS cache and open new connections"),
            hintLines: 5,
            value: _fresh,
            onChanged: _running
                ? null
                : (v) => setState(() {
                      _fresh = v;
                      _resetResult();
                    }),
          ),
        ]),
        BlockMainButton(
          label: _running
              ? getLocalText.s("Stop the check")
              : trace == null && _route == null
                  ? getLocalText.s("Check the site")
                  : getLocalText.s("Check again"),
          onPressed: _running
              ? () => setState(_stop)
              : _tunnelUp && headers != null
                  ? _run
                  : null,
        ),
        if (!_tunnelUp && !_running)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
            child: Text(
              getLocalText.s("Start VPN to run a check"),
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ),
        // §778 — общий с STUN и Network Quality блок истории.
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: DiagnosticsHistoryBlock(
            rows: [
              for (final r in history)
                HistoryRowData(
                    title: r.link,
                    summary: r.summary,
                    at: r.at,
                    outcome: r.outcome),
            ],
            onTap: _running ? null : (i) => _showSaved(history[i]),
          ),
        ),
      ],
    );
  }

  /// Блок «Куда пойдёт». После соединения — путь, которым оно пошло, а
  /// подробности выбора пути — под стрелкой первой строки.
  List<Widget> _whereItGoes(BuildContext context, ConnectionTestTrace? trace) {
    final r = _went ?? _route;
    final part =
        trace == null ? null : urlCheckSteps(trace)[UrlCheckStep.route];
    final open =
        part != null && _stepOpen(trace!, UrlCheckStep.route, part);
    final onTap =
        part == null ? null : () => _toggleStep(UrlCheckStep.route, open);
    final arrow = part == null
        ? null
        : Icon(open ? Icons.expand_less : Icons.expand_more, size: 20);
    final details = [
      if (open) _stepDetails(UrlCheckStep.route, part),
    ];
    return [
      BlockTitle(getLocalText.s("Where it goes")),
      Block(children: [
        if (r == null)
          BlockRow(
              title: getLocalText.s("Finding the way…"),
              trailing: const ToolSpinner())
        else ...[
          if (r.error.isNotEmpty)
            BlockRow(
              title: getLocalText.s("Could not find the way"),
              subtitle: r.error,
              titleColor: blockToneColor(context, BlockTone.error),
              trailing: arrow,
              onTap: onTap,
            )
          else
            BlockRow(
              title: _wayName(r),
              subtitle: _wayPath(r),
              titleColor:
                  r.blocked ? blockToneColor(context, BlockTone.error) : null,
              trailing: arrow,
              onTap: onTap,
            ),
          ...details,
          if (r.hasRule) ..._way(r),
        ],
      ]),
      // QA задачи 790 — на Connect тест не шлёт данных: sniff не видит SNI,
      // правило по домену не совпадает (решение AI PM, текст его).
      if (_runDepth == ConnectionTestDepth.connect && trace != null)
        Padding(
          key: const ValueKey('url-check-connect-domain-note'),
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
          child: Text(
              getLocalText.s(
                  "A connection alone sends no data, so rules by domain are not matched. Use Full to see the route of a domain rule."),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ),
    ];
  }

  static String _wayName(RouteCheck r) => r.blocked
      ? getLocalText.s("Blocked")
      : r.direct
          ? getLocalText.s("Directly, without VPN")
          : getLocalText.s("Through VPN");

  String? _wayPath(RouteCheck r) => r.path.isEmpty || r.direct
      ? null
      : [for (final h in r.path) _name(h.tag)].join(' → ');

  /// Блокировка — работа правила, а не сбой. Имя — как в строке «Правило».
  static String _blockedText(RouteCheck r) {
    final text = r.ruleText ?? '';
    final name = text.isEmpty || text.startsWith('route[')
        ? 'final'
        : RuleNameResolver.I.resolve(text);
    return name == 'final' // l10n-exempt: a word of the core
        ? getLocalText.s("Blocked by a rule")
        : getLocalText.s("Blocked by the rule “%s”", name);
  }

  /// Соединение остановило правило, до сайта дело не дошло.
  bool _blockedBy(ConnectionTestTrace t) =>
      (_went?.blocked ?? false) &&
      (t.rootStage == null || t.rootStage!.kind == 'route');

  (BannerSeverity, String) _routeSummary(RouteCheck r) {
    if (r.blocked) return (BannerSeverity.error, _blockedText(r));
    if (r.error.isNotEmpty) return (BannerSeverity.error, r.error);
    return (
      BannerSeverity.success,
      [_wayName(r), ?_wayPath(r)].join(' · '),
    );
  }

  List<Widget> _way(RouteCheck r) {
    final others = [
      for (final s in r.ruleSets)
        if (s != r.ruleSet) s,
    ];
    return [
      BlockValueRow(
        title: getLocalText.s("Rule"),
        value: r.isFinal
            ? getLocalText.s("By default")
            : RuleNameResolver.I.resolve(r.ruleText!),
        subtitle: r.isFinal ? getLocalText.s("No rule matched") : r.ruleText,
      ),
      if (r.ruleSet != null || others.isNotEmpty)
        BlockValueRow(
          title: getLocalText.s("Rule set"),
          value: r.ruleSet ?? '—',
          subtitle: others.isEmpty
              ? null
              : r.ruleSet == null
                  ? getLocalText.s(
                      "The rule matched without a set. It is also in: %s",
                      others.join(', '))
                  : getLocalText.s("Also in: %s", others.join(', ')),
        ),
      if (r.addresses.isNotEmpty || r.dnsError.isNotEmpty)
        BlockValueRow(
          title: getLocalText.s("Address from DNS"),
          value: r.addresses.firstOrNull ?? '—',
          subtitle: r.dnsError.isNotEmpty
              ? coreReasonText(r.dnsError)
              : r.dnsServer == null
                  ? null
                  : getLocalText.s("%s answered", r.dnsServer!),
        ),
      for (final x in r.notEvaluated)
        BlockRow(
          title: getLocalText.s(
              "Cannot be checked: %s", RuleNameResolver.I.resolve(x.rule)),
          subtitle: coreReasonText(x.reason),
        ),
    ];
  }

  /// Итог словом, этапы строками, находки, ответ сайта.
  List<Widget> _result(BuildContext context, ConnectionTestTrace trace) {
    final savedAt = _savedAt;
    // Путь показывает блок «Куда пойдёт»; на глубине DNS важен только адрес.
    final steps = urlCheckSteps(trace)
      ..removeWhere((s, _) =>
          s == UrlCheckStep.route ||
          _blockedBy(trace) && s != UrlCheckStep.dns ||
          _runDepth == ConnectionTestDepth.dns && s != UrlCheckStep.dns);
    final ms = stepTimes(steps);
    final findings = [
      for (final f in trace.result?.findings ?? const <TestFinding>[])
        if (!_blockedBy(trace) || !repeatsBlock(f, trace)) f,
    ];
    return [
      _summary(context, trace),
      if (savedAt != null)
        SavedResultNote(
            at: savedAt, padding: const EdgeInsets.fromLTRB(24, 0, 24, 8)),
      if (steps.isNotEmpty)
        Block(children: [
          for (final e in steps.entries)
            ..._step(context, trace, e.key, e.value, ms[e.key]!),
        ]),
      if (findings.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [for (final f in findings) _finding(context, f)],
          ),
        ),
    ];
  }

  static String _stepName(UrlCheckStep s) => switch (s) {
        UrlCheckStep.route => getLocalText.s("Route"),
        UrlCheckStep.dns => getLocalText.s("DNS"),
        UrlCheckStep.connection => getLocalText.s("Connection"),
        UrlCheckStep.tls => 'TLS', // l10n-exempt: a protocol
        UrlCheckStep.reply => getLocalText.s("Response"),
      };

  /// Этап с причиной отказа или выбранной находкой раскрыт сам, пока человек
  /// не раскрыл или не свернул его нажатием.
  bool _stepOpen(
      ConnectionTestTrace trace, UrlCheckStep step, ConnectionTestTrace part) {
    final cause = trace.result != null &&
        part.stage(trace.result!.rootCause) != null &&
        !_blockedBy(trace);
    final focused = _focus.any((id) => part.stage(id) != null);
    return _userOpen[step] ?? (cause || focused);
  }

  void _toggleStep(UrlCheckStep step, bool open) =>
      setState(() => _userOpen[step] = !open);

  /// Нажатие на находку подсвечивает её стадии и раскрывает их этап, даже
  /// свёрнутый раньше; повторное — снимает подсветку.
  void _focusStages(Set<int> ids, bool focused) => setState(() {
        _focus = focused ? const {} : ids;
        final trace = _trace;
        if (focused || trace == null) return;
        for (final e in urlCheckSteps(trace).entries) {
          if (ids.any((id) => e.value.stage(id) != null)) {
            _userOpen.remove(e.key);
          }
        }
      });

  /// Стадии ядра под строкой этапа.
  Widget _stepDetails(UrlCheckStep step, ConnectionTestTrace part) {
    final reply = step == UrlCheckStep.reply &&
            _savedAt == null &&
            _runDepth == ConnectionTestDepth.http
        ? _reply
        : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConnectionTestStages(
            key: ValueKey((_stagesEpoch, step)),
            trace: part,
            running: _running,
            focus: _focus,
          ),
          // §769 — что ответил сервер на запрос самого теста.
          if (reply != null)
            HttpReplyView(
                key: const ValueKey('url-check-reply'),
                reply: reply,
                collapseBody: true),
        ],
      ),
    );
  }

  List<Widget> _step(BuildContext context, ConnectionTestTrace trace,
      UrlCheckStep step, ConnectionTestTrace part, int ms) {
    final result = stepResult(trace, part);
    final open = _stepOpen(trace, step, part);
    return [
      ToolStepRow(
        title: _stepName(step),
        about: _stepAbout(step, trace, part),
        open: open,
        onTap: () => _toggleStep(step, open),
        state: result == StageResult.failed
            ? (text: getLocalText.s("Failed"), tone: BlockTone.error)
            : _running &&
                    part.stages.any((s) => s.result == StageResult.running)
                ? null
                : result == StageResult.ok
                    ? (
                        text: ms > 0
                            ? getLocalText.s("%d ms", ms)
                            : getLocalText.s("under 1 ms"),
                        tone: step == UrlCheckStep.reply &&
                                siteRefusalText(
                                        trace.result?.httpStatus ?? 0) !=
                                    null
                            ? BlockTone.warning
                            : BlockTone.ok,
                      )
                    : (text: '', tone: null),
      ),
      if (open) _stepDetails(step, part),
    ];
  }

  /// Главное об этапе одной строкой.
  String? _stepAbout(
      UrlCheckStep step, ConnectionTestTrace trace, ConnectionTestTrace part) {
    TestStage? first(String kind) =>
        part.stages.where((s) => s.kind == kind).firstOrNull;
    switch (step) {
      case UrlCheckStep.route:
        return null;
      case UrlCheckStep.dns:
        return dnsStepAnswer(part) ?? first('app_dns')?.subject;
      case UrlCheckStep.connection:
        final tag = first('dial')?.subject;
        return tag == null ? null : _name(tag);
      case UrlCheckStep.tls:
        return Uri.tryParse(_runLink)?.host;
      case UrlCheckStep.reply:
        final r = trace.result;
        return r == null || r.httpStatus == 0
            ? null
            : '${r.httpStatus} · ${formatSize(r.bodyBytes)}';
    }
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
    } else if (_blockedBy(t)) {
      sev = BannerSeverity.error;
      text = _blockedText(_went!);
    } else if (root != null) {
      sev = BannerSeverity.error;
      final step = urlCheckSteps(t)
          .entries
          .firstWhere((e) => e.value.stage(root.id) != null)
          .key;
      final failed = getLocalText.s("Failed at the step “%s”", _stepName(step));
      text = root.error.isEmpty
          ? failed
          : '$failed: ${coreErrorText(root.error)}';
    } else if (_runDepth == ConnectionTestDepth.http && r.httpStatus == 0) {
      // Путь не оборвался, а ответа сайта нет: ядро не довело обмен.
      sev = BannerSeverity.warning;
      text = getLocalText.s("No HTTP response · %d ms", r.elapsedMs);
    } else if (siteRefusalText(r.httpStatus) case final refusal?
        when _runDepth == ConnectionTestDepth.http) {
      // Связь есть, но человеку сайт не открылся.
      sev = BannerSeverity.warning;
      text = [
        refusal,
        getLocalText.s("%d ms", r.elapsedMs),
      ].join(' · ');
    } else {
      sev = BannerSeverity.success;
      text = _runDepth == ConnectionTestDepth.http
          ? getLocalText.s(
              "Opens · HTTP %d · %d ms", r.httpStatus, r.elapsedMs)
          : getLocalText.s("Completed · %d ms", r.elapsedMs);
    }
    return (sev, text);
  }

  Widget _summary(BuildContext context, ConnectionTestTrace t) {
    final r = t.result;
    final (sev, text) = _summaryOf(t);
    final shown = [
      text,
      if (r?.stagesTruncated == true) getLocalText.s("trace truncated"),
    ].join(' · ');
    final copy = IconButton(
      tooltip: getLocalText.s("Copy"),
      icon: const Icon(Icons.copy, size: 20),
      onPressed: t.isEmpty ? null : _copy,
    );
    return switch (sev) {
      BannerSeverity.info => BlockTitle(shown, trailing: copy),
      _ => ToolVerdict(
          shown,
          switch (sev) {
            BannerSeverity.success => BlockTone.ok,
            BannerSeverity.warning => BlockTone.warning,
            _ => BlockTone.error,
          },
          trailing: copy),
    };
  }

  Widget _finding(BuildContext context, TestFinding f) {
    final sev = switch (f.level) {
      FindingLevel.problem => BannerSeverity.error,
      FindingLevel.warning => BannerSeverity.warning,
      FindingLevel.info => BannerSeverity.info,
    };
    final text = findingText(f.code);
    final details = findingDetails(f, nameOf: _name).join('\n');
    final ids = f.stages.toSet();
    final focused = ids.isNotEmpty &&
        _focus.length == ids.length &&
        _focus.containsAll(ids);
    return InkWell(
      onTap: ids.isEmpty
          ? null
          : () => _focusStages(ids, focused),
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
                    if (details.isNotEmpty)
                      TextSpan(
                        text: '\n$details',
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

/// Этапы итога по порядку показа.
enum UrlCheckStep { route, dns, connection, tls, reply }

/// Стадии ядра по этапам: стадия попадает туда, куда её корневой предок.
Map<UrlCheckStep, ConnectionTestTrace> urlCheckSteps(ConnectionTestTrace t) {
  final out = <UrlCheckStep, ConnectionTestTrace>{};
  for (final s in t.stages) {
    var root = s;
    for (var i = 0; i < 64 && root.parent != 0 && root.parent != root.id; i++) {
      final up = t.stage(root.parent);
      if (up == null) break;
      root = up;
    }
    final step = switch (root.kind) {
      'route' || 'group' || 'chain' => UrlCheckStep.route,
      'app_dns' => UrlCheckStep.dns,
      'target_tls' => UrlCheckStep.tls,
      'first_byte' || 'http' => UrlCheckStep.reply,
      _ => UrlCheckStep.connection,
    };
    (out[step] ??= ConnectionTestTrace()..result = t.result).applyStage(s);
  }
  return {
    for (final step in UrlCheckStep.values) step: ?out[step],
  };
}

/// Адрес от DNS и сервер, который ответил: `198.51.100.10 · cf`; `null` —
/// адреса в ответах нет.
String? dnsStepAnswer(ConnectionTestTrace part) {
  final record = RegExp(r'(?:^|\s)(?:A|AAAA) \d+ (\S+)$');
  final queries = part.stages.where((s) => s.kind == 'app_dns').toList();
  // Приложение берёт IPv4, если он есть.
  for (final type in const ['A', 'AAAA']) {
    for (final q in queries.where((s) => s.attr('type') == type)) {
      for (final a in q.attrsOf('answer')) {
        final address = record.firstMatch(a)?.group(1);
        if (address == null) continue;
        final server = part.stages
            .where((s) => s.kind == 'dns' && s.parent == q.id)
            .lastOrNull
            ?.subject;
        return [
          address,
          ?server,
          if (q.attr('source') == 'cache') getLocalText.s("from cache"),
        ].join(' · ');
      }
    }
  }
  return null;
}

/// Чем кончился этап, по его верхним стадиям: `failed` — хоть одна упала, `ok` —
/// прошёл, `skipped` — до него не дошло. Адрес открылся — неудачные попытки по
/// дороге (второй запрос DNS, запасное соединение) отказом не считаются. DNS дал
/// адрес — этап прошёл, что бы ни ответили запросы других типов.
StageResult stepResult(ConnectionTestTrace trace, ConnectionTestTrace part) {
  if (dnsStepAnswer(part) != null) return StageResult.ok;
  final r = trace.result;
  if (r != null && part.stage(r.rootCause) != null) return StageResult.failed;
  final passed = r != null && r.error.isEmpty && r.rootCause == 0;
  final top = [
    for (final s in part.stages)
      if (s.parent == 0 || part.stage(s.parent) == null) s.result,
  ];
  if (!passed && top.contains(StageResult.failed)) return StageResult.failed;
  const done = {StageResult.ok, StageResult.reused, StageResult.noAck};
  return passed || top.any(done.contains)
      ? StageResult.ok
      : StageResult.skipped;
}

/// Сколько занял каждый этап. Ядро ведёт этапы с перекрытием: рукопожатие TLS
/// начинается сразу, и пока идёт соединение, оно ждёт. Общее время достаётся
/// этапу, который раньше по порядку, поэтому сумма не больше всего времени.
Map<UrlCheckStep, int> stepTimes(Map<UrlCheckStep, ConnectionTestTrace> steps) {
  final busy = <(int, int)>[];
  final out = <UrlCheckStep, int>{};
  for (final MapEntry(key: step, value: part) in steps.entries) {
    int? from;
    var to = 0;
    for (final s in part.stages) {
      if (from == null || s.startMs < from) from = s.startMs;
      final end = s.startMs + s.durationMs;
      if (end > to) to = end;
    }
    var own = [if (from != null) (from, to)];
    for (final (a, b) in busy) {
      own = [
        for (final (x, y) in own) ...[
          if (x < a) (x, y < a ? y : a),
          if (y > b) (x > b ? x : b, y),
        ],
      ];
    }
    out[step] = own.fold(0, (sum, e) => sum + e.$2 - e.$1);
    busy.addAll(own);
  }
  return out;
}

/// Ошибка соединения словами. Незнакомая — конец текста ядра, без пути до него:
/// `dial wlan0 (16): dial tcp 192.0.2.1:443: xyz` → `xyz`. Целиком она в стадии.
String coreErrorText(String error) {
  final e = error.toLowerCase();
  bool has(List<String> parts) => parts.any(e.contains);
  if (has(['is not ready yet'])) {
    return getLocalText.s("the server is not ready yet");
  }
  if (has(['did not wake'])) return getLocalText.s("the server did not wake up");
  if (has(['x509', 'certificate'])) {
    return getLocalText.s("the certificate did not pass the check");
  }
  if (has(['connection refused'])) return getLocalText.s("connection refused");
  if (has(['connection reset'])) return getLocalText.s("the connection was reset");
  if (has(['timeout', 'timed out', 'deadline exceeded'])) {
    return getLocalText.s("no answer in time");
  }
  if (has(['network is unreachable', 'no route to host', 'no available network'])) {
    return getLocalText.s("the network is unavailable");
  }
  if (has(['no such host', 'nxdomain'])) {
    return getLocalText.s("the name was not found");
  }
  final known = coreReasonText(error);
  if (known != error) return known;
  final tail = error.split(': ').last.trim();
  if (tail == 'EOF') return getLocalText.s("the connection was closed"); // l10n-exempt: Go io.EOF
  return tail.length > 80 ? '${tail.substring(0, 79)}…' : tail;
}

/// Причина ядра словами; незнакомая — как есть. Несколько причин ядро пишет
/// через `; `.
String coreReasonText(String reason) => [
      for (final part in reason.split('; '))
        switch (part) {
          'the address of the domain is unknown' => getLocalText.s(
              "DNS gave no address for this name. This rule may match or may not."),
          'the domain of the connection is unknown' => getLocalText.s(
              "The core learns the name of the site from the first packets, here it is unknown. This rule may match or may not."),
          'the protocol of the connection is unknown' => getLocalText.s(
              "The core learns the protocol from the first packets, here it is unknown. This rule may match or may not."),
          'the client of the connection is unknown' => getLocalText.s(
              "The core learns the kind of the app from the first packets, here it is unknown. This rule may match or may not."),
          'rcode NXDOMAIN' =>
            getLocalText.s("DNS does not know this name (NXDOMAIN)"),
          'rcode SERVFAIL' =>
            getLocalText.s("The DNS server could not answer (SERVFAIL)"),
          'rcode REFUSED' =>
            getLocalText.s("The DNS server refused to answer (REFUSED)"),
          _ => part,
        },
    ].join('\n');

/// Правило, которое блокирует адрес, ядро называет ещё и отказом QUIC: на экране
/// это лишнее и неверное «браузеры переходят на TCP». Другое правило — своя
/// находка.
bool repeatsBlock(TestFinding f, ConnectionTestTrace t) {
  if (f.code != 'quic_rejected') return false;
  // Место в конфиге у правила одно; без него сравнивается само правило.
  String place(String rule) =>
      RegExp(r'^route\[\d+\]').stringMatch(rule) ??
      rule.replaceFirst(RegExp(r'\s*=> .*$'), '');
  String? ruleOf(List<TestAttr> attrs) =>
      attrs.where((a) => a.key == 'rule').firstOrNull?.value;
  final by = t.stages
      .where((s) => s.kind == 'route' && s.parent == 0)
      .map((s) => ruleOf(s.attrs))
      .firstOrNull;
  final own = ruleOf(f.attrs);
  return by != null && own != null && place(by) == place(own);
}

/// Подробности находки словами: известные ключи ядра с подписью, остальные —
/// только в копируемом отчёте ([traceToText]).
List<String> findingDetails(TestFinding f,
    {required String Function(String tag) nameOf}) {
  String line(String label, String value) => '$label: $value';
  // `route[3] domain=x => reject` → имя правила.
  String rule(String text) => RuleNameResolver.I.resolve(text
      .replaceFirst(RegExp(r'^(?:route|dns)\[\d+\]\s+'), '')
      .replaceFirst(RegExp(r'\s*=> .*$'), ''));
  return {
    for (final a in f.attrs)
      if (a.value.isNotEmpty)
        ?switch (a.key) {
          'node' => line(getLocalText.s("Server"), nameOf(a.value)),
          'detour' => line(getLocalText.s("Through"), nameOf(a.value)),
          'dns_server' => line(getLocalText.s("DNS server"), a.value),
          'domain' => line(getLocalText.s("Domain"), a.value),
          'server_name' => line(getLocalText.s("Server name (SNI)"), a.value),
          'address' => line(getLocalText.s("Address"), a.value),
          'expected' => line(getLocalText.s("Checked site"), a.value),
          'expected_address' =>
            line(getLocalText.s("Address of the site now"), a.value),
          'protocol' => line(getLocalText.s("Protocol"), a.value),
          'rule' => line(getLocalText.s("Rule"), rule(a.value)),
          _ => null,
        },
  }.toList();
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
