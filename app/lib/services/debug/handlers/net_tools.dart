import '../../../controllers/home_controller.dart';
import '../../diagnostics/connection_test.dart';
import '../../diagnostics/dns_lookup.dart';
import '../../diagnostics/dns_message.dart' show kDnsTypes;
import '../../diagnostics/dns_server_query.dart';
import '../../diagnostics/exact_time.dart';
import '../../diagnostics/exit_scan.dart';
import '../../diagnostics/key_tools.dart';
import '../../diagnostics/net_target.dart';
import '../../diagnostics/rule_set_search.dart';
import '../../diagnostics/tool_runs.dart';
import '../../diagnostics/whois.dart';
import '../context.dart';
import '../contract/errors.dart';
import '../transport/request.dart';
import '_body.dart';
import '_shared.dart' show fieldString, tagIgnoringSpaces;

/// Задача 822 — инструменты сети и ключей. Все только читают: ни выбор
/// серверов, ни настройки не меняются. Имена полей — общие с лаунчером.

/// Подмена сети в тестах.
Future<ExactTimeResult> Function(List<NtpServer> servers) exactTimeCheck =
    (servers) => checkExactTime(servers: servers);
Future<WhoisResult> Function(NetTarget target) whoisLookup = lookupWhois;

Map<String, dynamic> _config(DebugContext ctx) =>
    toolsConfig(ctx.home?.state.configRaw ?? '');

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
  final r = await findRuleSets(target, _config(ctx));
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
  final body = strictBody(req, const {'name', 'types', 'server', 'system'});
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
  final up = await toolsVpnUp();
  final system = _pastVpn(body, 'system', vpnUp: up);
  final r = await lookupDns(target,
      types: types,
      server: server,
      vpnUp: up,
      askSystem: system,
      checkCertificates: system || !appOutsideVpn(_config(ctx)));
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

int _int(Map<String, dynamic> body, String key, int fallback, int max) {
  final v = body[key] ?? fallback;
  if (v is! int || v < 1 || v > max) throw BadRequest('$key: 1..$max');
  return v;
}

/// Запрос мимо VPN: при включённом VPN — только если просят, имя сайта увидит
/// оператор.
bool _pastVpn(Map<String, dynamic> body, String key, {required bool vpnUp}) =>
    switch (body[key]) {
      null => !vpnUp,
      final bool v => v,
      _ => throw BadRequest('$key: true | false'),
    };

/// Серверы запроса: названные или вся группа.
List<String> _exitsOf(HomeController home, String direction, Object? wanted) {
  final model = home.state.activeModel;
  if (wanted == null) {
    if (model[direction] == null) throw NotFound('direction: $direction');
    return exitsOfGroup(model, direction, delayOf: home.state.delayOf);
  }
  if (wanted is! List || wanted.isEmpty || wanted.any((e) => e is! String)) {
    throw const BadRequest('exits: a list of server tags');
  }
  final named = {
    for (final t in wanted) tagIgnoringSpaces(model.byTag.keys, t as String),
  };
  for (final t in named) {
    if (model[t] == null) throw NotFound('exit: $t');
  }
  return named.toList();
}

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
      strictBody(
          req, const {'url', 'direction', 'exits', 'limit', 'wait', 'direct'});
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
  final exits = _exitsOf(home, direction, body['exits']);
  final up = await toolsVpnUp();
  final direct = _pastVpn(body, 'direct', vpnUp: up);
  final r = await exitScan(
    url,
    exits,
    vpnUp: up,
    // Названные серверы проверяются все.
    limit: body['exits'] != null && body['limit'] == null
        ? kExitScanMaxLimit
        : limit,
    wait: Duration(seconds: wait),
    direct: direct,
  ).run();
  final left = up ? r.notChecked : exits;
  return {
    'outcome': up ? 'ok' : 'vpn_off',
    'url': url,
    'direction': direction,
    'complete': up && r.complete,
    'direct': !direct
        ? _exit(const ExitCheckResult('', outcome: 'not_asked'))
        : r.direct == null
            ? null
            : _exit(r.direct!),
    'results': [
      for (final x in r.results) {'exit': x.exit, ..._exit(x)},
    ],
    'summary': {
      'total': exits.length,
      'checked': r.results.length,
      'opened': r.opened,
      'refused': r.refused,
      'failed': r.results.length - r.opened - r.refused,
      'not_checked': left.length,
    },
    'not_checked': left.take(20).toList(),
    'error': '',
  };
}
