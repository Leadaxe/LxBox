// Короткие имена серверов и наборов пресета в сохранённых настройках один раз
// становятся полными.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/dns_ref.dart';
import 'package:lxbox/services/dns/preset_full_names.dart';
import 'package:lxbox/services/settings_storage.dart';

import '../assistant/assistant_fixtures.dart';

void main() {
  setUp(setUpTempStorage);

  Future<void> dnsRules(List<Map<String, dynamic>> bodies) =>
      SettingsStorage.saveDnsRulesList([
        for (final (i, b) in bodies.indexed)
          DnsRuleInline(name: 'r$i', rule: b),
      ]);
  Future<List<Object?>> saved() async => [
        for (final r in await SettingsStorage.getDnsRulesList())
          if (r is DnsRuleInline) r.rule,
      ];

  test('правила DNS, DNS Final и правила маршрута; пропавшие не тронуты',
      () async {
    await dnsRules([
      {'rule_set': 'geoip-ru', 'server': 'yandex_doh'},
      {'domain': 'x', 'server': 'gone'},
      {
        'type': 'logical',
        'mode': 'or',
        'rules': [
          {'rule_set': ['ru-domains', 'my-set']},
        ],
        'server': 'cloudflare_dot',
      },
    ]);
    await SettingsStorage.setVar('dns_final', 'dns_ru');
    await SettingsStorage.saveCustomRules([
      CustomRuleJson(
          name: 'j',
          json: '{"rule_set": "geoip-ru", "action": "resolve", '
              '"server": "yandex_udp"}'),
      CustomRuleTree.flat(
          name: 't',
          domains: const ['a.example'],
          dns: const RuleDns(enabled: true, serverTag: 'yandex_doh'),
          resolve: const RuleResolve(serverTag: 'alidns_doh')),
    ]);
    await migratePresetNames();
    expect(await saved(), [
      {'rule_set': 'ru-direct:geoip-ru', 'server': 'ru-direct:yandex_doh'},
      {'domain': 'x', 'server': 'gone'},
      {
        'type': 'logical',
        'mode': 'or',
        'rules': [
          {'rule_set': ['ru-direct:ru-domains', 'my-set']},
        ],
        'server': 'cloudflare_dot',
      },
    ]);
    expect((await SettingsStorage.getAllVars())['dns_final'],
        'ru-direct:dns_ru');
    final rules = await SettingsStorage.getCustomRules();
    expect(jsonDecode((rules[0] as CustomRuleJson).json), {
      'rule_set': 'ru-direct:geoip-ru',
      'action': 'resolve',
      'server': 'ru-direct:yandex_udp',
    });
    expect([rules[1].dns?.serverTag, rules[1].resolve?.serverTag],
        ['ru-direct:yandex_doh', 'cn-direct:alidns_doh']);
  });

  test('свой сервер главнее, выключенный тоже', () async {
    await SettingsStorage.saveDnsServers([
      const DnsServerInline(
          tag: 'yandex_doh',
          enabled: false,
          body: {'type': 'udp', 'server': '192.0.2.1'}),
    ]);
    const rule = {'domain': 'x', 'server': 'yandex_doh'};
    await dnsRules([rule]);
    await migratePresetNames();
    expect(await saved(), [rule]);
  });

  test('один раз; настройки из копии — всегда', () async {
    await migratePresetNames();
    const rule = {'domain': 'x', 'server': 'yandex_doh'};
    await dnsRules([rule]);
    await migratePresetNames();
    expect(await saved(), [rule]);
    await migratePresetNames(always: true);
    expect(await saved(), [
      {'domain': 'x', 'server': 'ru-direct:yandex_doh'},
    ]);
  });

  test('имя из двух пресетов не угадывается', () {
    final names = KnownNames(own: const [], preset: ['a:doh', 'b:doh', 'a:x']);
    expect([names.fullOf('doh'), names.fullOf('x'), names.fullOf('a:doh')],
        [null, 'a:x', 'a:doh']);
    expect(names.variants('doh'), ['a:doh', 'b:doh']);
  });
}
