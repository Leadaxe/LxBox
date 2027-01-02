import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/builder/nat64_mtu.dart';
import 'package:lxbox/services/probe/probe_trace.dart';
import 'package:lxbox/services/warp/masque_account.dart';
import 'package:lxbox/services/warp/quick_start_nat64.dart';
import 'package:lxbox/services/warp/scan/scan_pool.dart';
import 'package:lxbox/services/warp/warp_account.dart';

import '../parser/engine_test_setup.dart';

const _warp = WarpAccount(
  privKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
  peerPub: 'bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=',
  clientV4: '172.16.0.2',
  clientV6: 'fd01::2',
  clientId: 'AQID',
  accountId: 'acc-1',
  deviceId: 'dev-1',
  token: 'tok-1',
  endpoint: 'engage.cloudflareclient.com:2408',
  createdAt: '2026-01-01T00:00:00Z',
);
const _masque = MasqueAccount(
  privKeyDer: 'ZGVy',
  serverPubDer: 'cHVi',
  clientV4: '172.16.0.2/32',
  clientV6: 'fd01::2/128',
  server: '162.159.198.1',
  port: 443,
  deviceId: 'dev-1',
  token: 'tok-1',
  createdAt: '2026-01-01T00:00:00Z',
);

QuickBuilt _direct(QuickServer s) {
  String uri(String tag) => s == QuickServer.wireguard
      ? _warp.copyWith(endpoint: '162.159.192.1:2408').toWireguardUri()
      : nat64MasqueUri(_masque, '162.159.198.2', 443, 'a.example', tag,
          vhttp: 'auto');
  return QuickBuilt(s, FolderMember(raw: uri('x')).node!, uri);
}

/// Answers by the target: [gateway] by the server address of the node behind
/// a gateway and its kind, [helper] by the kind of the handshake detour.
class _Net {
  _Net({required this.gateway, this.helper});

  final ProbeTrace Function(String host, bool masque) gateway;
  final ProbeTrace Function(bool masque)? helper;
  final chains = <String>[];

  Future<ProbeTraceReply> trace(List<ProbeTraceNode> ns, List<int> ts) async {
    final out = <int, ProbeTrace>{};
    for (final t in ts) {
      final n = ns[t];
      if (n.handshake case final h?) {
        final masque = ns[h].node is MasqueSpec;
        chains.add('5>${masque ? 4 : 3}>'
            '${ns[ns[h].detour!].node is MasqueSpec ? 2 : 1}');
        out[t] = helper?.call(masque) ?? const ProbeTrace.failed('timeout');
      } else if (n.detour case final d?) {
        chains.add('${n.node is MasqueSpec ? 4 : 3}>'
            '${ns[d].node is MasqueSpec ? 2 : 1}');
        out[t] = gateway(n.node.server, n.node is MasqueSpec);
      } else {
        out[t] = const ProbeTrace(loc: 'DE', colo: 'FRA', delayMs: 10);
      }
    }
    return (byIndex: out, fatal: '');
  }
}

const _nl = ProbeTrace(loc: 'NL', colo: 'AMS', delayMs: 90);
const _gb = ProbeTrace(loc: 'GB', colo: 'LHR', delayMs: 80);
const _down = ProbeTrace.failed('timeout');

