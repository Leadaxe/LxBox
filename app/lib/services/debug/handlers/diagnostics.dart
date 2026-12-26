import 'dart:async';

import '../../../models/config_node.dart';
import '../../../vpn/box_vpn_client.dart';
import '../../../vpn/cc_channel.dart';
import '../../diagnostics/connection_test.dart';
import '../../diagnostics/diagnostic_check.dart';
import '../../diagnostics/http_reply.dart';
import '../../diagnostics/path_mtu.dart' show kPathMtuDefaultTarget;
import '../../diagnostics/route_check.dart';
import '../../diagnostics/speed_tester.dart';
import '../../diagnostics/stun_test.dart';
import '../../subscription/user_agent.dart';
import '../../template_loader.dart';
import '../context.dart';
import '../contract/errors.dart';
import '../transport/request.dart';
import '../transport/response.dart';
import '_body.dart';
import '_shared.dart' show coreTag, fieldBool, fieldString;
import 'net_tools.dart';

/// Замеры дольше обычного запроса.
const Map<String, Duration> kDiagnosticsRequestTimeouts = {
  '/diagnostics/url-check': Duration(seconds: 40),
  '/diagnostics/stun': Duration(seconds: 45),
  '/diagnostics/network-quality': Duration(seconds: 60),
  '/diagnostics/speed-test': Duration(seconds: 150),
  '/diagnostics/route': Duration(seconds: 35),
  '/diagnostics/time': Duration(seconds: 60),
  '/diagnostics/rule-sets': Duration(seconds: 150),
  '/diagnostics/dns': Duration(seconds: 45),
  '/diagnostics/whois': Duration(seconds: 90),
  '/diagnostics/exits': Duration(seconds: 75),
};

/// `/diagnostics/*` — раздел Diagnostics приложения целиком: те же тесты с теми
/// же параметрами, ответом. Path MTU — `POST /action/pathmtu`.
///
/// Провал самой проверки — не ошибка запроса: 200 и `error` в ответе.
Future<DebugResponse> diagnosticsHandler(
    DebugRequest req, DebugContext ctx) async {
  final method =
      const {'/diagnostics/targets', '/diagnostics/time'}.contains(req.path)
          ? 'GET'
          : 'POST';
  final Future<Map<String, Object?>> Function(DebugRequest) run =
      switch (req.path) {
    '/diagnostics/targets' => _targets,
    '/diagnostics/url-check' => (r) => _urlCheck(r, ctx),
    '/diagnostics/stun' => (r) => _stun(r, ctx),
    '/diagnostics/network-quality' => (r) => _networkQuality(r, ctx),
    '/diagnostics/speed-test' => _speedTest,
    '/diagnostics/route' => (r) => _route(r, ctx),
    '/diagnostics/time' => (r) => netToolTime(r, ctx),
    '/diagnostics/keys' => (r) => netToolKeys(r, ctx),
    '/diagnostics/rule-sets' => (r) => netToolRuleSets(r, ctx),
    '/diagnostics/dns' => (r) => netToolDns(r, ctx),
    '/diagnostics/whois' => (r) => netToolWhois(r, ctx),
    '/diagnostics/exits' => (r) => netToolExits(r, ctx),
    _ => throw NotFound('diagnostics: ${req.path}'),
  };
  if (req.method != method) {
    throw BadRequest('${req.path} requires $method, got ${req.method}');
  }
  return JsonResponse(await run(req));
}

Future<Map<String, Object?>> _targets(DebugRequest req) async {
  final t = await DiagnosticTargets.load();
  final speed = (await TemplateLoader.load()).speedTestOptionsModel;
  return {
    'url_checks': [
      for (final e in t.urlChecks)
        {
          'label': e.label,
          'url': e.value,
          if (e.headers.isNotEmpty)
            'headers': {for (final h in e.headers) h[0]: h[1]},
        },
    ],
    'stun_servers': [
      for (final e in t.stunServers) {'label': e.label, 'server': e.value},
    ],
    'network_quality_configs': [
      for (final e in t.networkQualityConfigs)
        {'label': e.label, 'config': e.value},
    ],
    'speed_test_servers': [
      for (final s in speed.servers)
        {'server': s.id, 'name': s.name, 'upload': s.hasUpload},
    ],
    'speed_test_streams': speed.streamOptions,
    'path_mtu_target': kPathMtuDefaultTarget,
  };
}

