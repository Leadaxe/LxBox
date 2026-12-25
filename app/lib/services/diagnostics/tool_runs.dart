import 'dart:convert';

import '../../config/consts.dart' show kDirectOutboundTag;
import '../../models/config_node.dart';
import '../../vpn/box_vpn_client.dart';
import '../../vpn/cc_channel.dart';
import '../selector_info.dart';
import '../subscription/user_agent.dart';
import 'connection_test.dart';
import 'dns_lookup.dart';
import 'exit_scan.dart';
import 'match_route.dart';
import 'net_target.dart';
import 'route_check.dart';
import 'rule_set_search.dart';
import 'system_dns.dart';

/// Задача 822 — инструменты на работающем приложении: одно и то же для экрана
/// «Диагностика» и для Debug API.

Future<bool> toolsVpnUp() async => (await BoxVpnClient().getVpnStatus()).isUp;

/// Конфиг картой; не разбирается — пустая.
Map<String, dynamic> toolsConfig(String raw) {
  try {
    final v = jsonDecode(raw);
    return v is Map<String, dynamic> ? v : const {};
  } on FormatException {
    return const {};
  }
}

/// В каких наборах лежит [target]. Сверяются файлы: только они говорят, имя
/// совпало или адрес и нет ли у набора других условий; `MatchRoute` ядра
/// отвечает за набор, который целиком не прочесть.
Future<RuleSetSearchResult> findRuleSets(
    NetTarget target, Map<String, dynamic> config) async {
  final up = await toolsVpnUp();
  return searchRuleSets(
    target,
    await collectRuleSets(config: config),
    resolve: (d) => resolveRealAddresses(d, fakeIpRanges(config)),
    askCore: up ? MatchRoute.ruleSets : null,
  );
}

/// `ok | failed | timeout | busy | vpn_off` и маршрут. [takeOver] — прервать
/// идущий тест: на экране новый расчёт отменяет прежний.
Future<({String outcome, RouteCheck route})> findRoute(
  String url,
  NetTarget target, {
  String app = '',
  bool udp = false,
  bool takeOver = false,
  required ParsedConfig config,
}) async {
  if (!await toolsVpnUp()) {
    // Без ядра виден только ответ DNS сети.
    final dns = target.isIp
        ? null
        : await askSystemDns(target.value, const ['A', 'AAAA']);
    return (
      outcome: 'vpn_off',
      route: RouteCheck(
        dnsServer: dns?.server,
        addresses: dns?.addresses.toList() ?? [target.value],
        dnsError: dns?.error ?? '',
      ),
    );
  }
  if (await MatchRoute.route(url, app: app, udp: udp, config: config)
      case final got?) {
    return (outcome: got.error.isEmpty ? 'ok' : 'failed', route: got);
  }
  final cc = CcChannel.instance;
  if (cc.connectionTestBusy && !takeOver) {
    return (outcome: 'busy', route: const RouteCheck());
  }
  final trace = await cc.connectionTestByRules(
      link: url,
      packageName: app,
      depth: ConnectionTestDepth.route,
      network: udp ? 'udp' : '');
  final got = routeCheckOfTrace(trace, host: target.value, config: config);
  return (
    outcome: switch (got.error) {
      '' => 'ok',
      'timeout' || 'busy' => got.error,
      _ => 'failed',
    },
    route: got,
  );
}

/// Серверы группы [tag] вместе с серверами вложенных групп.
Set<String> serversInGroup(ParsedConfig model, String tag) {
  final out = <String>{};
  final seen = <String>{};
  void add(String t) {
    if (!seen.add(t)) return;
    final members = model[t]?.raw['outbounds'];
    if (members is! List) {
      out.add(t);
      return;
    }
    members.whereType<String>().forEach(add);
  }

  add(tag);
  return out;
}

/// Серверы для обхода: сначала выбранный, дальше по известной задержке;
/// не измеренные — в порядке конфига, не ответившие — последними.
List<String> orderExits(Iterable<String> tags,
    {String? selected, required int? Function(String tag) delayOf}) {
  int rank(String t) => t == selected
      ? -1
      : switch (delayOf(t)) {
          null => 1 << 29,
          final d when d < 0 => 1 << 30,
          final d => d,
        };
  final list = tags.toList();
  final place = {for (final (i, t) in list.indexed) t: i};
  return list
    ..sort((a, b) {
      final c = rank(a).compareTo(rank(b));
      return c != 0 ? c : place[a]!.compareTo(place[b]!);
    });
}

/// Серверы группы [group] в порядке проверки.
List<String> exitsOfGroup(ParsedConfig model, String group,
    {required int? Function(String tag) delayOf}) {
  final inside = serversInGroup(model, group);
  String? selected = group;
  for (var i = 0; i < 8 && selected != null; i++) {
    if (model[selected]?.raw['outbounds'] is! List) break;
    selected = SelectorInfo.I.selectedOf(selected);
  }
  return orderExits(
    [
      for (final n in model.nodes)
        if (inside.contains(n.tag) &&
            !n.isControl &&
            !model.hasNoInternetRoute(n.tag))
          n.tag,
    ],
    selected: selected,
    delayOf: delayOf,
  );
}

/// Одна проверка через тег работающего ядра. Тело не нужно — один байт.
Future<ExitCheckResult> _checkByCore(String url, String exit) async =>
    ExitCheckResult.ofTrace(
      exit == kDirectOutboundTag ? '' : exit,
      await CcChannel.instance.connectionTestOnce(
          link: url,
          tag: exit,
          userAgent: resolveAppUserAgent(),
          maxBytes: 1,
          timeout: kExitCheckTimeout),
    );

/// Обход [exits] для [url]. VPN выключен — только напрямую.
ExitScan exitScan(
  String url,
  List<String> exits, {
  required bool vpnUp,
  int limit = kExitScanLimit,
  Duration? wait,
  void Function(ExitScanResult partial)? onProgress,
}) =>
    ExitScan(
      exits: vpnUp ? exits : const [],
      check: (tag) => _checkByCore(url, tag),
      checkDirect: () => vpnUp
          ? _checkByCore(url, kDirectOutboundTag)
          : checkDirectWithoutCore(url),
      limit: limit,
      wait: wait,
      onProgress: onProgress,
    );
