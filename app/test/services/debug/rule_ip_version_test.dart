import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/services/builder/post_steps.dart';
import 'package:lxbox/services/builder/rule_set_registry.dart';
import 'package:lxbox/services/debug/handlers/rules.dart';
import 'package:lxbox/services/debug/serializers/rules.dart';

/// Версия IP правила в Debug API: вход `dns.force_ipv4` (старая форма)
/// по-прежнему принимается и читается как `resolve.strategy: ipv4_only`;
/// выход отдаёт `resolve.strategy`; сборка — одна глушилка и один resolve.
void main() {
  Map<String, dynamic> inline({Object? dns, Object? resolve}) => {
        'name': 'r',
        'kind': 'inline',
        'domain_suffixes': ['example.com'],
        'outbound': 'direct-out',
        'dns': ?dns,
        'resolve': ?resolve,
      };

  ({List<Map<String, dynamic>> dns, List<Map<String, dynamic>> route}) build(
      CustomRule rule) {
    final reg = RuleSetRegistry();
    final result = applyAllCustomRules(reg, [rule], const []);
    return (
      dns: [for (final m in result.dnsMirrors) m.body],
      route: reg.getRules(),
    );
  }

  test('force_ipv4 без resolve → ipv4_only: одна глушилка и один resolve',
      () async {
    final rule = ruleFromJsonStrictForTest(inline(dns: {'force_ipv4': true}));
    expect(rule.resolve, isNull, reason: 'хранится как пришло');
    expect(rule.ipStrategy, 'ipv4_only');

    final b = build(rule);
    expect(b.dns, [
      {
        'rule_set': 'r',
        'ip_version': 6,
        'action': 'predefined',
        'rcode': 'NOERROR',
      }
    ]);
    final resolves = [
      for (final r in b.route)
        if (r['action'] == 'resolve') r
    ];
    expect(resolves.single['strategy'], 'ipv4_only');
    expect(b.route.indexOf(resolves.single),
        lessThan(b.route.indexWhere((r) => r['outbound'] == 'direct-out')));

    final wire = await serializeCustomRule(rule);
    expect(wire['resolve'], {'only': false, 'strategy': 'ipv4_only'});
    expect((wire['dns'] as Map)['force_ipv4'], true);
  });

  test('force_ipv4 + resolve.strategy ipv4_only (запись лаунчера) → по одному',
      () {
    final rule = ruleFromJsonStrictForTest(inline(
        dns: {'force_ipv4': true}, resolve: {'strategy': 'ipv4_only'}));
    final b = build(rule);
    expect(b.dns.where((d) => d['ip_version'] == 6), hasLength(1));
    expect(b.route.where((r) => r['action'] == 'resolve'), hasLength(1));
  });

  test('resolve.strategy ipv6_only на входе и выходе; глушилка IPv4',
      () async {
    final rule =
        ruleFromJsonStrictForTest(inline(resolve: {'strategy': 'ipv6_only'}));
    final wire = await serializeCustomRule(rule);
    expect((wire['resolve'] as Map)['strategy'], 'ipv6_only');
    expect(wire.containsKey('dns'), isFalse);
    final b = build(rule);
    expect(b.dns.single['ip_version'], 4);
    expect(b.route.where((r) => r['action'] == 'resolve').single['strategy'],
        'ipv6_only');
  });

  test('без версии — ни resolve в выходе, ни правил в сборке', () async {
    final rule = ruleFromJsonStrictForTest(inline());
    final wire = await serializeCustomRule(rule);
    expect(wire.containsKey('resolve'), isFalse);
    final b = build(rule);
    expect(b.dns, isEmpty);
    expect(b.route.where((r) => r['action'] == 'resolve'), isEmpty);
  });
}