const _depths = {
  'full': ConnectionTestDepth.http,
  'connect': ConnectionTestDepth.connect,
  'route': ConnectionTestDepth.route,
  'dns': ConnectionTestDepth.dns,
};

Future<Map<String, Object?>> _urlCheck(
    DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req,
      const {'url', 'app', 'depth', 'fresh', 'headers', 'exit', 'max_bytes', 'udp'});
  final link = normalizeCheckUrl(_text(body, 'url'));
  if (link == null) throw const BadRequest('body must contain a valid "url"');
  final depth = _depths[_text(body, 'depth', 'full')];
  if (depth == null) {
    throw BadRequest('depth: one of ${_depths.keys.join(', ')}');
  }
  final exit = coreTag(ctx, _text(body, 'exit'));
  if (exit.isNotEmpty &&
      (depth != ConnectionTestDepth.http ||
          body.containsKey('app') ||
          body.containsKey('fresh'))) {
    throw const BadRequest(
        '"exit" skips the rules: only depth full, without "app" and "fresh"');
  }
  final udp = fieldBool(body, 'udp') ?? false;
  if (udp &&
      depth != ConnectionTestDepth.route &&
      depth != ConnectionTestDepth.dns) {
    throw const BadRequest('"udp": only depth route or dns, no packet is sent; '
        'whether UDP gets through an exit — POST /diagnostics/stun');
  }
  final raw = body['headers'] ?? const <String, dynamic>{};
  if (raw is! Map || raw.values.any((v) => v is! String)) {
    throw const BadRequest('headers: {"Name": "value"}');
  }
  final headers = [
    for (final e in raw.entries) ['${e.key}', '${e.value}'],
  ];
  final maxBytes = _int(body, 'max_bytes', 4096, 0, HttpReply.maxBytes);
  await _needVpn();
  final cc = CcChannel.instance;
  final ConnectionTestTrace trace;
  if (exit.isNotEmpty) {
    trace = await cc.connectionTestOnce(
        link: link,
        tag: exit,
        userAgent: resolveAppUserAgent(),
        maxBytes: maxBytes == 0 ? 1 : maxBytes,
        headers: headers);
  } else {
    if (cc.connectionTestBusy) {
      throw const Conflict('a URL check is already running, repeat later');
    }
    trace = await cc.connectionTestByRules(
        link: link,
        packageName: _text(body, 'app'),
        depth: depth,
        fresh: fieldBool(body, 'fresh') ?? false,
        userAgent: resolveAppUserAgent(),
        maxBytes: maxBytes == 0 ? 1 : maxBytes,
        headers: headers,
        network: udp ? 'udp' : '');
  }
  final r = trace.result;
  final reply = r == null ? null : HttpReply.fromConnectionTest(r);
  final error = trace.transportError.isNotEmpty
      ? trace.transportError
      : (r?.error ?? '');
  final root = r == null || r.rootCause == 0 ? null : trace.stage(r.rootCause);
  return {
    'url': link,
    'ok': error.isEmpty && root == null,
    if (error.isNotEmpty) 'error': error,
    if (root != null) 'failed_at': {'stage': root.id, 'kind': root.kind, 'error': root.error},
    'elapsed_ms': ?r?.elapsedMs,
    'findings': [
      for (final f in r?.findings ?? const <TestFinding>[])
        {
          'code': f.code,
          'level': f.level.name,
          if (f.stages.isNotEmpty) 'stages': f.stages,
          ..._attrs(f.attrs),
        },
    ],
    'stages': [for (final s in trace.stages) _stage(s)],
    if (r?.stagesTruncated ?? false) 'stages_truncated': true,
    if (reply != null)
      'reply': {
        'status': reply.status,
        'headers': [
          for (final (name, value) in reply.headers ?? const []) [name, value],
        ],
        'body_bytes': reply.bodyBytes,
        if (reply.binary) 'binary': true,
        if (reply.truncated) 'truncated': true,
        if (maxBytes > 0 && !reply.binary) 'body': reply.body,
      },
  };
}

