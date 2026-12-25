import 'dart:convert';

import '../../../config/consts.dart' show kDirectOutboundTag;
import '../../../controllers/home_controller.dart';
import '../../../models/config_node.dart';
import '../../../vpn/box_vpn_client.dart';
import '../../../vpn/cc_channel.dart';
import '../../diagnostics/connection_test.dart';
import '../../diagnostics/dns_lookup.dart';
import '../../diagnostics/dns_message.dart' show kDnsTypes;
import '../../diagnostics/dns_server_query.dart';
import '../../diagnostics/exact_time.dart';
import '../../diagnostics/exit_scan.dart';
import '../../diagnostics/key_tools.dart';
import '../../diagnostics/match_route.dart';
import '../../diagnostics/net_target.dart';
import '../../diagnostics/route_check.dart';
import '../../diagnostics/rule_set_search.dart';
import '../../diagnostics/system_dns.dart';
import '../../diagnostics/whois.dart';
import '../../selector_info.dart';
import '../../subscription/user_agent.dart';
import '../context.dart';
import '../contract/errors.dart';
import '../transport/request.dart';
import '_body.dart';
import '_shared.dart' show fieldBool, fieldString;
import 'nodes_measure.dart' show tagsOfDirections;

/// Задача 822 — инструменты сети и ключей. Все только читают: ни выбор
/// серверов, ни настройки не меняются. Имена полей — общие с лаунчером.

/// Подмена сети в тестах.
Future<ExactTimeResult> Function(List<NtpServer> servers) exactTimeCheck =
    (servers) => checkExactTime(servers: servers);
Future<WhoisResult> Function(NetTarget target) whoisLookup = lookupWhois;

Future<bool> _vpnUp() async => (await BoxVpnClient().getVpnStatus()).isUp;

Map<String, dynamic> _config(DebugContext ctx) {
  try {
    final v = jsonDecode(ctx.home?.state.configRaw ?? '');
    return v is Map<String, dynamic> ? v : const {};
  } on FormatException {
    return const {};
  }
}

String _text(Map<String, dynamic> body, String key) =>
    fieldString(body, key)?.trim() ?? '';

NetTarget _target(Map<String, dynamic> body, String key) =>
    NetTarget.parse(_text(body, key)) ??
    (throw BadRequest('body must contain "$key": a domain or an IP'));

String _url(Map<String, dynamic> body) =>
    normalizeCheckUrl(_text(body, 'url')) ??
    (throw const BadRequest('body must contain a valid "url"'));

/// Местное время со сдвигом зоны: `2026-12-26T14:03:07.120+03:00`.
String _isoLocal(DateTime utc) {
  final offset = utc.toLocal().timeZoneOffset;
  final shifted = utc.toUtc().add(offset).toIso8601String();
  final cut = shifted.replaceFirst(RegExp(r'(\.\d{3})?\d*Z$'), '');
  final millis = RegExp(r'\.\d{3}').firstMatch(shifted)?[0] ?? '';
  final m = offset.inMinutes.abs();
  String two(int v) => '$v'.padLeft(2, '0');
  return '$cut$millis${offset.isNegative ? '-' : '+'}${two(m ~/ 60)}:${two(m % 60)}';
}

Future<Map<String, Object?>> netToolTime(
    DebugRequest req, DebugContext ctx) async {
  final server = (req.q('server') ?? '').trim();
  final servers = <NtpServer>[
    if (server.isNotEmpty)
      switch (RegExp(r'^\[?([^\[\]\s/]+?)\]?(?::(\d{1,5}))?$').firstMatch(server)) {
        final m? => (host: m[1]!, port: int.parse(m[2] ?? '123')),
        null => throw const BadRequest('server: host or host:port'),
      }
    else
      ...kNtpServers,
  ];
  final r = await exactTimeCheck(servers);
  final local = r.deviceTime.toLocal();
  final exact = r.exactTime;
  return {
    'outcome': r.offset == null ? 'failed' : 'ok',
    'device_time': _isoLocal(r.deviceTime),
    'exact_time': exact == null ? null : _isoLocal(exact),
    'offset_ms': r.offset?.inMilliseconds,
    'precision_ms': r.offset == null ? null : r.precision.inMilliseconds,
    'source': r.source?.name ?? '',
    'server': r.server,
    'zone': local.timeZoneName,
    'zone_offset_s': local.timeZoneOffset.inSeconds,
    'limit_ms': kClockLimit.inMilliseconds,
    'within_limit': r.withinLimit,
    'advice': r.withinLimit == false
        ? 'Some servers refuse a clock this far off (Shadowsocks 2022 allows '
            '30 s). Turn on automatic date and time in Android Settings → '
            'System → Date & time.'
        : '',
    'error': r.error,
  };
}

