import 'dart:async';

import 'package:flutter/material.dart';

import '../models/node_spec.dart';
import '../models/node_warning.dart';
import '../models/tunnel_status.dart';
import '../screens/subscription_detail_screen/widgets/node_notifications_view.dart';
import '../services/diagnostics/diagnostic_check.dart';
import '../services/diagnostics/group_member.dart';
import '../services/diagnostics/node_diagnostics_runner.dart';
import '../services/diagnostics/stun_test.dart';
import '../services/error_format.dart';
import '../services/l10n/locale_controller.dart';
import '../services/probe/probe_detour.dart';
import '../services/tailscale_network.dart';
import '../vpn/box_vpn_client.dart';
import '../vpn/cc_channel.dart';
import 'banner_palette.dart';
import 'http_reply_view.dart';
import 'probe_detour_note.dart';
import 'request_headers_field.dart';
import 'safe_bottom.dart';
import 'stun_check_view.dart';
import 'template_var_list.dart';

/// §392 — вкладка Diagnostics: адрес чекера (готовый из списка или свой URL,
/// §725), кнопка запуска и СЫРОЙ ответ в поле ниже.
///
/// §725 — содержимое разложено по островам ([SettingsIsland]): Check,
/// под ним блок вида узла [footer] (Path MTU у direct), Notifications.
///
/// Общий виджет на все три экрана деталей узла (у каждого свои вкладки, но
/// диагностика одна и та же): разбор ноды подписки, настройки узла и просмотр
/// outbound'а собранного конфига.
///
/// Тело ответа не интерпретируется вовсе — пользователь читает то, что прислал
/// сервис. Формат чужого сервиса меняется — вкладка продолжает работать.
///
/// [node] — распарсенный узел; `null` для экранов, которые знают только тег в
/// собранном конфиге. Без него probe-ветка (диагностика при ВЫКЛЮЧЕННОМ VPN)
/// невозможна: временный конфиг не из чего собрать — тогда работает только
/// боевая ветка, а при выключенном туннеле показывается пояснение.
///
/// [liveTag] — тег узла в БОЕВОМ конфиге (с префиксом списка). По нему ядро
/// адресует узел, не переключая активный selector.
///
/// [warnings] — уведомления узла (§501): при непустом списке снизу секция
/// Notifications (под Check/Endpoint/Run), иначе секция не показывается.
///
/// [scrollToNotifications] — после первого кадра прокрутить к секции (лист
/// страховки и прочие переходы «к уведомлениям»); при обычном открытии вкладки
/// — false.
class NodeDiagnosticsTab extends StatefulWidget {
  const NodeDiagnosticsTab({
    super.key,
    required this.liveTag,
    this.node,
    this.header,
    this.footer,
    this.warnings = const [],
    this.scrollToNotifications = false,
    this.tailscaleStatusSource,
    this.vpnUp,
    this.probeDetour,
    this.isGroup = false,
    this.groupPerConnection = false,
  });

  /// §779 — группа выбирает узел на каждое соединение (balancer): у STUN строка
  /// выбора на старте не показывается.
  final bool groupPerConnection;

  /// §779 — узел-группа (urltest / selector), когда экран знает это без ядра
  /// (тип в собранном конфиге): при выключенном VPN — текст про группу.
  final bool isGroup;

  /// §730 — detour источника узла для прогона без VPN (probe-ветка) и
  /// пометка у её результата. `null` — экран источника не знает (просмотр
  /// outbound'а собранного конфига): узел проверяется напрямую, без пометки.
  final ProbeDetourRoute? probeDetour;

  /// Тесты (§581): поток состояния Tailscale вместо [CcChannel] и VPN
  /// включён / выключен без обращения к сервису.
  @visibleForTesting
  final Stream<List<CcTailscaleStatus>>? tailscaleStatusSource;
  @visibleForTesting
  final bool? vpnUp;

  final NodeSpec? node;
  final String liveTag;
  final List<NodeWarning> warnings;
  final bool scrollToNotifications;

  /// §393F — блок, специфичный для ЭТОГО вида узла, над общей секцией «Check».
  /// Сейчас единственный такой блок — послойная проба цепочки (её показывает
  /// только экран просмотра outbound'а типа `chain`). Слот, а не ветка внутри
  /// вкладки: вкладка общая для трёх экранов, и знание о цепочках здесь
  /// пришлось бы сопровождать всем трём.
  final Widget? header;

