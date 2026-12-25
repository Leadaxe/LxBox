import '../../config/consts.dart' show kDirectOutboundTag;
import '../../models/config_node.dart';
import '../runtime_chain.dart';
import 'connection_test.dart';
import 'dns_message.dart';

/// Задача 822 — «куда пойдёт» готовым ответом: из стадий теста ядра глубины
/// «маршрут». Сайт не открывается.

typedef PathHop = ({String tag, String type});

class RouteCheck {
  const RouteCheck({
    this.dnsServer,
    this.dnsRule,
    this.addresses = const [],
    this.dnsError = '',
    this.dnsMs = 0,
    this.ruleIndex,
    this.ruleText,
    this.action = '',
    this.isFinal = false,
    this.direction = '',
    this.exit = '',
    this.direct = false,
    this.blocked = false,
    this.path = const [],
    this.findings = const [],
    this.error = '',
  });
  final String? dnsServer, dnsRule;
  final List<String> addresses;
  final String dnsError;

  /// Сколько ждали первый ответ с адресом.
  final int dnsMs;

  /// Номер и условия правила; `null` — ни одно не подошло.
  final int? ruleIndex;
  final String? ruleText;
  final String action;
  final bool isFinal;
  final String direction, exit;
  final bool direct, blocked;

  /// От Направления до сервера и дальше через его цепочку.
  final List<PathHop> path;
  final List<String> findings;
  final String error;
}

/// Класс упавшей стадии — как у проверки адреса (`AssistantLogic.failedStage`):
/// `dns | route | tunnel | connect | tls | http`.
String failedStageOf(ConnectionTestTrace trace) {
  const dns = {'app_dns', 'lookup', 'dns', 'dns_member', 'dns_rules'};
  final root = trace.rootStage;
  if (root == null) return '';
  // Соединение к DNS-серверу упало — это DNS, а не выход.
  TestStage? cur = root;
  for (var i = 0; cur != null && i < 64; i++) {
    if (dns.contains(cur.kind)) return 'dns';
    cur = cur.parent == 0 || cur.parent == cur.id
        ? null
        : trace.stage(cur.parent);
  }
  return switch (root.kind) {
    'route' || 'group' => 'route',
    'detour' || 'chain' || 'node' || 'wake' || 'wg_handshake' || 'auth' ||
    'quic' || 'masque' || 'transport' || 'transport_response' || 'xhttp' ||
    'reality' || 'tls' || 'proxy_header' =>
      'tunnel',
    'target_tls' => 'tls',
    'first_byte' || 'http' => 'http',
    _ => 'connect',
  };
}

RouteCheck routeCheckOfTrace(
  ConnectionTestTrace trace, {
  required String host,
  required ParsedConfig config,
}) {
  final stages = trace.stages.toList();
  final error = trace.transportError.isNotEmpty
      ? trace.transportError
      : trace.result?.error ?? '';

  // ── DNS ──
  String? dnsServer, dnsRule;
  final addresses = <String>[];
  final dnsErrors = <String>[];
  var dnsMs = 0;
  for (final s in stages.where((s) => s.kind == 'app_dns')) {
    if (s.result == StageResult.failed) dnsErrors.add(s.error);
    for (final a in s.attrsOf('answer')) {
      final r = parseCoreAnswer(a, host);
      if (r != null && (r.type == 'A' || r.type == 'AAAA')) {
        addresses.add(r.value);
        if (dnsMs == 0) dnsMs = s.durationMs;
      }
    }
    if (s.attr('dns_rule').isNotEmpty) dnsRule ??= s.attr('dns_rule');
    for (final d in stages) {
      if (d.kind == 'dns' && d.parent == s.id) dnsServer ??= d.subject;
    }
  }

  // ── маршрут: корневая стадия, вложенные — соединения DNS и detour ──
  final route = stages
          .where((s) => s.kind == 'route' && (s.parent == 0 || s.parent == s.id))
          .firstOrNull ??
      stages.where((s) => s.kind == 'route').firstOrNull;
  if (route == null) {
    return RouteCheck(
      dnsServer: dnsServer,
      dnsRule: dnsRule,
      addresses: addresses,
      dnsError: addresses.isEmpty ? dnsErrors.firstOrNull ?? '' : '',
      dnsMs: dnsMs,
      error: error.isNotEmpty
          ? error
          : trace.rootStage?.error ?? 'the core named no route',
    );
  }
  final rule = route.attr('rule');
  final m = RegExp(r'^route\[(\d+)\]\s*(.*)$', dotAll: true).firstMatch(rule);
  final outbound = route.attr('outbound');
  final type = route.attr('outbound_type');
  final action = route.attr('action');
  final blocked = action.startsWith('reject') || type == 'block';
  final direct =
      !blocked && (type == 'direct' || outbound == kDirectOutboundTag);

  final path = <PathHop>[];
  final seen = <String>{};
  var cur = blocked ? '' : outbound;
  while (cur.isNotEmpty && seen.add(cur)) {
    path.add((
      tag: cur,
      type: config[cur]?.type ?? (cur == outbound ? type : ''),
    ));
    cur = stages
            .where((s) => s.kind == 'group' && s.subject == cur)
            .firstOrNull
            ?.attr('selected') ??
        '';
  }
  final exit = path.lastOrNull?.tag ?? '';
  if (exit.isNotEmpty) {
    // Первым с конца — сам сервер, дальше его цепочка.
    for (final hop in runtimeChainOf(exit, config, directions: const [])
        .reversed
        .where((h) => h.tag != exit)) {
      path.add((tag: hop.tag, type: hop.type));
    }
  }
  final toServer = !blocked && !direct && exit != outbound;
  return RouteCheck(
    dnsServer: dnsServer,
    dnsRule: dnsRule,
    addresses: addresses,
    dnsError: addresses.isEmpty ? dnsErrors.firstOrNull ?? '' : '',
    dnsMs: dnsMs,
    ruleIndex: m == null ? null : int.parse(m[1]!),
    ruleText: m?[2],
    action: action.isEmpty ? 'route' : action.split('(').first,
    isFinal: m == null,
    direction: blocked || direct ? '' : outbound,
    exit: toServer ? exit : '',
    direct: direct,
    blocked: blocked,
    path: path,
    findings: [
      for (final f in trace.result?.findings ?? const <TestFinding>[]) f.code,
    ],
    error: route.result == StageResult.failed && !blocked ? route.error : error,
  );
}
