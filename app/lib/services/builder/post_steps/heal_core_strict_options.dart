part of '../post_steps.dart';

/// 817 — первое ядро, где протокол `tailscale` зовётся `tailscale-disco`.
const String kTailscaleDiscoMinCore = '1.15.0-lx.1-rc.6';

/// 817 — первое ядро, где `fragment` и `record_fragment` — один метод: оба
/// сразу валят загрузку. У `route-options` так было и раньше.
const String kSingleFragmentMinCore = '1.15.0-lx.1-rc.6';

/// 817 — ключи действий, которые ядро (с `1.14.10-lx.57` и `1.15.0-lx.1-rc.5`)
/// разбирает строго: лишний ключ в правиле с таким действием валит загрузку.
/// Раньше ядро его молча пропускало. Остальные действия были строгими всегда.
const _kRejectKeys = {'method', 'no_drop'};
const _kRouteOptionsKeys = {
  'override_address',
  'override_port',
  'network_strategy',
  'fallback_delay',
  'udp_disable_domain_unmapping',
  'udp_connect',
  'udp_timeout',
  'tls_fragment',
  'tls_record_fragment',
  'tls_fragment_fallback_delay',
  'tls_spoof',
  'tls_spoof_method',
};
const _kDnsRouteOptionsKeys = {
  'timeout',
  'strategy',
  'disable_cache',
  'disable_optimistic_cache',
  'rewrite_ttl',
  'client_subnet',
  'remove_client_subnet',
};

/// Ключи условий правила в ядре (`option/rule.go`, `option/rule_dns.go`). Условие, появившееся
/// в новом ядре, дописывается сюда при бампе: иначе в правиле с `reject` оно
/// будет снято, и правило станет шире.
const _kLogicalRuleKeys = {'type', 'mode', 'rules', 'invert', 'action'};
const _kCommonMatchKeys = {
  'type', 'invert', 'action', //
  'auth_user', 'clash_mode', 'default_interface_address',
  'dns_search_domain', 'dns_server_address', 'domain', 'domain_keyword',
  'domain_regex', 'domain_suffix', 'gateway_mac_address', 'geoip', 'geosite',
  'inbound', 'interface_address', 'ip_cidr', 'ip_is_private', 'ip_version',
  'network', 'network_interface_address', 'network_is_constrained',
  'network_is_expensive', 'network_type', 'package_name',
  'package_name_regex', 'port', 'port_range', 'preferred_by', 'process_name',
  'process_path', 'process_path_regex', 'protocol', 'rule_set',
  'rule_set_ip_cidr_match_source', 'rule_set_ipcidr_match_source',
  'source_geoip', 'source_hostname', 'source_ip_cidr',
  'source_ip_is_private', 'source_mac_address', 'source_port',
  'source_port_range', 'user', 'user_id', 'wifi_bssid', 'wifi_ssid',
};
const _kRouteRuleMatchKeys = {..._kCommonMatchKeys, 'client'};
const _kDnsRuleMatchKeys = {
  ..._kCommonMatchKeys,
  'ip_accept_any', 'match_response', 'outbound', 'query_client_subnet', //
  'query_dnssec', 'query_type', 'race', 'response_answer', 'response_extra',
  'response_ns', 'response_rcode', 'rule_set_ip_cidr_accept_empty',
};

/// Всё, что сужает правило хотя бы в одной секции или линии ядра (у обычного
/// правила `rules` — забытый `type: logical`), без служебных ключей.
final _kConditionKeys = {
  ..._kRouteRuleMatchKeys,
  ..._kDnsRuleMatchKeys,
  'dns_search_domain', 'dns_server_address', 'gateway_mac_address', 'rules', //
}.difference(const {
  'type', 'invert', 'action', 'race', 'rule_set_ip_cidr_match_source', //
  'rule_set_ipcidr_match_source', 'rule_set_ip_cidr_accept_empty',
});

/// `outbound` в маршруте — цель, условие он только в DNS.
bool _isCondition(String section, String key, Object? value) =>
    _kConditionKeys.contains(key) &&
    !(key == 'outbound' && section == 'route') &&
    value != null &&
    value != false &&
    value != '' &&
    !(value is List && value.isEmpty);

