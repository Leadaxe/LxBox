part of '../post_steps.dart';

/// 817 — первое ядро, где `fragment` и `record_fragment` — один метод (оба
/// сразу валят загрузку), а сниффер `tailscale` зовётся `tailscale-disco`.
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

/// Ключи условий простого и логического правила в ядре
/// (`option/rule.go`, `option/rule_dns.go`, обе линии). Условие, появившееся
/// в новом ядре, дописывается сюда при бампе: иначе в правиле с `reject` оно
/// будет снято, и правило станет шире.
const _kRuleMatchKeys = {
  'type', 'mode', 'rules', 'invert', 'action', //
  'auth_user', 'clash_mode', 'client', 'default_interface_address',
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
const _kDnsRuleMatchKeys = {
  ..._kRuleMatchKeys,
  'ip_accept_any', 'match_response', 'outbound', 'query_client_subnet', //
  'query_dnssec', 'query_type', 'response_answer', 'response_extra',
  'response_ns', 'response_rcode', 'rule_set_ip_cidr_accept_empty',
};

/// 817 — последний проход по правилам маршрута и DNS: то, на чём строгий
/// разбор ядра уронил бы конфиг целиком. Правка на месте (метка владельца
/// висит на объекте правила), на каждую — строка предупреждения.
List<String> healCoreStrictRules(
  Map<String, dynamic> config, {
  required String coreVersion,
}) {
  final out = <String>[];
  final core115 = coreAtLeast(coreVersion, kSingleFragmentMinCore);
  for (final (section, optionKeys, matchKeys) in [
    ('route', _kRouteOptionsKeys, _kRuleMatchKeys),
    ('dns', _kDnsRouteOptionsKeys, _kDnsRuleMatchKeys),
  ]) {
    final block = config[section];
    final rules = block is Map ? block['rules'] : null;
    if (rules is! List) continue;
    for (final (i, rule) in rules.indexed) {
      if (rule is! Map<String, dynamic>) continue;
      final action = rule['action'];
      final own = switch (action) {
        'reject' => _kRejectKeys,
        'route-options' => optionKeys,
        _ => null,
      };
      if (own != null) {
        final extra = [
          for (final k in rule.keys)
            if (!own.contains(k) && !matchKeys.contains(k)) k,
        ];
        if (extra.isNotEmpty) {
          extra.forEach(rule.remove);
          out.add('$section rule #$i ("$action"): ${extra.join(', ')} '
              'removed — the core does not accept it with this action.');
        }
      }
      if (section != 'route' || !core115) continue;
      if (rule['tls_fragment'] == true && rule['tls_record_fragment'] == true) {
        rule.remove('tls_fragment');
        out.add('route rule #$i: tls_fragment removed — the core takes one '
            'fragmentation method, tls_record_fragment stays.');
      }
      _renameTailscaleProtocol(rule);
    }
  }
  return out;
}

/// Ядро 1.15 переименовало протокол `tailscale` в `tailscale-disco`: старое имя
/// в `sniffer` валит загрузку, в `protocol` — молча не совпадает.
void _renameTailscaleProtocol(Map<String, dynamic> rule) {
  for (final key in const ['sniffer', 'protocol']) {
    final v = rule[key];
    if (v == 'tailscale') {
      rule[key] = 'tailscale-disco';
    } else if (v is List && v.contains('tailscale')) {
      rule[key] = <Object?>{
        for (final e in v) e == 'tailscale' ? 'tailscale-disco' : e,
      }.toList();
    }
  }
  final nested = rule['rules'];
  if (nested is! List) return;
  for (final r in nested) {
    if (r is Map<String, dynamic>) _renameTailscaleProtocol(r);
  }
}

/// 817 — узлы, у которых включены оба метода фрагментации: ядру с
/// [kSingleFragmentMinCore] остаётся `record_fragment`. Теги таких узлов —
/// в ответе. Авторское тело правится тоже: ядро его не загрузит.
List<String> healTlsFragmentPair(
  Map<String, dynamic> config, {
  required String coreVersion,
}) {
  final out = <String>[];
  if (!coreAtLeast(coreVersion, kSingleFragmentMinCore)) return out;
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
      if (tls['fragment'] != true || tls['record_fragment'] != true) continue;
      tls.remove('fragment');
      out.add(e['tag']?.toString() ?? '');
    }
  }
  return out;
}