/// Задача 822 — куда пойдёт адрес, готовым ответом. Имена полей — общие с
/// лаунчером.
Future<Map<String, Object?>> _route(DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, const {'url', 'app', 'udp'});
  final url = normalizeCheckUrl(_text(body, 'url'));
  if (url == null) throw const BadRequest('body must contain a valid "url"');
  final got = await findRoute(url,
      app: _text(body, 'app'),
      udp: fieldBool(body, 'udp') ?? false,
      config: ctx.home?.state.activeModel ?? const ParsedConfig.empty());
  final r = got ?? const RouteCheck();
  return {
    'outcome': got == null
        ? 'vpn_off'
        : r.error.isEmpty
            ? 'ok'
            : 'failed',
    'dns': {
      'server': r.dnsServer,
      'rule': r.dnsRule,
      'addresses': r.addresses,
      'error': r.dnsError,
    },
    'rule': r.hasRule
        ? {
            'index': r.ruleIndex,
            'text': r.ruleText,
            'action': r.action,
            'final': r.isFinal,
          }
        : null,
    'route': r.hasRule
        ? {
            'direction': r.direction,
            'exit': r.exit,
            'direct': r.direct,
            'blocked': r.blocked,
          }
        : null,
    'path': [
      for (final h in r.path) {'tag': h.tag, 'type': h.type},
    ],
    'rule_set': r.ruleSet,
    'rule_sets': r.ruleSets,
    'findings': [
      for (final x in r.notEvaluated)
        // Причина раньше: имя сети Wi-Fi в тексте правила чат прячет до конца
        // строки.
        'rule_not_evaluated: ${x.reason}: ${x.rule}',
    ],
    'error': r.error,
    'advice': got == null ? 'Turn the VPN on: the core decides.' : '',
  };
}

Map<String, Object?> _stage(TestStage s) => {
      'id': s.id,
      if (s.parent != 0) 'parent': s.parent,
      'kind': s.kind,
      if (s.subject.isNotEmpty) 'subject': s.subject,
      'result': s.result.name,
      'ms': s.durationMs,
      if (s.error.isNotEmpty) 'error': s.error,
      ..._attrs(s.attrs),
    };

/// Атрибуты ядра; повторяемый (`answer`) — списком.
Map<String, Object?> _attrs(List<TestAttr> attrs) {
  if (attrs.isEmpty) return const {};
  final out = <String, Object?>{};
  for (final a in attrs) {
    out[a.key] = switch (out[a.key]) {
      null => a.value,
      final List<Object?> l => [...l, a.value],
      final v => [v, a.value],
    };
  }
  return {'attrs': out};
}

Future<Map<String, Object?>> _stun(
    DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, const {'server', 'exit'});
  final server = _text(body, 'server', kDefaultStunServer);
  if (!validStunServer(server)) throw const BadRequest('server: host:port');
  final exit = coreTag(ctx, _text(body, 'exit'));
  await _needVpn();
  final cc = CcChannel.instance;
  final stages = <int, TestStage>{};
  final sub = cc.stunStages.listen((s) => stages[s.id] = s, onError: (_) {});
  final StunResult r;
  try {
    r = await cc.stunTest(server: server, tag: exit);
  } finally {
    await sub.cancel();
  }
  return {
    'server': server,
    'exit': exit.isEmpty ? null : exit,
    'ok': r.ok,
    if (r.error.isNotEmpty) 'error': r.error,
    if (r.noAnswer) 'no_answer': true,
    if (r.cancelled) 'cancelled': true,
    'external_addr': r.externalAddr,
    'latency_ms': r.latencyMs,
    'nat_mapping': r.mapping.name,
    'nat_filtering': r.filtering.name,
    'verdict': natVerdict(r.mapping, r.filtering).name,
    if (r.partial) 'partial': true,
    if (r.rootCause != 0) 'failed_stage': r.rootCause,
    if (stages.isNotEmpty) 'stages': [for (final s in stages.values) _stage(s)],
  };
}

