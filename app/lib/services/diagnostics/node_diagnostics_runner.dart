import 'dart:async';

import '../../models/node_spec.dart';
import '../../models/tunnel_status.dart';
import '../../vpn/box_vpn_client.dart';
import '../../vpn/cc_channel.dart';
import '../builder/core_chain_capability.dart';
import '../probe/probe_config.dart';
import '../probe/probe_detour.dart';
import '../probe/probe_lifecycle.dart';
import '../subscription/user_agent.dart';
import 'group_member.dart';
import 'http_reply.dart';
import 'stun_test.dart';

/// §392 — итог одного диагностического прогона по узлу.
///
/// [source] говорит, ЧЕРЕЗ ЧТО шёл запрос: две ветки взаимоисключающи (два
/// CommandServer на процесс невозможны, см. §236), и разница видна юзеру.
class DiagnosticOutcome {
  const DiagnosticOutcome({
    required this.source,
    this.result,
    this.groupReply,
    this.member,
  });

  final DiagnosticSource source;

  /// Ответ `getURLViaOutbound` — у обычного узла.
  final CcGetUrlResult? result;

  /// §779 — у группы: ответ теста соединения через тег группы.
  final HttpReply? groupReply;

  /// §779 — через какой узел группы прошёл запрос; `null` — не группа.
  final GroupMember? member;

  /// Ответ для блока Response.
  HttpReply get reply => groupReply ?? HttpReply.fromGetUrl(result!);

  bool get ok => reply.ok;
}

/// Через какое ядро прошла проба.
enum DiagnosticSource {
  /// VPN выключен — временная probe-сессия из одного этого узла.
  probe,

  /// VPN включён — боевое ядро, узел адресован тегом (selector не тронут).
  live,
}

/// §392 — прогон одного диагностического GET через конкретный узел.
///
/// Ветка выбирается автоматически по состоянию VPN, потому что выбора и нет:
/// probe-сессия — временный CommandServer без tun, а он не поднимается рядом с
/// боевым (`command.sock` один на basePath, §236). При живом туннеле работает
/// только боевой клиент, при выключенном — только probe.
///
/// Обе ветки отвечают на один вопрос — «что видно через ЭТОТ узел». Ни одна не
/// отвечает на «через что я хожу прямо сейчас»: живой маршрут с правилами,
/// sniff'ом и выбором группы проверяется только обычным запросом с устройства
/// (граница kernel SPEC 058 §5).
class NodeDiagnosticsRunner {
  NodeDiagnosticsRunner({CcChannel? cc, BoxVpnClient? vpn})
      : _cc = cc ?? CcChannel.instance,
        _vpn = vpn ?? BoxVpnClient();

  final CcChannel _cc;
  final BoxVpnClient _vpn;

  /// Таймаут обмена. Диагностика идёт под глазом пользователя — висеть дольше
  /// бессмысленно, а дефолт ядра (0) не ограничен ничем, кроме самого вызова.
  static const int kTimeoutMs = 10000;

  /// Кламп тела. Диагностические ответы — сотни байт; дефолт ядра (256 KiB)
  /// избыточен. Обрезка не молчаливая — приезжает флагом `truncated`.
  static const int kMaxBytes = 64 * 1024;

  bool _cancelled = false;

  /// §286 — отмена кооперативная, как у ProbeRunner: гасит уже незначимый
  /// результат и не даёт поднимать probe-сессию после stop/ухода в фон.
  ///
  /// §774 — идущую STUN-проверку обрывает сразу: она ждёт итог до 30 с.
  void cancel() {
    _cancelled = true;
    if (_stunRunning) unawaited(_cc.stopStunTest());
  }

  bool _stunRunning = false;

