import 'dart:async';
import 'dart:convert';

import '../../models/node_spec.dart';
import '../../vpn/box_vpn_client.dart';
import '../../vpn/cc_channel.dart';
import '../builder/core_chain_capability.dart';
import '../builder/detour_yields.dart' show yieldToBuildDetour;
import '../builder/handshake_detour.dart'
    show foldHandshakes, kHandshakeDetourKey;
import 'probe_config.dart';
import 'probe_lifecycle.dart';

/// Проверка `cdn-cgi/trace` через узлы, которые идут друг через друга, пока
/// VPN выключен: страна и площадка Cloudflare на выходе каждого.
///
/// План detour обычной пробы знает один переход и копирует цель на каждый
/// узел; здесь ссылки заданы местом в списке и глубина любая.
class ProbeTraceNode {
  const ProbeTraceNode(this.node, {this.detour, this.handshake});

  final NodeSpec node;

  /// Место в списке узла, через который идёт этот.
  final int? detour;

  /// Место в списке узла, через который этот открывает туннель.
  final int? handshake;
}

/// Ответ одного узла; [error] пусто — ответил.
class ProbeTrace {
  const ProbeTrace(
      {this.loc = '', this.colo = '', this.delayMs = 0, this.error = ''});

  const ProbeTrace.failed(this.error)
      : loc = '',
        colo = '',
        delayMs = 0;

  final String loc;
  final String colo;
  final int delayMs;
  final String error;

  bool get ok => error.isEmpty;

  /// Тело ответа: строки `ключ=значение`.
  static ({String loc, String colo}) parse(String body) {
    String value(String key) => body
        .split('\n')
        .map((l) => l.trim())
        .firstWhere((l) => l.startsWith('$key='), orElse: () => '$key=')
        .substring(key.length + 1);
    return (loc: value('loc').toUpperCase(), colo: value('colo').toUpperCase());
  }
}

/// Конфиг пробы со ссылками между узлами; `null` — какой-то узел не собрался.
({String json, Map<int, String> tags})? buildTraceConfig(
  List<ProbeTraceNode> nodes, {
  String coreVersion = '',
  Map<String, String> vars = const {},
}) {
  final cfg = buildProbeConfig([for (final n in nodes) n.node],
      coreVersion: coreVersion, vars: vars);
  final json = cfg.configJson;
  final tags = cfg.tagByIndex;
  if (json == null || tags.length != nodes.length) return null;
  final config = jsonDecode(json) as Map<String, dynamic>;
  final byTag = {
    for (final list in [config['outbounds'], config['endpoints']])
      if (list is List)
        for (final e in list)
          if (e is Map<String, dynamic>) e['tag']: e,
  };
  for (var i = 0; i < nodes.length; i++) {
    final body = byTag[tags[i]]!;
    if (nodes[i].detour case final d?) {
      body['detour'] = tags[d];
      yieldToBuildDetour(body);
    }
    if (nodes[i].handshake case final h?) {
      body[kHandshakeDetourKey] = tags[h];
    }
  }
  foldHandshakes(config, coreVersion: coreVersion);
  return (json: jsonEncode(config), tags: tags);
}

/// Прогон: [byIndex] — ответы узлов [targets]; [fatal] — проверка не
/// состоялась.
typedef ProbeTraceReply = ({Map<int, ProbeTrace> byIndex, String fatal});

Future<ProbeTraceReply> runProbeTrace(
  List<ProbeTraceNode> nodes,
  List<int> targets, {
  required String url,
  required int timeoutMs,
  CcChannel? channel,
}) async {
  const none = <int, ProbeTrace>{};
  final cc = channel ?? CcChannel.instance;
  var cancelled = false;
  var runId = 0;
  final canceller = ProbeLifecycle.I.register(() {
    cancelled = true;
    if (runId != 0) unawaited(cc.probeCancel(runId).catchError((_) {}));
  });
  try {
    final cfg = buildTraceConfig(nodes,
        coreVersion: await CoreVersionCache.ensure(
            () => BoxVpnClient().getCoreVersion()),
        vars: await loadProbeVars());
    if (cfg == null) return (byIndex: none, fatal: 'node could not be built');
    if (cancelled) return (byIndex: none, fatal: 'interrupted');
    final started = await cc.probeStart(cfg.json);
    if (!started.ok) return (byIndex: none, fatal: started.error);
    runId = started.runId;
    try {
      final out = <int, ProbeTrace>{};
      await Future.wait([
        for (final i in targets)
          () async {
            final tag = cfg.tags[i]!;
            final r = await cc.probeGetUrl(tag,
                runId: runId, link: url, timeoutMs: timeoutMs, maxBytes: 4096);
            if (!r.ok) {
              out[i] = ProbeTrace.failed(r.error);
              return;
            }
            final t = ProbeTrace.parse(r.content);
            if (t.loc.isEmpty || t.colo.isEmpty) {
              out[i] = ProbeTrace.failed('unexpected answer, HTTP ${r.status}');
              return;
            }
            // Туннель уже открыт: задержка — как у обычной проверки.
            final d = await cc.probeUrlTest(tag,
                runId: runId, link: url, timeoutMs: timeoutMs);
            out[i] = ProbeTrace(
                loc: t.loc,
                colo: t.colo,
                delayMs: d.ok ? d.delay : r.elapsedMs);
          }(),
      ]);
      if (cancelled) return (byIndex: none, fatal: 'interrupted');
      return (byIndex: out, fatal: '');
    } finally {
      final id = runId;
      runId = 0;
      await cc.probeStop(id);
    }
  } finally {
    ProbeLifecycle.I.deregister(canceller);
  }
}
