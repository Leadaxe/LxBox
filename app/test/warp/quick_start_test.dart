import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/probe/probe_runner.dart';
import 'package:lxbox/services/probe/probe_trace.dart';
import 'package:lxbox/services/warp/masque_account.dart';
import 'package:lxbox/services/warp/warp_account.dart';
import 'package:lxbox/services/warp/quick_start.dart';
import 'package:lxbox/services/warp/quick_start_candidates.dart';
import 'package:lxbox/services/warp/scan/scan_pool.dart';

import '../parser/engine_test_setup.dart';

Map<String, dynamic> _asset() =>
    jsonDecode(File('assets/warp_endpoints.json').readAsStringSync())
        as Map<String, dynamic>;

NodeSpec _node(int i) => SocksSpec(
      id: 'socks-$i',
      tag: 'n$i',
      label: 'n$i',
      server: '10.0.0.$i',
      port: 1080,
      rawSource: 'socks://10.0.0.$i:1080#n$i',
    );

List<QuickCandidate> _set(QuickTransport t, int n) => [
      for (var i = 1; i <= n; i++)
        QuickCandidate(
          QuickCandidateSpec(
              index: i, transport: t, host: '10.0.0.$i', port: 443, domain: 'd'),
          _node(i),
          (tag) => '',
        ),
    ];

