import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/screens/routing_screen/routing_screen_helpers.dart';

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
