import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/services/builder/preset_expand.dart';

/// Набор «China internet segment» (`cn-direct`) боевого шаблона: домены и IP
/// Китая — в выход набора, имена — китайскому DNS. Списка нет на диске —
/// правила на него нет.
void main() {
  final preset = SelectableRule.fromJson(((jsonDecode(
              File('assets/wizard_template.json').readAsStringSync())
          as Map)['selectable_rules'] as List)
      .cast<Map<String, dynamic>>()
      .singleWhere((r) => r['preset_id'] == 'cn-direct'));

  const domains = ['cn-microsoft', 'cn-apple', 'cn-games', 'cn-domains'];
  final all = {
    for (final t in [...domains, 'not-cn', 'geoip-cn']) t: '/srs/$t.srs',
  };
  String ns(String t) => 'cn-direct:$t';
  final names = [for (final t in domains) ns(t)];

  PresetFragments expand(
          {Map<String, String> vars = const {}, Map<String, String>? srs}) =>
      expandPreset(
        CustomRulePreset(
            name: 'cn', presetId: 'cn-direct', enabled: true, varsValues: vars),
        preset,
        srsPaths: srs ?? all,
      );

  test('умолчания: выключен, напрямую, AliDNS DoH без detour', () {
    expect(preset.defaultEnabled, isFalse);
    final f = expand();
    expect(f.warnings, isEmpty);
    expect(f.routingRules, [
      {
        'rule_set': names,
        'action': 'resolve',
        'server': ns('alidns_doh'),
      },
      {'rule_set': names, 'outbound': 'direct-out'},
      {
        'type': 'logical',
        'mode': 'and',
        'rules': [
          {'rule_set': ns('geoip-cn')},
          {'rule_set': ns('not-cn'), 'invert': true},
        ],
        'outbound': 'direct-out',
      },
    ]);
    // IP-диапазоны — только в маршруте.
    expect(f.dnsRules, [
      {'rule_set': names, 'server': ns('alidns_doh'), 'action': 'route'},
    ]);
    expect(f.dnsServers.single['tag'], ns('alidns_doh'));
    expect(f.dnsServers.single.containsKey('detour'), isFalse);
  });

  test('IPv4 only и другой DNS-сервер', () {
    final f = expand(vars: {
      'force_ipv4': 'true',
      'dns_server': 'alidns_udp',
      'outbound': 'vpn-1',
    });
    expect(f.routingRules.first['strategy'], 'ipv4_only');
    expect(f.routingRules.first['server'], ns('alidns_udp'));
    expect([for (final r in f.routingRules.skip(1)) r['outbound']],
        ['vpn-1', 'vpn-1']);
    expect(f.dnsRules.first['ip_version'], 6);
    expect(f.dnsRules, hasLength(2));
    expect(f.dnsServers.single['tag'], ns('alidns_udp'));
  });

  test('списки не скачаны: правил нет; нет «не Китай» — нет правила по IP', () {
    final none = expand(srs: const {});
    expect(none.routingRules, isEmpty);
    expect(none.dnsRules, isEmpty);
    final f = expand(srs: {...all}..remove('not-cn'));
    expect(f.routingRules, hasLength(2));
  });
}