Future<Map<String, Object?>> netToolKeys(
    DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, const {'kind', 'private_key'});
  final kind = _text(body, 'kind');
  final private = _text(body, 'private_key');
  switch (kind) {
    case 'uuid' when private.isEmpty:
      return {'kind': kind, 'uuid': newSecretUuid()};
    case 'wireguard' when private.isEmpty:
      final k = await newWireguardKeys();
      return {
        'kind': kind,
        'private_key': k.privateKey,
        'public_key': k.publicKey,
      };
    case 'wireguard':
      try {
        return {'kind': kind, 'public_key': await wireguardPublicKey(private)};
      } on InvalidPrivateKey catch (e) {
        throw BadRequest('$e');
      }
  }
  throw const BadRequest(
      'kind: wireguard | uuid; "private_key" only with wireguard');
}

Future<Map<String, Object?>> netToolRuleSets(
    DebugRequest req, DebugContext ctx) async {
  final target = _target(strictBody(req, const {'target'}), 'target');
  final config = _config(ctx);
  final r = (await _vpnUp() ? await MatchRoute.ruleSets(target) : null) ??
      await searchRuleSets(
        target,
        await collectRuleSets(config: config),
        resolve: (d) => resolveRealAddresses(d, fakeIpRanges(config)),
      );
  List<Object?> owners(RuleSetSource s) => [
        for (final o in s.rules)
          {
            'name': o.name,
            'enabled': o.enabled,
            'action': o.action,
            'direction': o.direction,
          },
      ];
  return {
    'outcome': 'ok',
    'target': target.value,
    'kind': target.kind,
    'matches': [
      for (final m in r.matches)
        {
          'rule_set': m.set.name,
          'updated_at': m.set.updatedAt?.toUtc().toIso8601String(),
          'matched_by': m.ip == null ? 'domain' : 'ip',
          'ip': m.ip,
          'conditional': m.conditional,
          'rules': owners(m.set),
        },
    ],
    'checked': r.checked,
    'not_checked': [
      for (final s in r.skipped)
        {
          'rule_set': s.set.name,
          'reason': s.reason.wire,
          'rules': owners(s.set),
        },
    ],
    'dns_error': r.dnsError,
    'error': '',
  };
}

Future<Map<String, Object?>> netToolDns(
    DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, const {'name', 'types', 'server'});
  final target = _target(body, 'name');
  List<String>? types;
  if (body['types'] case final raw?) {
    if (raw is! List ||
        raw.isEmpty ||
        raw.any((t) => !kDnsTypes.containsKey('$t'.toUpperCase()))) {
      throw BadRequest('types: a list of ${kDnsTypes.keys.join(', ')}');
    }
    types = {for (final t in raw) '$t'.toUpperCase()}.toList();
  }
  final text = _text(body, 'server');
  final server = text.isEmpty ? null : DnsServerAddress.parse(text);
  if (text.isNotEmpty && server == null) {
    throw const BadRequest('server: https://…, tls://host, IP or IP:port');
  }
  final r = await lookupDns(target,
      types: types, server: server, vpnUp: await _vpnUp());
  return {
    'outcome': r.answers.any((a) => a.outcome == DnsOutcome.ok)
        ? 'ok'
        : r.answers.any((a) => a.outcome == DnsOutcome.timeout)
            ? 'timeout'
            : 'failed',
    'name': r.name,
    'verdict': r.verdict.name,
    'signs': [
      for (final s in r.signs)
        {'code': s.code, 'source': s.source.name, 'address': s.address},
    ],
    'answers': [
      for (final a in r.answers)
        {
          'source': a.source.name,
          'server': a.server,
          'outcome': a.outcome.wire,
          'elapsed_ms': a.elapsedMs,
          'intercepted': a.intercepted,
          'records': [
            for (final x in a.records)
              {'type': x.type, 'name': x.name, 'value': x.value, 'ttl': x.ttl},
          ],
          'empty': a.empty,
          'failed': [
            for (final f in a.failed) {'type': f.type, 'error': f.error},
          ],
          'error': a.error,
        },
    ],
    'error': '',
  };
}

