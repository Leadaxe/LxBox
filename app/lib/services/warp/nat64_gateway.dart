/// Публичные шлюзы NAT64: сервер WARP за шлюзом виден по IPv6-адресу
/// «префикс шлюза + IPv4 сервера», а Cloudflare видит адрес шлюза, поэтому
/// страна выхода становится страной шлюза. Данные — секция `nat64` файла
/// `warp_endpoints.json`.
library;

import 'dart:io' show InternetAddress, InternetAddressType;

/// Один шлюз.
class Nat64Gateway {
  const Nat64Gateway({
    required this.name,
    required this.country,
    required this.prefix,
    this.slow = false,
  });

  /// Город.
  final String name;

  /// Код страны ISO 3166-1.
  final String country;

  /// Начало адреса; IPv4 сервера дописывается к нему как есть.
  final String prefix;
  final bool slow;

  String get flag => countryFlag(country);

  /// Адрес сервера [ipv4] за шлюзом, как его пишут люди (`…::1:162.159.192.1`).
  String shown(String ipv4) => '$prefix$ipv4';

  /// Тот же адрес в обычной записи IPv6 — она идёт в узел. `null` — битые
  /// данные.
  String? address(String ipv4) {
    final a = InternetAddress.tryParse(shown(ipv4));
    return a == null
        ? null
        : InternetAddress.fromRawAddress(a.rawAddress).address;
  }

  /// IPv4 сервера в адресе [host], если тот за этим шлюзом; иначе `null`.
  String? ipv4In(String host) {
    final a = InternetAddress.tryParse(host);
    final base = InternetAddress.tryParse(shown('0.0.0.0'));
    if (a == null || base == null || a.type != InternetAddressType.IPv6) {
      return null;
    }
    for (var i = 0; i < 12; i++) {
      if (a.rawAddress[i] != base.rawAddress[i]) return null;
    }
    return a.rawAddress.sublist(12).join('.');
  }

  static Nat64Gateway? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name'], country = raw['country'], prefix = raw['prefix'];
    if (name is! String || country is! String || prefix is! String) return null;
    final g = Nat64Gateway(
        name: name,
        country: country,
        prefix: prefix,
        slow: raw['slow'] == true);
    return g.address('192.0.2.1') == null ? null : g;
  }
}

/// Шлюзы, адреса серверов WARP за ними и порты, проверенные через шлюзы.
class Nat64Pool {
  const Nat64Pool({
    this.gateways = const [],
    this.wgServer = '',
    this.wgPorts = const [],
    this.masqueServer = '',
    this.masquePorts = const [],
  });

  final List<Nat64Gateway> gateways;
  final String wgServer;
  final List<int> wgPorts;
  final String masqueServer;
  final List<int> masquePorts;

  String serverFor({required bool masque}) => masque ? masqueServer : wgServer;
  List<int> portsFor({required bool masque}) => masque ? masquePorts : wgPorts;

  /// Шлюз, за которым стоит адрес [host]; `null` — адрес прямой.
  Nat64Gateway? of(String host) {
    if (!host.contains(':')) return null;
    for (final g in gateways) {
      if (g.ipv4In(host) != null) return g;
    }
    return null;
  }

  static Nat64Pool fromJson(Object? raw) {
    if (raw is! Map) return const Nat64Pool();
    String server(Object? m) =>
        m is Map && m['server'] is String ? m['server'] as String : '';
    List<int> ports(Object? m) => [
          if (m is Map && m['ports'] is List)
            for (final p in m['ports'] as List)
              if (p is num) p.toInt(),
        ];
    final list = raw['gateways'];
    return Nat64Pool(
      gateways: [
        if (list is List)
          for (final g in list) ?Nat64Gateway.fromJson(g),
      ],
      wgServer: server(raw['wireguard']),
      wgPorts: ports(raw['wireguard']),
      masqueServer: server(raw['masque']),
      masquePorts: ports(raw['masque']),
    );
  }
}

/// Флаг страны по коду ISO 3166-1; пусто — код не из двух букв.
String countryFlag(String code) {
  final c = code.toUpperCase();
  if (!RegExp(r'^[A-Z]{2}$').hasMatch(c)) return '';
  return String.fromCharCodes(
      [for (final u in c.codeUnits) 0x1F1E6 + u - 0x41]);
}