void main() {
  setUpAll(loadEngineSections);
  tearDownAll(unloadEngineSections);

  final pool = ScanPool.fromFullJson(
      jsonDecode(File('assets/warp_endpoints.json').readAsStringSync())
          as Map<String, dynamic>)!;
  bool amsterdam(String host) => pool.nat64.of(host)!.name == 'Amsterdam';

  Future<(Map<QuickServer, QuickBuilt>, Map<QuickServer, QuickNat64Result>)>
      search(_Net net, List<QuickServer> direct,
          {WarpAccount? warp = _warp, MasqueAccount? masque = _masque}) async {
    final results = <QuickServer, QuickNat64Result>{};
    final found = await QuickNat64Search(
      pool: pool,
      warp: warp,
      masque: masque,
      have: {for (final s in direct) s: _direct(s)},
      trace: net.trace,
      onResult: (r) => results[r.server] = r,
    ).run();
    return (found, results);
  }

  const both = [QuickServer.wireguard, QuickServer.masque];

  test('all work: 3 through 1, 4 through 2, 5 through 3; one gateway asked',
      () async {
    final net = _Net(gateway: (_, _) => _nl, helper: (_) => _nl);
    final (found, _) = await search(net, both);
    expect(found.keys.toSet(), QuickServer.nat64.toSet());
    expect(net.chains, ['3>1', '4>2', '5>3>1']);
    expect(found[QuickServer.masqueHandshake]!.handshake,
        QuickServer.wireguardNat64);
    final wg = found[QuickServer.wireguardNat64]!.node as WireguardSpec;
    expect(pool.nat64.of(wg.server)!.name, 'Amsterdam');
    expect(wg.port, 2408);
    expect(wg.mtu, kWarpNat64WireguardMtu);
    final mq = found[QuickServer.masqueNat64]!.node as MasqueSpec;
    expect(pool.nat64.of(mq.server)!.name, 'Amsterdam');
    expect(QuickServer.masqueHandshake.tag('NL'), 'WARP MASQUE 🇳🇱');
  });

  test('a gateway that keeps the country is passed over; the flag follows '
      'the check', () async {
    final net = _Net(
        gateway: (h, _) => amsterdam(h)
            ? const ProbeTrace(loc: 'DE', colo: 'AMS')
            : _gb,
        helper: (_) => _gb);
    final (found, results) = await search(net, both);
    expect(found[QuickServer.wireguardNat64]!.trace!.loc, 'GB');
    expect(results[QuickServer.wireguardNat64]!.gateway, 'London');
    expect(results[QuickServer.wireguardNat64]!.tried, ['Amsterdam: DE AMS']);
  });

  test('a gateway silent once is asked again, only for the silent server',
      () async {
    var calls = 0;
    final net = _Net(
        gateway: (_, masque) => !masque && calls++ == 0 ? _down : _nl,
        helper: (_) => _nl);
    final (found, _) = await search(net, both);
    expect(net.chains, ['3>1', '4>2', '3>1', '5>3>1']);
    expect(amsterdam(found[QuickServer.wireguardNat64]!.node.server), isTrue);
  });

  test('a silent direct server is replaced by the other bridge', () async {
    var net = _Net(gateway: (_, _) => _nl, helper: (_) => _nl);
    await search(net, [QuickServer.masque]);
    expect(net.chains, ['3>2', '4>2', '5>3>2']);
    net = _Net(gateway: (_, _) => _nl, helper: (_) => _nl);
    await search(net, [QuickServer.wireguard]);
    expect(net.chains, ['3>1', '4>1', '5>3>1']);
  });

  test('5 gets an address that takes both HTTP versions', () {
    final pool = ScanPool.fromFullJson(
        jsonDecode(File('assets/warp_endpoints.json').readAsStringSync())
            as Map<String, dynamic>)!;
    for (final (found, host) in [
      ('162.159.199.2', '162.159.199.2'),
      ('162.159.199.1', '162.159.198.2'),
      ('162.159.199.77', '162.159.198.2'),
      (null, '162.159.198.2'),
    ]) {
      expect(handshakeHost(pool, found), host, reason: '$found');
    }
    // По UDP jump-сервера (ядро rc.19) хватает HTTP/3.
    expect(handshakeHost(pool, '162.159.199.1', udp: true), '162.159.199.1');
    expect(handshakeHost(pool, '162.159.199.77', udp: true), '162.159.198.2');
  });

  test('3 is silent: 5 opens through 4; 3 is named with its reason', () async {
    final net = _Net(
        gateway: (_, masque) => masque ? _nl : _down, helper: (_) => _nl);
    final (found, results) = await search(net, both);
    expect(found.keys.toSet(),
        {QuickServer.masqueNat64, QuickServer.masqueHandshake});
    expect(found[QuickServer.masqueHandshake]!.handshake,
        QuickServer.masqueNat64);
    expect(results[QuickServer.wireguardNat64]!.miss, QuickNat64Miss.silent);
    expect(results[QuickServer.wireguardNat64]!.tried,
        hasLength(pool.nat64.gateways.length));
  });

  test('nothing through gateways: nothing found, every reason is given',
      () async {
    final (found, results) = await search(_Net(gateway: (_, _) => _down), both);
    expect(found, isEmpty);
    expect(results[QuickServer.masqueNat64]!.miss, QuickNat64Miss.silent);
    expect(results[QuickServer.masqueHandshake]!.miss, QuickNat64Miss.noHelper);
    final (_, noMasque) = await search(
        _Net(gateway: (_, _) => _nl), [QuickServer.wireguard],
        masque: null);
    expect(noMasque[QuickServer.masqueHandshake]!.miss,
        QuickNat64Miss.noAccount);
  });

  test('probe config: links between nodes by position', () {
    final wg = _direct(QuickServer.wireguard).node;
    final cfg = buildTraceConfig([
      ProbeTraceNode(wg),
      ProbeTraceNode(wg, detour: 0),
      ProbeTraceNode(_direct(QuickServer.masque).node, handshake: 1),
    ])!;
    final json = jsonDecode(cfg.json) as Map;
    final all = [...json['outbounds'] as List, ...?json['endpoints'] as List?];
    Map<dynamic, dynamic> at(int i) =>
        all.firstWhere((e) => (e as Map)['tag'] == cfg.tags[i]) as Map;
    expect(cfg.tags.values.toSet(), hasLength(3));
    expect(at(0)['detour'], isNull);
    expect(at(1)['detour'], cfg.tags[0]);
    expect(at(2)['handshake_detour'], cfg.tags[1]);
    final rc19 = buildTraceConfig([
      ProbeTraceNode(wg),
      ProbeTraceNode(_direct(QuickServer.masque).node, handshake: 0),
    ], coreVersion: '1.15.0-lx.1-rc.19')!;
    final warp = ((jsonDecode(rc19.json) as Map)['endpoints'] as List)
        .firstWhere((e) => (e as Map)['tag'] == rc19.tags[1]) as Map;
    expect(warp['handshake'], {'detour': rc19.tags[0]});
    expect(warp.containsKey('handshake_detour'), isFalse);
    expect(ProbeTrace.parse('fl=1\nloc=NL\ncolo=AMS\nwarp=on'),
        (loc: 'NL', colo: 'AMS'));
  });
}
