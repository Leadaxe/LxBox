import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/parser/parse_all.dart';
import 'package:lxbox/services/parser/body_decoder.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/template_vars.dart';
import 'package:lxbox/services/warp/device_ipv6.dart';
import 'package:lxbox/services/warp/masque_http.dart';
import 'package:lxbox/services/warp/nat64_detour_hint.dart';
import 'package:lxbox/services/warp/scan/scan_pool.dart';
import 'package:lxbox/services/warp/warp_server.dart';

import '../parser/engine_test_setup.dart';

const _pub = 'bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=';
const _key = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=';

String _wg(String endpoint, {String v6 = ',fd01::2/128'}) =>
    'wireguard://${Uri.encodeQueryComponent(_key)}@$endpoint'
    '?publickey=${Uri.encodeQueryComponent(_pub)}&address=172.16.0.2/32$v6'
    '&allowedips=0.0.0.0/0,::/0&mtu=1280#W';

const _masque = 'masque://ZGVy@162.159.198.2:443?publickey=cHVi'
    '&address=172.16.0.2/32&profile=cloudflare&vhttp=auto&sni=a.example#M%201';

ScanPool _pool([String region = '']) => ScanPool.fromFullJson(
    jsonDecode(File('assets/warp_endpoints.json').readAsStringSync())
        as Map<String, dynamic>,
    region: region)!;