Future<Map<String, Object?>> netToolWhois(
    DebugRequest req, DebugContext ctx) async {
  final r = await whoisLookup(
      _target(strictBody(req, const {'target'}), 'target'));
  return {
    'outcome': r.ok
        ? 'ok'
        : r.timedOut
            ? 'timeout'
            : 'failed',
    'kind': r.kind,
    'target': r.target,
    'source': r.source,
    'server': r.server,
    if (r.kind == 'domain') ...{
      'registered': r.registered,
      'owner': r.owner,
      'registrar': r.registrar,
      'created': r.created,
      'updated': r.updated,
      'expires': r.expires,
      'name_servers': r.nameServers,
      'status': r.status,
    } else ...{
      'owner': r.owner,
      'network': r.network,
      'range': r.range,
      'country': r.country,
    },
    'error': r.error,
  };
}

Future<Map<String, Object?>> netToolRoute(
    DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, const {'url', 'app', 'udp'});
  final url = _url(body);
  final app = _text(body, 'app');
  final udp = fieldBool(body, 'udp') ?? false;
  final target = NetTarget.parse(url) ??
      (throw const BadRequest('body must contain a valid "url"'));
  final RouteCheck r;
  final String outcome;
  if (!await _vpnUp()) {
    // Без ядра виден только ответ DNS сети.
    final dns = target.isIp
        ? null
        : await askSystemDns(target.value, const ['A', 'AAAA']);
    r = RouteCheck(
      dnsServer: dns?.server,
      addresses: dns?.addresses.toList() ?? [target.value],
      dnsError: dns?.error ?? '',
    );
    outcome = 'vpn_off';
  } else if (await MatchRoute.route(url, app: app, udp: udp) case final got?) {
    r = got;
    outcome = got.error.isEmpty ? 'ok' : 'failed';
  } else {
    final cc = CcChannel.instance;
    if (cc.connectionTestBusy) {
      r = const RouteCheck();
      outcome = 'busy';
    } else {
      final trace = await cc.connectionTestByRules(
          link: url,
          packageName: app,
          depth: ConnectionTestDepth.route,
          network: udp ? 'udp' : '');
      final got = routeCheckOfTrace(trace,
          host: target.value,
          config: ctx.home?.state.activeModel ?? const ParsedConfig.empty());
      r = got;
      outcome = switch (got.error) {
        '' => 'ok',
        'timeout' || 'busy' => got.error,
        _ => 'failed',
      };
    }
  }
  final known = outcome == 'ok';
  return {
    'outcome': outcome,
    'dns': {
      'server': r.dnsServer,
      'rule': r.dnsRule,
      'addresses':
          r.addresses.isEmpty && target.isIp ? [target.value] : r.addresses,
      'error': r.dnsError,
    },
    'rule': known
        ? {
            'index': r.ruleIndex,
            'text': r.ruleText,
            'action': r.action,
            'final': r.isFinal,
          }
        : null,
    'route': known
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
    'findings': r.findings,
    'error': r.error,
    'advice': outcome == 'vpn_off' ? 'Turn the VPN on: the core decides.' : '',
  };
}

int _int(Map<String, dynamic> body, String key, int fallback, int max) {
  final v = body[key] ?? fallback;
  if (v is! int || v < 1 || v > max) throw BadRequest('$key: 1..$max');
  return v;
}

