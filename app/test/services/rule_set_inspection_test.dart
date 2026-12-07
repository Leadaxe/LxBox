import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/custom_rule.dart' show CustomRuleTree;
import 'package:lxbox/services/rule_set_inspection.dart';

/// Задача 792 — подача ответа `inspectRuleSet` (ядро SPEC 174 §3): маркер
/// «… N more» вместо `<ключ>_total`, строки сводки и вердикта.
void main() {
  group('withMoreMarkers', () {
    test('cut list gets the marker, _total goes away', () {
      final out = RuleSetInspection.withMoreMarkers({
        'domain_suffix': ['.a', '.b'],
        'domain_suffix_total': 840,
      });
      expect(out, {
        'domain_suffix': ['.a', '.b', '… 838 more'],
      });
    });

    test('a list without _total and a scalar stay as they are', () {
      final out = RuleSetInspection.withMoreMarkers({
        'domain': 'example.com',
        'domain_regex': ['^a', '^b'],
        'port': 443,
      });
      expect(out, {
        'domain': 'example.com',
        'domain_regex': ['^a', '^b'],
        'port': 443,
      });
    });

    test('rules list and nested logical rules are cut the same way', () {
      final tree = {
        'version': 3,
        'rules': [
          {
            'type': 'logical',
            'mode': 'or',
            'rules': [
              {
                'adguard_domain': ['||a.org^'],
                'adguard_domain_total': 5,
              },
            ],
            'rules_total': 4,
          },
        ],
        'rules_total': 7,
      };
      final out = RuleSetInspection.withMoreMarkers(tree);
      expect(out, {
        'version': 3,
        'rules': [
          {
            'type': 'logical',
            'mode': 'or',
            'rules': [
              {
                'adguard_domain': ['||a.org^', '… 4 more'],
              },
              '… 3 more',
            ],
          },
          '… 6 more',
        ],
      });
    });

    test('a _total field that is not beside a list is kept', () {
      final out = RuleSetInspection.withMoreMarkers({'x_total': 3});
      expect(out, {'x_total': 3});
    });
  });

  group('parse', () {
    final flat = jsonEncode({
      'format': 'binary',
      'version': 1,
      'limit': 100,
      'rules_total': 1,
      'counts': {'domain': 99, 'domain_suffix': 840, 'domain_regex': 2},
      'verdict': 'flat',
      'tree': {
        'version': 1,
        'rules': [
          {
            'domain_suffix': ['.android'],
            'domain_suffix_total': 840,
          },
        ],
      },
    });

    test('flat set: counters line and verdict', () {
      final d = RuleSetInspection.parse(flat);
      expect(d.format, 'binary');
      expect(d.version, 1);
      expect(d.compound, isFalse);
      expect(d.countsLine(),
          '1 rule · 99 domains · 840 suffixes · 2 domain regex');
      expect(d.verdictLine(), 'Flat list — any entry matches (OR)');
      expect(d.compoundLines(), isEmpty);
      expect(d.treeText(), contains('"… 839 more"'));
      expect(d.treeText(), isNot(contains('_total')));
    });

    test('compound set: one line per listed rule, counted from 1', () {
      final d = RuleSetInspection.parse(jsonEncode({
        'format': 'source',
        'version': 3,
        'rules_total': 9,
        'counts': {'domain': 3, 'port': 2, 'wifi_ssid': 1},
        'verdict': 'compound',
        'compound_rules': [
          {
            'rule': 3,
            'reason': 'groups',
            'groups': ['destination_address', 'destination_port'],
          },
          {'rule': 5, 'reason': 'logical_and'},
        ],
        'compound_total': 4,
        'tree': {'version': 3, 'rules': []},
      }));
      expect(d.compound, isTrue);
      expect(d.countsLine(), '9 rules · 3 domains · 2 ports · wifi_ssid: 1');
      expect(d.verdictLine(),
          'Compound — some rules need several conditions at once (AND)');
      expect(d.compoundLines(), [
        'Rule 4: destination address + destination port',
        'Rule 6: logical AND',
        'and 2 more rules',
      ]);
    });

    test('English singular and digit groups', () {
      final d = RuleSetInspection.parse(jsonEncode({
        'format': 'binary',
        'version': 3,
        'rules_total': 2,
        'counts': {'domain': 1, 'port': 1, 'domain_suffix': 1675002},
        'verdict': 'compound',
        'compound_rules': [
          {'rule': 0, 'reason': 'invert'},
        ],
        'compound_total': 2,
        'tree': {
          'version': 3,
          'rules': [
            {
              'domain_suffix': ['.a'],
              'domain_suffix_total': 1675002,
            },
          ],
        },
      }));
      expect(d.countsLine(), '2 rules · 1 domain · 1 port · 1,675,002 suffixes');
      expect(d.compoundLines(), ['Rule 1: inverted', 'and 1 more rule']);
      expect(d.treeText(), contains('"… 1,675,001 more"'));
    });

    test('not an object is a FormatException', () {
      expect(() => RuleSetInspection.parse('[]'), throwsFormatException);
    });
  });

  // Сводка правила в списке Routing — тот же счётчик, что в окне.
  test('rule summary: English singular at 1', () {
    final one = CustomRuleTree.flat(
        name: 'r', domains: const ['a.com'], ports: const ['443']);
    expect(one.summary(), '1 domain · 1 port');
    final two = CustomRuleTree.flat(
        name: 'r', domains: const ['a.com', 'b.com'], packages: const ['x']);
    expect(two.summary(), '2 domains · 1 app');
  });
}
