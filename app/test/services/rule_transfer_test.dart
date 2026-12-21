import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/dns_ref.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/services/rule_transfer.dart';

/// §396 — экспорт/импорт правил файлом: конверт, парс, санация ссылок,
/// вставка (имя/num). Схема wire-формата — в спеке §396 §3.
/// Элемент `rules[]` файла правил — ровно то, что пишет экспорт (`format: 2`,
/// запись хранения 1.0). Чтение `format: 1` — `rule_transfer_format1_test.dart`.
Map<String, dynamic> _fileEntry(CustomRule r) =>
    ((jsonDecode(buildRulesExport([r])) as Map)['rules'] as List).single
        as Map<String, dynamic>;

void main() {
  // Шаблон получателя: один пресет с remote rule_set (block-ads, num 960)
  // и один чисто-inline (private-ip, num 950) — хватает для preset-веток.
  // dns_options — один шаблонный сервер google_udp (для DNS-санации §5.3a).
  final template = WizardTemplate.fromJson({
    'dns_options': {
      'servers': [
        {
          'enabled': true,
          'server': {'tag': 'google_udp', 'type': 'udp'},
        },
      ],
    },
    'selectable_rules': [
      {
        'preset_id': 'block-ads',
        'ui': {'label': 'Block Ads', 'num': 960},
        'rule': {'rule_set': 'geosite-ads', 'action': 'reject'},
        'rule_set': [
          {
            'type': 'remote',
            'tag': 'geosite-ads',
            'url': 'https://example.com/ads.srs',
          },
        ],
      },
      {
        'preset_id': 'private-ip',
        'ui': {'label': 'Private IP', 'num': 950},
        'rule': {'ip_is_private': true, 'outbound': 'direct-out'},
      },
    ],
  });

  const directionTags = {'vpn-1', 'vpn-2'};
  const dnsTags = {'dns-cf', 'dns-google'};

  SanitizedImportRule sanitize(dynamic entry) => sanitizeImportedRule(
        entry,
        directionTags: directionTags,
        dnsServerTags: dnsTags,
        template: template,
      );

  group('конверт', () {
    test('buildRulesExport пишет маркеры и все правила', () {
      final json = buildRulesExport(
        [
          CustomRuleTree.flat(name: 'A', domains: ['a.com']),
          CustomRuleJson(name: 'B', json: '{"outbound":"direct-out"}'),
        ],
        appVersion: '9.9.9+999',
      );
      final decoded = jsonDecode(json) as Map<String, dynamic>;
      expect(decoded['app'], 'lxbox');
      expect(decoded['kind'], 'rules');
      expect(decoded['format'], kRulesExportFormatVersion);
      expect(decoded['source_app_version'], '9.9.9+999');
      expect(decoded['created_at'], isNotNull);
      expect((decoded['rules'] as List).length, 2);
    });

    test('parse отвергает не-JSON, чужой app, пустые rules', () {
      expect(() => parseRulesImport('not json'),
          throwsA(isA<FormatException>()));
      expect(
          () => parseRulesImport('{"app":"other","kind":"rules","format":1}'),
          throwsA(isA<FormatException>()));
      expect(
          () => parseRulesImport(
              '{"app":"lxbox","kind":"rules","format":1,"rules":[]}'),
          throwsA(isA<FormatException>()));
    });

    test('пустой rules[] с DNS-секцией принимается (контракт §12)', () {
      final c = parseRulesImport('{"app":"lxbox","kind":"rules","format":2,'
          '"rules":[],"dns_servers":[{"kind":"user","tag":"d","enabled":true,'
          '"body":{"type":"udp","server":"1.1.1.1"}}]}');
      expect(c.rawRules, isEmpty);
      expect(c.rawDnsServers, hasLength(1));
    });

    test('parse отличает бэкап-файл понятной ошибкой', () {
      expect(
        () => parseRulesImport('{"app":"lxbox","kind":"backup","format":1}'),
        throwsA(predicate(
            (e) => e is FormatException && e.message.contains('backup'))),
      );
    });

    test('parse отвергает format из будущего', () {
      expect(
        () => parseRulesImport('{"app":"lxbox","kind":"rules",'
            '"format":${kRulesExportFormatVersion + 1},"rules":[{}]}'),
        throwsA(predicate(
            (e) => e is FormatException && e.message.contains('newer'))),
      );
    });

    test('round-trip: export → parse сохраняет элементы', () {
      final rule = CustomRuleTree.flat(
        name: 'Round',
        domains: ['x.com'],
        ports: ['443'],
        outbound: 'vpn-2',
      );
      final contents = parseRulesImport(buildRulesExport([rule]));
      expect(contents.rawRules.length, 1);
      final s = sanitize(contents.rawRules.single);
      expect(s.importable, isTrue);
      final imported = s.rule!;
      // Эквивалентность полей — id намеренно ДРУГОЙ (перегенерация).
      expect(imported.id, isNot(rule.id));
      final a = _fileEntry(imported)..remove('id');
      final b = _fileEntry(rule)..remove('id');
      expect(a, b);
    });
  });

  group('санация: неимпортируемое', () {
    test('элемент не-Map / без kind / с чужим kind → unsupportedEntry', () {
      for (final entry in [
        42,
        <String, dynamic>{'name': 'no kind'},
        <String, dynamic>{'kind': 'hologram', 'name': 'future'},
      ]) {
        final s = sanitize(entry);
        expect(s.importable, isFalse, reason: '$entry');
        expect(s.rejectReason, ImportRuleRejectReason.unsupportedEntry);
      }
    });

    test('битый элемент не topит остальные', () {
      final file = buildRulesExport([CustomRuleTree.flat(name: 'OK')]);
      final decoded = jsonDecode(file) as Map<String, dynamic>;
      (decoded['rules'] as List).insert(0, {'kind': 'hologram'});
      final contents = parseRulesImport(jsonEncode(decoded));
      final items = contents.rawRules.map(sanitize).toList();
      expect(items[0].importable, isFalse);
      expect(items[1].importable, isTrue);
    });

    test('§398 — любой preset неимпортируем (и знакомый, и чужой)', () {
      for (final pid in ['block-ads', 'private-ip', 'from-the-future']) {
        final s = sanitize(
            _fileEntry(CustomRulePreset(name: 'P', presetId: pid)));
        expect(s.importable, isFalse, reason: pid);
        expect(s.rejectReason, ImportRuleRejectReason.presetNotTransferable,
            reason: pid);
      }
    });

    SanitizedImportRule named(String name, Set<String> taken) =>
        sanitizeImportedRule(
          _fileEntry(CustomRuleTree.flat(name: name, domains: ['a.com'])),
          directionTags: directionTags,
          dnsServerTags: dnsTags,
          template: template,
          existingNames: taken,
        );

    test('занятое имя → «X #2», строка импортируема', () {
      final s = named('My Rule', {'My Rule'});
      expect(s.importable, isTrue);
      expect(s.rejectReason, isNull);
      expect(s.rule!.name, 'My Rule #2');
      expect(s.displayLabel, 'My Rule #2');
      expect(s.renamedFrom, 'My Rule');
    });

    test('свободное имя не трогается', () {
      final s = named('My Rule', {'Other'});
      expect(s.rule!.name, 'My Rule');
      expect(s.renamedFrom, isNull);
    });

    test('занято и «X #2» → «X #3»', () {
      expect(named('Steam', {'Steam', 'Steam #2'}).rule!.name, 'Steam #3');
    });

    test('«X #4» при занятом → «X #5»', () {
      expect(named('Steam #4', {'Steam #4'}).rule!.name, 'Steam #5');
    });

    test('две одинаковые записи в файле → «X» и «X #2»', () {
      final file = buildRulesExport([
        CustomRuleTree.flat(name: 'Steam', domains: ['a.com']),
        CustomRuleTree.flat(name: 'Steam', domains: ['b.com']),
      ]);
      final contents = parseRulesImport(file);
      final taken = <String>{};
      final items = sanitizeImportedRules(
        contents.rawRules,
        directionTags: directionTags,
        dnsServerTags: dnsTags,
        template: template,
        takenNames: taken,
        format: contents.format,
      );
      expect(items.map((i) => i.rule!.name), ['Steam', 'Steam #2']);
      expect(items[0].renamedFrom, isNull);
      expect(items[1].renamedFrom, 'Steam');
      expect(taken, containsAll(['Steam', 'Steam #2']));
    });

    test('занятое у получателя + две записи в файле → «X #2» и «X #3»', () {
      final file = buildRulesExport([
        CustomRuleTree.flat(name: 'Steam', domains: ['a.com']),
        CustomRuleTree.flat(name: 'Steam', domains: ['b.com']),
      ]);
      final contents = parseRulesImport(file);
      final items = sanitizeImportedRules(
        contents.rawRules,
        directionTags: directionTags,
        dnsServerTags: dnsTags,
        template: template,
        takenNames: {'Steam'},
        format: contents.format,
      );
      expect(items.map((i) => i.rule!.name), ['Steam #2', 'Steam #3']);
    });
  });

  group('санация: outbound', () {
    test('висячий тег → vpn-1 + выключение + warning', () {
      final s = sanitize(_fileEntry(CustomRuleTree.flat(
        name: 'R',
        domains: ['a.com'],
        outbound: 'vpn-9',
      )));
      final rule = s.rule!;
      expect(rule.outbound, kImportOutboundFallback);
      expect(rule.enabled, isFalse);
      expect(s.warnings, hasLength(1));
      expect(s.warnings.single.kind, ImportRuleWarningKind.outboundMissing);
      expect(s.warnings.single.missingTag, 'vpn-9');
    });

    test('без цели → vpn-1 + выключение + warning (задача 819)', () {
      final s = sanitize(_fileEntry(CustomRuleTree.flat(
        name: 'R',
        domains: ['a.com'],
        outbound: '',
      )));
      expect(s.rule!.outbound, kImportOutboundFallback);
      expect(s.rule!.enabled, isFalse);
      expect(s.warnings.single.kind, ImportRuleWarningKind.outboundEmpty);
    });

    test('без ключа outbound в теле → тоже vpn-1 + выключение (задача 819)',
        () {
      final e = _fileEntry(CustomRuleTree.flat(
        name: 'R',
        domains: ['a.com'],
        outbound: 'vpn-2',
      ));
      (e['body'] as Map).remove('outbound');
      final s = sanitize(e);
      expect(s.rule!.outbound, kImportOutboundFallback);
      expect(s.rule!.enabled, isFalse);
      expect(s.warnings.single.kind, ImportRuleWarningKind.outboundEmpty);
    });

    test('спец-теги и существующее Направление — без лечения', () {
      for (final ob in ['reject', 'block', 'direct-out', 'vpn-2']) {
        final s = sanitize(
            _fileEntry(CustomRuleTree.flat(name: 'R', outbound: ob, domains: ['a.com'])));
        expect(s.warnings, isEmpty, reason: ob);
        expect(s.rule!.outbound, ob);
        expect(s.rule!.enabled, isTrue, reason: ob);
      }
    });

    test('json-правило: пустой outbound не лечится', () {
      final s = sanitize(
          _fileEntry(CustomRuleJson(name: 'J', json: '{"outbound":"direct-out"}')));
      expect(s.importable, isTrue);
      expect(s.warnings, isEmpty);
      expect(s.rule!.enabled, isTrue);
    });
  });

  group('санация: dns / resolve', () {
    test('висячий dns.serverTag → опция выключена, forceIpv4 выжил', () {
      final s = sanitize(_fileEntry(CustomRuleTree.flat(
        name: 'R',
        domains: ['a.com'],
        dns: const RuleDns(
            enabled: true, serverTag: 'my-doh', forceIpv4: true),
      )));
      final dns = s.rule!.dns!;
      expect(dns.enabled, isFalse);
      expect(dns.serverTag, '');
      expect(dns.forceIpv4, isTrue);
      expect(s.warnings.single.kind, ImportRuleWarningKind.dnsServerMissing);
      // DNS-лечение не выключает правило целиком.
      expect(s.rule!.enabled, isTrue);
    });

    test('известный dns.serverTag — без лечения', () {
      final s = sanitize(_fileEntry(CustomRuleTree.flat(
        name: 'R',
        domains: ['a.com'],
        dns: const RuleDns(enabled: true, serverTag: 'dns-cf'),
      )));
      expect(s.warnings, isEmpty);
      expect(s.rule!.dns!.serverTag, 'dns-cf');
      expect(s.rule!.dns!.enabled, isTrue);
    });

    test('висячий resolve.serverTag → auto', () {
      final s = sanitize(_fileEntry(CustomRuleTree.flat(
        name: 'R',
        domains: ['a.com'],
        resolve: const RuleResolve(serverTag: 'my-doh', strategy: 'ipv4_only'),
      )));
      final resolve = s.rule!.resolve!;
      expect(resolve.serverTag, '');
      expect(resolve.strategy, 'ipv4_only'); // остальное не тронуто
      expect(
          s.warnings.single.kind, ImportRuleWarningKind.resolveServerMissing);
    });
  });

  group('санация: srs', () {
    test('srs-правило приезжает выключенным даже если в файле включено', () {
      final s = sanitize(_fileEntry(CustomRuleTree.flat(
        name: 'S',
        enabled: true,
        srsUrl: 'https://example.com/x.srs',
      )));
      expect(s.rule!.enabled, isFalse);
      expect(s.needsSrsDownload, isTrue);
      expect(s.warnings, isEmpty); // штатное поведение, не warning
    });

  });

  group('вставка: имя и num', () {
    test('чужой num из файла не переносится — правило садится в свою зону', () {
      final target = <CustomRule>[];
      final raw = _fileEntry(CustomRuleTree.flat(name: 'A', domains: ['a.com']))
        ..['num'] = 5; // чужая ось
      final s = sanitize(raw);
      final inserted = insertImportedRule(target, s.rule!, template: template);
      expect(inserted.orderNum, kUserRuleNumStart);
      expect(target, contains(inserted));
    });

    test('не-preset → nextUserRuleNum, последовательно при мульти-импорте',
        () {
      final target = <CustomRule>[];
      final a = insertImportedRule(
          target,
          sanitize(_fileEntry(CustomRuleTree.flat(name: 'A', domains: ['a.com'])))
              .rule!,
          template: template);
      final b = insertImportedRule(
          target,
          sanitize(_fileEntry(CustomRuleTree.flat(name: 'B', domains: ['b.com'])))
              .rule!,
          template: template);
      expect(a.orderNum, kUserRuleNumStart);
      expect(b.orderNum, kUserRuleNumStart + 1);
    });

    test('§398 — имя при вставке не мутируется (суффиксов больше нет)', () {
      final target = <CustomRule>[];
      final s =
          sanitize(_fileEntry(CustomRuleTree.flat(name: 'My Rule', domains: ['a.com'])));
      final inserted = insertImportedRule(target, s.rule!, template: template);
      expect(inserted.name, 'My Rule');
    });
  });

  group('DNS-секции конверта (§5.3a)', () {
    test('buildRulesExport пишет dns_servers/dns_rules, parse их читает', () {
      final json = buildRulesExport(
        [CustomRuleTree.flat(name: 'R', domains: ['a.com'])],
        dnsServers: const [
          DnsServerInline(
              enabled: true,
              tag: 'my-doh',
              body: {'type': 'udp', 'server': '10.0.0.1'}),
        ],
        dnsRules: const [
          DnsRuleInline(name: 'ntc', rule: {'domain': 'ntc.party'}),
        ],
      );
      final contents = parseRulesImport(json);
      expect(contents.rawDnsServers, hasLength(1));
      expect(contents.rawDnsRules, hasLength(1));
      // Файл без секций → пустые списки, не ошибка.
      final bare = parseRulesImport(
          buildRulesExport([CustomRuleTree.flat(name: 'R')]));
      expect(bare.rawDnsServers, isEmpty);
      expect(bare.rawDnsRules, isEmpty);
    });

    test('referencedDnsServerTags собирает dns/resolve-теги', () {
      final tags = referencedDnsServerTags([
        CustomRuleTree.flat(
          name: 'A',
          dns: const RuleDns(enabled: true, serverTag: 'x-doh'),
        ),
        CustomRuleTree.flat(
          name: 'B',
          resolve: const RuleResolve(serverTag: 'y-udp'),
        ),
        CustomRuleTree.flat(name: 'C'),
      ]);
      expect(tags, {'x-doh', 'y-udp'});
    });

    group('sanitizeImportedDnsServer', () {
      SanitizedImportDnsItem<DnsServerRef> srv(dynamic raw,
              {Set<String> existing = const {}}) =>
          sanitizeImportedDnsServer(
            raw,
            existingTags: existing,
            templateServerTags: {'google_udp'},
          );

      test('inline-сервер с новым tag → importable', () {
        final s = srv({
          'kind': 'user',
          'tag': 'my-doh',
          'enabled': true,
          'body': {'type': 'udp', 'server': '10.0.0.1'},
          'description': 'Mine',
        });
        expect(s.importable, isTrue);
        expect(
            s.item,
            const DnsServerInline(
              enabled: true,
              tag: 'my-doh',
              body: {'type': 'udp', 'server': '10.0.0.1'},
              description: 'Mine',
            ));
        expect(s.label, 'Mine (my-doh)');
      });

      test('tag уже существует → alreadyExists, настройки не трогаются', () {
        final s = srv(
          {'kind': 'user', 'tag': 'my-doh', 'enabled': true, 'body': {'type': 'udp', 'server': '1.2.3.4'}},
          existing: {'my-doh'},
        );
        expect(s.importable, isFalse);
        expect(s.skipReason, ImportDnsSkipReason.alreadyExists);
      });

      test('template-сервер: известный шаблону → importable, чужой → notAvailable', () {
        final known = srv({'kind': 'template', 'tag': 'google_udp', 'enabled': true});
        expect(known.importable, isTrue);
        final unknown = srv({'kind': 'template', 'tag': 'quantum_dns', 'enabled': true});
        expect(unknown.importable, isFalse);
        expect(unknown.skipReason, ImportDnsSkipReason.notAvailable);
      });

      test('preset-сервер → managedByPresets; мусор → unsupportedEntry', () {
        final preset = srv({'kind': 'preset', 'ref': 'dns-fake:fakeip', 'enabled': true});
        expect(preset.skipReason, ImportDnsSkipReason.managedByPresets);
        expect(srv(42).skipReason, ImportDnsSkipReason.unsupportedEntry);
        expect(srv({'kind': 'hologram', 'tag': 'x'}).skipReason,
            ImportDnsSkipReason.unsupportedEntry);
      });
    });

    group('sanitizeImportedDnsRule', () {
      SanitizedImportDnsItem<DnsRuleRef> rule(dynamic raw,
              {List<DnsRuleRef> existing = const []}) =>
          sanitizeImportedDnsRule(raw,
              existingRules: existing, template: template);

      test('inline новое → importable, enabled автора переносится', () {
        final s = rule({
          'kind': 'user',
          'name': 'ntc',
          'enabled': false,
          'body': {'domain': 'ntc.party', 'action': 'predefined'},
        });
        expect(s.importable, isTrue);
        expect(
            s.item,
            const DnsRuleInline(
              name: 'ntc',
              rule: {'domain': 'ntc.party', 'action': 'predefined'},
              enabled: false,
            ));
      });

      test('inline точный дубль → alreadyExists', () {
        final entry = {
          'kind': 'user',
          'name': 'ntc',
          'enabled': true,
          'body': {'domain': 'ntc.party'},
        };
        final s = rule(entry, existing: const [
          DnsRuleInline(name: 'ntc', rule: {'domain': 'ntc.party'}),
        ]);
        expect(s.skipReason, ImportDnsSkipReason.alreadyExists);
        // Тумблер — часть дубля: выключенная копия у получателя не дубль.
        expect(
            rule(entry, existing: const [
              DnsRuleInline(
                  name: 'ntc', rule: {'domain': 'ntc.party'}, enabled: false),
            ]).importable,
            isTrue);
      });

      test('preset: есть → alreadyExists; неизвестен → notAvailable; известен → importable', () {
        expect(
          rule({'kind': 'preset', 'ref': 'block-ads'},
              existing: const [DnsRulePreset(presetId: 'block-ads')]).skipReason,
          ImportDnsSkipReason.alreadyExists,
        );
        expect(
          rule({'kind': 'preset', 'ref': 'from-the-future'}).skipReason,
          ImportDnsSkipReason.notAvailable,
        );
        expect(rule({'kind': 'preset', 'ref': 'block-ads'}).importable,
            isTrue);
      });

      test('srs → id перегенерируется', () {
        final s = rule({
          'kind': 'srs',
          'name': 'geo',
          'id': 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
          'body': {'rule_set': 'x'},
        });
        expect(s.importable, isTrue);
        final item = s.item! as DnsRuleSrs;
        expect(item.id, isNot('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'));
        expect(item.name, 'geo');
        expect(item.body, {'rule_set': 'x'});
      });
    });
  });
}