  /// §725 — блок вида узла ПОД островом Check (остров Path MTU у `direct`).
  /// Слот по той же причине, что [header]: знание о виде узла — у экрана.
  final Widget? footer;

  @override
  State<NodeDiagnosticsTab> createState() => _NodeDiagnosticsTabState();
}

class _NodeDiagnosticsTabState extends State<NodeDiagnosticsTab> {
  /// §725 — адрес чекера: готовый из списка ([DiagnosticTargets]) или свой.
  String _url =
      DiagnosticTargets.cached?.urlChecks.first.value ?? kDefaultUrlCheck;
  NodeDiagnosticsRunner? _runner;

  /// §774 — заголовки запроса (поле Headers): готовая запись ставит свои,
  /// свой адрес их не сбрасывает.
  final _headersCtrl = TextEditingController(
      text: formatRequestHeaders(
          DiagnosticTargets.cached?.urlChecks.first.headers ?? const []));
  bool _running = false;
  DiagnosticOutcome? _outcome;

  /// Причина, по которой прогон не состоялся (узел-группа, ядро без метода,
  /// не поднялась probe-сессия). Отличается от состоявшегося обмена с плохим
  /// статусом — тот лежит в [_outcome] и ошибкой не считается.
  String _error = '';

  final _notificationsSectionKey = GlobalKey();

  // §774 — остров STUN: своя проверка, независимая от Check.
  String _stunServer = kDefaultStunServer;
  NodeDiagnosticsRunner? _stunRunner;
  StunProgress? _stunProgress;
  StunOutcome? _stunOutcome;
  String _stunError = '';
  StreamSubscription<StunProgress>? _stunSub;

  // §581 раздел 8 — у узла Tailscale без действующего exit node проверка
  // запросом к внешнему адресу скрыта.
  bool _vpnUp = false;
  CcTailscaleStatus? _tsStatus;
  StreamSubscription<List<CcTailscaleStatus>>? _tsSub;
  StreamSubscription<TunnelStatusEvent>? _vpnSub;
  bool _tsAcquired = false;

  bool get _externalCheckHidden {
    final node = widget.node;
    if (node is! TailscaleSpec) return false;
    return !tailscaleHasExit(
        vpnUp: _vpnUp, status: _tsStatus, body: node.body);
  }

  void _watchTailscale() {
    final forced = widget.vpnUp;
    if (forced != null) {
      _vpnUp = forced;
    } else {
      unawaited(BoxVpnClient.I.getVpnStatus().then((s) {
        if (mounted) setState(() => _vpnUp = s.isUp);
      }));
      _vpnSub = BoxVpnClient.I.onStatusChanged.listen((e) {
        if (mounted) setState(() => _vpnUp = e.status.isUp);
      });
    }
    void onList(List<CcTailscaleStatus> list) {
      final next = list.where((s) => s.tag == widget.liveTag).firstOrNull;
      // Перерисовка только при смене наличия выхода.
      if ((next?.exitNode == null) == (_tsStatus?.exitNode == null) &&
          (next == null) == (_tsStatus == null)) {
        _tsStatus = next;
        return;
      }
      if (mounted) setState(() => _tsStatus = next);
    }

    final source = widget.tailscaleStatusSource;
    if (source != null) {
      _tsSub = source.listen(onList);
    } else {
      _tsSub = CcChannel.instance.tailscaleStatus.listen(onList);
      _tsAcquired = true;
      unawaited(CcChannel.instance.acquireTailscaleStatus());
    }
  }

