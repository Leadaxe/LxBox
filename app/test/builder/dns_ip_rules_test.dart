// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/dns_ref.dart';
import 'package:lxbox/models/mixin.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/builder/dns_ip_rules.dart';
import 'package:lxbox/services/rule_set_contents.dart';
import 'package:lxbox/services/rule_set_downloader.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/vpn/box_vpn_client.dart' show RuleSetInspectResult;

import '../parser/engine_test_setup.dart';
import '../storage_migration/golden_harness.dart';

// 692 — IP-адресам не место в правилах DNS. Конфиг собирается целиком;
// `DNS_IP_DUMP=<каталог>` пишет каждый итоговый конфиг для `sing-box check`.

const _domains = [
  {
    'domain_suffix': ['example.org'],
  },
];
const _onlyIp = [
  {
    'ip_cidr': ['203.0.113.0/24'],
  },
];
const _mixed = [..._domains, ..._onlyIp];

const _filterOff = {
  'domain': ['dns-mode.invalid'],
  'query_type': ['TXT'],
  'action': 'reject',
};
const _queryType = {
  'query_type': ['HTTPS'],
  'domain': ['other.example'],
  'action': 'predefined',
  'rcode': 'NOERROR',
};

void main() {
  setUpAll(loadEngineSections);

  late StorageSandbox box;
  setUp(() async {
    box = await StorageSandbox.create();
    // Вместо ядра: счётчики условий по исходному JSON набора.
    ruleSetInspector = (path) async {
      if (path.contains('unread')) {
        return const RuleSetInspectResult.failed('timeout');
      }
      final m = jsonDecode(await File(path).readAsString()) as Map;
      final counts = <String, int>{
        for (final r in m['rules'] as List)
          for (final e in (r as Map).entries)
            e.key as String: (e.value as List).length,
      };
      return RuleSetInspectResult.ok(jsonEncode({'counts': counts}));
    };
  });
  tearDown(() => box.dispose());

  final template = WizardTemplate(
    groupTemplates: GroupTemplates(
      direction: DirectionTemplate(include: const ['direct'], options: const {}),
      auto: AutoTemplate(options: const {}),
      defaultDirections: [
        DefaultDirection(tag: 'vpn-1', label: 'vpn-1', defaultEnabled: true),
      ],
    ),
    vars: const [],
    varSections: const [],
    config: const {
      'outbounds': [
        {'tag': 'direct-out', 'type': 'direct'},
      ],
      'dns': {'final': 'b'},
      'route': {
        'rules': [],
        'final': 'direct-out',
        'default_domain_resolver': 'a',
      },
    },
    selectableRules: const [],
    dnsOptions: const {},
    pingOptions: const {},
    speedTestOptions: const {},
  );

  Future<void> putSet(String cacheId, List<Object> rules) async {
    final dir = Directory('${box.docsPath}/rule_sets')
      ..createSync(recursive: true);
    await File('${dir.path}/$cacheId.srs')
        .writeAsString(jsonEncode({'version': 3, 'rules': rules}));
    expect(await RuleSetDownloader.cachedPath(cacheId), isNotNull);
  }

  Future<DnsRuleSrs> srs(String name, List<Object> rules,
      {bool enabled = true, Map<String, dynamic>? extra}) async {
    await putSet('id-$name', rules);
    return DnsRuleSrs(
      name: name,
      id: 'id-$name',
      srsUrl: 'https://example.com/$name.json',
      server: 'a',
      rule: extra,
      enabled: enabled,
    );
  }

  DnsRuleInline raw(Map<String, dynamic> rule, {String name = 'raw'}) =>
      DnsRuleInline(name: name, rule: rule);

  Future<({List<dynamic> rules, List<String> warnings})> build(
    String label,
    List<DnsRuleRef> dnsRules, {
    List<CustomRule> customRules = const [],
    List<Mixin> mixins = const [],
  }) async {
    await SettingsStorage.saveDnsServers([
      for (final (tag, ip) in [('a', '192.0.2.53'), ('b', '192.0.2.54')])
        DnsServerInline(
            tag: tag,
            enabled: true,
            body: {'type': 'udp', 'tag': tag, 'server': ip}),
    ]);
    await SettingsStorage.saveDnsRulesList(dnsRules);
    final r = await buildConfig(
      lists: const [],
      template: template,
      settings: BuildSettings(
        enabledGroups: const {'vpn-1'},
        customRules: customRules,
        mixins: mixins,
        coreVersion: '1.15.0-lx.1-rc.11',
      ),
    );
    expect(r.validation.isOk, isTrue, reason: '${r.validation.issues}');
    // Записи пользователя сборка не трогает.
    expect(await SettingsStorage.getDnsRulesList(), dnsRules);
    final dump = Platform.environment['DNS_IP_DUMP'];
    if (dump != null) {
      final d = Directory('$dump/$label')..createSync(recursive: true);
      final sets = Directory('${box.docsPath}/rule_sets');
      var json = const JsonEncoder.withIndent('  ').convert(r.config);
      if (sets.existsSync()) {
        for (final f in sets.listSync().whereType<File>()) {
          final name = f.uri.pathSegments.last;
          f.copySync('${d.path}/$name');
          json = json.replaceAll(f.path, '${d.path}/$name');
        }
      }
      File('${d.path}/config.json').writeAsStringSync(json);
    }
    return (
      rules: (r.config['dns'] as Map)['rules'] as List? ?? const [],
      warnings: [
        for (final w in r.emitWarnings)
          if (w.startsWith('DNS rule')) w,
      ],
    );
  }

  test('только домены: правило как было', () async {
    final r = await build('domains', [await srs('d', _domains)]);
    expect(r.rules, [
      {'rule_set': 'd', 'server': 'a'},
    ]);
    expect(r.warnings, isEmpty);
  });

  test('домены и адреса: сверка с адресами выключена', () async {
    final r = await build('mixed', [await srs('m', _mixed)]);
    expect(r.rules, [
      {'rule_set': 'm', 'server': 'a'},
      _filterOff,
    ]);
    expect(r.warnings, isEmpty);
  });

  test('домены и адреса рядом с query_type: дописывать нечего', () async {
    final r = await build('mixed-query-type',
        [await srs('m', _mixed), raw(_queryType, name: 'q')]);
    expect(r.rules, [
      {'rule_set': 'm', 'server': 'a'},
      _queryType,
    ]);
  });

  test('одни адреса: правила в конфиге нет, есть предупреждение', () async {
    final r = await build('only-ip', [await srs('ip', _onlyIp)]);
    expect(r.rules, isEmpty);
    expect(r.warnings, [
      'DNS rule "ip" left out: it has only IP addresses, they do not suit DNS.',
    ]);
  });

  test('одни адреса рядом с query_type', () async {
    final r = await build('only-ip-query-type',
        [await srs('ip', _onlyIp), raw(_queryType, name: 'q')]);
    expect(r.rules, [_queryType]);
  });

  test('одни адреса и приложение: правило не становится шире', () async {
    final r = await build('only-ip-package', [
      await srs('ip', _onlyIp, extra: {
        'package_name': ['com.example.app'],
      }),
    ]);
    expect(r.rules, isEmpty);
  });

  test('состав неизвестен: пишется как сейчас, режим не меняется', () async {
    final entries = [await srs('unread', _onlyIp), await srs('m', _mixed)];
    final r = await build('unknown', entries);
    expect(r.rules, [
      {'rule_set': 'unread', 'server': 'a'},
      {'rule_set': 'm', 'server': 'a'},
    ]);
    expect(r.warnings, isEmpty);
  });

  test('своя strategy: режим ядра не меняется, strategy цела', () async {
    final own = {
      'domain_suffix': ['v4.example'],
      'server': 'a',
      'strategy': 'ipv4_only',
    };
    final r = await build('strategy', [await srs('m', _mixed), raw(own)]);
    expect(r.rules, [
      {'rule_set': 'm', 'server': 'a'},
      own,
    ]);
  });

  test('strategy и набор из одних адресов', () async {
    final own = {
      'domain_suffix': ['v4.example'],
      'server': 'a',
      'strategy': 'ipv4_only',
    };
    final r =
        await build('strategy-only-ip', [await srs('ip', _onlyIp), raw(own)]);
    expect(r.rules, [own]);
  });

  test('strategy и ip_version внутри логического правила: strategy снята',
      () async {
    final r = await build('strategy-nested-version', [
      raw({
        'domain_suffix': ['v4.example'],
        'server': 'a',
        'strategy': 'ipv4_only',
      }),
      raw({
        'type': 'logical',
        'mode': 'and',
        'rules': [
          {
            'domain_suffix': ['x.example'],
          },
          {'ip_version': 6},
        ],
        'action': 'predefined',
        'rcode': 'NOERROR',
      }, name: 'v6'),
    ]);
    expect(r.rules.first, isNot(contains('strategy')));
  });

  test('ip_cidr и ip_is_private в сыром правиле', () async {
    final r = await build('raw-ip', [
      raw({
        'domain_suffix': ['a.example'],
        'ip_cidr': ['203.0.113.0/24'],
        'server': 'a',
      }, name: 'both'),
      raw({'ip_is_private': true, 'server': 'a'}, name: 'private'),
      raw({
        'ip_cidr': ['203.0.113.0/24'],
        'invert': true,
        'server': 'a',
      }, name: 'invert'),
    ]);
    expect(r.rules, [
      {
        'domain_suffix': ['a.example'],
        'server': 'a',
      },
    ]);
    expect(r.warnings, [
      'DNS rule "both": IP address conditions removed, they do not suit DNS. '
          'The rule works by its domains.',
      'DNS rule "private" left out: it has only IP addresses, they do not '
          'suit DNS.',
      'DNS rule "invert" left out: it has only IP addresses, they do not '
          'suit DNS.',
    ]);
  });

  test('ip_accept_any: сам по себе цел, рядом с query_type снят', () async {
    final any = {'ip_accept_any': true, 'server': 'a'};
    expect((await build('accept-any', [raw(any)])).rules, [any]);
    expect(
        (await build('accept-any-query-type',
                [raw(any), raw(_queryType, name: 'q')]))
            .rules,
        [_queryType]);
  });

  test('rule_set_ip_cidr_accept_empty снят, набор работает по доменам',
      () async {
    final r = await build('accept-empty', [
      await srs('m', _mixed, extra: {'rule_set_ip_cidr_accept_empty': true}),
    ]);
    expect(r.rules, [
      {'rule_set': 'm', 'server': 'a'},
      _filterOff,
    ]);
  });

  test('match_response не трогается', () async {
    final rules = [
      {
        'domain_suffix': ['a.example'],
        'action': 'evaluate',
        'server': 'a',
      },
      {
        'match_response': true,
        'ip_cidr': ['203.0.113.0/24'],
        'server': 'b',
      },
    ];
    final r = await build('match-response',
        [for (final (i, e) in rules.indexed) raw(e, name: 'r$i')]);
    expect(r.rules, rules);
  });

  test('выключенное правило: ни записи, ни предупреждения', () async {
    final r = await build('disabled', [
      await srs('ip', _onlyIp, enabled: false),
      await srs('m', _mixed, enabled: false),
    ]);
    expect(r.rules, isEmpty);
    expect(r.warnings, isEmpty);
  });

  test('правило маршрутизации с DNS-опциями', () async {
    CustomRuleTree rule(String id, String url) => CustomRuleTree.flat(
          id: id,
          name: id,
          srsUrl: url,
          dns: const RuleDns(enabled: true, serverTag: 'a', blockHttps: true),
        );
    final ip = rule('geo', 'https://example.com/ip.json');
    final mixed = rule('mix', 'https://example.com/mixed.json');
    await putSet(ip.cacheIds.single, _onlyIp);
    await putSet(mixed.cacheIds.single, _mixed);

    final r = await build('routing-rule', [], customRules: [ip, mixed]);
    // Остались два правила DNS второго набора; его HTTPS-глушилка сама
    // выключает сверку с адресами.
    expect(r.rules, hasLength(2));
    expect(jsonEncode(r.rules), isNot(contains('dns-mode.invalid')));
    expect(r.warnings, [
      'DNS rule "geo" left out: it has only IP addresses, they do not suit '
          'DNS.',
    ]);
  });

  test('миксин дописал strategy: режим ядра не меняется', () async {
    final r = await build('mixin-strategy', [
      await srs('m', _mixed),
      raw({
        'domain_suffix': ['v4.example'],
        'server': 'a',
      }),
    ], mixins: [
      Mixin(target: 'dns.rules[1]', op: 'merge', value: {'strategy': 'ipv4_only'}),
    ]);
    expect(r.rules, hasLength(2));
    expect((r.rules.last as Map)['strategy'], 'ipv4_only');
  });

  group('withoutDnsIpMatch', () {
    const sets = {
      'ip': RuleSetContents(hasIp: true),
      'd': RuleSetContents(hasOther: true),
    };
    Map<String, dynamic>? strip(Map<String, dynamic> r) =>
        withoutDnsIpMatch(r, sets);

    test('список наборов: остаются доменные', () {
      expect(strip({'rule_set': ['ip', 'd'], 'server': 'a'}), {
        'rule_set': ['d'],
        'server': 'a',
      });
    });

    test('логическое правило', () {
      Map<String, dynamic> logical(String mode, List<Object> rules) =>
          {'type': 'logical', 'mode': mode, 'rules': rules, 'server': 'a'};
      const d = {'rule_set': 'd'};
      const ip = {'rule_set': 'ip'};
      const v6 = {'ip_version': 6};
      expect(strip(logical('and', [d, ip])), logical('and', [d]));
      expect(strip(logical('and', [ip, v6])), isNull);
      expect(strip(logical('or', [ip, v6])), logical('or', [v6]));
      expect(strip(logical('or', [ip])), isNull);
      final clean = logical('and', [d, v6]);
      expect(strip(clean), same(clean));
    });

    test('адрес клиента — не адрес сайта', () {
      final r = {
        'rule_set': 'ip',
        'rule_set_ip_cidr_match_source': true,
        'server': 'a',
      };
      expect(strip(r), same(r));
    });
  });

  test('inline-набор: состав по правилам из конфига', () {
    final c = RuleSetContents.ofRules([
      {
        'type': 'logical',
        'mode': 'or',
        'rules': _mixed,
      },
    ]);
    expect(c.mixed, isTrue);
    expect(RuleSetContents.ofRules(_onlyIp).ipOnly, isTrue);
  });
}
