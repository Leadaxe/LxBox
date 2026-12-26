import 'dart:async';
import 'dart:convert';
import 'dart:io' hide BytesBuilder;
import 'dart:typed_data' show BytesBuilder;

import 'net_target.dart';

/// Задача 822 — чей домен или адрес: RDAP реестра, нет его — WHOIS (порт 43).
/// Адреса реестров — у IANA.

/// Ошибки, которые называет само приложение: экран пишет их словами.
const kWhoisUnknownForm = 'an answer of an unknown form';
const kWhoisNoServer = 'the registry has no server to ask';

class WhoisResult {
  const WhoisResult({
    required this.kind,
    required this.target,
    this.source = '',
    this.server = '',
    this.registered,
    this.owner,
    this.registrar,
    this.created,
    this.updated,
    this.expires,
    this.nameServers = const [],
    this.status = const [],
    this.network,
    this.range,
    this.country,
    this.error = '',
    this.timedOut = false,
  });
  final String kind;

  /// О чём спросили: домен, который регистрируют, а не поддомен.
  final String target;

  /// `rdap` | `whois`; пусто — никто не ответил.
  final String source;
  final String server;

  /// Домен занят; `null` — не узнали.
  final bool? registered;
  final String? owner, registrar, created, updated, expires;
  final List<String> nameServers, status;

  /// Для IP: имя сети, её диапазон, страна.
  final String? network, range, country;
  final String error;
  final bool timedOut;

  bool get ok => error.isEmpty;
}

/// Ответ HTTP: код, хост, который ответил, тело.
typedef HttpText = ({int status, String host, String body});

/// Сеть инструмента; в тестах — подставная.
class WhoisNet {
  const WhoisNet();
  static const _timeout = Duration(seconds: 8);
  static const _maxBytes = 1 << 20;

  Future<HttpText> get(Uri url) async {
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      return await () async {
        final req = await client.getUrl(url);
        req.headers.set(HttpHeaders.acceptHeader,
            'application/rdap+json, application/json');
        final resp = await req.close();
        return (
          status: resp.statusCode,
          host: resp.redirects.lastOrNull?.location.host.isNotEmpty == true
              ? resp.redirects.last.location.host
              : url.host,
          body: await _text(resp),
        );
      }()
          .timeout(_timeout);
    } finally {
      client.close(force: true);
    }
  }

  Future<String> whois(String server, String query) async {
    final socket = await Socket.connect(server, 43, timeout: _timeout);
    try {
      socket.add(utf8.encode('$query\r\n'));
      return await _text(socket).timeout(_timeout);
    } finally {
      socket.destroy();
    }
  }

  static Future<String> _text(Stream<List<int>> s) async {
    final b = BytesBuilder(copy: false);
    await for (final part in s) {
      b.add(part);
      if (b.length > _maxBytes) throw const FormatException('too long answer');
    }
    return utf8.decode(b.takeBytes(), allowMalformed: true);
  }
}

/// Кто это: владелец домена или сети. Не бросает.
Future<WhoisResult> lookupWhois(NetTarget target,
    {WhoisNet net = const WhoisNet()}) async {
  final asked = target.isIp ? [target.value] : _registrable(target.value);
  var error = '';
  var timedOut = false;
  for (final ask in [
    () => _rdap(target, asked, net),
    () => _whois43(target, asked, net),
  ]) {
    try {
      final r = await ask();
      if (r != null) return r;
    } catch (e) {
      timedOut |= e is TimeoutException;
      error = switch (e) {
        TimeoutException() => 'timeout',
        SocketException() => e.osError?.message ?? e.message,
        FormatException() => e.message,
        _ => '$e',
      };
    }
  }
  return WhoisResult(
    kind: target.kind,
    target: asked.last,
    error: error.isEmpty ? kWhoisNoServer : error,
    timedOut: timedOut,
  );
}

/// Домены, которые могли зарегистрировать: сначала три части (`example.co.uk`),
/// затем две. Списка публичных суффиксов в приложении нет — решает реестр.
List<String> _registrable(String domain) {
  final l = domain.split('.');
  return [
    if (l.length > 2) l.sublist(l.length - 3).join('.'),
    if (l.length > 1) l.sublist(l.length - 2).join('.') else domain,
  ];
}

Map<String, dynamic> _json(String s) {
  final v = jsonDecode(s);
  if (v is! Map<String, dynamic>) throw const FormatException('not RDAP');
  return v;
}

