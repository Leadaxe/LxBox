import '../../config/consts.dart' show kDirectOutboundTag;
import '../../models/config_node.dart';
import '../../vpn/box_vpn_client.dart';
import '../../vpn/cc_channel.dart';
import '../runtime_chain.dart';
import 'connection_test.dart';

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

/// Путь, которым пошло соединение теста, по его стадиям; `null` — правило ещё
/// не выбрано или до выбора не дошло. Ответ DNS и наборы — из [planned]: в
/// стадиях их нет, а наборы верны, только пока правило то же.
RouteCheck? routeOfTrace(ConnectionTestTrace t,
    {RouteCheck? planned, required ParsedConfig config}) {
  bool top(TestStage s) => s.parent == 0;
  final route =
      t.stages.where((s) => s.kind == 'route' && top(s)).firstOrNull;
  final raw = route?.attr('rule') ?? '';
  if (route == null || raw.isEmpty) return null;
  final numbered = RegExp(r'^route\[(\d+)\]\s*').firstMatch(raw);
  final text = numbered == null ? raw : raw.substring(numbered.end);
  final isFinal = raw == 'final';
  // Номера у правила может не быть: ядро не сообщило, каким по счёту оно было.
  final index = isFinal
      ? -1
      : int.tryParse(numbered?.group(1) ?? '') ??
          (planned?.ruleText == text ? planned?.ruleIndex : null) ??
          0;
  final outbound = route.attr('outbound');
  final chain = [if (outbound.isNotEmpty) outbound];
  final picked = {
    for (final s in t.stages)
      if (s.kind == 'group' && top(s) && s.attr('selected').isNotEmpty)
        s.subject: s.attr('selected'),
  };
  for (var next = picked[outbound];
      next != null && !chain.contains(next);
      next = picked[next]) {
    chain.add(next);
  }
  // Каким сервером открыто соединение, знает его стадия: группа могла
  // перейти на другой.
  final dial = t.stages.where((s) => s.kind == 'dial' && top(s)).lastOrNull;
  if (dial != null && dial.subject.isNotEmpty && !chain.contains(dial.subject)) {
    const groups = {'selector', 'urltest'};
    if (chain.isNotEmpty && !groups.contains(config[chain.last]?.type)) {
      chain.removeLast();
    }
    chain.add(dial.subject);
  }
  final action = route.attr('action');
  final same = planned != null &&
      planned.hasRule &&
      planned.ruleIndex == (isFinal ? null : index);
  return routeCheckOf({
    'rule': text.isEmpty ? raw : text,
    'rule_index': index,
    'action': action,
    'outbound': outbound,
    'chain': chain,
    if (route.result == StageResult.failed && !action.startsWith('reject'))
      'error': route.error,
    if (planned != null) ...{
      'dns_server': planned.dnsServer,
      'dns_rule': planned.dnsRule,
      'addresses': planned.addresses,
      'dns_error': planned.dnsError,
    },
    if (same) ...{
      'rule_set': planned.ruleSet,
      'rule_sets': planned.ruleSets,
    },
  }, config: config);
}

/// Строка отчёта, когда соединение попало под другое правило или ушло в другое
/// Направление, чем ответил `MatchRoute`; пусто — совпало. Другой сервер той же
/// группы — не расхождение. Машинный текст, не переводится.
String routeDifference(RouteCheck? planned, RouteCheck? went) {
  if (planned == null || went == null || !planned.hasRule) return '';
  String to(RouteCheck r) =>
      r.blocked ? 'blocked' : r.path.firstOrNull?.tag ?? r.action;
  if (planned.ruleIndex == went.ruleIndex && to(planned) == to(went)) return '';
  String line(RouteCheck r) => [
        r.isFinal ? 'final' : 'route[${r.ruleIndex}] ${r.ruleText}',
        to(r),
      ].join(' -> ');
  return 'route differs: MatchRoute ${line(planned)}; '
      'connection ${line(went)}';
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
