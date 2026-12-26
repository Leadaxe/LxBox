/// Протокол сервера привычным написанием (решение владельца 03.12.2026,
/// набор — как у лаунчера, `configtypes` d8895c77): VLESS, Hysteria2,
/// OpenConnect, MASQUE… Неизвестный тип — заглавными.
String protocolName(String type) =>
    _protocolNames[type.toLowerCase()] ?? type.toUpperCase();

/// Тип для показа человеку: HTTP-прокси, к которому подключаются по TLS, —
/// `https` (решение владельца 25.12.2026); SOCKS — с версией: `socks5`,
/// `socks4`, `socks4a` (26.12.2026), без указанной — пятая, как берёт ядро.
/// Только показ: в конфиге, хранении и фильтрах тип остаётся `http` и `socks`.
String shownType(String type, {required bool tls, String version = ''}) =>
    switch (type) {
      'http' when tls => 'https',
      'socks' => 'socks${version.isEmpty ? '5' : version}',
      _ => type,
    };

/// [shownType] узла собранного конфига; [raw] — его тело.
String shownTypeOfBody(String type, Map<String, dynamic>? raw) {
  final tls = raw?['tls'];
  final version = raw?['version'];
  return shownType(type,
      tls: tls is Map && tls['enabled'] == true,
      version: version is String ? version : '');
}

/// То же заглавными — тип узла в подписях списков и окон выбора
/// (`OPENVPN · адрес:порт`): имя протокола, а не код типа `openvpn-client`.
String protocolCaps(String type) =>
    type == 'socks4a' ? 'SOCKS4a' : protocolName(type).toUpperCase();

// l10n-exempt: protocol names, Latin in every locale
const _protocolNames = <String, String>{
  'anytls': 'AnyTLS',
  'http': 'HTTP',
  'hysteria': 'Hysteria',
  'hysteria2': 'Hysteria2',
  'masque': 'MASQUE',
  'masque-client': 'MASQUE', // форма ядра 1.15
  'naive': 'Naive',
  'openconnect': 'OpenConnect',
  'openvpn': 'OpenVPN',
  'openvpn-client': 'OpenVPN',
  'shadowsocks': 'Shadowsocks',
  'shadowtls': 'ShadowTLS',
  'socks': 'SOCKS',
  'socks4a': 'SOCKS4a',
  'ssh': 'SSH',
  'tailscale': 'Tailscale',
  'trojan': 'Trojan',
  'trusttunnel': 'TrustTunnel',
  'tuic': 'TUIC',
  'vless': 'VLESS',
  'vmess': 'VMess',
  'wireguard': 'WireGuard',
  'awg': 'AmneziaWG',
  'amneziawg': 'AmneziaWG',
};