/// Серверы для обхода: сначала выбранный, дальше по известной задержке;
/// не измеренные — в порядке конфига, не ответившие — последними.
List<String> orderExits(Iterable<String> tags,
    {String? selected, required int? Function(String tag) delayOf}) {
  int rank(String t) => switch (delayOf(t)) {
        _ when t == selected => -1,
        null => 1 << 29,
        final d when d < 0 => 1 << 30,
        final d => d,
      };
  final list = tags.toList();
  final place = {for (final (i, t) in list.indexed) t: i};
  return list
    ..sort((a, b) {
      final c = rank(a).compareTo(rank(b));
      return c != 0 ? c : place[a]!.compareTo(place[b]!);
    });
}

Future<List<String>> _exitsOf(HomeController home, String direction,
    Object? wanted) async {
  final model = home.state.activeModel;
  if (wanted != null) {
    if (wanted is! List || wanted.isEmpty || wanted.any((e) => e is! String)) {
      throw const BadRequest('exits: a list of server tags');
    }
    for (final t in wanted) {
      if (model[t as String] == null) throw NotFound('exit: $t');
    }
    return {...wanted.cast<String>()}.toList();
  }
  final inside = await tagsOfDirections([direction], model);
  String? selected = direction;
  for (var i = 0; i < 8 && selected != null; i++) {
    if (model[selected]?.raw['outbounds'] is! List) break;
    selected = SelectorInfo.I.selectedOf(selected);
  }
  return orderExits(
    [
      for (final n in model.nodes)
        if (inside.contains(n.tag) &&
            !n.isControl &&
            !model.hasNoInternetRoute(n.tag))
          n.tag,
    ],
    selected: selected,
    delayOf: home.state.delayOf,
  );
}

/// Одна проверка через тег работающего ядра. Тело не нужно — один байт.
Future<ExitCheckResult> _checkByCore(String url, String exit) async =>
    ExitCheckResult.ofTrace(
      exit == kDirectOutboundTag ? '' : exit,
      await CcChannel.instance.connectionTestOnce(
          link: url,
          tag: exit,
          userAgent: resolveAppUserAgent(),
          maxBytes: 1,
          timeout: kExitCheckTimeout),
    );

Map<String, Object?> _exit(ExitCheckResult r) => {
      'outcome': r.outcome,
      'failed_stage': r.failedStage,
      'error': r.error,
      'http_status': r.httpStatus,
      'elapsed_ms': r.elapsedMs,
    };

Future<Map<String, Object?>> netToolExits(
    DebugRequest req, DebugContext ctx) async {
  final body =
      strictBody(req, const {'url', 'direction', 'exits', 'limit', 'wait'});
  final url = _url(body);
  final limit = _int(body, 'limit', kExitScanLimit, kExitScanMaxLimit);
  final wait = _int(body, 'wait', 25, 60);
  final home = ctx.requireHome();
  final asked = _text(body, 'direction');
  final direction =
      asked.isEmpty ? home.state.selectedGroup ?? '' : asked;
  if (direction.isEmpty && body['exits'] == null) {
    throw const BadRequest('no group is selected: name "direction"');
  }
  final exits = await _exitsOf(home, direction, body['exits']);
  final up = await _vpnUp();
  final r = await ExitScan(
    exits: up ? exits : const [],
    check: (tag) => _checkByCore(url, tag),
    checkDirect: () => up
        ? _checkByCore(url, kDirectOutboundTag)
        : checkDirectWithoutCore(url),
    // Названные серверы проверяются все.
    limit: body['exits'] != null && body['limit'] == null
        ? kExitScanMaxLimit
        : limit,
    wait: Duration(seconds: wait),
  ).run();
  final left = up ? r.notChecked : exits;
  return {
    'outcome': up ? 'ok' : 'vpn_off',
    'url': url,
    'direction': direction,
    'complete': up && r.complete,
    'direct': r.direct == null ? null : _exit(r.direct!),
    'results': [
      for (final x in r.results) {'exit': x.exit, ..._exit(x)},
    ],
    'summary': {
      'total': exits.length,
      'checked': r.results.length,
      'opened': r.opened,
      'failed': r.results.length - r.opened,
      'not_checked': left.length,
    },
    'not_checked': left.take(20).toList(),
    'error': '',
  };
}
