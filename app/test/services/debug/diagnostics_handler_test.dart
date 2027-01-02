// `/diagnostics/*`, `/connections`, `/build`, `/catalog`, `/subs/{id}/nodes`:
// то, что раньше было только на экранах. Канал ядра мокается.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/debug/context.dart';
import 'package:lxbox/services/debug/contract/errors.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/transport/request.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/debug/transport/server.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/subscription/http_cache.dart';
import 'package:lxbox/vpn/platform_channels.dart';

import '../../parser/engine_test_setup.dart';
import '../assistant/assistant_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadEngineSections);
  const methods = MethodChannel(PlatformChannels.methods);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Map<String, Object?> answers;
  late List<MethodCall> calls;

  Future<Map<String, dynamic>> call(String method, String path,
      {Object? body, Map<String, String> query = const {}}) async {
    final r = await buildDebugRouter().handle(
      DebugRequest.forTest(
        method: method,
        path: path,
        query: query,
        body: body == null ? const [] : utf8.encode(jsonEncode(body)),
      ),
      DebugContext(registry: DebugRegistry.I, appStartedAt: DateTime.utc(2026)),
    ) as JsonResponse;
    return jsonDecode(jsonEncode(r.body)) as Map<String, dynamic>;
  }

  setUp(() async {
    await setUpTempStorage();
    calls = [];
    answers = {'getVpnStatus': 'Started'};
    messenger.setMockMethodCallHandler(methods, (c) async {
      calls.add(c);
      return answers[c.method];
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(methods, null));

  MethodCall made(String name) => calls.lastWhere((c) => c.method == name);

  test('без VPN ядро не проверяет: 409', () async {
    answers['getVpnStatus'] = 'Stopped';
    for (final (path, body) in [
      ('url-check', {'url': 'example.com'}),
      ('stun', <String, Object?>{}),
      ('network-quality', <String, Object?>{}),
    ]) {
      await expectLater(call('POST', '/diagnostics/$path', body: body),
          throwsA(isA<Conflict>()), reason: path);
    }
  });

  test('url-check через узел: стадии, место отказа, ответ', () async {
    answers['ccConnectionTestOnce'] = {
      'stages': [
        {'event': 'stage', 'id': 1, 'kind': 'dns', 'result': 1,
          'attrs': [
            {'key': 'answer', 'value': '1.1.1.1'},
            {'key': 'answer', 'value': '1.0.0.1'},
          ]},
        {'event': 'stage', 'id': 2, 'parent': 1, 'kind': 'tls', 'result': 2, 'error': 'reset'},
      ],
      'result': {'event': 'result', 'root_cause': 2, 'elapsed_ms': 12},
    };
    final r = await call('POST', '/diagnostics/url-check',
        body: {'url': 'example.com', 'exit': 'node-1'});
    expect((made('ccConnectionTestOnce').arguments as Map)['tag'], 'node-1');
    expect([r['url'], r['ok']], ['https://example.com/', false]);
    expect(r['failed_at'], {'stage': 2, 'kind': 'tls', 'error': 'reset'});
    expect(jsonEncode(r['stages']), contains('"answer":["1.1.1.1","1.0.0.1"]'));
  });

  test('route: ответ ядра готовыми полями; источник — программа', () async {
    answers['ccMatchRoute'] = {
      'rule_index': 3, 'rule': 'rule_set=yt', 'action': 'route',
      'outbound': 'vpn-1', 'chain': ['vpn-1', 'nl'],
      'rule_set': 'yt', 'rule_sets': ['yt', 'wide'],
      'addresses': ['192.0.2.1'], 'dns_server': 'cf', 'dns_rule': 'final',
      'not_evaluated': [{'rule_index': 1, 'rule': 'protocol=quic', 'reason': 'unknown'}],
    };
    final r = await call('POST', '/diagnostics/route',
        body: {'url': 'yt.com', 'app': 'org.x', 'udp': true});
    expect(made('ccMatchRoute').arguments,
        {'target': 'https://yt.com/', 'package_name': 'org.x', 'network': 'udp', 'protocol': 'quic'});
    for (final (body, protocol) in [
      ({'url': 'yt.com'}, ''),
      ({'url': 'yt.com:3478', 'udp': true}, ''),
    ]) {
      await call('POST', '/diagnostics/route', body: body);
      expect((made('ccMatchRoute').arguments as Map)['protocol'], protocol);
    }
    expect(r, {
      'outcome': 'ok',
      'dns': {'server': 'cf', 'rule': 'final', 'addresses': ['192.0.2.1'], 'error': ''},
      'rule': {'index': 3, 'text': 'rule_set=yt', 'action': 'route', 'final': false},
      'route': {'direction': 'vpn-1', 'exit': 'nl', 'direct': false, 'blocked': false},
      'path': [{'tag': 'vpn-1', 'type': ''}, {'tag': 'nl', 'type': ''}],
      'rule_set': 'yt', 'rule_sets': ['yt', 'wide'],
      'findings': ['rule_not_evaluated: unknown: protocol=quic'],
      'error': '', 'advice': '',
    });
  });

  test('route: VPN выключен — не ошибка; сбой ядра — текстом', () async {
    answers['ccMatchRoute'] = {'error': 'rpc failed'};
    final bad = await call('POST', '/diagnostics/route', body: {'url': 'x.com'});
    expect([bad['outcome'], bad['rule'], bad['error']], ['failed', null, 'rpc failed']);
    answers['getVpnStatus'] = 'Stopped';
    calls.clear();
    final off = await call('POST', '/diagnostics/route', body: {'url': 'x.com'});
    expect([off['outcome'], off['route'], off['path']], ['vpn_off', null, isEmpty]);
    expect([for (final c in calls) c.method], isNot(contains('ccMatchRoute')));
  });

  test('url-check: неверные параметры — 400', () async {
    for (final body in [
      {'url': ''},
      {'url': 'example.com', 'depth': 'deep'},
      {'url': 'example.com', 'exit': 'n', 'depth': 'dns'},
      {'url': 'example.com', 'headers': 'x'},
      {'url': 'example.com', 'nope': 1},
      {'url': 'example.com', 'udp': true},
    ]) {
      await expectLater(call('POST', '/diagnostics/url-check', body: body),
          throwsA(isA<BadRequest>()), reason: '$body');
    }
  });

  test('url-check по правилам: события потока ядра', () async {
    const events = 'lxbox/cc/connection_test';
    final codec = const StandardMethodCodec();
    final name = PlatformChannels.ccConnectionTest;
    expect(name, isNotEmpty, reason: events);
    messenger.setMockMethodCallHandler(MethodChannel(name), (_) async => null);
    addTearDown(
        () => messenger.setMockMethodCallHandler(MethodChannel(name), null));
    messenger.setMockMethodCallHandler(methods, (c) async {
      calls.add(c);
      if (c.method != 'ccStartConnectionTest') return answers[c.method];
      Future<void>.delayed(const Duration(milliseconds: 20), () {
        messenger.handlePlatformMessage(
            name,
            codec.encodeSuccessEnvelope([
              {'event': 'stage', 'id': 1, 'kind': 'route', 'subject': 'vpn-1', 'result': 1},
              {'event': 'result', 'elapsed_ms': 3},
            ]),
            (_) {});
      });
      return true;
    });
    final r = await call('POST', '/diagnostics/url-check',
        body: {'url': '1.2.3.4:3478', 'udp': true, 'depth': 'route', 'app': 'org.x'});
    final args = made('ccStartConnectionTest').arguments as Map;
    expect([args['depth'], args['package_name'], args['network'], args['link']],
        [2, 'org.x', 'udp', 'https://1.2.3.4:3478/']);
    expect(r['ok'], isTrue);
    expect((r['stages'] as List).single['subject'], 'vpn-1');
  });

  test('nodes/status: рукопожатия не было — null', () async {
    answers['ccGetWireGuardStatus'] = {
      'endpoint_state': 'up',
      'peers': [{'public_key': 'k', 'last_handshake_unix': 0, 'tx_bytes': 5}],
    };
    final r = await call('GET', '/nodes/status', query: {'tag': 'wg'});
    final peer = (r['peers'] as List).single as Map;
    expect([r['state'], peer['last_handshake_s_ago'], peer['tx']], ['up', null, 5]);
    expect(r.keys, ['tag', 'state', 'idle_s', 'peers']);
  });

  test('nodes/status: узел WARP — состояние туннеля, пустое — null', () async {
    answers['ccGetOutboundConfig'] =
        '{"tag":"warp","effective":{"type":"masque-client","tag":"warp"}}';
    answers['ccGetMasqueStatus'] = {
      'state': 'down',
      'last_error': 'i/o timeout',
      'last_error_unix': DateTime.now().millisecondsSinceEpoch ~/ 1000 - 60,
    };
    final r = await call('GET', '/nodes/status', query: {'tag': 'warp'});
    expect(r.remove('last_error_s_ago'), inInclusiveRange(60, 65));
    expect(r, {
      'tag': 'warp',
      'type': 'masque-client',
      'state': 'down',
      'transport': null,
      'connected_s_ago': null,
      'last_error': 'i/o timeout',
      'http3_error': null,
      'http3_error_s_ago': null,
      'handshake_detour': null,
      'handshake_detour_udp': null,
      'handshake_detour_tunnel': null,
      'handshake_detour_moved': false,
      'handshake_detour_failure': null,
      'handshake_detour_stage': null,
    });
    expect(calls.map((c) => c.method), isNot(contains('ccGetWireGuardStatus')));
  });

  test('stun: адрес, вид NAT и вывод', () async {
    answers['ccStunTest'] = {
      'external_addr': '203.0.113.5:4000', 'latency_ms': 30,
      'nat_mapping': 4, 'nat_filtering': 4, 'nat_type_supported': true,
    };
    final r = await call('POST', '/diagnostics/stun', body: {'exit': 'n'});
    expect([r['ok'], r['verdict'], r['server']],
        [true, 'symmetric', 'stun.l.google.com:19302']);
  });

  test('network-quality: Мбит/с и отказ — в ответе', () async {
    answers['ccNetworkQualityTest'] = {'download_bps': 84200000, 'download_rpm': 300};
    var r = await call('POST', '/diagnostics/network-quality', body: {});
    expect([r['ok'], r['download_mbps'], r['download_rpm']], [true, 84.2, 300]);
    answers['ccNetworkQualityTest'] = {'error': 'dial failed'};
    r = await call('POST', '/diagnostics/network-quality', body: {});
    expect([r['ok'], r['error']], [false, 'dial failed']);
  });

  test('targets и catalog — из файлов приложения', () async {
    final t = await call('GET', '/diagnostics/targets');
    for (final k in ['url_checks', 'stun_servers', 'speed_test_servers']) {
      expect(t[k], isNotEmpty, reason: k);
    }
    for (final part in ['vars', 'presets', 'dns_servers']) {
      expect((await call('GET', '/catalog/$part'))['items'], isNotEmpty,
          reason: part);
    }
    final sniff = (await call('GET', '/catalog/vars', query: {'q': 'hijack'}));
    expect('$sniff', isNot(contains('dns_strategy')));
  });

  test('connections/close: одно из двух полей', () async {
    answers['ccCloseConnection'] = true;
    expect((await call('POST', '/connections/close', body: {'id': 'a'}))['ok'], true);
    for (final body in [<String, Object?>{}, {'id': 'a', 'all': true}]) {
      await expectLater(call('POST', '/connections/close', body: body),
          throwsA(isA<BadRequest>()));
    }
    answers['ccCloseConnection'] = false;
    await expectLater(call('POST', '/connections/close', body: {'id': 'a'}),
        throwsA(isA<Conflict>()));
  });

  test('clear-dns-cache: VPN выключен — 409', () async {
    answers['ccClearDnsCache'] = true;
    expect((await call('POST', '/action/clear-dns-cache'))['ok'], true);
    messenger.setMockMethodCallHandler(
        methods, (c) async => throw PlatformException(code: 'not_running'));
    await expectLater(call('POST', '/action/clear-dns-cache'),
        throwsA(isA<Conflict>()));
  });

  group('узлы подписки', () {
    setUp(() async {
      final body = [
        for (final n in ['A', 'B', 'C'])
          'trojan://pw@$n.example.com:443?sni=$n.example.com#$n',
      ].join('\n');
      await HttpCache.save('http://x/s1', body, const {});
      await SettingsStorage.saveServerLists([
        SubscriptionServers(
          id: 's1', name: 's1', enabled: true, tagPrefix: '',
          detourPolicy: DetourPolicy.defaults, url: 'http://x/s1',
        ),
      ]);
      final c = SubscriptionController();
      addTearDown(c.dispose);
      await c.init();
      await c.rehydrationDone;
      DebugRegistry.I.sub = c;
    });

    List<Object?> on(Map<String, dynamic> r) =>
        [for (final n in r['nodes'] as List) n['enabled']];

    test('выключить часть, всех, вернуть', () async {
      final r = await call('GET', '/subs/s1/nodes');
      expect([for (final n in r['nodes'] as List) n['node']], ['A', 'B', 'C']);
      expect(on(await call('POST', '/subs/s1/nodes',
          body: {'enabled': false, 'nodes': ['B']})), [true, false, true]);
      // Повтор ничего не переключает обратно.
      expect(on(await call('POST', '/subs/s1/nodes',
          body: {'enabled': false, 'nodes': ['B']})), [true, false, true]);
      expect(on(await call('POST', '/subs/s1/nodes', body: {'enabled': false})),
          [false, false, false]);
      expect(on(await call('POST', '/subs/s1/nodes', body: {'enabled': true})),
          [true, true, true]);
    });

    test('Tailscale приходит выключенным: причина в ответе, включается', () async {
      await HttpCache.save(
          'http://x/s1',
          jsonEncode({
            'endpoints': [
              {'type': 'tailscale', 'tag': 'net'},
            ],
            'outbounds': [
              {
                'type': 'trojan',
                'tag': 'A',
                'server': 'a.example.com',
                'server_port': 443,
                'password': 'p',
              },
            ],
          }),
          const {});
      final c = SubscriptionController();
      addTearDown(c.dispose);
      await c.init();
      await c.rehydrationDone;
      DebugRegistry.I.sub = c;
      Map<String, Object?> reasons(Map<String, dynamic> r) =>
          {for (final n in r['nodes'] as List) n['node']: n['off_reason']};
      expect(reasons(await call('GET', '/subs/s1/nodes')),
          {'net': 'off_by_default', 'A': null});
      expect(
          reasons(await call('POST', '/subs/s1/nodes',
              body: {'enabled': true, 'nodes': ['net']})),
          {'net': null, 'A': null});
      expect(
          reasons(await call('POST', '/subs/s1/nodes', body: {'enabled': false})),
          {'net': 'off_by_default', 'A': 'switched_off'});
    });

    test('незнакомое имя — 404, ничего не меняется', () async {
      await expectLater(
          call('POST', '/subs/s1/nodes', body: {'enabled': false, 'nodes': ['A', 'Z']}),
          throwsA(isA<NotFound>()));
      expect(on(await call('GET', '/subs/s1/nodes')), [true, true, true]);
    });

    test('build отвечает и до первой сборки', () async {
      final r = await call('GET', '/build');
      expect([r['built'], r['nodes'], r['route_final_missing']], [false, {}, null]);
    });
  });
}
