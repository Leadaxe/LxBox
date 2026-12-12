import 'package:flutter_test/flutter_test.dart';

import 'package:lxbox/services/builder/post_steps.dart';

/// §680 — healDanglingDnsServerResolvers: `domain_resolver` DNS-сервера на
/// тег, которого нет в `dns.servers`, снимается с предупреждением сборки.
void main() {
  Map<String, dynamic> cfg(List<Map<String, dynamic>> servers) => {
        'dns': {'servers': servers},
        'route': {'default_domain_resolver': 'cloudflare_udp'},
      };

  test('ссылка на сервер из списка — не трогаем', () {
    final c = cfg([
      {'tag': 'google_udp', 'type': 'udp', 'server': '8.8.8.8'},
      {
        'tag': 'safe_dns_dot',
        'type': 'tls',
        'server': 'dns.example',
        'domain_resolver': 'google_udp',
      },
    ]);
    expect(healDanglingDnsServerResolvers(c), isEmpty);
    expect((c['dns']['servers'] as List)[1]['domain_resolver'], 'google_udp');
  });

  test('строка на тег вне списка — ключ снят, предупреждение', () {
    final c = cfg([
      {
        'tag': 'safe_dns_dot',
        'type': 'tls',
        'server': 'dns.example',
        'domain_resolver': 'google_udp',
      },
    ]);
    expect(healDanglingDnsServerResolvers(c), [
      "DNS server 'safe_dns_dot': domain_resolver 'google_udp' dropped "
          '(not in list)',
    ]);
    final s = (c['dns']['servers'] as List).single as Map;
    expect(s.containsKey('domain_resolver'), isFalse);
    expect(s['server'], 'dns.example');
  });

  test('объектная форма {server} на тег вне списка — ключ снят', () {
    final c = cfg([
      {
        'tag': 'my-doh',
        'type': 'https',
        'server': 'dns.example',
        'domain_resolver': {'server': 'gone', 'strategy': 'ipv4_only'},
      },
    ]);
    expect(healDanglingDnsServerResolvers(c), hasLength(1));
    expect(
        ((c['dns']['servers'] as List).single as Map)
            .containsKey('domain_resolver'),
        isFalse);
  });

  test('нет dns.servers — no-op', () {
    expect(healDanglingDnsServerResolvers(<String, dynamic>{}), isEmpty);
  });

  // §695 итерация 4 — `domain_resolver` узла на сервер вне конфига.
  group('healDanglingNodeDomainResolvers', () {
    Map<String, dynamic> nodeCfg(Object? resolver, {Object? fallback}) => {
          'dns': {
            'servers': [
              {'tag': 'google_doh', 'type': 'https', 'server': '8.8.8.8'},
              {'tag': 'local_dns_resolver', 'type': 'local'},
            ],
          },
          'route': {'default_domain_resolver': ?fallback},
          'outbounds': [
            {'tag': 'ok', 'type': 'direct', 'domain_resolver': 'google_doh'},
            {'tag': 'n1', 'type': 'vless', 'domain_resolver': resolver},
          ],
          'endpoints': [
            {'tag': 'wg', 'type': 'wireguard', 'domain_resolver': 'dns_shield'},
          ],
        };

    test('строка и объект → резолвер по умолчанию, форма сохраняется', () {
      final c = nodeCfg({'server': 'dns_shield', 'strategy': 'ipv4_only'},
          fallback: {'server': 'local_dns_resolver'});
      final w = healDanglingNodeDomainResolvers(c);
      final outs = c['outbounds'] as List;
      expect(outs[0]['domain_resolver'], 'google_doh');
      expect(outs[1]['domain_resolver'],
          {'server': 'local_dns_resolver', 'strategy': 'ipv4_only'});
      expect((c['endpoints'] as List)[0]['domain_resolver'],
          'local_dns_resolver');
      expect(w, hasLength(2));
    });

    test('резолвера по умолчанию нет — ключ снимается', () {
      final c = nodeCfg('off_server');
      healDanglingNodeDomainResolvers(c);
      expect((c['outbounds'] as List)[1].containsKey('domain_resolver'),
          isFalse);
    });
  });
}
