// Задача 822 — WHOIS: поддельные IANA, RDAP и порт 43.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/diagnostics/net_target.dart';
import 'package:lxbox/services/diagnostics/whois.dart';

class _Net extends WhoisNet {
  _Net(this.http, [this.port43 = const {}]);
  final Map<String, Object> http;
  final Map<String, String> port43;
  final asked = <String>[];

  @override
  Future<HttpText> get(Uri url) async {
    asked.add('$url');
    final a = http['$url'];
    return (
      status: a == null ? 404 : 200,
      host: url.host,
      body: a == null ? '' : jsonEncode(a),
    );
  }

  @override
  Future<String> whois(String server, String query) async {
    asked.add('$server $query');
    return port43['$server $query'] ?? 'No entries found';
  }
}

void main() {
  setUp(resetWhoisCache);
  tearDown(resetWhoisCache);

  const dns = 'https://data.iana.org/rdap/dns.json';
  const bootstrap = {
    'services': [
      [
        ['com'],
        ['http://r.example/', 'https://rdap.example/com/v1/'],
      ],
    ],
  };

  test('домен по RDAP: поддомен отброшен, поля разобраны', () async {
    final net = _Net({
      dns: bootstrap,
      'https://rdap.example/com/v1/domain/example.com': {
        'events': [
          {'eventAction': 'registration', 'eventDate': '1995-08-14T04:00:00Z'},
          {'eventAction': 'expiration', 'eventDate': '2027-08-13T04:00:00Z'},
        ],
        'entities': [
          {
            'roles': ['registrar'],
            'vcardArray': ['vcard', [['version', {}, 'text', '4.0'], ['fn', {}, 'text', 'IANA Reg']]],
          },
        ],
        'nameservers': [{'ldhName': 'A.NS.COM'}],
        'status': ['active'],
      },
    });
    final r = await lookupWhois(NetTarget.parse('www.example.com')!, net: net);
    expect([r.target, r.source, r.server, r.registered],
        ['example.com', 'rdap', 'rdap.example', true]);
    expect([r.registrar, r.owner, r.created, r.updated, r.expires],
        ['IANA Reg', null, '1995-08-14', null, '2027-08-13']);
    expect([r.nameServers, r.status, r.error], [['a.ns.com'], ['active'], '']);
  });

  test('свободный домен', () async {
    final r = await lookupWhois(NetTarget.parse('free.com')!,
        net: _Net({dns: bootstrap}));
    expect([r.registered, r.target, r.ok], [false, 'free.com', true]);
  });

  test('у зоны нет RDAP — порт 43', () async {
    final net = _Net({dns: bootstrap}, {
      'whois.iana.org ru': 'refer:        whois.tcinet.ru\n',
      'whois.tcinet.ru ya.ru': '% TCI\n'
          'domain:        YA.RU\n'
          'nserver:       ns1.yandex.ru.\n'
          'state:         REGISTERED, DELEGATED\n'
          'org:           YANDEX, LLC.\n'
          'registrar:     RU-CENTER-RU\n'
          'created:       1999-07-12T14:34:34Z\n'
          'paid-till:     2027-07-31T21:00:00Z\n',
    });
    final r = await lookupWhois(NetTarget.parse('ya.ru')!, net: net);
    expect([r.source, r.server, r.owner, r.registrar, r.created, r.expires],
        ['whois', 'whois.tcinet.ru', 'YANDEX, LLC.', 'RU-CENTER-RU', '1999-07-12', '2027-07-31']);
    expect(r.nameServers, ['ns1.yandex.ru']);
  });

  test('IP: самая узкая сеть реестра', () async {
    final net = _Net({
      'https://data.iana.org/rdap/ipv4.json': {
        'services': [
          [['8.0.0.0/8'], ['https://wide/']],
          [['8.8.0.0/16'], ['https://narrow/']],
        ],
      },
      'https://narrow/ip/8.8.8.8': {
        'name': 'GOGL', 'country': 'US',
        'startAddress': '8.8.8.0', 'endAddress': '8.8.8.255',
        'entities': [
          {
            'roles': ['registrant'],
            'vcardArray': ['vcard', [['fn', {}, 'text', 'Google LLC']]],
          },
        ],
      },
    });
    final r = await lookupWhois(NetTarget.parse('8.8.8.8')!, net: net);
    expect([r.kind, r.owner, r.network, r.range, r.country, r.server],
        ['ip', 'Google LLC', 'GOGL', '8.8.8.0 - 8.8.8.255', 'US', 'narrow']);
  });
}