Future<Map<String, Object?>> _networkQuality(
    DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, const {'config', 'exit'});
  final config = _text(body, 'config',
      (await DiagnosticTargets.load()).networkQualityConfigs.first.value);
  if (Uri.tryParse(config)?.scheme != 'https') {
    throw const BadRequest('config: an https URL');
  }
  await _needVpn();
  final exit = coreTag(ctx, _text(body, 'exit'));
  final r = await CcChannel.instance
      .networkQualityTest(configUrl: config, tag: exit);
  return {
    'config': config,
    'exit': exit.isEmpty ? null : exit,
    'ok': r.ok && !r.cancelled,
    if (r.error.isNotEmpty) 'error': r.error,
    if (r.cancelled) 'cancelled': true,
    'idle_latency_ms': r.idleLatencyMs,
    'download_mbps': _mbps(r.downloadBps / 1e6),
    'download_accuracy': r.downloadBpsAccuracy.name,
    'download_rpm': r.downloadRpm,
    'upload_mbps': _mbps(r.uploadBps / 1e6),
    'upload_accuracy': r.uploadBpsAccuracy.name,
    'upload_rpm': r.uploadRpm,
  };
}

bool _speedRunning = false;

Future<Map<String, Object?>> _speedTest(DebugRequest req) async {
  final body = strictBody(req, const {'server', 'streams', 'upload'});
  final opts = (await TemplateLoader.load()).speedTestOptionsModel;
  final id = _text(body, 'server', opts.servers.first.id);
  final i = opts.servers.indexWhere((s) => s.id == id);
  if (i < 0) {
    throw BadRequest(
        'server: one of ${opts.servers.map((s) => s.id).join(', ')}');
  }
  final streams = _int(body, 'streams', opts.defaultStreams ?? 4, 1, 10);
  final upload = fieldBool(body, 'upload') ?? true;
  if (_speedRunning) {
    throw const Conflict('a speed test is already running, repeat later');
  }
  _speedRunning = true;
  final server = opts.servers[i];
  final route = SpeedTestRoute();
  try {
    final vpn = (await BoxVpnClient().getVpnStatus()).isUp;
    route.start(server.downloadUrl, vpnUp: vpn);
    const tester = SpeedTester();
    var used = server;
    final ping = await tester.ping(server);
    final down = await tester.download(opts.servers, i, streams,
        onUsed: (s) => used = s);
    final up =
        upload && server.hasUpload ? await tester.upload(server) : null;
    return {
      'server': server.id,
      'vpn_running': vpn,
      'exit': route.observed,
      'ping_ms': ping < 0 ? null : ping.round(),
      'download_mbps': down <= 0 ? null : _mbps(down),
      if (used.id != server.id) 'download_server': used.id,
      'upload_mbps': up == null || up < 0 ? null : _mbps(up),
    };
  } finally {
    route.stop();
    _speedRunning = false;
  }
}

Future<void> _needVpn() async {
  if (!(await BoxVpnClient().getVpnStatus()).isUp) {
    throw const Conflict('VPN is not running: the core makes this check');
  }
}

double _mbps(double v) => double.parse(v.toStringAsFixed(1));

String _text(Map<String, dynamic> body, String key, [String fallback = '']) {
  final v = fieldString(body, key)?.trim() ?? '';
  return v.isEmpty ? fallback : v;
}

int _int(Map<String, dynamic> body, String key, int fallback, int min, int max) {
  final v = body[key] ?? fallback;
  if (v is! int || v < min || v > max) throw BadRequest('$key: $min..$max');
  return v;
}
