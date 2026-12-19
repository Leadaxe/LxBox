import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/screens/routing_screen/routing_screen_helpers.dart';
import 'package:lxbox/services/builder/fast_fail.dart' show kFastFailMinCore;

/// §447 — outbound-пикер в тайле правила. У json-правила действие внутри тела
/// и `withOutbound` — no-op: пикер показывал первую опцию («direct») и ничего
/// не менял, в том числе у тела с `action: reject`. Inline-правило с reject
/// пикер держит (значение Reject).
void main() {
  SelectableRule preset(Map<String, dynamic> json) =>
      SelectableRule.fromJson(json);

  test('json-правило — без пикера', () {
    for (final body in [
      '{"domain":"a.test","action":"reject"}',
      '{"domain":"a.test","outbound":"vpn-1"}',
    ]) {
      expect(
        RoutingHelpers.showsOutboundPicker(
            CustomRuleJson(name: 'raw', json: body), null),
        isFalse,
        reason: body,
      );
    }
  });

  // Контракт 1.1.216 — правило из частей с `@outbound`: обычный выбор Direction.
  test('json-правило из частей с @outbound — пикер есть; без @outbound — нет', () {
    final viaOut = '[{"ip_cidr":["192.0.2.1/32"],"action":"route-options",'
        '"override_address":"2001:db8::1"},'
        '{"ip_cidr":["2001:db8::/32"],"outbound":"@outbound"}]';
    expect(
        RoutingHelpers.showsOutboundPicker(
            CustomRuleJson(name: 'raw', json: viaOut), null),
        isTrue);
    expect(
        RoutingHelpers.showsOutboundPicker(
            CustomRuleJson(
                name: 'raw', json: viaOut.replaceFirst('@outbound', 'vpn-1')),
            null),
        isFalse);
  });

  // Подпись частей — подписью Направления, как выбор цели рядом, не тегом.
  test('@outbound: подпись строки — подпись выбранного Направления', () {
    const viaOut = '[{"ip_cidr":["192.0.2.1/32"],"action":"route-options",'
        '"override_address":"2001:db8::1"},'
        '{"ip_cidr":["2001:db8::/32"],"outbound":"@outbound"}]';
    final rule = CustomRuleJson(name: 'raw', json: viaOut, out: 'vpn-3');
    final subtitle = RoutingHelpers.ruleSubtitle(rule, null,
        targetLabel: (tag) => tag == 'vpn-3' ? 'Tg dir' : tag);
    expect(subtitle, contains('route → Tg dir'));
    expect(subtitle, isNot(contains('vpn-3')));
    // Без выбора — `@outbound` как есть.
    expect(
        RoutingHelpers.ruleSubtitle(
            CustomRuleJson(name: 'raw', json: viaOut), null,
            targetLabel: (tag) => 'X'),
        contains('route → @outbound'));
  });

  group('подпись пресета: названия настроек, а не имена переменных', () {
    final p = preset({
      'preset_id': 'p',
      'ui': {'label': 'P'},
      'vars': [
        {
          'name': 'move_enabled',
          'type': 'bool',
          'default_value': 'false',
          'title': 'Allow moving this rule',
        },
        {
          'name': 'sniff_enabled',
          'type': 'bool',
          'default_value': 'true',
          'title': 'Packet sniffing',
        },
        {
          'name': 'fast_fail_enabled',
          'type': 'bool',
          'default_value': 'true',
          'title': 'Fast fail',
        },
        {
          'name': 'dns_ip',
          'type': 'enum',
          'default_value': '192.0.2.1',
          'title': 'UDP server IP',
          'options': [
            {'title': '192.0.2.1 · Base', 'value': '192.0.2.1'},
            {'title': '192.0.2.2 · Alt', 'value': '192.0.2.2'},
          ],
        },
        {
          'name': 'outbound',
          'type': 'outbound',
          'default_value': 'direct-out',
          'title': 'Outbound',
        },
        {'name': 'pool', 'type': 'text', 'default_value': ''},
      ],
      'rule': {'domain_suffix': ['ru'], 'outbound': '@outbound'},
    });
    String subtitle(Map<String, String> vars) => RoutingHelpers.ruleSubtitle(
        CustomRulePreset(name: 'P', presetId: 'p', varsValues: vars), p,
        targetLabel: (tag) => tag == 'vpn-2' ? 'VPN ②' : tag);

    for (final (vars, want) in [
      (<String, String>{}, 'Tap to edit'),
      ({'move_enabled': 'false'}, 'Tap to edit'),
      ({'move_enabled': 'true'}, 'Allow moving this rule: on — tap to edit'),
      ({'sniff_enabled': 'false'}, 'Packet sniffing: off — tap to edit'),
      (
        {'dns_ip': '192.0.2.2', 'outbound': 'vpn-2'},
        'UDP server IP: 192.0.2.2 · Alt · Outbound: VPN ② — tap to edit',
      ),
      ({'dns_ip': '192.0.2.9'}, 'UDP server IP: 192.0.2.9 — tap to edit'),
      ({'pool': 'x'}, 'pool: x — tap to edit'),
    ]) {
      test('$vars', () => expect(subtitle(vars), want));
    }

    test('быстрый отказ без порога ядра не показывается, как и в форме', () {
      expect(subtitle({'fast_fail_enabled': 'false'}),
          kFastFailMinCore == null ? 'Tap to edit' : contains('Fast fail: off'));
    });
  });

  test('inline и srs — пикер есть, reject тоже', () {
    expect(
      RoutingHelpers.showsOutboundPicker(
          CustomRuleTree.flat(
              name: 'ads', domains: ['a.test'], outbound: kOutboundReject),
          null),
      isTrue,
    );
    expect(
      RoutingHelpers.showsOutboundPicker(
          CustomRuleTree.flat(name: 'geo', srsUrl: 'https://example.invalid/x.srs'),
          null),
      isTrue,
    );
  });

  test('пресет: с var:outbound и «not found» — пикер, без var:outbound — нет',
      () {
    final withOutbound = preset({
      'preset_id': 'ru-inside',
      'ui': {'label': 'RU'},
      'vars': [
        {'name': 'outbound', 'type': 'outbound', 'default_value': 'direct-out'},
      ],
      'rule': {'domain_suffix': ['ru'], 'outbound': '@outbound'},
    });
    final rejectOnly = preset({
      'preset_id': 'block-ads',
      'ui': {'label': 'Block Ads'},
      'rule': {'domain': ['ads.test'], 'action': 'reject'},
    });
    CustomRule rule(String id) => CustomRulePreset(name: id, presetId: id);

    expect(RoutingHelpers.showsOutboundPicker(rule('ru-inside'), withOutbound),
        isTrue);
    expect(RoutingHelpers.showsOutboundPicker(rule('block-ads'), rejectOnly),
        isFalse);
    expect(RoutingHelpers.showsOutboundPicker(rule('gone'), null), isTrue);
  });
}