// ─── RDAP ───

/// Списки реестров IANA меняются раз в месяцы.
final _bootstrap = <String, List>{};

void resetWhoisCache() => _bootstrap.clear();

Future<List> _registries(String kind, WhoisNet net) async {
  final known = _bootstrap[kind];
  if (known != null) return known;
  final r = await net.get(Uri.parse('https://data.iana.org/rdap/$kind.json'));
  if (r.status != 200) throw FormatException('IANA: HTTP ${r.status}');
  return _bootstrap[kind] = _json(r.body)['services'] as List? ?? const [];
}

/// База RDAP для [target]; `null` — у реестра её нет.
Future<Uri?> _rdapBase(NetTarget target, WhoisNet net) async {
  final ip = target.ip;
  final kind = ip == null
      ? 'dns'
      : ip.type == InternetAddressType.IPv4
          ? 'ipv4'
          : 'ipv6';
  final zone = target.value.split('.').last;
  Uri? best;
  var bestBits = -1;
  for (final s in await _registries(kind, net)) {
    if (s is! List || s.length < 2) continue;
    final urls = [for (final u in s[1] as List) Uri.parse('$u')];
    final url =
        urls.where((u) => u.scheme == 'https').firstOrNull ?? urls.firstOrNull;
    for (final key in s[0] as List) {
      if (ip == null) {
        if (key == zone) return url;
        continue;
      }
      final bits = int.tryParse('$key'.split('/').last) ?? 0;
      if (bits > bestBits && ipInCidr(ip, '$key')) {
        best = url;
        bestBits = bits;
      }
    }
  }
  return best;
}

Future<WhoisResult?> _rdap(
    NetTarget target, List<String> asked, WhoisNet net) async {
  final base = await _rdapBase(target, net);
  if (base == null) return null;
  var host = base.host;
  for (final name in asked) {
    final r = await net.get(Uri.parse('${'$base'.endsWith('/') ? base : '$base/'}'
        '${target.isIp ? 'ip' : 'domain'}/$name'));
    host = r.host;
    if (r.status == 404 || r.status == 400) continue;
    if (r.status != 200) throw FormatException('$host: HTTP ${r.status}');
    final j = _json(r.body);
    return target.isIp
        ? _rdapIp(name, host, j)
        : _rdapDomain(name, host, j);
  }
  return WhoisResult(
      kind: target.kind,
      target: asked.last,
      source: 'rdap',
      server: host,
      registered: target.isIp ? null : false);
}

/// Заглушка вместо имени: владельца реестр не назвал.
final _hiddenRe = RegExp(r'^(?:redacted|not disclosed|data protected)', caseSensitive: false);

String? _some(Object? v) {
  final s = v is String ? v.trim() : '';
  return s.isEmpty ? null : s;
}

/// Имя участника с ролью [role] — на любой глубине: регистратор держит под
/// собой контакты.
String? _entity(Object? entities, Set<String> roles) {
  if (entities is! List) return null;
  for (final e in entities) {
    if (e is! Map) continue;
    final has = e['roles'];
    if (has is List && has.any(roles.contains)) {
      final card = e['vcardArray'];
      if (card is List && card.length > 1 && card[1] is List) {
        String? of(String field) => _some((card[1] as List)
            .whereType<List>()
            .where((f) => f.length > 3 && f[0] == field)
            .map((f) => f[3])
            .whereType<String>()
            .firstOrNull);
        final name = of('org') ?? of('fn');
        if (name != null && !_hiddenRe.hasMatch(name)) return name;
      }
    }
  }
  return null;
}

WhoisResult _rdapDomain(String name, String host, Map<String, dynamic> j) {
  String? date(String action) {
    for (final e in j['events'] as List? ?? const []) {
      if (e is Map && e['eventAction'] == action) {
        return _date('${e['eventDate']}');
      }
    }
    return null;
  }

  return WhoisResult(
    kind: 'domain',
    target: name,
    source: 'rdap',
    server: host,
    registered: true,
    owner: _entity(j['entities'], const {'registrant'}),
    registrar: _entity(j['entities'], const {'registrar'}),
    created: date('registration'),
    updated: date('last changed'),
    expires: date('expiration'),
    nameServers: _hosts([
      for (final n in j['nameservers'] as List? ?? const [])
        if (n is Map && n['ldhName'] is String) n['ldhName'] as String,
    ]),
    status: [for (final s in j['status'] as List? ?? const []) '$s'],
  );
}

