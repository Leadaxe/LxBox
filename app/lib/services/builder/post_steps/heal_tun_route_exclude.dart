part of '../post_steps.dart';

/// Post-step: §691 — `route_exclude_address` tun-inbound (var
/// `tun_route_exclude`, «Bypass the tunnel»). Снимает строку, если:
///
/// 1. она не CIDR (адрес + `/N` в пределах семейства) — ядро разбирает поле
///    как `netip.Prefix` и на ошибке не стартует;
/// 2. она накрывает адрес самого TUN (`address` tun-inbound) — трафик к
///    адресу TUN, в том числе DNS-перехват, уходит мимо туннеля и VPN
///    перестаёт работать.
///
/// На каждую снятую строку — предупреждение сборки. Опустевший список —
/// ключ снимается. Пересечение с пулом FakeIP и сетями за узлами не
/// проверяется (спека §691).
List<String> healTunRouteExclude(Map<String, dynamic> config) {
  final inbounds = config['inbounds'];
  if (inbounds is! List) return const [];
  final warnings = <String>[];
  for (final tun in inbounds) {
    if (tun is! Map<String, dynamic> || tun['type'] != 'tun') continue;
    final raw = tun['route_exclude_address'];
    if (raw is! List) continue;
    final address = tun['address'];
    final own = [
      if (address is List)
        for (final a in address)
          if (a is String) a,
    ];
    final kept = <String>[];
    for (final e in raw) {
      final text = '$e'.trim();
      switch (tunExcludeProblem(text, own)) {
        case TunExcludeNotRange():
          warnings.add('Tunnel bypass "$text" skipped: not an address range '
              '(CIDR, e.g. 192.168.0.0/16).');
          continue;
        case TunExcludeCoversTunnel():
          warnings.add('Tunnel bypass "$text" skipped: it covers the tunnel\'s '
              'own address.');
          continue;
        case null:
          break;
      }
      kept.add(text);
    }
    if (kept.isEmpty) {
      tun.remove('route_exclude_address');
    } else {
      tun['route_exclude_address'] = kept;
    }
  }
  return warnings;
}