  @override
  void initState() {
    super.initState();
    if (DiagnosticTargets.cached == null) {
      unawaited(DiagnosticTargets.load().then((_) {
        if (mounted) setState(() {});
      }, onError: (_) {}));
    }
    if (widget.node is TailscaleSpec) _watchTailscale();
    if (widget.scrollToNotifications && widget.warnings.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollToNotificationsSection();
      });
    }
  }

  void _scrollToNotificationsSection() {
    final ctx = _notificationsSectionKey.currentContext;
    if (ctx == null) return;
    unawaited(Scrollable.ensureVisible(
      ctx,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
      alignment: 0.0,
    ));
  }

  @override
  void dispose() {
    // §286 — уход с экрана во время прогона: результат уже не нужен, а
    // probe-сессия не должна пережить экран.
    _runner?.cancel();
    _headersCtrl.dispose();
    _stunRunner?.cancel();
    unawaited(_stunSub?.cancel());
    unawaited(_tsSub?.cancel());
    unawaited(_vpnSub?.cancel());
    if (_tsAcquired) unawaited(CcChannel.instance.releaseTailscaleStatus());
    super.dispose();
  }

  /// Прогон выбранного чекера через ЭТОТ узел.
  ///
  /// Реальный трафик через узел (и пробуждение спящего WG), поэтому зовётся
  /// только отсюда — из обработчика кнопки. Фоновых прогонов нет по
  /// требованию ядра (kernel SPEC 058 §5).
  Future<void> _run() async {
    if (_running) return;
    final headers = parseRequestHeaders(_headersCtrl.text);
    if (headers == null) return;
    setState(() {
      _running = true;
      _error = '';
      _outcome = null;
    });
    final runner = NodeDiagnosticsRunner();
    _runner = runner;
    try {
      final outcome = await runner.run(
        widget.node,
        url: _url.trim(),
        liveTag: widget.liveTag,
        detour: widget.probeDetour,
        headers: headers,
        groupHint: widget.isGroup,
      );
      if (!mounted) return;
      setState(() => _outcome = outcome);
    } on DiagnosticUnavailable catch (e) {
      if (!mounted) return;
      setState(() => _error = switch (e.reason) {
            'group' => getLocalText.s(
                "Start the VPN to check this group — it goes through the node the group has selected."),
            'no_node' => getLocalText.s(
                "Start the VPN to check this node from here, or open it from its subscription to check it with the VPN off."),
            _ => e.reason,
          });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = formatUserError(e).render());
    } finally {
      if (mounted) setState(() => _running = false);
      _runner = null;
    }
  }

  /// §774 — STUN-проверка через ЭТОТ узел: ветка — как у [_run].
  Future<void> _runStun() async {
    if (_stunRunner != null) return;
    final server = _stunServer.trim();
    StunRecentServers.instance.remember(server);
    final runner = NodeDiagnosticsRunner();
    setState(() {
      _stunRunner = runner;
      _stunError = '';
      _stunOutcome = null;
      _stunProgress = null;
    });
    _stunSub ??= CcChannel.instance.stunProgress.listen((p) {
      if (mounted && _stunRunner != null) setState(() => _stunProgress = p);
    });
    try {
      final outcome = await runner.runStun(
        widget.node,
        server: server,
        liveTag: widget.liveTag,
        detour: widget.probeDetour,
        groupHint: widget.isGroup,
      );
      if (!mounted) return;
      setState(() {
        if (outcome.result.ok) {
          _stunOutcome = outcome;
        } else if (!outcome.result.cancelled) {
          _stunError = StunResultView.errorText(outcome.result);
        }
      });
    } on DiagnosticUnavailable catch (e) {
      if (!mounted) return;
      setState(() => _stunError = switch (e.reason) {
            'group' => getLocalText.s(
                "Start the VPN to check this group — it goes through the node the group has selected."),
            'no_node' => getLocalText.s(
                "Start the VPN to check this node from here, or open it from its subscription to check it with the VPN off."),
            'cancelled' => '',
            _ => e.reason,
          });
    } catch (e) {
      if (!mounted) return;
      setState(() => _stunError = formatUserError(e).render());
    } finally {
      if (mounted) {
        setState(() {
          _stunRunner = null;
          _stunProgress = null;
        });
      }
    }
  }

  Widget _stunIsland(ThemeData theme) {
    final running = _stunRunner != null;
    final outcome = _stunOutcome;
    final serverOk = validStunServer(_stunServer);
    return SettingsIsland(
      key: const ValueKey('stun-island'),
      title: getLocalText.s("STUN [UDP]"),
      description:
          _groupKnown
              ? getLocalText.s("UDP request is sent through the group's current selection")
              : getLocalText.s("UDP through this node: external address and NAT"),
      children: [
        StunServerField(
          value: _stunServer,
          onChanged: (v) => setState(() {
            _stunServer = v;
            if (!running) {
              _stunOutcome = null;
              _stunError = '';
            }
          }),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton.icon(
                key: const ValueKey('stun-run'),
                onPressed:
                    running || !serverOk || _running
                    ? null
                    : () => unawaited(_runStun()),
                icon: running
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.play_arrow),
                label: Text(running
                    ? getLocalText.s("Running…")
                    : getLocalText.s("Run")),
              ),
              if (_stunError.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _stunError,
                    key: const ValueKey('stun-error'),
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.error),
                  ),
                ),
              if (running || outcome != null) ...[
                const SizedBox(height: 12),
                StunResultView(
                  progress: running ? (_stunProgress ?? const StunProgress(phase: StunPhase.binding)) : null,
                  result: running ? null : outcome?.result,
                ),
              ],
              if (!running && outcome != null) ...[
                const SizedBox(height: 8),
                Text(
                  outcome.member != null
                      ? getLocalText.s("Through this group in the running core")
                      : outcome.source == DiagnosticSource.live
                          ? getLocalText.s(
                              "Through this node in the running core — not through your current route")
                          : getLocalText
                              .s("Through this node in a temporary core session"),
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                // §779 — у балансировщика узел выбирается на каждое соединение:
                // выбор на старте про UDP-запрос STUN ничего не говорит.
                if (outcome.member case final m? when !widget.groupPerConnection)
                  _memberLine(m, theme, const ValueKey('stun-member')),
                if (outcome.source == DiagnosticSource.probe &&
                    widget.probeDetour != null)
                  ProbeDetourNote(
                    plan: ProbeDetourPlan.single(widget.probeDetour!),
                    padding: const EdgeInsets.only(top: 4),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// §725 — свой адрес чекера: только `http://` / `https://` с хостом.
  static bool _validUrl(String raw) {
    final u = Uri.tryParse(raw.trim());
    return u != null &&
        (u.scheme == 'http' || u.scheme == 'https') &&
        u.host.isNotEmpty;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final outcome = _outcome;
    final warnings = widget.warnings;
    final urlOk = _validUrl(_url);
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24).withSafeBottom(context),
      children: [
        if (widget.header != null) ...[
          widget.header!,
          const SizedBox(height: 24),
        ],
        if (_externalCheckHidden)
          Padding(
            padding: const EdgeInsets.all(4),
            child: Text(
              getLocalText.s(
                  "This node has no exit. Check devices on the Network tab."),
              key: const ValueKey('tailscale-no-exit'),
            ),
          ),
        if (!_externalCheckHidden)
          SettingsIsland(
            title: getLocalText.s("Check"),
            description: _groupKnown
                ? getLocalText.s("Request is sent through the group's current selection")
                : getLocalText.s("Request is sent through this node"),
            children: [
              // §725 — комбобокс: ▾ — готовые чекеры по названиям (в поле
              // подставляется URL), либо свой адрес. URL виден в самом поле до
              // запуска: юзер знает, какому стороннему сервису достанется exit-IP.
              VarTextField(
                key: const ValueKey('diag-endpoint'),
                value: _url,
                label: getLocalText.s("Endpoint"),
                suggestions: [
                  for (final c in DiagnosticTargets.cached?.urlChecks ??
                      const <DiagnosticTarget>[])
                    c.value,
                ],
                suggestionLabels: [
                  for (final c in DiagnosticTargets.cached?.urlChecks ??
                      const <DiagnosticTarget>[])
                    getLocalText.s(c.label),
                ],
                errorText: urlOk
                    ? null
                    : getLocalText.s("Enter an http:// or https:// address"),
                onChanged: (v) {
                  // Прошлый ответ относится к прошлому адресу — снимаем, чтобы он
                  // не читался как результат нового.
                  setState(() {
                    _url = v;
                    // Готовая запись из ▾ ставит свои заголовки; свой адрес
                    // поле не трогает.
                    for (final c in DiagnosticTargets.cached?.urlChecks ??
                        const <DiagnosticTarget>[]) {
                      if (c.value == v) {
                        _headersCtrl.text = formatRequestHeaders(c.headers);
                        break;
                      }
                    }
                    if (!_running) {
                      _outcome = null;
                      _error = '';
                    }
                  });
                },
              ),
              RequestHeadersField(
                controller: _headersCtrl,
                enabled: !_running,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                onChanged: () => setState(() {}),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FilledButton.icon(
                      key: const ValueKey('diag-run'),
                      // §774 — одна проверка за раз: при выключенном VPN обе идут через
                      // одну probe-сессию, вторая закрыла бы первую.
                      onPressed: _running ||
                              !urlOk ||
                              _stunRunner != null ||
                              parseRequestHeaders(_headersCtrl.text) == null
                          ? null
                          : () => unawaited(_run()),
                      icon: _running
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.play_arrow),
                      label: Text(
                          _running ? getLocalText.s("Running…") : getLocalText.s("Run")),
                    ),
                    if (_error.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(
                          _error,
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: theme.colorScheme.error),
                        ),
                      ),
                    if (outcome != null) ...[
                      const SizedBox(height: 16),
                      _sectionHeader(
                        getLocalText.s("Response"),
                        theme,
                        description: outcome.member != null
                            ? getLocalText.s("Through this group in the running core")
                            : outcome.source == DiagnosticSource.live
                                ? getLocalText.s(
                                    "Through this node in the running core — not through your current route")
                                : getLocalText
                                    .s("Through this node in a temporary core session"),
                      ),
                      // §730 — в probe-ветке: учтён ли detour источника.
                      if (outcome.source == DiagnosticSource.probe &&
                          widget.probeDetour != null)
                        ProbeDetourNote(
                          plan: ProbeDetourPlan.single(widget.probeDetour!),
                          padding: const EdgeInsets.only(bottom: 8),
                        ),
                      // §769 — статус, заголовки, редиректы, тело (ядро
                      // SPEC 058 §2.4).
                      HttpReplyView(reply: outcome.reply),
                      // §779 — через какой узел группы прошёл запрос.
                      if (outcome.member case final m?)
                        _memberLine(m, theme, const ValueKey('diag-member')),
                      if (outcome.ok) ...[
                        if (outcome.result?.remoteAddr.isNotEmpty == true)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              // Адрес ИЗНУТРИ туннеля (куда отрезолвилась цель), а не
                              // exit-IP узла — тот несёт само тело ответа.
                              getLocalText.s("Connected to %s from inside the tunnel",
                                  outcome.result!.remoteAddr),
                              style: theme.textTheme.bodySmall
                                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                            ),
                          ),
                      ],
                    ],
                  ],
                ),
              ),
            ],
          ),
        // §774 — STUN под Check; у Tailscale без exit скрыт по тому же правилу.
        if (!_externalCheckHidden) _stunIsland(theme),
        if (widget.footer != null) widget.footer!,
        if (warnings.isNotEmpty)
          KeyedSubtree(
            key: _notificationsSectionKey,
            child: SettingsIsland(
              title: getLocalText.s("Notifications"),
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: NodeNotificationsView(warnings),
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// §779 — узел — группа, если экран это знает (тип в конфиге или узел
  /// подписки); иначе подписи как у узла, а группа видна по итогу.
  bool get _groupKnown => widget.isGroup || widget.node?.isGroup == true;

  /// §779 — строка узла группы (правило и тексты общие с лаунчером).
  Widget _memberLine(GroupMember m, ThemeData theme, Key key) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          m.atStart
              ? getLocalText.s("Group selection at start: %s", m.chain)
              : m.fallbackFor.isNotEmpty
                  ? getLocalText.s("Went through %s after %s failed",
                      m.chain, m.fallbackFor)
                  : getLocalText.s("Went through %s", m.chain),
          key: key,
          style: theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      );

  Widget _sectionHeader(
    String title,
    ThemeData theme, {
    String? description,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.bold,
            ),
          ),
          if (description != null) ...[
            Text(
              description,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const Divider(),
        ],
      ),
    );
  }
}

/// §501 — подпись вкладки Diagnostics: текст + точка у правого верхнего края,
/// если у узла есть уведомления. Цвет — по старшему уровню: красная при
/// error, жёлтая при warning, при одних info — цвет значка ⓘ
/// ([nodeInfoMarkColor], задача 791 ч. 4).
class NodeDiagnosticsTabLabel extends StatelessWidget {
  const NodeDiagnosticsTabLabel({super.key, required this.warnings});

  final List<NodeWarning> warnings;

  @override
  Widget build(BuildContext context) {
    final label = getLocalText.s("Diagnostics");
    if (warnings.isEmpty) return Tab(text: label);

    final top = warnings
        .map((w) => w.severity)
        .reduce((a, b) => a.index > b.index ? a : b);
    final dotColor = top == WarningSeverity.info
        ? nodeInfoMarkColor(context)
        : warningSeverityColor(context, top);

    return Tab(
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          Text(label),
          Positioned(
            right: -6,
            top: -2,
            child: Container(
              key: const Key('diagnostics_tab_dot'),
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
