import '../../models/config_node.dart';
import '../../vpn/cc_channel.dart';
import 'net_target.dart';
import 'route_check.dart';

/// Задача 822 — вызов ядра `MatchRoute` (SPEC 139 §3.7): правило и цепочка
/// одним ответом. Ядро его не знает — `null`, работает прежний путь.
abstract final class MatchRoute {
  /// Как программа за TUN: сначала DNS, потом правила для его адреса.
  static Future<RouteCheck?> route(String url,
      {String app = '', bool udp = false, required ParsedConfig config}) async {
    final m = await CcChannel.instance.matchRoute(url,
        packageName: app, network: udp ? 'udp' : '', appDns: true);
    return m == null ? null : routeCheckOfMatch(m, config: config);
  }

  /// Теги наборов конфига, где лежит [target]; `null` — ядро не ответило.
  static Future<Set<String>?> ruleSets(NetTarget target) async {
    final m = await CcChannel.instance.matchRoute(target.value);
    if (m == null || '${m['rule'] ?? ''}'.isEmpty) return null;
    return {for (final t in m['rule_sets'] as List? ?? const []) '$t'};
  }
}