void main() {
  group('buildQuickCandidates', () {
    for (final region in ['', 'ru']) {
      test('asset pool (region "$region"): fixed first, 15, no two alike',
          () {
        final pool = ScanPool.fromFullJson(_asset(), region: region);
        expect(pool, isNotNull);
        for (final t in QuickTransport.values) {
          for (var seed = 0; seed < 20; seed++) {
            final cs = buildQuickCandidates(t, pool, rng: Random(seed));
            expect(cs, hasLength(kQuickCandidateCount));
            expect([for (final c in cs) c.index],
                [for (var i = 1; i <= 15; i++) i]);
            expect({for (final c in cs) c.key}, hasLength(15));
            final first = cs.first;
            if (t == QuickTransport.awg) {
              expect(first.endpoint, '162.159.192.1:2408');
              expect(first.domain, 'www.microsoft.com');
              for (final c in cs.skip(1)) {
                expect([...pool!.wgPorts, ...pool.wgPortsExtra],
                    contains(c.port));
                expect(pool.wgSniPool, contains(c.domain));
              }
            } else {
              expect(first.endpoint, '162.159.198.2:443');
              final fixed = [
                'www.apple.com',
                'www.microsoft.com',
                if (region == 'ru') ...['2gis.com', 'max.ru'],
                'www.cloudflare.com',
              ];
              expect([for (final c in cs.take(fixed.length)) c.domain], fixed);
              expect({for (final c in cs.take(fixed.length)) c.endpoint},
                  {first.endpoint});
              // Имена не повторяются, пока список не кончился.
              final n = min(15, pool!.masqueSniPool.length);
              expect({for (final c in cs.take(n)) c.domain}, hasLength(n));
              for (final c in cs.skip(1)) {
                expect(pool.masqueSniPool, contains(c.domain));
                expect(pool.masqueH2Exclude.contains(c.host) &&
                        !pool.masqueH3Hosts.contains(c.host),
                    isFalse);
              }
            }
          }
        }
      });
    }

    test('no pool → only the built-in defaults', () {
      final awg = buildQuickCandidates(QuickTransport.awg, null);
      expect(awg.single.endpoint, '162.159.192.1:2408');
      final mq = buildQuickCandidates(QuickTransport.masque, null);
      expect(mq.single.endpoint, '162.159.198.2:443');
      expect(mq.single.domain, 'www.apple.com');
    });

    test('a region section overrides the defaults', () {
      final json = _asset();
      json['loc'] = {
        'xx': {
          'wireguard': {
            'quick_start': {'endpoint': '188.114.96.7:500', 'domain': 'a.example'}
          },
          'masque': {
            'quick_start': {'host': '162.159.199.2', 'port': 8443, 'sni': ['b.example']}
          },
        }
      };
      final pool = ScanPool.fromFullJson(json, region: 'xx');
      final awg = buildQuickCandidates(QuickTransport.awg, pool, rng: Random(1));
      expect(awg.first.endpoint, '188.114.96.7:500');
      expect(awg.first.domain, 'a.example');
      final mq =
          buildQuickCandidates(QuickTransport.masque, pool, rng: Random(1));
      expect(mq.first.endpoint, '162.159.199.2:8443');
      expect(mq.first.domain, 'b.example');
    });

    test('a tiny pool yields fewer candidates instead of looping', () {
      final pool = ScanPool.fromFullJson({
        'wireguard': {
          'v4_cidr': ['162.159.192.1/32'],
          'ports': [2408],
          'sni_pool': ['www.microsoft.com', 'x.example'],
        },
      });
      final cs = buildQuickCandidates(QuickTransport.awg, pool, rng: Random(3));
      expect(cs.map((c) => c.key).toSet(), hasLength(cs.length));
      expect(cs.length, 2);
    });
  });

  group('runQuickRounds', () {
    test('one candidate per transport per call, stops at the first answer',
        () async {
      final calls = <Map<QuickTransport, int>>[];
      final results = <QuickTransport, List<QuickCandidateResult>>{};
      final r = await runQuickRounds(
        sets: {
          QuickTransport.awg: _set(QuickTransport.awg, 10),
          QuickTransport.masque: _set(QuickTransport.masque, 10),
        },
        probe: (round) async {
          calls.add({for (final e in round.entries) e.key: e.value.spec.index});
          final order = round.keys.toList();
          return QuickProbeReply({
            for (var i = 0; i < order.length; i++)
              i: order[i] == QuickTransport.awg && round[order[i]]!.spec.index == 3
                  ? const ProbeResult(ProbeStatus.ok, delayMs: 120)
                  : const ProbeResult(ProbeStatus.failed, message: 'timeout'),
          });
        },
        onResult: (t, res) => (results[t] ??= []).add(res),
      );
      expect(calls, hasLength(10));
      for (var k = 0; k < calls.length; k++) {
        expect(calls[k][QuickTransport.masque], k + 1);
        expect(calls[k][QuickTransport.awg], k < 3 ? k + 1 : null);
      }
      expect(r.kept.keys, [QuickTransport.awg]);
      expect(r.kept[QuickTransport.awg]!.spec.index, 3);
      expect(results[QuickTransport.awg]!.map((x) => x.verdict),
          [QuickVerdict.silent, QuickVerdict.silent, QuickVerdict.answered]);
      expect(results[QuickTransport.awg]!.last.delayMs, 120);
      expect(results[QuickTransport.masque], hasLength(10));
      expect(results[QuickTransport.masque]!
          .every((x) => x.verdict == QuickVerdict.silent), isTrue);
    });

    test('defaults win when they answer', () async {
      var probes = 0;
      final r = await runQuickRounds(
        sets: {QuickTransport.awg: _set(QuickTransport.awg, 10)},
        probe: (round) async {
          probes++;
          return const QuickProbeReply({0: ProbeResult(ProbeStatus.ok)});
        },
        onResult: (_, _) {},
      );
      expect(probes, 1);
      expect(r.kept[QuickTransport.awg]!.spec.index, 1);
    });

    test('a running VPN or a lost result stops the search, not "silent"',
        () async {
      final vpn = await runQuickRounds(
        sets: {QuickTransport.awg: _set(QuickTransport.awg, 10)},
        probe: (_) async => const QuickProbeReply.vpnRunning(),
        onResult: (_, _) => fail('no verdict expected'),
      );
      expect(vpn.vpnRunning, isTrue);
      expect(vpn.kept, isEmpty);

      final lost = await runQuickRounds(
        sets: {QuickTransport.awg: _set(QuickTransport.awg, 10)},
        probe: (_) async => const QuickProbeReply({}),
        onResult: (_, _) => fail('no verdict expected'),
      );
      expect(lost.fatal, isNotEmpty);
    });

    test('broken and invalid nodes count as errors', () async {
      final results = <QuickCandidateResult>[];
      await runQuickRounds(
        sets: {QuickTransport.masque: _set(QuickTransport.masque, 2)},
        probe: (_) async => const QuickProbeReply(
            {0: ProbeResult(ProbeStatus.invalid, message: 'core rejected')}),
        onResult: (_, res) => results.add(res),
      );
      expect(results.map((x) => x.verdict),
          [QuickVerdict.error, QuickVerdict.error]);
    });
  });

  group('candidate nodes', () {
    setUpAll(loadEngineSections);
    tearDownAll(unloadEngineSections);

    test('AWG: endpoint, QUIC masquerade with the domain, keepalive 25', () {
      const acc = WarpAccount(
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
      final c = buildQuickCandidates(QuickTransport.awg, null).first;
      final uri = quickAwgUri(acc, c, quickBaseTag(QuickTransport.awg))!;
      final node = FolderMember(raw: uri).node as WireguardSpec;
      expect(node.tag, quickBaseTag(QuickTransport.awg));
      expect(node.server, '162.159.192.1');
      expect(node.port, 2408);
      expect(node.awg, isNotNull);
      expect(uri, contains('www.microsoft.com'));
      expect(uri, isNot(contains('reserved')));
    });

    test('MASQUE: address, SNI, transport Auto', () {
      const acc = MasqueAccount(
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
      final c = buildQuickCandidates(QuickTransport.masque, null).first;
      final uri = quickMasqueUri(acc, c, 'T');
      final node = FolderMember(raw: uri).node as MasqueSpec;
      expect(node.tag, 'T');
      expect(node.server, '162.159.198.2');
      expect(node.port, 443);
      expect(node.sni, 'www.apple.com');
      expect(node.vhttp, 'auto');
    });
  });

  group('flow folder', () {
    setUpAll(loadEngineSections);
    tearDownAll(unloadEngineSections);

    test('a full run starts a new folder; Try again adds to the same run',
        () async {
      final host = _FolderHost();
      final flow = WarpQuickStart(host, rng: Random(1));

      await flow.run();
      expect(flow.folderId, 'folder-1');
      await flow.retry(QuickTransport.awg);
      await flow.run();
      await flow.retry(QuickTransport.awg);

      expect(host.addCalls, [null, 'folder-1', null, 'folder-2']);
      expect(flow.folderId, 'folder-2');
    });

    test('another VPN on the network: stops before registering, no probe, '
        'whole-flow Try again', () async {
      final host = _FolderHost()..otherVpn = true;
      final flow = WarpQuickStart(host, rng: Random(1));

      final s = await flow.run();
      expect(s.outcome, QuickOutcomeKind.otherVpn);
      expect(s.outcome!.wire, 'other_vpn');
      expect(host.cacheReads, 0);
      expect(host.probes, 0);
      expect(host.addCalls, isEmpty);
      expect(s.retryable, QuickTransport.values);

      final r = await flow.retry(QuickTransport.awg);
      expect(r.outcome, QuickOutcomeKind.otherVpn);
      expect(host.probes, 0);

      host.otherVpn = false;
      final ok = await flow.run();
      expect(ok.outcome, isNot(QuickOutcomeKind.otherVpn));
      expect(host.probes, greaterThan(0));
      expect(host.addCalls, [null]);
    });
  });
}

/// AWG from the saved account, MASQUE never registers; every probe answers;
/// [addNodes] records the folder it was asked to add to.
class _FolderHost implements WarpQuickStartHost {
  final addCalls = <String?>[];
  var _folders = 0;
  var otherVpn = false;
  var cacheReads = 0;
  var probes = 0;

  @override
  Future<bool> vpnRunning() async => false;
  @override
  Future<bool> otherVpnOnNetwork() async => otherVpn;
  @override
  Future<ScanPool?> loadPool() async => null;
  @override
  Future<bool> allowV6() async => false;
  @override
  Future<WarpAccount?> cachedWarp() async {
    cacheReads++;
    return const WarpAccount(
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
  }

  @override
  Future<MasqueAccount?> cachedMasque() async => null;
  @override
  Future<QuickRegistration<WarpAccount>> registerWarp() async =>
      const QuickRegistration.failed('unused');
  @override
  Future<QuickRegistration<MasqueAccount>> registerMasque() async =>
      const QuickRegistration.failed('no answer');
  @override
  Future<QuickProbeReply> probe(List<NodeSpec> nodes) async {
    probes++;
    return QuickProbeReply({
      for (var i = 0; i < nodes.length; i++) i: const ProbeResult(ProbeStatus.ok)
    });
  }
  @override
  Future<ProbeTraceReply> trace(List<ProbeTraceNode> nodes, List<int> t) =>
      throw UnimplementedError();
  @override
  bool hasFolder(String id) => true;
  @override
  Future<QuickAddResult> addNodes(List<QuickKeptNode> nodes,
      {String? folderId}) async {
    addCalls.add(folderId);
    return QuickAddResult(
        folderId: folderId ?? 'folder-${++_folders}',
        folderName: 'WARP',
        tags: [for (final n in nodes) n.baseTag]);
  }
}
