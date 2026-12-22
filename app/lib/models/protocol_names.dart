/// Протокол сервера привычным написанием (решение владельца 03.12.2026,
/// набор — как у лаунчера, `configtypes` d8895c77): VLESS, Hysteria2,
/// OpenConnect, MASQUE… Неизвестный тип — заглавными.
String protocolName(String type) =>
    _protocolNames[type.toLowerCase()] ?? type.toUpperCase();

/// То же заглавными — тип узла в подписях списков и окон выбора
/// (`OPENVPN · адрес:порт`): имя протокола, а не код типа `openvpn-client`.
String protocolCaps(String type) => protocolName(type).toUpperCase();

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