WhoisResult _rdapIp(String ip, String host, Map<String, dynamic> j) =>
    WhoisResult(
      kind: 'ip',
      target: ip,
      source: 'rdap',
      server: host,
      owner: _entity(j['entities'], const {'registrant'}) ??
          _entity(j['entities'], const {'administrative'}),
      network: _some(j['name']),
      range: j['startAddress'] is String && j['endAddress'] is String
          ? '${j['startAddress']} - ${j['endAddress']}'
          : null,
      country: _some(j['country']),
    );

/// Имена серверов в одном виде: строчными, без точки в конце и повторов.
List<String> _hosts(List<String> names) => {
      for (final n in names) n.toLowerCase().replaceFirst(RegExp(r'\.$'), ''),
    }.toList();

/// День без времени; незнакомая запись — как есть.
String? _date(String? s) {
  if (s == null || s.trim().isEmpty) return null;
  final m = RegExp(r'^(\d{4})[-.](\d{2})[-.](\d{2})').firstMatch(s.trim());
  return m == null ? s.trim() : '${m[1]}-${m[2]}-${m[3]}';
}

// ─── WHOIS, порт 43 ───

/// `ключ: значение` по строкам; комментарии реестра отброшены.
List<(String, String)> _fields(String text) => [
      for (final line in const LineSplitter().convert(text))
        if (!line.startsWith('%') && !line.startsWith('#'))
          if (RegExp(r'^\s*([^:]{1,40}):\s*(\S.*?)\s*$').firstMatch(line)
              case final m?)
            (m[1]!.trim().toLowerCase(), m[2]!),
    ];

final _freeRe = RegExp(
    r'no match|not found|no entries found|no data found|no object found|status:\s*(?:free|available)',
    caseSensitive: false);

Future<WhoisResult?> _whois43(
    NetTarget target, List<String> asked, WhoisNet net) async {
  final zone = target.isIp ? target.value : target.value.split('.').last;
  final server = _fields(await net.whois('whois.iana.org', zone))
      .where((f) => f.$1 == 'refer' || f.$1 == 'whois')
      .firstOrNull
      ?.$2;
  if (server == null) return null;
  for (final name in asked) {
    // DENIC без ключа отвечает одним словом о состоянии.
    final text = await net.whois(
        server, server == 'whois.denic.de' ? '-T dn $name' : name);
    if (text.trim().isEmpty) throw FormatException('$server: an empty answer');
    final fields = _fields(text);
    String? of(List<String> keys) {
      for (final k in keys) {
        for (final f in fields) {
          if (f.$1 == k) return f.$2;
        }
      }
      return null;
    }

    List<String> all(Set<String> keys) => [
          for (final f in fields)
            if (keys.contains(f.$1)) f.$2,
        ];

    if (target.isIp) {
      return WhoisResult(
        kind: 'ip',
        target: name,
        source: 'whois',
        server: server,
        owner: of(['org-name', 'orgname', 'organization', 'owner', 'descr']),
        network: of(['netname']),
        range: of(['inetnum', 'inet6num', 'netrange', 'cidr']),
        country: of(['country']),
      );
    }
    final created = of(['created', 'creation date', 'registered on']);
    final registrar = of(['registrar', 'registrar name']);
    final servers = _hosts([
      for (final n in all(const {'nserver', 'name server'})) n.split(RegExp(r'\s')).first,
    ]);
    final status = all(const {'state', 'domain status', 'status'});
    if (created == null && registrar == null && servers.isEmpty) {
      if (_freeRe.hasMatch(text)) continue;
      if (status.isEmpty) throw FormatException('$server: $kWhoisUnknownForm');
    }
    return WhoisResult(
      kind: 'domain',
      target: name,
      source: 'whois',
      server: server,
      registered: true,
      owner: switch (of(['org', 'person', 'registrant organization', 'registrant name', 'registrant'])) {
        final o? when !_hiddenRe.hasMatch(o) => o,
        _ => null,
      },
      registrar: registrar,
      created: _date(created),
      updated: _date(of(['updated date', 'last updated', 'changed'])),
      expires: _date(of([
        'paid-till',
        'registry expiry date',
        'registrar registration expiration date',
        'expiry date',
        'expires',
      ])),
      nameServers: servers,
      status: status,
    );
  }
  return WhoisResult(
      kind: 'domain',
      target: asked.last,
      source: 'whois',
      server: server,
      registered: false);
}
