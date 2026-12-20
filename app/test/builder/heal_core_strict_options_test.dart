import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/builder/post_steps.dart';

/// 817 — правила и узлы, которые ядро со строгим разбором не загрузило бы.
void main() {
  const c114 = '1.14.10-lx.57';
  const c115 = kSingleFragmentMinCore;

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

  test('прочие действия не трогаются: ошибка ядра видна как раньше', () {
    final r = <String, dynamic>{'outbound': 'x', 'my_note': 1};
    expect(heal(r), isEmpty);
    expect(r, {'outbound': 'x', 'my_note': 1});
  });

  test('оба fragment в правиле: на 1.15 остаётся record, на 1.14 — оба', () {
    Map<String, dynamic> rule() => {
          'action': 'route-options',
          'tls_fragment': true,
          'tls_record_fragment': true,
        };
    final r115 = rule(), r114 = rule();
    expect(heal(r115), hasLength(1));
    expect(r115, {'action': 'route-options', 'tls_record_fragment': true});
    expect(heal(r114, core: c114), isEmpty);
    expect(r114, rule());
  });

  test('tailscale → tailscale-disco только на 1.15, и внутри логического', () {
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
    final a = config(), b = config();
    expect(healTlsFragmentPair(a, coreVersion: c115), ['both', 'doh']);
    expect((a['outbounds'] as List).first, {
      'tag': 'both',
      'tls': {'record_fragment': true},
    });
    expect((a['outbounds'] as List).last, (b['outbounds'] as List).last);
    expect(healTlsFragmentPair(b, coreVersion: c114), isEmpty);
    expect(b, config());
  });
}