void main() {
  setUpAll(loadEngineSections);
  tearDownAll(unloadEngineSections);

  final ams = _pool().nat64.gateways.first;
  final amsWg = ams.address('162.159.192.1')!;

  test('gateway address: prefix + IPv4, and back', () {
    expect(ams.shown('162.159.192.1'), '2a00:1098:2b::1:162.159.192.1');
    expect(amsWg, '2a00:1098:2b::1:a29f:c001');
    expect(ams.ipv4In(amsWg), '162.159.192.1');
    expect(ams.flag, '🇳🇱');
    for (final g in _pool().nat64.gateways) {
      expect(_pool().nat64.of(g.address('162.159.198.2')!), isNotNull);
    }
    expect(_pool().nat64.of('162.159.192.1'), isNull);
    expect(_pool().nat64.of('2606:4700:d0::1'), isNull);
  });

  group('MASQUE: версия HTTP', () {
    NodeSpec node(String raw) => parseAll(decode(raw), own: true).single;

    test('ссылка: меняется только ключ, без ключа — HTTP/3', () {
      final bare = _masque.replaceFirst('&vhttp=auto', '');
      expect(masqueHttpOf(node(_masque)), MasqueHttp.auto);
      expect(masqueHttpOf(node(bare)), MasqueHttp.h3);
      for (final h in MasqueHttp.values) {
        final to = withMasqueHttp(_masque, node(_masque), h);
        expect(to, _masque.replaceFirst('vhttp=auto', 'vhttp=${h.name}'));
        expect(masqueHttpOf(node(to)), h);
        expect(masqueHttpOf(node(withMasqueHttp(bare, node(bare), h))), h);
      }
    });

    test('JSON старой и новой формы', () {
      final old = jsonEncode(node(_masque).emit(TemplateVars.empty).map);
      final modern =
          File('contract/corpus/body/singbox/masque_client_single.body')
              .readAsLinesSync()
              .where((l) => !l.startsWith('#'))
              .join('\n');
      for (final h in MasqueHttp.values) {
        final a = withMasqueHttp(old, node(old), h);
        expect((jsonDecode(a) as Map)['vhttp'], h.name);
        expect(masqueHttpOf(node(a)), h);
        final b = jsonDecode(withMasqueHttp(modern, node(modern), h)) as Map;
        expect((b['version'], b['disable_version_fallback'], b['vhttp']),
            switch (h) {
              MasqueHttp.auto => (null, null, null),
              MasqueHttp.h3 => (3, true, null),
              MasqueHttp.h2 => (2, null, null),
            });
        expect(masqueHttpOf(node(jsonEncode(b))), h);
      }
    });

    test('чем заменить адрес, который версию не принимает, и порт не из '
        'списка HTTP/2', () {
      WarpServerLists l(MasqueHttp h) =>
          WarpServerLists(_pool(), masque: true, http: h);
      const good = (host: '162.159.198.2', port: 12345);
      for (final (host, bad) in [
        ('162.159.198.2', null),
        ('162.159.199.1', MasqueHttp.h2),
        ('162.159.198.77', MasqueHttp.h3),
        ('own.example', null),
        ('162.159.192.1', null),
        ('2606:4700:103::2', null),
      ]) {
        for (final h in MasqueHttp.values) {
          expect(l(h).serverFix((host: host, port: 12345)),
              h == bad ? good : null,
              reason: '$host $h');
        }
      }
      expect(l(MasqueHttp.h2).serverFix((host: '2606:4700:103::1', port: 443)),
          (host: '2606:4700:103::2', port: 443));
      final pool = ScanPool.fromFullJson({
        'masque': {
          'hosts_preset': ['192.0.2.1'],
          'h3': {'ports': [443, 500]},
          'h2': {'ports': [443]},
        },
      });
      for (final (h, fix) in [
        (MasqueHttp.h2, (host: '192.0.2.1', port: 443)),
        (MasqueHttp.h3, null),
      ]) {
        final ports = WarpServerLists(pool, masque: true, http: h);
        expect(ports.serverFix((host: '192.0.2.1', port: 500)), fix);
        expect(ports.serverFix((host: '192.0.2.1', port: 443)), isNull);
      }
    });
  });

  test('lists: engage first everywhere, last in ru', () {
    List<String> hosts(String region) => [
          for (final o in WarpServerLists(_pool(region), masque: false).direct)
            '${o.host}${o.recommended ? ' *' : ''}'
        ];
    for (final r in ['', 'by', 'cn']) {
      expect(hosts(r).first, 'engage.cloudflareclient.com *');
    }
    expect(hosts('ru'), [
      '162.159.192.1 *',
      '188.114.96.1',
      '162.159.192.192',
      'engage.cloudflareclient.com',
    ]);
    expect(hosts('').map((h) => h.split(' ').first).toSet(),
        hosts('ru').map((h) => h.split(' ').first).toSet());
    expect(_pool('ru').wgEndpointsPreset.toSet(),
        _pool().wgEndpointsPreset.toSet());

  });

  test('lists: MASQUE addresses and blocks by the HTTP version', () {
    const both = ['162.159.198.2', '162.159.199.2'];
    const h3Only = ['162.159.198.1', '162.159.199.1'];
    const v6Both = '2606:4700:103::2', v6H3 = '2606:4700:103::1';
    const nets = ['162.159.198.0/24', '162.159.199.0/24'];
    const zt = '162.159.197.2';
    for (final (http, hosts, blocks) in [
      (MasqueHttp.auto, [...both, ...h3Only, v6Both, v6H3, zt], nets),
      (MasqueHttp.h3, [...both, ...h3Only, v6Both, v6H3, zt], <String>[]),
      (MasqueHttp.h2, [...both, v6Both, zt], nets),
    ]) {
      final l = WarpServerLists(_pool(), masque: true, http: http);
      expect(l.direct.map((o) => o.host), hosts, reason: '$http');
      expect(l.blocks.map((o) => o.host), blocks, reason: '$http');
      expect(l.rows.last.toJson(), {'server': zt, 'zero_trust': true});
      for (final o in [...l.direct, ...l.blocks]) {
        if (o.zeroTrust) continue;
        final j = o.toJson();
        expect(
            (j['http'], j['handshake_detour']).toString(),
            (
              [...both, v6Both].contains(o.host)
                  ? ['h3', 'h2']
                  : [o.block ? 'h2' : 'h3'],
              [...both, v6Both].contains(o.host)
            ).toString());
        expect(j['needs_ipv6'], o.host.contains(':') ? true : null);
      }
      for (var i = 0; i < 2000; i++) {
        final ip = l.randomIn(nets[i % 2], Random(i))!;
        expect([...both, ...h3Only], isNot(contains(ip)));
        expect(l.blockOf(ip), nets[i % 2]);
      }
      // Кубик даёт адрес, который выбранная версия открывает, не IPv6. Порт
      // по HTTP/3 — только надёжный, по HTTP/2 — любой из списка.
      final ports = <int>{443};
      for (var i = 0; i < 200; i++) {
        final s = l.random((host: both.first, port: 443), Random(i))!;
        expect(l.fits(s.host), isTrue);
        expect(s.host, isNot(contains(':')));
        ports.add(s.port);
      }
      expect(
          ports,
          http == MasqueHttp.h2
              ? {443, 8443, 500, 1701, 4500, 4443, 8095}
              : {443, 8443});
      for (final p in [443, 8443, 500, 8095, 12345]) {
        expect(l.h3NotEverywhere(both.first, p),
            http != MasqueHttp.h2 && (p == 500 || p == 8095));
      }
      final shake = WarpServerLists(_pool(),
          masque: true, http: http, handshake: true);
      for (var i = 0; i < 50; i++) {
        expect(both,
            contains(shake.random((host: both.first, port: 443), Random(i))!.host));
      }
      // Jump-сервер с UDP (ядро rc.19): годятся и адреса «только HTTP/3».
      final udp = WarpServerLists(_pool(),
          masque: true, http: http, handshake: true, udp: true);
      expect(
          {
            for (var i = 0; i < 100; i++)
              udp.random((host: both.first, port: 443), Random(i))!.host,
          },
          {...both, ...h3Only});
      for (final o in [...udp.direct, ...udp.blocks]) {
        final h3 = [...h3Only, v6H3].contains(o.host);
        expect(o.handshakeDetour, !o.block && !o.zeroTrust, reason: o.host);
        expect(o.toJson()['handshake_detour_udp_only'], h3 ? true : null);
      }
      expect(l.portsFor(both.first),
          [443, 8443, 500, 1701, 4500, 4443, 8095]);
      expect(l.reliablePortsFor(both.first), [443, 8443]);
      final gateway = l.gateways.first.host;
      expect(l.portsFor(gateway), _pool().nat64.masquePorts);
      expect(l.reliablePortsFor(gateway), isEmpty);
      expect(l.h3NotEverywhere(gateway, 500), isFalse);
      final gatewayPorts = <int>{443};
      for (var i = 0; i < 100; i++) {
        final p = l.random((host: gateway, port: 443), Random(i))!.port;
        gatewayPorts.add(p);
      }
      expect(
          gatewayPorts,
          http == MasqueHttp.h2
              ? _pool().nat64.masquePorts.toSet()
              : {443, 8443});
    }
  });

  test('Zero Trust: the address stays, the dice changes the port', () {
    for (final (masque, host) in [
      (true, '162.159.197.3'),
      (false, '162.159.193.1'),
    ]) {
      final l = WarpServerLists(_pool(), masque: masque);
      expect(l.httpOf(host), isEmpty);
      expect(l.serverFix((host: host, port: 443)), isNull);
      for (var i = 0; i < 50; i++) {
        final s = l.random((host: host, port: 443), Random(i))!;
        expect(s.host, host);
        expect(s.port, isNot(443));
      }
    }
  });

  test('lists: WireGuard blocks, the Zero Trust network is last', () {
    for (final region in ['', 'ru']) {
      final l = WarpServerLists(_pool(region), masque: false);
      final rows = l.rows;
      expect(rows.last.toJson(),
          {'block': '162.159.193.0/24', 'zero_trust': true});
      expect([for (final o in rows) if (o.block) o.host], [
        '162.159.192.0/24', '162.159.195.0/24', '188.114.96.0/22', //
        '8.6.112.0/24', '8.34.70.0/24', '8.34.146.0/24', '8.35.211.0/24',
        '8.39.125.0/24', '8.39.204.0/24', '8.39.214.0/24', '8.47.69.0/24',
        '2606:4700:d0::/64', '2606:4700:d1::/64', '162.159.193.0/24',
      ]);
      for (final b in rows.where((o) => o.block)) {
        for (var i = 0; i < 300; i++) {
          final ip = l.randomIn(b.host, Random(i))!;
          expect(l.blockOf(ip), b.host);
          expect(l.direct.map((o) => o.host), isNot(contains(ip)));
        }
      }
      for (var i = 0; i < 2000; i++) {
        final s = l.random((host: 'x.example', port: 1), Random(i))!;
        expect(s.host, isNot(startsWith('162.159.193.')));
      }
      expect(l.blockOf('162.159.193.1'), '162.159.193.0/24');
    }
  });

  test('dice: a direct server gets a new address, a gateway only a port', () {
    final lists = WarpServerLists(
        ScanPool.fromFullJson({
          'wireguard': {
            'v4_cidr': ['162.159.192.0/24'],
            'ports': [2408, 500],
          },
          'nat64': {
            'wireguard': {'server': '162.159.192.1', 'ports': [2408, 500]},
            'gateways': [
              {'name': 'A', 'country': 'NL', 'prefix': ams.prefix},
            ],
          },
        }),
        masque: false);
    for (var seed = 0; seed < 10; seed++) {
      final d = lists.random((host: 'x.example', port: 2408), Random(seed))!;
      expect(d.host, startsWith('162.159.192.'));
      expect(lists.random((host: amsWg, port: 2408), Random(seed)),
          (host: amsWg, port: 500));
    }
    // One port through the gateway: nothing to roll.
    expect(
        WarpServerLists(_pool(), masque: false)
            .random((host: amsWg, port: 2408), Random(1)),
        _pool().nat64.wgPorts.length > 1 ? isNotNull : isNull);
  });

  group('address and port in the source', () {
    void check(String raw, {void Function(String next)? also}) {
      final before = FolderMember(raw: raw).node!;
      expect(isWarpNode(before), isTrue);
      for (final s in [(host: amsWg, port: 500), (host: '1.2.3.4', port: 7)]) {
        final next = withWarpServer(raw, before, s.host, s.port);
        final after = FolderMember(raw: next).node!;
        expect(warpServerOf(after), s);
        // Nothing else moved.
        final back = withWarpServer(next, after, before.server, before.port);
        expect(jsonEncode(FolderMember(raw: back).node!.emit(TemplateVars.empty).map),
            jsonEncode(before.emit(TemplateVars.empty).map));
        also?.call(next);
      }
    }

    test('links keep the rest byte for byte', () {
      check(_wg('162.159.192.1:2408'), also: (n) {
        expect(n.split('?').last, _wg('x:1').split('?').last);
      });
      check(_wg('[2606:4700:d0::1]:2408'));
      check(_masque, also: (n) => expect(n, endsWith(_masque.split('?').last)));
    });

    test('INI', () {
      check('[Interface]\nPrivateKey = $_key\nAddress = 172.16.0.2/32\n\n'
          '[Peer]\nPublicKey = $_pub\nAllowedIPs = 0.0.0.0/0\n'
          'Endpoint = 162.159.192.1:2408\nPersistentKeepalive = 25\n');
    });

    test('JSON of both kinds', () {
      for (final raw in [_wg('162.159.192.1:2408'), _masque]) {
        check(jsonEncode(
            FolderMember(raw: raw).node!.emit(TemplateVars.empty).map));
      }
    });
  });

  test('IPv6 of the current network: the VPN and idle networks do not count',
      () {
    Map<String, Object?> net(String type,
            {bool def = false, bool v6 = false}) =>
        {
          'type': type,
          'default': def,
          'internet': true,
          'validated': true,
          'addresses': ['192.0.2.2/24', if (v6) '2a00:1::2/64' else 'fe80::1/64'],
          'default_routes': {'ipv4': '', if (v6) 'ipv6': ''},
        };
    expect(currentNetworkHasIpv6([]), isNull);
    expect(currentNetworkHasIpv6([net('vpn', def: true, v6: true)]), isNull);
    expect(
        currentNetworkHasIpv6(
            [net('wifi', def: true), net('cellular', v6: true)]),
        isFalse);
    expect(
        currentNetworkHasIpv6(
            [net('vpn', def: true), net('cellular'), net('wifi', v6: true)]),
        isTrue);
  });

  test('detour hint: four cases and the server to offer', () {
    FolderServers folder(List<FolderMember> ms) => FolderServers(
        id: 'f',
        name: 'F',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        members: ms);
    final holder = FolderMember(raw: _wg('[$amsWg]:2408'), nameHint: 'N');
    final v4 = FolderMember(
        raw: _wg('162.159.192.1:2408', v6: ''), nameHint: 'V4');
    final v6 = FolderMember(raw: _wg('162.159.192.1:2408'), nameHint: 'V6');
    final f = folder([holder, v4, v6]);
    final nat64 = _pool().nat64;
    Nat64Hint? hint(String host, {String detour = '', bool net = false}) =>
        nat64HintOf(
          host: host,
          pool: nat64,
          detour: detour.isEmpty
              ? NodeLink.none
              : NodeLink(folderId: 'f', tag: detour),
          detourName: detour,
          networkIpv6: net,
          lists: [f],
          bridge: () => nat64BridgeFor(f.members.first.node!, f, [f], nat64),
        );

    expect(hint('162.159.192.1'), isNull);
    expect(hint(amsWg, net: true)!.kind, Nat64HintKind.network);
    final no = hint(amsWg)!;
    expect(no.kind, Nat64HintKind.noIpv6);
    expect(no.warning, isTrue);
    expect(no.bridge, (link: NodeLink(folderId: 'f', tag: 'V6'), name: 'V6'));
    expect(hint(amsWg, detour: 'V6')!.kind, Nat64HintKind.detour);
    expect(hint(amsWg, detour: 'V4')!.kind, Nat64HintKind.detourNoIpv6);
    // A group or a Direction: nothing to judge by.
    expect(hint(amsWg, detour: 'gone')!.kind, Nat64HintKind.detour);
  });
}