  /// Гоняет [url] через узел.
  ///
  /// [node] — распарсенный узел; `null` = вызывающий знает только тег в
  /// собранном конфиге (экран просмотра outbound'а). Без узла probe-ветка
  /// невозможна — временный конфиг не из чего собрать, и при выключенном VPN
  /// вызов отдаёт `'no_node'`.
  ///
  /// [liveTag] — тег узла в БОЕВОМ конфиге (с префиксом списка): в живом ядре
  /// узлы подписки живут под отображаемым тегом, а не bare. Нужен только для
  /// ветки [DiagnosticSource.live].
  ///
  /// [detour] — §730: detour источника узла для probe-ветки (боевая ветка
  /// идёт собранным конфигом, там detour уже есть). `null` — напрямую.
  ///
  /// Бросает [DiagnosticUnavailable], если прогон невозможен в принципе
  /// (узел-группа, не собирается конфиг, нет живого клиента).
  Future<DiagnosticOutcome> run(
    NodeSpec? node, {
    required String url,
    required String liveTag,
    ProbeDetourRoute? detour,
    List<List<String>> headers = const [],
    bool groupHint = false,
  }) =>
      _route(
        node,
        liveTag: liveTag,
        detour: detour,
        groupHint: groupHint,
        live: (tag) async {
          // §779 — группа: тест соединения через её тег, узел — из стадии group.
          final atStart = await _groupSelectionAtStart(tag);
          if (atStart != null) {
            return _runGroup(url: url, tag: tag, headers: headers, atStart: atStart);
          }
          return _runLive(url: url, tag: tag, headers: headers);
        },
        probe: (runId, tag) => _probeGet(runId, tag, url, headers),
      );

  /// §774 — STUN-проверка [server] через узел; ветка выбирается так же, как
  /// у [run]. Провал обмена — [StunResult.error], не исключение.
  Future<StunOutcome> runStun(
    NodeSpec? node, {
    required String server,
    required String liveTag,
    ProbeDetourRoute? detour,
    bool groupHint = false,
  }) async {
    _stunRunning = true;
    try {
      return await _route(
        node,
        liveTag: liveTag,
        detour: detour,
        groupHint: groupHint,
        live: (tag) async {
          // §779 — у STUN с явным тегом стадий нет: узел — выбор на старте.
          final atStart = await _groupSelectionAtStart(tag);
          return StunOutcome(
            source: DiagnosticSource.live,
            result: await _cc.stunTest(server: server, tag: tag),
            member: atStart,
          );
        },
        probe: (runId, tag) async => StunOutcome(
          source: DiagnosticSource.probe,
          result: await _cc.probeStunTest(tag, runId: runId, server: server),
        ),
      );
    } finally {
      _stunRunning = false;
    }
  }

  /// Выбор ветки по состоянию VPN: боевое ядро по [liveTag] или временная
  /// probe-сессия из одного [node].
  Future<T> _route<T>(
    NodeSpec? node, {
    required String liveTag,
    ProbeDetourRoute? detour,
    bool groupHint = false,
    required Future<T> Function(String tag) live,
    required Future<T> Function(int runId, String tag) probe,
  }) async {
    _cancelled = false;
    final canceller = ProbeLifecycle.I.register(cancel);
    try {
      final vpnUp = (await _vpn.getVpnStatus()) != TunnelStatus.disconnected;
      if (_cancelled) throw const DiagnosticUnavailable('cancelled');
      if (vpnUp) return await live(liveTag);
      // §779 — группу из одного узла во временном ядре не собрать.
      if (groupHint || node?.isGroup == true) {
        throw const DiagnosticUnavailable('group');
      }
      if (node == null) throw const DiagnosticUnavailable('no_node');
      return await _runProbe(node, detour: detour, body: probe);
    } finally {
      ProbeLifecycle.I.deregister(canceller);
    }
  }

  /// §779 — выбор группы [tag] на старте; `null` — не группа (обычный узел).
  Future<GroupMember?> _groupSelectionAtStart(String tag) async {
    try {
      final groups = await _cc.getGroups();
      return groups == null ? null : groupSelectionAtStart(groups, tag);
    } catch (_) {
      return null;
    }
  }

  /// §779 — Check у группы: тест соединения ядра через тег группы (глубина
  /// HTTP). Ответ — блоком Response, узел — из последней стадии `group`, иначе
  /// выбор на старте.
  Future<DiagnosticOutcome> _runGroup({
    required String url,
    required String tag,
    required List<List<String>> headers,
    required GroupMember atStart,
  }) async {
    final trace = await _cc.connectionTestOnce(
      link: url,
      tag: tag,
      userAgent: resolveAppUserAgent(),
      maxBytes: kMaxBytes,
      headers: headers,
      timeout: const Duration(milliseconds: kTimeoutMs + 5000),
    );
    final member = groupMemberFromStages(trace.stages, tag) ?? atStart;
    final r = trace.result;
    final root = trace.rootStage;
    final HttpReply reply;
    if (trace.transportError.isNotEmpty) {
      reply = HttpReply(error: trace.transportError);
    } else if (r == null) {
      reply = const HttpReply(error: 'no result');
    } else if (r.error.isNotEmpty) {
      reply = HttpReply(error: r.error);
    } else if (root != null) {
      // Ядерные идентификаторы стадии и текст ошибки — как в URL Check.
      reply = HttpReply(error: '${root.kind} ${root.subject}: ${root.error}'.trim());
    } else {
      reply = HttpReply.fromConnectionTest(r) ??
          HttpReply(error: 'no HTTP response', elapsedMs: r.elapsedMs);
    }
    return DiagnosticOutcome(
      source: DiagnosticSource.live,
      groupReply: reply,
      member: member,
    );
  }