/// 817 — последний проход по правилам маршрута и DNS: то, на чём строгий
/// разбор ядра уронил бы конфиг целиком. Правка на месте (метка владельца
/// висит на объекте правила), на каждую — строка предупреждения. Версия ядра
/// неизвестна — правок, зависящих от неё, нет (контракт 1.1.237).
/// Если с лишними ключами уходит последнее условие, правило в конфиг не идёт:
/// без условий оно перехватило бы весь трафик. Условий не было — остаётся.
/// [ruleNames] — имя правила пользователя по id владельца ([ruleOwner]).
List<String> healCoreStrictRules(
  Map<String, dynamic> config, {
  required String coreVersion,
  Map<String, String> ruleNames = const {},
}) {
  final out = <String>[];
  // Версию не разобрать — имя протокола остаётся как записано.
  final disco = coreKnownAtLeast(coreVersion, kTailscaleDiscoMinCore)
      ? true
      : coreAtLeast(coreVersion, kTailscaleDiscoMinCore)
          ? null
          : false;
  for (final (section, optionKeys, matchKeys, logicalKeys) in [
    ('route', _kRouteOptionsKeys, _kRouteRuleMatchKeys, _kLogicalRuleKeys),
    ('dns', _kDnsRouteOptionsKeys, _kDnsRuleMatchKeys, {
      ..._kLogicalRuleKeys,
      'race',
    }),
  ]) {
    final block = config[section];
    final rules = block is Map ? block['rules'] : null;
    if (rules is! List) continue;
    final leftOut = <Object>[];
    for (final (i, rule) in rules.indexed) {
      if (rule is! Map<String, dynamic>) continue;
      final action = rule['action'];
      final own = switch (action) {
        'reject' => _kRejectKeys,
        'route-options' => optionKeys,
        _ => null,
      };
      if (own != null) {
        final match =
            rule['type'] == 'logical' ? logicalKeys : matchKeys;
        final extra = [
          for (final k in rule.keys)
            if (!own.contains(k) && !match.contains(k)) k,
        ];
        if (extra.isNotEmpty) {
          final lost = [
            for (final k in extra)
              if (_isCondition(section, k, rule[k])) k,
          ];
          extra.forEach(rule.remove);
          final name = ruleNames[ruleOwner[rule]] ?? '';
          final label = 'Rule ${name.isEmpty ? '#$i' : '"$name"'} ($section, '
              '$action)';
          if (lost.isNotEmpty &&
              !rule.entries.any((e) => _isCondition(section, e.key, e.value))) {
            leftOut.add(rule);
            out.add('$label left out: the core does not accept its only '
                'condition (${lost.join(', ')}), without it the rule would '
                'match all traffic.');
            continue;
          }
          out.add('$label: ${extra.join(', ')} removed — the core does not '
              'accept it with this action.');
        }
      }
      if (_bothFragments(
              rule['tls_fragment'], rule['tls_record_fragment']) &&
          (action == 'route-options' ||
              coreKnownAtLeast(coreVersion, kSingleFragmentMinCore))) {
        rule.remove('tls_fragment');
        final name = ruleNames[ruleOwner[rule]] ?? '';
        out.add('Rule ${name.isEmpty ? '#$i' : '"$name"'} ($section): '
            'tls_fragment removed — the core takes only one of tls_fragment '
            'and tls_record_fragment.');
      }
      if (disco != null) _renameTailscaleProtocol(rule, disco: disco);
    }
    // Новый список того же типа: пришедший бывает неизменяемым.
    if (leftOut.isNotEmpty) {
      block['rules'] = rules
          .where((r) => !leftOut.any((x) => identical(x, r)))
          .toList();
    }
  }
  return out;
}

/// Ядро 1.15 переименовало протокол `tailscale` в `tailscale-disco`: чужое имя
/// в `sniffer` валит загрузку, в `protocol` — молча не совпадает. [disco] —
/// ядро знает новое имя.
void _renameTailscaleProtocol(Map<String, dynamic> rule, {required bool disco}) {
  final (from, to) =
      disco ? ('tailscale', 'tailscale-disco') : ('tailscale-disco', 'tailscale');
  for (final key in const ['sniffer', 'protocol']) {
    final v = rule[key];
    if (v == from) {
      rule[key] = to;
    } else if (v is List && v.contains(from)) {
      rule[key] = <Object?>{for (final e in v) e == from ? to : e}.toList();
    }
  }
  final nested = rule['rules'];
  if (nested is! List) return;
  for (final r in nested) {
    if (r is Map<String, dynamic>) _renameTailscaleProtocol(r, disco: disco);
  }
}

/// `fragment` включён и строкой-методом ядра 1.15 (`"segment"`, `"record"`).
bool _bothFragments(Object? fragment, Object? record) =>
    record == true &&
    (fragment == true || (fragment is String && fragment.isNotEmpty));

/// 817 — узлы и DNS-серверы, у которых включены оба метода фрагментации: ядру
/// с [kSingleFragmentMinCore] остаётся `record_fragment`. Теги — в ответе.
/// Авторское тело правится тоже: ядро его не загрузит.
List<String> healTlsFragmentPair(
  Map<String, dynamic> config, {
  required String coreVersion,
}) {
  final out = <String>[];
  if (!coreKnownAtLeast(coreVersion, kSingleFragmentMinCore)) return out;
  final dns = config['dns'];
  for (final list in [
    config['outbounds'],
    config['endpoints'],
    if (dns is Map) dns['servers'],
  ]) {
    if (list is! List) continue;
    for (final e in list) {
      if (e is! Map) continue;
      final tls = e['tls'];
      if (tls is! Map) continue;
      if (!_bothFragments(tls['fragment'], tls['record_fragment'])) continue;
      tls.remove('fragment');
      out.add(e['tag']?.toString() ?? '');
    }
  }
  return out;
}
