// Задача 822 — ответ `MatchRoute` ядра: правило, набор, цепочка, final, ошибки.
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/config_node.dart';
import 'package:lxbox/services/diagnostics/route_check.dart';

void main() {
  final config = ParsedConfig.parse('{"outbounds":['
      '{"type":"selector","tag":"main","outbounds":["auto"]},'
      '{"type":"urltest","tag":"auto","outbounds":["de"]},'
      '{"type":"vless","tag":"de","detour":"fi"},'
      '{"type":"trojan","tag":"fi"},{"type":"direct","tag":"direct-out"}]}');
  RouteCheck of(Map<String, dynamic> m) => routeCheckOf(m, config: config);

  test('правило, набор, группы, сервер и его цепочка', () {
    final r = of({
      'rule_index': 0, 'rule': 'rule_set=[ads yt]', 'action': 'route',
      'outbound': 'main', 'chain': ['main', 'auto', 'de'],
      'rule_set': 'yt', 'rule_sets': ['yt', 'wide'],
      'addresses': ['192.0.2.1'], 'dns_server': 'cf', 'dns_rule': 'final',
      'not_evaluated': [
        {'rule_index': 0, 'rule': 'ip_cidr=10.0.0.0/8', 'reason': 'no address'},
      ],
    });
    expect([r.hasRule, r.isFinal, r.ruleIndex, r.direction, r.exit],
        [true, false, 0, 'main', 'de']);
    expect([for (final h in r.path) '${h.tag}:${h.type}'],
        ['main:selector', 'auto:urltest', 'de:vless', 'fi:trojan']);
    expect([r.ruleSet, r.ruleSets, r.dnsServer, r.addresses],
        ['yt', ['yt', 'wide'], 'cf', ['192.0.2.1']]);
    expect(r.notEvaluated.single.reason, 'no address');
  });

  test('-1 — ни одно правило не сработало', () {
    final r = of({
      'rule_index': -1, 'rule': 'final', 'action': 'route',
      'outbound': 'direct-out', 'chain': ['direct-out'],
    });
    expect([r.isFinal, r.ruleIndex, r.ruleText, r.direct, r.direction, r.error],
        [true, null, null, true, '', '']);
  });

  test('блокировка — не ошибка; отказ на правиле называет и правило, и причину',
      () {
    final b = of({'rule_index': 2, 'rule': 'domain=ads', 'action': 'reject'});
    expect([b.blocked, b.path, b.error], [true, isEmpty, '']);
    final e = of({
      'rule_index': 1, 'rule': 'domain=x', 'action': 'resolve', 'error': 'no DNS',
    });
    expect([e.hasRule, e.ruleIndex, e.error], [true, 1, 'no DNS']);
  });

  test('вызов не удался — текст, а не пусто', () {
    for (final (m, text) in [
      ({'error': 'not connected'}, 'not connected'),
      ({'error': 'bad target', 'rule_index': -1, 'rule': ''}, 'bad target'),
      (<String, dynamic>{}, 'the core gave no answer'),
    ]) {
      final r = of(m);
      expect([r.hasRule, r.isFinal, r.error], [false, false, text]);
    }
  });
}