  /// Боевая ветка: узел уже есть в работающем конфиге, поднимать ничего не надо.
  Future<DiagnosticOutcome> _runLive({
    required String url,
    required String tag,
    List<List<String>> headers = const [],
  }) async {
    final r = await _cc.getUrlViaOutbound(
      tag,
      link: url,
      timeoutMs: kTimeoutMs,
      maxBytes: kMaxBytes,
      userAgent: resolveAppUserAgent(),
      headers: headers,
    );
    return DiagnosticOutcome(source: DiagnosticSource.live, result: r);
  }

  Future<DiagnosticOutcome> _probeGet(
      int runId, String tag, String url, List<List<String>> headers) async {
    final r = await _cc.probeGetUrl(
      tag,
      runId: runId,
      link: url,
      timeoutMs: kTimeoutMs,
      maxBytes: kMaxBytes,
      userAgent: resolveAppUserAgent(),
      headers: headers,
    );
    return DiagnosticOutcome(source: DiagnosticSource.probe, result: r);
  }

  /// Probe-ветка: поднимаем временное ядро из ОДНОГО этого узла.
  ///
  /// Тег берём из `tagByIndex`, а не из `node.tag`: `allocate()` в
  /// [buildProbeConfig] мог его уникализировать (коллизия с `direct`/`local-dns`
  /// или с тегом собственного detour'а узла).
  Future<T> _runProbe<T>(
    NodeSpec node, {
    ProbeDetourRoute? detour,
    required Future<T> Function(int runId, String tag) body,
  }) async {
    // §546 — версия ядра для гарда реестра — та же, что у боевой сборки.
    final coreVersion = await CoreVersionCache.ensure(_vpn.getCoreVersion);
    // §606 — anti-DPI туннеля (фрагментация, mixed-case SNI) и в пробе.
    final cfg = buildProbeConfig([node],
        coreVersion: coreVersion,
        vars: await loadProbeVars(),
        detourPlan: detour == null ? null : ProbeDetourPlan.single(detour));
    final tag = cfg.tagByIndex[0];
    if (cfg.configJson == null || tag == null) {
      // Узел-группа (§322/§336) или несобираемый emit — ядро на таком конфиге
      // падает целиком («missing tags»), звать его нечем.
      throw DiagnosticUnavailable(cfg.brokenByIndex[0] ?? 'invalid node');
    }

    final started = await _cc.probeStart(cfg.configJson!);
    if (!started.ok) throw DiagnosticUnavailable(started.error);
    // §669 — сессия адресуется runId: probeStop этого прогона не закроет
    // сессию, которую тем временем поднял другой (Test servers, новый замер).
    final runId = started.runId;
    try {
      if (_cancelled) throw const DiagnosticUnavailable('cancelled');
      return await body(runId, tag);
    } finally {
      // Сессия одноразовая: держать её после ответа незачем, а живой probe
      // блокирует старт VPN (BoxService гасит его принудительно).
      await _cc.probeStop(runId);
    }
  }
}

/// §774 — итог STUN-проверки через узел и через какое ядро она шла.
class StunOutcome {
  const StunOutcome({required this.source, required this.result, this.member});

  final DiagnosticSource source;
  final StunResult result;

  /// §779 — выбор группы на старте; `null` — не группа.
  final GroupMember? member;
}

/// §392 — прогон невозможен как таковой (в отличие от состоявшегося обмена с
/// плохим статусом, который является нормальным результатом).
class DiagnosticUnavailable implements Exception {
  const DiagnosticUnavailable(this.reason);

  final String reason;

  /// Узел — группа (§322): своего соединения у неё нет, диагностировать нечего.
  bool get isGroup => reason == 'group';

  @override
  String toString() => reason;
}
