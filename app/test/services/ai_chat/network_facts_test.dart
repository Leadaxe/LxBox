// 802 — сведения о сети: есть ли IPv4 и IPv6 под туннелем; внешние адреса
// человека не уходят.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/ai_chat/network_facts.dart';

void main() {
  Map<String, Object?> net(String type, List<String> addresses,
          Map<String, String> routes,
          {bool isDefault = false, bool metered = false}) =>
      {
        'name': 'if-$type',
        'type': type,
        'default': isDefault,
        'internet': true,
        'validated': true,
        'metered': metered,
        'mtu': 1500,
        'addresses': addresses,
        'default_routes': routes,
        'dns': ['192.168.1.1'],
      };

  final tun = net('vpn', ['172.19.0.1/30'], {'ipv4': '', 'ipv6': ''},
      isDefault: true);

  test('Wi-Fi без IPv6 под туннелем: туннель за сеть не считается', () {
    final f = aiNetworkFacts([
      tun,
      net('wifi', ['192.168.1.5/24', 'fe80::1a2b:3cff:fe4d:5e6f/64'],
          {'ipv4': '192.168.1.1'}),
    ]);
    expect([f['ipv4'], f['ipv6'], f['metered']], [true, false, false]);
    final all = f['interfaces'] as List;
    expect((all.first as Map)['default_routes'],
        {'ipv4': 'on-link', 'ipv6': 'on-link'});
    expect((all.last as Map)['addresses'], ['192.168.1.5/24', 'fe80::…/64']);
    expect((all.last as Map)['dns'], ['192.168.1.1']);
  });

  test('внешние адреса — только начало', () {
    final f = aiNetworkFacts([
      net('cellular', ['203.0.113.77/32', '2001:db8:1:2:3:4:5:6/64'],
          {'ipv4': '', 'ipv6': 'fe80::1'},
          metered: true),
    ]);
    expect([f['ipv4'], f['ipv6'], f['metered']], [true, true, true]);
    final text = jsonEncode(f);
    expect(text, isNot(contains('113.77')));
    expect(text, isNot(contains('3:4:5:6')));
    expect(text, contains('2001:db8:…/64 (public)'));
    expect(text, contains('203.0.…/32 (public)'));
  });

  test('DNS на своём роутере скрыт, чужой — целиком', () {
    final n = net('wifi', ['2001:db8:1:2:3:4:5:6/64'], {'ipv6': 'fe80::1'});
    n['dns'] = ['2001:db8:1::53', '2001:4860:4860::8888', '8.8.8.8'];
    final i = (aiNetworkFacts([n])['interfaces'] as List).single as Map;
    expect(i['dns'],
        ['2001:db8:… (public)', '2001:4860:4860::8888', '8.8.8.8']);
  });

  test('маршрут IPv6 есть, а адрес только внутренний — IPv6 нет', () {
    final f = aiNetworkFacts([
      net('wifi', ['fd00::5/64'], {'ipv6': 'fe80::1'}),
    ]);
    expect([f['ipv4'], f['ipv6']], [false, false]);
  });

  test('сети нет', () => expect(aiNetworkFacts([]), {'interfaces': []}));
}
