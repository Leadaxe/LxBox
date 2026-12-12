import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/config/consts.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/dns_ref.dart';
import 'package:lxbox/models/record_codec.dart';

import '../support/multi_part_rule.dart';

/// §435 — кодек записей ONE_NAMESPACE §1–§2: метаданные + `body` sing-box.
void main() {
  group('§435 ruleToRecord / ruleFromRecord — inline', () {
    test('inline: тело в именах и типах sing-box, действие — outbound', () {
      final r = CustomRuleTree.flat(
        id: 'r1',
        name: 'Home LAN',
        enabled: true,
        orderNum: 945,
        domains: ['a.com'],
        domainSuffixes: ['.lan'],
        domainKeywords: ['nas'],
        ipCidrs: ['100.64.0.0/10'],
        ports: ['80', '443', 'x'],
        portRanges: ['8000:9000'],
        packages: ['com.app'],
        protocols: ['tls'],
        network: ['tcp'],
        ipIsPrivate: true,
        sourceIpCidrs: ['10.0.0.0/8'],
        sourceIpIsPrivate: true,
        inbounds: ['tun-in'],
        wifiSsids: ['home'],
        wifiBssids: ['AA:BB:CC:DD:EE:FF'],
        outbound: '@self',
      );
      final rec = ruleToRecord(r);
      expect(rec['kind'], 'inline');
      expect(rec['id'], 'r1');
      expect(rec['name'], 'Home LAN');
      expect(rec['enabled'], true);
      expect(rec['num'], 945);
      expect(rec['body'], {
        'domain': ['a.com'],
        'domain_suffix': ['.lan'],
        'domain_keyword': ['nas'],
        'ip_cidr': ['100.64.0.0/10'],
        'port': [80, 443], // `x` отброшен: sing-box ждёт числа
        'port_range': ['8000:9000'],
        'package_name': ['com.app'],
        'protocol': ['tls'],
        'network': ['tcp'],
        'ip_is_private': true,
        'source_ip_cidr': ['10.0.0.0/8'],
        'source_ip_is_private': true,
        'inbound': ['tun-in'],
        'wifi_ssid': ['home'],
        'wifi_bssid': ['aa:bb:cc:dd:ee:ff'],
        'outbound': '@self',
      });
      expect(rec.containsKey('refs'), isFalse);

      final back = ruleFromRecord(rec).value! as CustomRuleTree;
      expect(back.id, 'r1');
      expect(back.orderNum, 945);
      expect(back.ipCidrs, ['100.64.0.0/10']);
      expect(back.ports, ['80', '443']);
      expect(back.wifiBssids, ['aa:bb:cc:dd:ee:ff']);
      expect(back.outbound, '@self');
      expect(ruleToRecord(back), rec, reason: 'round-trip байт-в-байт');
    });

    test('reject → action: reject, обратно kOutboundReject', () {
      final r = CustomRuleTree.flat(name: 'Block', domains: ['ads.com'], outbound: kOutboundReject);
      final rec = ruleToRecord(r);
      expect(rec['body'], {'domain': ['ads.com'], 'action': 'reject'});
      expect(ruleFromRecord(rec).value!.outbound, kOutboundReject);
    });

    test('без outbound и action → direct-out; скаляр в списке принимается', () {
      final read = ruleFromRecord({
        'kind': 'inline',
        'name': 'x',
        'body': {'domain_suffix': '.ts.net'},
      });
      final r = read.value! as CustomRuleTree;
      expect(r.outbound, kDirectOutboundTag);
      expect(r.domainSuffixes, ['.ts.net']);
      expect(r.enabled, isTrue);
      expect(r.orderNum, isNull);
    });

    test('незнакомые ключи body → unknownKeys, запись живёт', () {
      final read = ruleFromRecord({
        'kind': 'inline',
        'name': 'x',
        'body': {'ip_cidr': ['1.1.1.1/32'], 'process_name': ['a'], 'user': ['u'], 'outbound': 'p'},
      });
      expect(read.value, isNotNull);
      // §757 — `process_name` — ключ таблицы условий (провозится в дереве).
      expect(read.unknownKeys, ['user']);
      expect(read.value!.flatLeaf!.conditions['process_name'], ['a']);
    });

    test('dns/resolve — поля записи вне body, переживают round-trip', () {
      final r = CustomRuleTree.flat(
        name: 'x',
        domains: ['a'],
        dns: const RuleDns(enabled: true, serverTag: 'doh'),
      );
      final rec = ruleToRecord(r);
      expect(rec['dns'], isA<Map>());
      expect((rec['body'] as Map).containsKey('dns'), isFalse);
      final back = ruleFromRecord(rec).value!;
      expect(back.dns?.serverTag, 'doh');
    });

    test('чужой kind / нет kind / body не объект → drop с причиной', () {
      expect(ruleFromRecord({'name': 'x'}).dropped, contains('without kind'));
      expect(ruleFromRecord({'kind': 'magic', 'name': 'x'}).dropped, contains('magic'));
      expect(ruleFromRecord({'kind': 'inline', 'name': 'x', 'body': 'str'}).dropped,
          contains('not an object'));
    });
  });

  group('§435 ruleToRecord / ruleFromRecord — srs / preset / json', () {
    test('srs: refs в теле (§757), старая форма на записи читается', () {
      final r = CustomRuleTree.flat(
        id: 's1',
        name: 'Geo',
        srsUrls: ['https://x/a.srs', 'https://x/b.srs'],
        ports: ['443'],
        outbound: 'vpn-1',
      );
      final rec = ruleToRecord(r);
      expect(rec['kind'], 'srs');
      expect(rec.containsKey('refs'), isFalse);
      expect(rec['body'], {
        'refs': ['https://x/a.srs', 'https://x/b.srs'],
        'port': [443],
        'outbound': 'vpn-1',
      });
      expect(ruleFromRecord(rec).value, r, reason: 'круг новой формы');

      // Старая форма: `refs` на записи → в корень тела; запись — новой формы.
      final old = ruleFromRecord({
        'kind': 'srs',
        'id': 's1',
        'name': 'Geo',
        'refs': ['https://x/a.srs', 'https://x/b.srs'],
        'body': {'port': [443], 'outbound': 'vpn-1'},
      }).value!;
      expect(old, r);
      expect(ruleToRecord(old), rec);

      // §757 — `rule_set` в теле — рукописные теги дерева, читаются
      // типизированно.
      final hand = ruleFromRecord({
        ...rec,
        'body': {...rec['body'] as Map, 'rule_set': ['Geo', 'Geo-2']},
      });
      expect(hand.unknownKeys, isEmpty);
      expect(hand.value!.flatLeaf!.ruleSet, ['Geo', 'Geo-2']);
      expect(hand.value!.srsUrls, r.srsUrls);
    });

    test('preset: ref + vars', () {
      final r = CustomRulePreset(name: 'Ads', presetId: 'block-ads', varsValues: {'outbound': 'vpn-1'});
      final rec = ruleToRecord(r);
      expect(rec['ref'], 'block-ads');
      expect(rec['vars'], {'outbound': 'vpn-1'});
      final back = ruleFromRecord(rec).value! as CustomRulePreset;
      expect(back.presetId, 'block-ads');
      expect(back.varsValues, {'outbound': 'vpn-1'});
    });

    test('json: inline + verbatim, объект — в body, тело то же после круга',
        () {
      final r = CustomRuleJson(name: 'raw', json: '{"outbound":"x"}');
      final rec = ruleToRecord(r);
      expect(rec['kind'], 'inline');
      expect(rec['verbatim'], isTrue);
      expect(rec['body'], {'outbound': 'x'});
      final back = ruleFromRecord(rec).value! as CustomRuleJson;
      expect(jsonDecode(back.json), {'outbound': 'x'});
      expect(ruleToRecord(back), rec);
    });
  });

  group('§435 DNS-серверы', () {
    test('user ↔ DnsServerInline, тег в метаданных, не в body', () {
      const s = DnsServerInline(
        enabled: true,
        tag: '@{self}-dns',
        body: {'type': 'tailscale', 'endpoint': '@self', 'tag': 'stale'},
      );
      final rec = dnsServerToRecord(s);
      expect(rec, {
        'kind': 'user',
        'tag': '@{self}-dns',
        'enabled': true,
        'body': {'type': 'tailscale', 'endpoint': '@self'},
      });
      final back = dnsServerFromRecord(rec).value! as DnsServerInline;
      expect(back.tag, '@{self}-dns');
      expect(back.body, {'type': 'tailscale', 'endpoint': '@self'});
    });

    test('preset/template — корневые виды; чужой kind → drop', () {
      expect(dnsServerFromRecord({'kind': 'preset', 'tag': 'p'}).value, isA<DnsServerPreset>());
      final t = dnsServerFromRecord({'kind': 'template', 'tag': 't', 'vars': {'a': 'b'}}).value!
          as DnsServerTemplate;
      expect(t.varValues, {'a': 'b'});
      expect(dnsServerFromRecord({'kind': 'user', 'tag': 'x'}).dropped, contains('body'));
      expect(dnsServerFromRecord({'kind': 'user', 'body': {}}).dropped, contains('tag'));
      expect(dnsServerFromRecord({'kind': 'alien', 'tag': 'x'}).dropped, contains('alien'));
    });
  });

  group('§435 DNS-правила', () {
    test('user ↔ DnsRuleInline с enabled', () {
      const r = DnsRuleInline(
        name: '',
        rule: {'domain_suffix': ['.ts.net'], 'server': '@{self}-dns'},
        enabled: false,
      );
      final rec = dnsRuleToRecord(r);
      expect(rec, {
        'kind': 'user',
        'name': '',
        'enabled': false,
        'body': {'domain_suffix': ['.ts.net'], 'server': '@{self}-dns'},
      });
      final back = dnsRuleFromRecord(rec).value! as DnsRuleInline;
      expect(back.enabled, isFalse);
      expect(back.rule['server'], '@{self}-dns');
    });

    test('корневые виды и drop', () {
      expect(dnsRuleFromRecord({'kind': 'srs', 'name': 'n', 'id': 'i'}).value, isA<DnsRuleSrs>());
      expect(dnsRuleFromRecord({'kind': 'preset', 'ref': 'p'}).value, isA<DnsRulePreset>());
      expect(dnsRuleFromRecord({'kind': 'template', 'name': 't'}).value, isA<DnsRuleTemplate>());
      expect(dnsRuleFromRecord({'kind': 'user', 'name': 'x'}).dropped, contains('body'));
      expect(dnsRuleFromRecord({'kind': 'zzz'}).dropped, contains('zzz'));
    });

    // §593 — `enabled` записи пресета не читается: старый файл с `false`
    // читается как обычный якорь, обратно пишется `true` (форма контракта).
    test('preset: enabled:false из хранения игнорируется', () {
      final r = dnsRuleFromRecord(
          {'kind': 'preset', 'ref': 'ru-direct', 'enabled': false}).value!;
      expect(r, const DnsRulePreset(presetId: 'ru-direct'));
      expect(r.enabled, isTrue);
      expect(dnsRuleToRecord(r),
          {'kind': 'preset', 'ref': 'ru-direct', 'enabled': true});
    });
  });

  // §439 §4.2 — путь хранения: `fromRecord(toRecord(x)) == x` для правил всех
  // видов (с `unknownAsVerbatim`) и DNS-записей всех видов, через JSON-текст
  // файла; вторая запись совпадает с первой.
  group('§439 круг кодека правил хранения', () {
    CustomRule viaStorage(CustomRule r) => ruleFromRecord(
          (jsonDecode(jsonEncode(ruleToRecord(r))) as Map)
              .cast<String, dynamic>(),
          unknownAsVerbatim: true,
        ).value!;

    final rules = <CustomRule>[
      CustomRuleTree.flat(
        id: 'i1',
        name: 'Home LAN',
        enabled: false,
        orderNum: 945,
        domainSuffixes: ['.lan'],
        ipCidrs: ['10.0.0.0/8'],
        ports: ['443'],
        portRanges: ['8000:9000'],
        packages: ['com.app'],
        network: ['tcp'],
        wifiSsids: ['home'],
        outbound: 'vpn-2',
        dns: const RuleDns(enabled: true, serverTag: 'my-doh', forceIpv4: true),
        resolve: const RuleResolve(only: true, strategy: 'ipv4_only'),
      ),
      CustomRuleTree.flat(name: '  spaced name  ', domains: ['a'], outbound: kOutboundReject),
      CustomRuleTree.flat(
        id: 's1',
        name: 'Geo sets',
        orderNum: 1010,
        srsUrls: ['https://x/a.srs', 'https://x/b.srs'],
        updateIntervalHours: 720,
        protocols: ['quic'],
        outbound: 'vpn-1',
      ),
      CustomRuleTree.flat(id: 's2', name: 'Never', srsUrl: 'https://x/c.srs', updateIntervalHours: 0),
      CustomRulePreset(
        id: 'p1',
        name: 'Russia direct',
        orderNum: 1120,
        presetId: 'ru-direct',
        varsValues: {'outbound': 'direct-out', 'dns_ip': '77.88.8.8'},
      ),
      CustomRuleJson(
        id: 'j1',
        name: 'Json object',
        orderNum: 1020,
        json: '{"//":"note","domain_suffix":[".x"],"action":"route","outbound":"vpn-1"}',
      ),
      CustomRuleJson(id: 'j2', name: 'Json broken', json: '{not json'),
    ];

    for (final r in rules) {
      test('${r.kind.name} "${r.name}"', () {
        final back = viaStorage(r);
        if (r is CustomRuleJson && r.json.startsWith('{not')) {
          // Нечитаемый текст — маркер без тела: имя, id и ось на месте, тело
          // пустое (текст остаётся в .v0.bak миграции).
          expect(back, isA<CustomRuleJson>());
          expect((back as CustomRuleJson).json, '');
          expect(back.id, r.id);
          expect(ruleToRecord(back).containsKey('body'), isFalse);
          return;
        }
        expect(back, r);
        expect(jsonEncode(ruleToRecord(back)), jsonEncode(ruleToRecord(r)));
      });
    }

    // Правило из нескольких частей (решение владельца 12.12.2026, контракт
    // 1.1.215): массив — одна запись с массивом в `body`, круг без потерь.
    test('json-массив: одна запись с массивом в body, круг даёт то же '
        'правило', () {
      final rule = CustomRuleJson(
        id: 'arr',
        name: 'Telegram v6',
        orderNum: 1021,
        json: kOwnerTelegramV6,
      );
      final rec = ruleToRecord(rule);
      expect(rec['kind'], 'inline');
      expect(rec['verbatim'], isTrue);
      expect(rec['body'], isA<List>());
      expect(rec['body'], hasLength(7));
      final back = viaStorage(rule);
      expect(back, rule);
      expect(back.id, 'arr');
      expect(jsonEncode(ruleToRecord(back)), jsonEncode(rec));
    });

    test('json-массив: из одного объекта — объект; не-объекты отброшены; без '
        'объектов — маркер без тела', () {
      expect(
          ruleToRecord(CustomRuleJson(name: 'one', json: '[{"action":"sniff"}]'))[
              'body'],
          {'action': 'sniff'});
      expect(
          ruleToRecord(CustomRuleJson(
              name: 'mix',
              json: '[{"action":"sniff"},1,{"action":"reject"}]'))['body'],
          [
            {'action': 'sniff'},
            {'action': 'reject'},
          ]);
      expect(
          ruleToRecord(CustomRuleJson(name: 'none', json: '[1, "x"]'))
              .containsKey('body'),
          isFalse);
    });

    // Контракт 1.1.216 — `@outbound` в частях: Направление правила в `vars.out`.
    test('@outbound: vars.out читается и пишется; без @outbound снимается; '
        'один объект — выбор прямо в теле', () {
      final rule = CustomRuleJson(
          id: 'tg', name: 'Telegram', json: kOwnerTelegramViaOut, out: 'vpn-2');
      expect(rule.usesOut, isTrue);
      expect(rule.outbound, 'vpn-2');
      final rec = ruleToRecord(rule);
      expect(rec['vars'], {'outbound': 'vpn-2'});
      expect((rec['body'] as List).last['outbound'], '@outbound');
      final back = viaStorage(rule) as CustomRuleJson;
      expect(back.out, 'vpn-2');
      expect(back, rule);

      // Без выбора — `vars` нет, `@outbound` на месте.
      final none = CustomRuleJson(name: 'n', json: kOwnerTelegramViaOut);
      expect(ruleToRecord(none).containsKey('vars'), isFalse);
      expect((viaStorage(none) as CustomRuleJson).out, '');

      // `vars.out` у правила без `@outbound` в частях снимается молча.
      final stray = ruleFromRecord({
        'kind': 'inline',
        'name': 's',
        'vars': {'outbound': 'vpn-2'},
        'body': jsonDecode(kOwnerTelegramV6),
      }, unknownAsVerbatim: true).value as CustomRuleJson;
      expect(stray.out, '');
      expect(ruleToRecord(stray).containsKey('vars'), isFalse);

      // Массив из одного объекта с `@outbound` — объект с выбором на месте `@outbound`.
      final single = ruleFromRecord({
        'kind': 'inline',
        'name': 'one',
        'vars': {'outbound': 'vpn-2'},
        'body': [
          {'domain': ['a.example'], 'outbound': '@outbound'},
        ],
      }, unknownAsVerbatim: true).value;
      expect(single, isA<CustomRuleTree>());
      expect(single!.outbound, 'vpn-2');

      // reject и drop — не Направление: выбора нет, на место `@outbound` не
      // встают (контракт 1.1.216, BACKUP.md §2 п. 7).
      for (final action in ['reject', 'drop']) {
        final rec = ruleFromRecord({
          'kind': 'inline',
          'name': 'a',
          'vars': {'outbound': action},
          'body': jsonDecode(kOwnerTelegramViaOut),
        }, unknownAsVerbatim: true).value as CustomRuleJson;
        expect(rec.out, '', reason: action);
        expect(ruleToRecord(rec).containsKey('vars'), isFalse, reason: action);
        final parts = jsonRuleParts(kOwnerTelegramViaOut)!;
        substituteRulePartsOut(parts, action);
        expect(parts.last['outbound'], '@outbound', reason: action);
      }
    });

    test('@outbound: подпись частей — выбранное Направление; смена выбора — '
        'withOutbound; без @outbound withOutbound ничего не меняет', () {
      final rule = CustomRuleJson(name: 't', json: kOwnerTelegramViaOut);
      expect(rule.outbound, '');
      final chosen = rule.withOutbound('vpn-3');
      expect(chosen.out, 'vpn-3');
      expect(jsonRulePartsCaption(jsonRuleParts(chosen.json)!, out: chosen.out),
          'route-options ×6, route → vpn-3');
      final plain = CustomRuleJson(name: 'p', json: kOwnerTelegramV6);
      expect(identical(plain.withOutbound('vpn-3'), plain), isTrue);
      expect(CustomRuleJson(name: 'p', json: kOwnerTelegramV6, out: 'x').out,
          '');
    });

    test('запись с массивом читается и без verbatim; не-объекты, пустой '
        'массив и srs', () {
      RecordRead<CustomRule> read(Object body, {String kind = 'inline'}) =>
          ruleFromRecord({'kind': kind, 'name': 'r', 'body': body},
              unknownAsVerbatim: true);
      final two = read([
        {'action': 'sniff'},
        'junk',
        {'domain': ['a'], 'outbound': 'x'},
      ]).value;
      expect(two, isA<CustomRuleJson>());
      expect(jsonDecode((two as CustomRuleJson).json), [
        {'action': 'sniff'},
        {'domain': ['a'], 'outbound': 'x'},
      ]);
      expect(read(<Object>[]).dropped, isNotNull);
      expect(read(['junk']).dropped, isNotNull);
      expect(read([{'action': 'sniff'}, {'action': 'reject'}], kind: 'srs')
          .dropped, isNotNull);
      // Один объект в массиве — как объект: типизированное правило.
      expect(read([{'domain': ['a'], 'outbound': 'x'}]).value,
          isA<CustomRuleTree>());
    });
  });

  group('§439 круг кодека DNS-записей хранения', () {
    Map<String, dynamic> viaFile(Map<String, dynamic> rec) =>
        (jsonDecode(jsonEncode(rec)) as Map).cast<String, dynamic>();

    const servers = <DnsServerRef>[
      DnsServerInline(
        enabled: false,
        tag: 'my-doh',
        body: {'type': 'https', 'server': 'dns.example', 'detour': 'vpn-1'},
        description: 'Mine',
      ),
      DnsServerPreset(
          enabled: true, tag: 'ru-direct:yandex_udp', presetId: 'ru-direct'),
      DnsServerPreset(
          enabled: false,
          tag: 'ru-direct:yandex_doh',
          presetId: 'ru-direct',
          description: 'Yandex (off)'),
      DnsServerPreset(enabled: true, tag: 'orphan'),
      DnsServerTemplate(
        enabled: true,
        tag: 'google_doh',
        varValues: {'outbound': 'vpn-1', 'dns_ip': '8.8.4.4'},
        description: '',
      ),
    ];
    for (final s in servers) {
      test('сервер ${s.kind} "${s.tag}"', () {
        final rec = dnsServerToRecord(s);
        final back = dnsServerFromRecord(viaFile(rec)).value!;
        expect(back, s);
        expect(dnsServerToRecord(back), rec);
      });
    }

    const dnsRules = <DnsRuleRef>[
      DnsRuleInline(
        name: 'corp',
        enabled: false,
        rule: {
          'domain_suffix': ['.corp'],
          'server': 'my-doh',
        },
      ),
      DnsRulePreset(presetId: 'ru-direct'),
      DnsRuleSrs(
        name: 'geo',
        id: 'ds_geo',
        body: {'server': 'google_doh'},
      ),
      DnsRuleSrs(
        name: 'top-level',
        id: 'ds_top',
        srsUrl: 'https://x/geo.srs',
        server: 'my-doh',
        rule: {
          'query_type': ['A'],
        },
        enabled: false,
      ),
      DnsRuleTemplate(name: 'Default', enabled: true),
      DnsRuleTemplate(name: 'Off', enabled: false),
    ];
    for (final (i, r) in dnsRules.indexed) {
      test('правило #$i ${r.kind}', () {
        final rec = dnsRuleToRecord(r);
        final back = dnsRuleFromRecord(viaFile(rec)).value!;
        expect(back, r);
        expect(dnsRuleToRecord(back), rec);
      });
    }
  });

  // §439 — тег preset-сервера DNS в модели — тег конфига (`<preset_id>:<тег
  // внутри пресета>`, `namespacePresetTags`), `ref` записи — та же строка.
  // Раньше кодек клеил `presetId` к тегу конфига второй раз и при чтении
  // резал `ref` до тега внутри пресета: резолвер не узнавал сервер, заводил
  // новый (включённый, без description) и писал `ru-direct:ru-direct:dns_ru`.
  group('§439 preset-сервер DNS: ref = тег конфига', () {
    Map<String, dynamic> viaFile(Map<String, dynamic> rec) =>
        (jsonDecode(jsonEncode(rec)) as Map).cast<String, dynamic>();

    test('запись: ref без повтора пространства, выключатель и description', () {
      const s = DnsServerPreset(
        enabled: false,
        tag: 'ru-direct:dns_ru',
        presetId: 'ru-direct',
        description: 'Mine',
      );
      final rec = dnsServerToRecord(s);
      expect(rec, {
        'kind': 'preset',
        'ref': 'ru-direct:dns_ru',
        'enabled': false,
        'description': 'Mine',
      });
      final back = dnsServerFromRecord(viaFile(rec)).value! as DnsServerPreset;
      expect(back, s);
      expect(back.tag, 'ru-direct:dns_ru');
      expect(back.presetId, 'ru-direct');
      expect(back.enabled, isFalse);
      expect(back.description, 'Mine');
      expect(dnsServerToRecord(back), rec);
    });

    test('модель без presetId: пространство из тега, ref тот же', () {
      const s = DnsServerPreset(enabled: true, tag: 'ru-direct:dns_ru');
      expect(s.presetId, 'ru-direct');
      expect(
          s,
          const DnsServerPreset(
              enabled: true, tag: 'ru-direct:dns_ru', presetId: 'ru-direct'));
      expect(dnsServerToRecord(s)['ref'], 'ru-direct:dns_ru');
      expect(dnsServerFromRecord(dnsServerToRecord(s)).value, s);
    });

    test('тег внутри пресета при известном presetId (читатель файла 0.x) — '
        'тег конфига', () {
      const s =
          DnsServerPreset(enabled: true, tag: 'dns_ru', presetId: 'ru-direct');
      expect(s.tag, 'ru-direct:dns_ru');
      expect(s, const DnsServerPreset(enabled: true, tag: 'ru-direct:dns_ru'));
      expect(dnsServerToRecord(s)['ref'], 'ru-direct:dns_ru');
    });

    test('ранняя форма 2.23.3 с повтором пространства читается терпимо', () {
      final back = dnsServerFromRecord({
        'kind': 'preset',
        'ref': 'ru-direct:ru-direct:dns_ru',
        'enabled': false,
        'description': 'd',
      }).value! as DnsServerPreset;
      expect(back.tag, 'ru-direct:dns_ru');
      expect(back.presetId, 'ru-direct');
      expect(back.enabled, isFalse);
      expect(back.description, 'd');
      expect(dnsServerToRecord(back)['ref'], 'ru-direct:dns_ru');
      // Повтор в модели тоже не доезжает до записи.
      expect(
          dnsServerToRecord(const DnsServerPreset(
              enabled: true, tag: 'ru-direct:ru-direct:dns_ru'))['ref'],
          'ru-direct:dns_ru');
    });

    test('двоеточие в теге внутри пресета: пресет — до ПЕРВОГО `:`', () {
      const s = DnsServerPreset(enabled: true, tag: 'p:dns:v6', presetId: 'p');
      final rec = dnsServerToRecord(s);
      expect(rec['ref'], 'p:dns:v6');
      expect(presetIdOfDnsServerRef('p:dns:v6'), 'p');
      expect(presetIdOfDnsServerRef('yandex_udp'), '');
      final back = dnsServerFromRecord(rec).value! as DnsServerPreset;
      expect(back.presetId, 'p');
      expect(back.tag, 'p:dns:v6');
      expect(back, s);
    });

    test('ref без пространства — тег целиком, пресет не известен; прежняя '
        'форма `tag` читается так же', () {
      final bare = dnsServerFromRecord({'kind': 'preset', 'ref': 'orphan'})
          .value! as DnsServerPreset;
      expect(bare.tag, 'orphan');
      expect(bare.presetId, '');
      expect(dnsServerToRecord(bare)['ref'], 'orphan');
      final old = dnsServerFromRecord({'kind': 'preset', 'tag': 'ru-direct:dns_ru'})
          .value! as DnsServerPreset;
      expect(old,
          const DnsServerPreset(enabled: true, tag: 'ru-direct:dns_ru'));
      expect(dnsServerFromRecord({'kind': 'preset', 'ref': 'ru-direct:'}).dropped,
          contains('without tag'));
    });
  });

  group('§694 network_type / network_is_expensive', () {
    test('inline: ключи ядра в теле, круг байт в байт', () {
      final r = CustomRuleTree.flat(
        name: 'Big on cellular',
        domains: ['video.example'],
        networkTypes: ['cellular'],
        networkIsExpensive: true,
        outbound: kOutboundReject,
      );
      final rec = ruleToRecord(r);
      expect(rec['body'], {
        'domain': ['video.example'],
        'network_type': ['cellular'],
        'network_is_expensive': true,
        'action': 'reject',
      });
      final back = ruleFromRecord(rec, unknownAsVerbatim: true).value!;
      expect(back, isA<CustomRuleTree>(),
          reason: 'ключи знакомы — не дословный JSON');
      expect(back.networkTypes, ['cellular']);
      expect(back.networkIsExpensive, true);
      expect(ruleToRecord(back), rec);
    });

    test('без условия ключей нет, старое wifi-правило не меняется', () {
      final rec = {
        'kind': 'inline',
        'id': 'w1',
        'name': 'Home',
        'enabled': true,
        'body': {
          'wifi_ssid': ['home'],
          'outbound': 'direct-out',
        },
      };
      final back = ruleFromRecord(rec, unknownAsVerbatim: true).value!;
      expect(back.networkTypes, isEmpty);
      expect(back.networkIsExpensive, false);
      expect(ruleToRecord(back)['body'], rec['body']);
    });

    test('srs: network_type строкой читается списком', () {
      final rec = {
        'kind': 'srs',
        'id': 's1',
        'name': 'geo',
        'enabled': true,
        'ref': 'https://e/geo.srs',
        'body': {'network_type': 'wifi', 'outbound': 'direct-out'},
      };
      final back = ruleFromRecord(rec).value! as CustomRuleTree;
      expect(back.networkTypes, ['wifi']);
      expect(ruleToRecord(back)['body']['network_type'], ['wifi']);
    });
  });
}
