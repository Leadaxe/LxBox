import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/builder/post_steps.dart' show applyAllCustomRules;
import 'package:lxbox/services/builder/rule_origins.dart';
import 'package:lxbox/services/builder/rule_set_registry.dart';
import 'package:lxbox/services/json_clone.dart';
import 'package:lxbox/services/rule_hits.dart';
import 'package:lxbox/vpn/cc_channel.dart';

import '../parser/engine_test_setup.dart';
import '../support/multi_part_rule.dart';

// §771 — счётчики срабатываний правил: карта «запись конфига → правило
// вкладки Rules» и раскладка ответа GetRules ядра по правилам.
void main() {
  setUpAll(loadEngineSections);

  CcRule r(int index, String action, int n,
          {bool dns = false, String type = 'default'}) =>
      CcRule(
          type: type,
          payload: '',
          action: action,
          isDNS: dns,
          index: index,
          matchCount: n);

  group('origins', () {
    test('owner survives removal of earlier rules; unowned stays null', () {
      final reg = RuleSetRegistry();
      final dropped = reg.addRule({'domain': ['x'], 'outbound': 'a'},
          owner: 'gone');
      reg.addRule({'action': 'sniff'}, owner: 'tp');
      reg.addRule({'domain': ['y'], 'action': 'reject'}, owner: 'r1');
      reg.addRule({'outbound': 'b'});
      reg.removeRules([dropped]);
      final o = RuleOrigins.of({
        'route': {'rules': reg.getRules()},
      });
      expect([for (final e in o.route) e.owner], ['tp', 'r1', null]);
      expect([for (final e in o.route) e.verb], ['sniff', 'reject', 'route']);
    });

    test('mixin copy: aligned by content, inserted rule has no owner', () {
      final reg = RuleSetRegistry();
      reg.addRule({'action': 'sniff'}, owner: 'tp');
      reg.addRule({'domain': ['y'], 'outbound': 'a'}, owner: 'r1');
      final before = {
        'route': {'rules': reg.getRules()},
      };
      final after = deepCopyJson(before);
      (after['route'] as Map)['rules'] = [
        (after['route'] as Map)['rules'][0],
        {'type': 'logical', 'mode': 'or', 'rules': [], 'outbound': 'z'},
        (after['route'] as Map)['rules'][1],
      ];
      final o = RuleOrigins.of(after, before: before);
      expect([for (final e in o.route) e.owner], ['tp', null, 'r1']);
      expect(o.route[1].type, 'logical');
    });

    test('json round trip', () {
      const o = RuleOrigins(
        route: [RuleOrigin(owner: 'a', type: 'default', verb: 'route')],
        dns: [RuleOrigin(type: 'default', verb: 'reject')],
      );
      final back = RuleOrigins.fromJson(o.toJson());
      expect(back.route.single.owner, 'a');
      expect(back.dns.single.owner, isNull);
      expect(back.dns.single.verb, 'reject');
    });

    test('buildConfig marks each entry with its rule; disabled gives none',
        () async {
      final template = WizardTemplate(
        groupTemplates: GroupTemplates(
          direction: DirectionTemplate(include: const ['direct']),
          auto: AutoTemplate(options: const {}),
          defaultDirections: const [],
        ),
        vars: const [],
        varSections: const [],
        config: {
          'outbounds': [
            {'tag': 'direct-out', 'type': 'direct'},
          ],
          'route': {'rules': []},
        },
        selectableRules: const [],
        dnsOptions: const {},
        pingOptions: const {},
        speedTestOptions: const {},
      );
      final result = await buildConfig(
        lists: const [],
        template: template,
        settings: BuildSettings(customRules: [
          CustomRuleJson(
              id: 'j1',
              name: 'two',
              orderNum: 1000,
              json: '[{"action":"sniff"},'
                  '{"domain":["a.com"],"outbound":"direct-out"}]'),
          CustomRuleJson(
              id: 'off',
              name: 'off',
              enabled: false,
              orderNum: 1001,
              json: '{"domain":["c.com"],"outbound":"direct-out"}'),
          CustomRuleJson(
              id: 'j2',
              name: 'one',
              orderNum: 1002,
              json: '{"domain":["b.com"],"action":"reject"}'),
        ]),
      );
      final rules = (result.config['route'] as Map)['rules'] as List;
      expect(result.ruleOrigins.route, hasLength(rules.length));
      final owners = [for (final e in result.ruleOrigins.route) e.owner];
      expect(owners.where((o) => o == 'j1'), hasLength(2));
      expect(owners.where((o) => o == 'j2'), hasLength(1));
      expect(owners, isNot(contains('off')));
      final j2 = owners.indexOf('j2');
      expect(result.ruleOrigins.route[j2].verb, 'reject');
    });
  });

  // Правило из нескольких частей (решение владельца 12.12.2026): одна
  // строка счёта — сумма завершающих частей; подмены (route-options) только
  // пропускают соединение дальше и в счёт не идут.
  test('правило из частей: 6 route-options + route → счёт седьмой части',
      () {
    final reg = RuleSetRegistry();
    applyAllCustomRules(
      reg,
      [CustomRuleJson(id: 'tg', name: 'Telegram v6', json: kOwnerTelegramV6)],
      const [],
    );
    final o = RuleOrigins.of({
      'route': {'rules': reg.getRules()},
    });
    expect([for (final e in o.route) e.owner], List.filled(7, 'tg'));
    final s = matchRuleHits(o, [
      for (var i = 0; i < 6; i++) r(i, 'route-options', 100 + i),
      r(6, 'route(warp-v6)', 42),
      r(7, 'route', 5, type: 'final'),
    ]);
    expect(s.status, RuleHitsStatus.ready);
    expect(s.byRule.keys, ['tg']);
    expect(s.byRule['tg']!.route, 42);
  });

  group('match', () {
    const origins = RuleOrigins(
      route: [
        RuleOrigin(owner: 'tp', type: 'default', verb: 'sniff'),
        RuleOrigin(owner: 'tp', type: 'default', verb: 'hijack-dns'),
        RuleOrigin(owner: 'ru', type: 'default', verb: 'resolve'),
        RuleOrigin(owner: 'ru', type: 'default', verb: 'route'),
        RuleOrigin(owner: 'only', type: 'default', verb: 'resolve'),
        RuleOrigin(type: 'default', verb: 'route'),
      ],
      dns: [
        RuleOrigin(owner: 'ru', type: 'default', verb: 'route'),
      ],
    );
    List<CcRule> answer({String verb3 = 'route(direct)'}) => [
          r(0, 'sniff', 50),
          r(1, 'hijack-dns', 0),
          r(2, 'resolve(local)', 40),
          r(3, verb3, 30),
          r(4, 'resolve', 7),
          r(5, 'route(proxy)', 9),
          r(6, 'route', 11, type: 'final'),
          r(0, 'route(local)', 4, dns: true),
          r(1, 'route', 2, dns: true, type: 'final'),
        ];

    test('terminal entries count; resolve-only takes its own count', () {
      final s = matchRuleHits(origins, answer());
      expect(s.status, RuleHitsStatus.ready);
      // tp: hijack-dns — единственная терминальная запись.
      expect(s.byRule['tp']!.route, 0);
      expect(s.byRule['ru']!.route, 30);
      expect(s.byRule['ru']!.dns, 4);
      expect(s.byRule['only']!.route, 7);
      expect(s.byRule['only']!.dns, isNull);
      expect(s.routeFinal!.route, 11);
    });

    test('verb mismatch → reconnect', () {
      final s = matchRuleHits(origins, answer(verb3: 'reject'));
      expect(s.status, RuleHitsStatus.reconnect);
    });

    test('count mismatch → reconnect', () {
      final s = matchRuleHits(origins, answer()..removeAt(4));
      expect(s.status, RuleHitsStatus.reconnect);
    });

    test('old core without final entries → unsupported', () {
      final s = matchRuleHits(origins, [
        for (final e in answer())
          if (!e.isFinal) e,
      ]);
      expect(s.status, RuleHitsStatus.unsupported);
    });

    test('rules fingerprint ignores key order and the rest of the config',
        () {
      final a = {
        'experimental': {'clash_api': {}},
        'route': {
          'rules': [
            {'domain': ['a'], 'outbound': 'x'},
          ],
        },
      };
      final b = {
        'route': {
          'rules': [
            {'outbound': 'x', 'domain': ['a']},
          ],
          'final': 'y',
        },
      };
      expect(rulesFingerprint(a), rulesFingerprint(b));
      final c = {
        'route': {
          'rules': [
            {'domain': ['b'], 'outbound': 'x'},
          ],
        },
      };
      expect(rulesFingerprint(a), isNot(rulesFingerprint(c)));
    });

    test('compact count', () {
      expect(compactCount(9999), '9999');
      expect(compactCount(12345), '12.3K');
      expect(compactCount(123456), '123K');
      expect(compactCount(2500000), '2.5M');
    });
  });
}
