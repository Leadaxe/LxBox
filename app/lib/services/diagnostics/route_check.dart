import '../../config/consts.dart' show kDirectOutboundTag;
import '../../models/config_node.dart';
import '../../vpn/box_vpn_client.dart';
import '../../vpn/cc_channel.dart';
import '../runtime_chain.dart';

/// Задача 822 — «куда пойдёт» адрес: ответ `MatchRoute` работающего ядра
/// (SPEC 139 §3.7). Сайт не открывается, выполняется только DNS-запрос.

typedef PathHop = ({String tag, String type});

class RouteCheck {
  const RouteCheck({
    this.dnsServer,
    this.dnsRule,
    this.addresses = const [],
    this.dnsError = '',
    this.hasRule = false,
    this.ruleIndex,
    this.ruleText,
    this.action = '',
    this.direction = '',
    this.exit = '',
    this.direct = false,
    this.blocked = false,
    this.path = const [],
    this.ruleSet,
    this.ruleSets = const [],
    this.notEvaluated = const [],
    this.error = '',
  });

  final String? dnsServer, dnsRule;
  final List<String> addresses;
  final String dnsError;

  /// Ядро назвало правило (в том числе «по умолчанию»); `false` — запрос не
  /// разобран или вызов не удался, причина в [error].
  final bool hasRule;

  /// Место правила в конфиге и его условия; `null` — ни одно не сработало.
  final int? ruleIndex;
  final String? ruleText;
  final String action;
  final String direction, exit;
  final bool direct, blocked;

  /// От Направления до сервера и дальше через его цепочку.
  final List<PathHop> path;

  /// Набор, из-за которого сработало правило, и все наборы, где лежит адрес.
  final String? ruleSet;
  final List<String> ruleSets;

  /// Правила, исход которых ядро решить не смогло, и почему.
  final List<({String rule, String reason})> notEvaluated;
  final String error;

  bool get isFinal => hasRule && ruleIndex == null;
}

/// Поля [m] — `MatchRouteResponse` ядра в snake_case.
RouteCheck routeCheckOf(Map<String, dynamic> m, {required ParsedConfig config}) {
  String text(String k) => '${m[k] ?? ''}';
  String? some(String k) => text(k).isEmpty ? null : text(k);
  List<String> strings(String k) =>
      [for (final x in m[k] as List? ?? const []) '$x'];
  final rule = text('rule');
  final error = text('error');
  if (rule.isEmpty) {
    return RouteCheck(
        error: error.isEmpty ? 'the core gave no answer' : error);
  }
  final index = (m['rule_index'] as num?)?.toInt() ?? 0;
  final action = text('action');
  final outbound = text('outbound');
  final blocked = action.startsWith('reject');
  final direct = !blocked &&
      (config[outbound]?.type == 'direct' || outbound == kDirectOutboundTag);
  final chain = strings('chain');
  final path = <PathHop>[
    if (!blocked)
      for (final t in chain.isEmpty && outbound.isNotEmpty ? [outbound] : chain)
        (tag: t, type: config[t]?.type ?? ''),
  ];
  final exit = path.lastOrNull?.tag ?? '';
  if (exit.isNotEmpty) {
    // За сервером — его цепочка: первым с конца идёт он сам.
    for (final hop in runtimeChainOf(exit, config, directions: const [])
        .reversed
        .where((h) => h.tag != exit)) {
      path.add((tag: hop.tag, type: hop.type));
    }
  }
  return RouteCheck(
    dnsServer: some('dns_server'),
    dnsRule: some('dns_rule'),
    addresses: strings('addresses'),
    dnsError: text('dns_error'),
    hasRule: true,
    ruleIndex: index < 0 ? null : index,
    ruleText: index < 0 ? null : rule,
    action: action.isEmpty ? 'route' : action,
    direction: blocked || direct ? '' : outbound,
    exit: !blocked && !direct && exit != outbound ? exit : '',
    direct: direct,
    blocked: blocked,
    path: path,
    ruleSet: some('rule_set'),
    ruleSets: strings('rule_sets'),
    notEvaluated: [
      for (final x in m['not_evaluated'] as List? ?? const [])
        if (x is Map) (rule: '${x['rule']}', reason: '${x['reason']}'),
    ],
    error: error,
  );
}

/// Куда пойдёт [url]; `null` — VPN выключен. Сбой вызова — в
/// [RouteCheck.error].
Future<RouteCheck?> findRoute(
  String url, {
  String app = '',
  bool udp = false,
  required ParsedConfig config,
}) async {
  if (!(await BoxVpnClient().getVpnStatus()).isUp) return null;
  return routeCheckOf(
      await CcChannel.instance
          .matchRoute(url,
              packageName: app,
              network: udp ? 'udp' : '',
              // UDP на 443 — это QUIC. Пробных пакетов у запроса нет, и без
              // подсказки ядро не знает имени сайта: правила и наборы по домену
              // остались бы нерешёнными.
              protocol: udp && Uri.tryParse(url)?.port == 443 ? 'quic' : ''),
      config: config);
}
