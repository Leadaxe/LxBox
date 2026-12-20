import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/builder/post_steps.dart';
import 'package:lxbox/services/builder/rule_origins.dart' show ruleOwner;

/// 817 — правила и узлы, которые ядро со строгим разбором не загрузило бы.
void main() {
  const c114 = '1.14.10-lx.57';
  const c115 = kTailscaleDiscoMinCore;

  List<String> heal(Map<String, dynamic> rule,
          {String core = c115, String section = 'route'}) =>
      healCoreStrictRules({
        section: {
          'rules': [rule],
        },
      }, coreVersion: core);

  for (final core in [c114, c115, '']) {
    test('лишний ключ у reject снят, условия и свои ключи целы (ядро "$core")',
        () {
      final r = <String, dynamic>{
        'domain_suffix': ['a.test'],
        'dns_search_domain': ['lan'],
        'action': 'reject',
        'method': 'drop',
        'outbound': 'vpn-1',
        'my_note': 1,
      };
      final w = heal(r, core: core);
      expect(r, {
        'domain_suffix': ['a.test'],
        'dns_search_domain': ['lan'],
        'action': 'reject',
        'method': 'drop',
      });
      expect(w.single, contains('outbound, my_note'));
    });
  }

  test('логическое правило: условие рядом с rules снято, вложенные целы', () {
    final r = <String, dynamic>{
      'type': 'logical',
      'mode': 'or',
      'rules': <Map<String, dynamic>>[
        {
          'domain': ['a.test'],
        },
      ],
      'domain': ['b.test'],
      'action': 'reject',
    };
    expect(heal(r), hasLength(1));
    expect(r.keys, ['type', 'mode', 'rules', 'action']);
    expect((r['rules'] as List).single, {
      'domain': ['a.test'],
    });
  });

  test('race — ключ DNS-правил, простых и логических; в маршруте лишний', () {
    Map<String, dynamic> simple() => {
          'match_response': 'a',
          'race': true,
          'action': 'reject',
        };
    Map<String, dynamic> logical() => {
          'type': 'logical',
          'mode': 'or',
          'rules': <Map<String, dynamic>>[
            {'match_response': 'a'},
          ],
          'race': true,
          'action': 'reject',
        };
    for (final make in [simple, logical]) {
      final r = make();
      expect(heal(r, section: 'dns'), isEmpty);
      expect(r, make());
      expect(heal(make()), hasLength(1));
    }
  });

  test('ушло последнее условие — правила нет; условий не было — осталось', () {
    final config = <String, dynamic>{
      'route': {
        'rules': <Map<String, dynamic>>[
          {...{'query_type': ['A']}, 'action': 'reject'},
          {
            'rules': [
              {
                'domain': ['a.test'],
              },
            ],
            'domain': <String>[],
            'action': 'reject',
          },
          {'note': 1, 'outbound': 'd', 'action': 'reject'},
          {'port': 53, 'action': 'sniff'},
        ],
      },
      'dns': {
        'rules': List<Map<String, dynamic>>.unmodifiable([
          <String, dynamic>{
            'client': ['chrome'],
            'action': 'reject',
          },
        ]),
      },
    };
    final w = healCoreStrictRules(config, coreVersion: c115);
    expect(config['route']['rules'], [
      {'action': 'reject'},
      {'port': 53, 'action': 'sniff'},
    ]);
    expect(config['dns']['rules'], isEmpty);
    expect(w, hasLength(4));
    expect(w.where((e) => e.contains('left out')), hasLength(3));
  });

  test('route-options и DNS: лишнее снято по своей таблице', () {
    final route = <String, dynamic>{
      'ip_version': 6,
      'action': 'route-options',
      'udp_connect': true,
      'outbound': 'x',
    };
    expect(heal(route), hasLength(1));
    expect(route.keys, ['ip_version', 'action', 'udp_connect']);

    final dns = <String, dynamic>{
      'query_type': ['HTTPS'],
      'action': 'reject',
      'server': 's',
      'rewrite_ttl': 5,
    };
    expect(heal(dns, section: 'dns'), hasLength(1));
    expect(dns.keys, ['query_type', 'action']);

    final dnsOptions = <String, dynamic>{
      'action': 'route-options',
      'rewrite_ttl': 5,
      'server': 's',
    };
    expect(heal(dnsOptions, section: 'dns'), hasLength(1));
    expect(dnsOptions.keys, ['action', 'rewrite_ttl']);
  });

  test('предупреждение называет правило по имени', () {
    final r = <String, dynamic>{'action': 'reject', 'note': 1};
    ruleOwner[r] = 'id1';
    final w = healCoreStrictRules({
      'route': {
        'rules': [r],
      },
    }, coreVersion: c114, ruleNames: {'id1': 'My block'});
    expect(
        w.single,
        'Rule "My block" (route, reject): note removed — the core does not '
        'accept it with this action.');
  });

  test('прочие действия не трогаются: ошибка ядра видна как раньше', () {
    final r = <String, dynamic>{'outbound': 'x', 'my_note': 1};
    expect(heal(r), isEmpty);
    expect(r, {'outbound': 'x', 'my_note': 1});
  });

  test('имя протокола Tailscale — по линии ядра, и внутри логического', () {
    Map<String, dynamic> rule() => {
          'type': 'logical',
          'mode': 'or',
          'rules': <Map<String, dynamic>>[
            {'protocol': 'tailscale'},
            {
              'protocol': ['stun', 'tailscale'],
            },
          ],
          'action': 'sniff',
          'sniffer': ['tailscale', 'tls'],
        };
    final r115 = rule(), r114 = rule();
    expect(heal(r115), isEmpty);
    expect(r115['sniffer'], ['tailscale-disco', 'tls']);
    expect(r115['rules'], [
      {'protocol': 'tailscale-disco'},
      {
        'protocol': ['stun', 'tailscale-disco'],
      },
    ]);
    heal(r114, core: c114);
    expect(r114, rule());
    heal(r115, core: '');
    expect(r115['sniffer'], ['tailscale-disco', 'tls'],
        reason: 'версия неизвестна — без правок');
    heal(r115, core: c114);
    expect(r115, rule());
  });

  test('оба fragment: в route-options — один на любом ядре, с outbound — с rc.6',
      () {
    for (final (core, action, healed) in [
      (c115, 'route-options', true),
      (c114, 'route-options', true),
      (c115, 'route', true),
      (c114, 'route', false),
      ('', 'route', false),
    ]) {
      final r = <String, dynamic>{
        'action': action,
        'tls_fragment': true,
        'tls_record_fragment': true,
      };
      expect(heal(r, core: core), hasLength(healed ? 1 : 0),
          reason: '$core $action');
      expect(r.containsKey('tls_fragment'), !healed);
      expect(r['tls_record_fragment'], isTrue);
    }
  });

  test('узлы и DNS-серверы: пара методов — один record, одиночный цел', () {
    Map<String, dynamic> config() => {
          'outbounds': [
            {
              'tag': 'both',
              'tls': {'fragment': true, 'record_fragment': true},
            },
            {
              'tag': 'one',
              'tls': {'fragment': true, 'record_fragment': false},
            },
          ],
          'dns': {
            'servers': [
              {
                'tag': 'doh',
                'tls': {'fragment': true, 'record_fragment': true},
              },
            ],
          },
        };
    final a = config();
    expect(healTlsFragmentPair(a, coreVersion: c115), ['both', 'doh']);
    expect((a['outbounds'] as List).first, {
      'tag': 'both',
      'tls': {'record_fragment': true},
    });
    expect((a['outbounds'] as List).last, (config()['outbounds'] as List).last);
    for (final (value, healed) in [('segment', true), ('record', true), ('', false)]) {
      final tls = <String, dynamic>{'fragment': value, 'record_fragment': true};
      final c = {
        'outbounds': [
          {'tag': 'raw', 'tls': tls},
        ],
      };
      expect(healTlsFragmentPair(c, coreVersion: c115), healed ? ['raw'] : []);
      expect(tls.containsKey('fragment'), !healed, reason: value);
    }
    for (final core in [c114, '']) {
      final b = config();
      expect(healTlsFragmentPair(b, coreVersion: core), isEmpty);
      expect(b, config());
    }
  });
}
