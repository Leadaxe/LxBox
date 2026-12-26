import 'dart:convert';
import 'dart:io';

import '../../config/consts.dart' show kDirectOutboundTag;
import '../../models/config_node.dart';
import '../../vpn/box_vpn_client.dart';
import '../../vpn/cc_channel.dart';
import '../../vpn/platform_channels.dart';
import '../selector_info.dart';
import '../subscription/user_agent.dart';
import 'dns_lookup.dart';
import 'exit_scan.dart';
import 'net_target.dart';
import 'rule_set_search.dart';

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

/// Теги наборов конфига, где лежит [target]; `null` — ядро не ответило.
Future<Set<String>?> _setsByCore(NetTarget target) async {
  final m = await CcChannel.instance.matchRoute(target.value);
  return '${m['rule'] ?? ''}'.isEmpty
      ? null
      : {for (final t in m['rule_sets'] as List? ?? const []) '$t'};
}

/// Адреса [domain] от DNS ядра: при включённом VPN имя не уходит мимо него.
/// Одни адреса FakeIP — настоящие спрашиваются у сервера по умолчанию (DoH).
Future<List<InternetAddress>> _addressesByCore(
    String domain, List<String> fakeRanges) async {
  final m = await CcChannel.instance.matchRoute(domain);
  final all = [
    for (final a in m['addresses'] as List? ?? const [])
      ?InternetAddress.tryParse('$a'),
  ];
  if (all.isEmpty) {
    final why = '${m['dns_error'] ?? ''}';
    throw SocketException(why.isEmpty ? '${m['error'] ?? 'no addresses'}' : why);
  }
  final real = [
    for (final a in all)
      if (!fakeRanges.any((r) => ipInCidr(a, r))) a,
  ];
  return real.isNotEmpty ? real : resolveByDefaultServer(domain);
}

/// Свой трафик L×Box идёт мимо VPN, хотя VPN включён: приложение исключено
/// списком «приложения через VPN» или туннеля нет вовсе (режим прокси).
bool appOutsideVpn(Map<String, dynamic> config) {
  final inbounds = config['inbounds'];
  for (final i in inbounds is List ? inbounds : const []) {
    if (i is! Map || i['type'] != 'tun') continue;
    bool has(String key) => switch (i[key]) {
          final List l => l.contains(PlatformChannels.packageName),
          final String s => s == PlatformChannels.packageName,
          _ => false,
        };
    final only = i['include_package'];
    final listed = only is String ? only.isNotEmpty : only is List && only.isNotEmpty;
    return listed && !has('include_package') || has('exclude_package');
  }
  return true;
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
    resolve: (d) => up
        ? _addressesByCore(d, fakeIpRanges(config))
        : resolveRealAddresses(d, fakeIpRanges(config)),
    askCore: up ? _setsByCore : null,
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

/// Обход [exits] для [url]. VPN выключен — только напрямую. [direct] `false` —
/// мимо VPN ничего не идёт.
ExitScan exitScan(
  String url,
  List<String> exits, {
  required bool vpnUp,
  int limit = kExitScanLimit,
  Duration? wait,
  bool direct = true,
  void Function(ExitScanResult partial)? onProgress,
}) =>
    ExitScan(
      exits: vpnUp ? exits : const [],
      check: (tag) => _checkByCore(url, tag),
      checkDirect: !direct
          ? null
          : () => vpnUp
              ? _checkByCore(url, kDirectOutboundTag)
              : checkDirectWithoutCore(url),
      limit: limit,
      wait: wait,
      onProgress: onProgress,
    );
