import 'dart:io';

/// Сети телефона для помощника: [raw] — ответ `getNetworkFacts`.
///
/// `ipv4` / `ipv6` говорят о самой сети под туннелем: есть маршрут по
/// умолчанию и адрес, с которым по нему можно выйти. Внешние адреса человека
/// не уходят: от них остаётся только начало.
Map<String, Object?> aiNetworkFacts(List<Map<String, Object?>> raw) {
  final own = {
    for (final n in raw)
      for (final a in _strings(n['addresses'])) ?_site(a),
  };
  final interfaces = [
    for (final n in raw)
      {
        ...n,
        'addresses': [for (final a in _strings(n['addresses'])) aiMaskAddress(a)],
        // DNS на домашнем роутере выдал бы префикс дома.
        'dns': [
          for (final d in _strings(n['dns']))
            own.contains(_site(d)) ? aiMaskAddress(d) : d,
        ],
        'default_routes': {
          for (final e in _map(n['default_routes']).entries)
            '${e.key}': '${e.value}'.isEmpty ? 'on-link' : aiMaskAddress('${e.value}'),
        },
      },
  ];
  final under = [
    for (final n in raw)
      if (n['type'] != 'vpn' && n['internet'] == true) n,
  ];
  // Под туннелем сеть по умолчанию — он сам; тогда берём проверенную системой.
  final net = under.where((n) => n['default'] == true).firstOrNull ??
      under.where((n) => n['validated'] == true).firstOrNull ??
      under.firstOrNull;
  return {
    if (net != null) ...{
      'ipv4': _reaches(net, 'ipv4'),
      'ipv6': _reaches(net, 'ipv6'),
      'metered': net['metered'] == true,
    },
    'interfaces': interfaces,
  };
}

/// Первые 48 бит IPv6 — сеть одного дома; у IPv4 — `null`.
String? _site(String cidr) {
  final ip = InternetAddress.tryParse(cidr.split('/').first);
  if (ip == null || ip.type != InternetAddressType.IPv6) return null;
  return ip.rawAddress.take(6).join('.');
}

bool _reaches(Map<String, Object?> n, String family) =>
    _map(n['default_routes']).containsKey(family) &&
    _strings(n['addresses']).any((a) {
      final ip = InternetAddress.tryParse(a.split('/').first);
      if (ip == null || ip.isLinkLocal || ip.isLoopback) return false;
      final v6 = ip.type == InternetAddressType.IPv6;
      if (v6 != (family == 'ipv6')) return false;
      // fc00::/7 — адрес внутренней сети, наружу с ним не выйти.
      return !v6 || ip.rawAddress[0] & 0xfe != 0xfc;
    });

/// Внешний адрес — только начало и длина префикса; адрес внутренней сети —
/// как есть. В fe80:: бывает зашит MAC, он тоже скрыт.
String aiMaskAddress(String cidr) {
  final parts = cidr.split('/');
  final ip = InternetAddress.tryParse(parts.first);
  if (ip == null) return cidr;
  final tail = parts.length > 1 ? '/${parts[1]}' : '';
  final b = ip.rawAddress;
  if (ip.type == InternetAddressType.IPv6) {
    if (ip.isLinkLocal) return 'fe80::…$tail';
    if (b[0] & 0xfe == 0xfc || ip.isLoopback) return cidr;
    String group(int i) => ((b[i] << 8) | b[i + 1]).toRadixString(16);
    return '${group(0)}:${group(2)}:…$tail (public)';
  }
  final local = b[0] == 10 ||
      b[0] == 127 ||
      (b[0] == 172 && b[1] & 0xf0 == 16) ||
      (b[0] == 192 && b[1] == 168) ||
      (b[0] == 169 && b[1] == 254) ||
      (b[0] == 100 && b[1] & 0xc0 == 64) ||
      // 192.0.0.0/29 — адрес телефона в сотовой сети только с IPv6 (464XLAT).
      (b[0] == 192 && b[1] == 0 && b[2] == 0);
  return local ? cidr : '${b[0]}.${b[1]}.…$tail (public)';
}

Map _map(Object? v) => v is Map ? v : const {};

List<String> _strings(Object? v) => [
      if (v is List)
        for (final e in v) '$e',
    ];
