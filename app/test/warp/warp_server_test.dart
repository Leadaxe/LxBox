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

    test('что попробовать вместо адреса и порта не из списка HTTP/2', () {
      final l = WarpServerLists(_pool(), masque: true, http2Only: true);
      expect(l.http2Server((host: '162.159.199.1', port: 500)),
          (host: '162.159.198.2', port: 500));
      for (final h in ['162.159.198.2', '162.159.198.77', 'own.example']) {
        expect(l.http2Server((host: h, port: 12345)), isNull, reason: h);
      }
      final ports = WarpServerLists(
          ScanPool.fromFullJson({
            'masque': {
              'hosts_preset': ['192.0.2.1'],
              'h3': {'ports': [443, 500]},
              'h2': {'ports': [443]},
            },
          }),
          masque: true);
      expect(ports.http2Server((host: '192.0.2.1', port: 500)),
          (host: '192.0.2.1', port: 443));
      expect(ports.http2Server((host: '192.0.2.1', port: 443)), isNull);
    });
  });

  test('lists: engage first everywhere, last in ru; MASQUE is the same for any HTTP',
      () {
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
      '162.159.193.1',
      'engage.cloudflareclient.com',
    ]);
    expect(hosts('').map((h) => h.split(' ').first).toSet(),
        hosts('ru').map((h) => h.split(' ').first).toSet());
    expect(_pool('ru').wgEndpointsPreset.toSet(),
        _pool().wgEndpointsPreset.toSet());

    final all = WarpServerLists(_pool(), masque: true);
    final h2 = WarpServerLists(_pool(), masque: true, http2Only: true);
    for (final l in [all, h2]) {
      expect(l.direct.map((o) => o.host), [
        '162.159.198.2',
        '162.159.199.2',
        '162.159.198.1',
        '162.159.199.1',
      ]);
      expect([for (final o in l.direct) o.toJson()['http']], [
        ['h3', 'h2'],
        ['h3', 'h2'],
        null,
        null,
      ]);
      // Кубик при HTTP/2 берёт из своего блока.
      for (var i = 0; i < 200 && l.http2Only; i++) {
        expect(
            l.random((host: '162.159.198.2', port: 443), Random(i))!.host,
            isNot(anyOf('162.159.198.1', '162.159.199.1')));
      }
    }
    expect(all.portsFor(all.gateways.first.host), _pool().nat64.masquePorts);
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
