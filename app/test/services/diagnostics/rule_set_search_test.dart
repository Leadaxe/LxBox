// Задача 822 — в каком наборе лежит адрес: сверка ответа ядра, домен отдельно
// от его адресов, честные «не проверен».
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/diagnostics/net_target.dart';
import 'package:lxbox/services/diagnostics/rule_set_match.dart';
import 'package:lxbox/services/diagnostics/rule_set_search.dart';
import 'package:lxbox/vpn/box_vpn_client.dart' show RuleSetInspectResult;

void main() {
  RuleSetVerdict of(Object rule, String target, {Map<String, Object?>? tree}) =>
      matchRuleSetJsonAll(
          jsonEncode({
            'tree': {
              'rules': [rule],
              ...?tree,
            },
          }),
          [NetTarget.parse(target)!]).single;

  test('цель: домен, адрес сайта, IP', () {
    String? v(String s) => NetTarget.parse(s)?.value;
    expect(v('https://User@YouTube.com:8443/watch?v=1'), 'youtube.com');
    expect(v('пример.рф'), 'xn--e1afmkfd.xn--p1ai');
    expect(v('[2001:db8::1]:443'), '2001:db8::1');
    expect(v('1.2.3.4:53'), '1.2.3.4');
    expect([v(''), v('a b'), v('1.2.3'), v('a..b'), v('ab')], everyElement(isNull));
    expect(v('localhost:80'), 'localhost');
  });

  test('виды условий об адресе', () {
    const yes = RuleSetVerdict.yes, no = RuleSetVerdict.no;
    for (final (rule, target, want) in <(Object, String, RuleSetVerdict)>[
      ({'domain': 'a.com'}, 'a.com', yes),
      ({'domain': ['a.com']}, 'www.a.com', no),
      ({'domain_suffix': ['a.com']}, 'www.a.com', yes),
      ({'domain_suffix': ['a.com']}, 'aa.com', no),
      ({'domain_suffix': ['.a.com']}, 'a.com', no),
      ({'domain_keyword': 'tube'}, 'youtube.com', yes),
      ({'domain_regex': [r'^ads?\d*\.']}, 'ad7.x.com', yes),
      ({'domain_regex': ['(?i)ADS']}, 'ads.x.com', yes),
      ({'domain_regex': ['(']}, 'x.com', no),
      ({'adguard_domain': ['||a.com^']}, 'x.a.com', yes),
      ({'adguard_domain': ['||a.com^']}, 'xa.com', no),
      ({'adguard_domain': ['|a.com^']}, 'x.a.com', no),
      ({'ip_cidr': ['10.0.0.0/9']}, '10.127.0.1', yes),
      ({'ip_cidr': ['10.0.0.0/9']}, '10.128.0.1', no),
      ({'ip_cidr': '1.2.3.4'}, '1.2.3.4', yes),
      ({'ip_cidr': ['2001:db8::/33']}, '2001:db8:7fff::1', yes),
      ({'ip_cidr': ['10.0.0.0/8']}, 'a.com', no),
      ({'domain': 'a.com', 'invert': true}, 'a.com', no),
    ]) {
      expect(of(rule, target), want, reason: '$rule $target');
    }
  });

  test('порт, программа, сеть Wi-Fi — «при условии», а не «нет»', () {
    const c = RuleSetVerdict.conditional, no = RuleSetVerdict.no;
    expect(of({'domain': 'a.com', 'port': 443}, 'a.com'), c);
    expect(of({'domain': 'a.com', 'port': 443}, 'b.com'), no);
    expect(of({'domain': 'a.com', 'wifi_ssid': ['H']}, 'a.com'), c);
    expect(
        of({
          'type': 'logical',
          'mode': 'and',
          'rules': [
            {'domain_suffix': 'a.com'},
            {'network_type': ['wifi']},
          ],
        }, 'a.com'),
        c);
  });

  test('правило без адреса не отвечает, есть ли в наборе сайт', () {
    const yes = RuleSetVerdict.yes, no = RuleSetVerdict.no;
    const c = RuleSetVerdict.conditional;
    const apps = {'package_name': ['org.x']};
    Map<String, Object> logical(String mode, List<Object> rules, {bool invert = false}) =>
        {'type': 'logical', 'mode': mode, 'rules': rules, if (invert) 'invert': true};
    for (final target in ['a.com', '1.2.3.4']) {
      for (final rule in <Object>[
        apps,
        {...apps, 'invert': true},
        logical('and', [apps, {'port': 443}]),
        logical('or', [apps, {'network': 'udp'}], invert: true),
      ]) {
        expect(of(rule, target), no, reason: '$rule $target');
      }
    }
    expect(of({'domain': 'a.com', ...apps}, 'a.com'), c);
    expect(of(logical('and', [{'domain': 'a.com'}, apps]), 'a.com'), c);
    final or = [{'domain': 'a.com'}, apps];
    expect([of(logical('or', or), 'a.com'), of(logical('or', or), 'b.com')], [yes, no]);
    // «Не (сайт или программа)»: свой сайт — нет, чужой — смотря чья программа.
    expect([
      of(logical('or', or, invert: true), 'a.com'),
      of(logical('or', or, invert: true), 'b.com'),
    ], [no, c]);
  });

  test('набор одних программ: проверен, но ни сайта, ни адреса в нём нет', () async {
    for (final target in ['no-such-name.com', '8.8.8.8']) {
      final r = await searchRuleSets(NetTarget.parse(target)!, [
        RuleSetSource('apps', inline: '{"rules":[{"package_name":["org.x"]}]}'),
      ], resolve: (_) => throw StateError('no'));
      expect([r.matches, r.checked], [isEmpty, 1]);
    }
  });

  test('список пришёл не целиком: нашёлся — «да», нет — «не проверен»', () {
    final rule = {'domain': ['a.com'], 'domain_total': 900000};
    expect(of(rule, 'a.com'), RuleSetVerdict.yes);
    expect(of(rule, 'b.com'), RuleSetVerdict.tooLarge);
    expect(of({'domain': 'z.com'}, 'b.com', tree: {'rules_total': 5}),
        RuleSetVerdict.tooLarge);
  });

  Future<RuleSetInspectResult> read(String path) async => switch (path) {
        'ips' => RuleSetInspectResult.ok(jsonEncode({
            'tree': {
              'rules': [
                {'ip_cidr': ['142.250.0.0/15']},
              ],
            },
          })),
        'names' => RuleSetInspectResult.ok(jsonEncode({
            'tree': {
              'rules': [
                {'domain_suffix': ['youtube.com']},
              ],
            },
          })),
        _ => const RuleSetInspectResult.failed('broken'),
      };
  final sources = [
    RuleSetSource('geosite', path: 'names'),
    RuleSetSource('geoip', path: 'ips'),
    RuleSetSource('own', inline: '{"rules":[{"domain":["x.com"]}]}'),
    RuleSetSource('bad', path: 'bad'),
    RuleSetSource('later'),
  ];

  test('домен и отдельно его адреса; нескачанные названы', () async {
    final r = await searchRuleSets(NetTarget.parse('www.youtube.com')!, sources,
        read: read, resolve: (_) async => [InternetAddress('142.251.1.1')]);
    expect([for (final m in r.matches) (m.set.name, m.ip)],
        [('geosite', null), ('geoip', '142.251.1.1')]);
    expect([r.checked, r.dnsError], [3, '']);
    expect([for (final s in r.skipped) '${s.set.name} ${s.reason.wire}'],
        ['bad unreadable', 'later not_downloaded']);
  });

  test('DNS не ответил — сверен только домен, и это сказано', () async {
    final r = await searchRuleSets(NetTarget.parse('youtube.com')!, sources,
        read: read,
        resolve: (_) async => throw const SocketException('no DNS'));
    expect([for (final m in r.matches) m.set.name], ['geosite']);
    expect(r.dnsError, 'no DNS');
  });

  test('большой набор досказывает ядро; без него — «не проверен»', () async {
    RuleSetSource big() => RuleSetSource('big',
        inline: '{"rules":[{"domain":["a.com"],"domain_total":900000}]}')
      ..liveTag = 'Big';
    Future<RuleSetSearchResult> run(Set<String>? tags) => searchRuleSets(
        NetTarget.parse('youtube.com')!, [big()],
        resolve: (_) async => const [], askCore: (_) async => tags);
    expect((await run({'Big'})).matches.single.set.name, 'big');
    final no = await run({'other'});
    expect([no.matches, no.checked, no.skipped], [isEmpty, 1, isEmpty]);
    expect((await run(null)).skipped.single.reason, RuleSetSkipReason.tooLarge);
  });

  test('DNS не спрашивается, когда ответ есть без адресов', () async {
    final r = await searchRuleSets(NetTarget.parse('a.com')!, [
      RuleSetSource('names', inline: '{"rules":[{"domain":["b.com"]}]}'),
      RuleSetSource('both',
          inline: '{"rules":[{"domain":["a.com"]},{"ip_cidr":["10.0.0.0/8"]}]}'),
    ], resolve: (_) => throw StateError('no'));
    expect([[for (final m in r.matches) m.set.name], r.checked, r.dnsError],
        [['both'], 2, '']);
  });

  test('для IP DNS не спрашивается', () async {
    final r = await searchRuleSets(NetTarget.parse('142.250.0.1')!, sources,
        read: read, resolve: (_) => throw StateError('no'));
    expect([for (final m in r.matches) (m.set.name, m.ip)],
        [('geoip', '142.250.0.1')]);
  });
}
