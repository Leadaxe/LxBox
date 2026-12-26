// Задача 822 — `/diagnostics/time…exits`: поля ответа, VPN выключен, обход не
// меняет выбор сервера.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/services/debug/context.dart';
import 'package:lxbox/services/debug/contract/errors.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/handlers/net_tools.dart';
import 'package:lxbox/services/debug/transport/request.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/debug/transport/server.dart';
import 'package:lxbox/services/diagnostics/exact_time.dart';
import 'package:lxbox/services/diagnostics/rule_set_search.dart'
    show unnamedRuleRe;
import 'package:lxbox/services/diagnostics/tool_runs.dart' show appOutsideVpn;
import 'package:lxbox/vpn/platform_channels.dart';

import '../../parser/engine_test_setup.dart';
import '../assistant/assistant_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadEngineSections);
  const methods = MethodChannel(PlatformChannels.methods);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Map<String, Object? Function(Map args)> native;
  late List<String> calls;

  Future<Map<String, dynamic>> call(String method, String path,
      {Object? body, Map<String, String> query = const {}}) async {
    final r = await buildDebugRouter().handle(
      DebugRequest.forTest(
        method: method,
        path: '/diagnostics/$path',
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
    native = {'getVpnStatus': (_) => 'Started'};
    messenger.setMockMethodCallHandler(methods, (c) async {
      calls.add(c.method);
      return native[c.method]?.call(c.arguments as Map? ?? const {});
    });
    DebugRegistry.I.home = HomeController()
      ..debugSeedNodeState(group: 'vpn-1', activeNode: 'b')
      ..debugSetConfigRaw(jsonEncode({
        'outbounds': [
          {'type': 'selector', 'tag': 'vpn-1', 'outbounds': ['a', 'b']},
          {'type': 'vless', 'tag': 'a'},
          {'type': 'vless', 'tag': 'b'},
          {'type': 'direct', 'tag': 'direct-out'},
        ],
      }));
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(methods, null);
    DebugRegistry.I.home?.dispose();
    DebugRegistry.I.home = null;
  });

  test('time: поля и совет', () async {
    final was = exactTimeCheck;
    addTearDown(() => exactTimeCheck = was);
    late List<NtpServer> asked;
    exactTimeCheck = (s) async {
      asked = s;
      return ExactTimeResult(
          deviceTime: DateTime.utc(2026, 12, 26, 11, 3, 7, 120),
          offset: const Duration(milliseconds: -42180),
          precision: const Duration(milliseconds: 12),
          source: ExactTimeSource.ntp,
          server: 'time.x');
    };
    final r = await call('GET', 'time', query: {'server': 'time.x:1123'});
    expect(asked, [(host: 'time.x', port: 1123)]);
    expect([r['outcome'], r['offset_ms'], r['precision_ms'], r['source']],
        ['ok', -42180, 12, 'ntp']);
    expect([r['limit_ms'], r['within_limit'], r['advice']],
        [30000, false, isNotEmpty]);
    expect(DateTime.parse('${r['device_time']}').toUtc(),
        DateTime.utc(2026, 12, 26, 11, 3, 7, 120));
    expect(r['exact_time'], matches(RegExp(r'^2026-12-2\dT\d\d:\d\d:49\.300[+-]\d\d:\d\d$')));

    exactTimeCheck = (_) async =>
        ExactTimeResult(deviceTime: DateTime.utc(2026), error: 'no answer');
    final bad = await call('GET', 'time');
    expect([bad['outcome'], bad['exact_time'], bad['offset_ms'], bad['within_limit']],
        ['failed', null, null, null]);
  });

  test('keys: пара, открытый по закрытому, UUID, неверное', () async {
    final k = await call('POST', 'keys', body: {'kind': 'wireguard'});
    expect(k.keys, ['kind', 'private_key', 'public_key']);
    expect(
        await call('POST', 'keys',
            body: {'kind': 'wireguard', 'private_key': k['private_key']}),
        {'kind': 'wireguard', 'public_key': k['public_key']});
    expect((await call('POST', 'keys', body: {'kind': 'uuid'})).keys, ['kind', 'uuid']);
    for (final b in [
      {'kind': 'rsa'},
      {'kind': 'uuid', 'private_key': 'x'},
      {'kind': 'wireguard', 'private_key': 'x'},
    ]) {
      await expectLater(
          call('POST', 'keys', body: b), throwsA(isA<BadRequest>()));
    }
  });

  test('VPN выключен: обход — только напрямую', () async {
    native = {'getVpnStatus': (_) => 'Stopped'};
    // Подставной HttpClient биндинга отвечает 400 — сайт «достигнут».
    final exits = await call('POST', 'exits', body: {'url': 'x.com'});
    expect([exits['outcome'], exits['complete'], exits['results']],
        ['vpn_off', false, isEmpty]);
    expect((exits['direct'] as Map)['http_status'], 400);
    expect(exits['not_checked'], unorderedEquals(['a', 'b']));
    expect(calls, isNot(contains('ccConnectionTestOnce')));
  });

  test('обход: через теги, выбор сервера не трогается', () async {
    native['ccConnectionTestOnce'] = (a) => {
          'stages': [
            if (a['tag'] == 'b')
              {'event': 'stage', 'id': 1, 'kind': 'tcp_connect', 'result': 2, 'error': 'refused'},
          ],
          'result': a['tag'] == 'b'
              ? {'event': 'result', 'root_cause': 1, 'elapsed_ms': 4}
              : {'event': 'result', 'http_status': 200, 'elapsed_ms': 9},
        };
    final r = await call('POST', 'exits',
        body: {'url': 'x.com', 'exits': ['a', 'b']});
    expect([r['outcome'], r['complete'], r['url']], ['ok', true, 'https://x.com/']);
    expect(r['results'], [
      {'exit': 'a', 'outcome': 'ok', 'failed_stage': '', 'error': '', 'http_status': 200, 'elapsed_ms': 9},
      {'exit': 'b', 'outcome': 'failed', 'failed_stage': 'connect', 'error': 'refused', 'http_status': null, 'elapsed_ms': 4},
    ]);
    expect(r['summary'],
        {'total': 2, 'checked': 2, 'opened': 1, 'refused': 0, 'failed': 1, 'not_checked': 0});
    expect(r['direct'], {
      'outcome': 'not_asked', 'failed_stage': '', 'error': '',
      'http_status': null, 'elapsed_ms': null, //
    });
    final asked = await call('POST', 'exits',
        body: {'url': 'x.com', 'exits': ['a'], 'direct': true});
    expect((asked['direct'] as Map)['http_status'], 200);
    // Ядру — только сами проверки: ни выбора, ни замера группы.
    expect(calls.toSet().difference({'getVpnStatus', 'ccConnectionTestOnce'}),
        isEmpty);
    expect(DebugRegistry.I.home!.state.activeInGroup, 'b');
    await expectLater(call('POST', 'exits', body: {'url': 'x.com', 'exits': ['nope']}),
        throwsA(isA<NotFound>()));
    await expectLater(
        call('POST', 'exits', body: {'url': 'x.com', 'direction': 'nope'}),
        throwsA(isA<NotFound>()));
  });

  test('rule-sets: набор из конфига, правило без имени так и названо', () async {
    native = {'getVpnStatus': (_) => 'Stopped'};
    DebugRegistry.I.home!.debugSetConfigRaw(jsonEncode({
      'route': {
        'rule_set': [
          {
            'type': 'inline',
            'tag': 'lan',
            'rules': [
              {'ip_cidr': ['10.0.0.0/8'], 'port': 443},
            ],
          },
          {'type': 'local', 'tag': 'gone', 'path': '/nope/gone.srs'},
        ],
        'rules': [
          {'action': 'sniff'},
          {'rule_set': ['lan'], 'action': 'reject'},
        ],
      },
    }));
    final r = await call('POST', 'rule-sets', body: {'target': '10.1.2.3'});
    expect(r['matches'], [
      {
        'rule_set': 'lan', 'updated_at': null, 'matched_by': 'ip',
        'ip': '10.1.2.3', 'conditional': true,
        'rules': [
          {'name': 'unnamed rule (route[1])', 'enabled': true, 'action': 'reject', 'direction': null},
        ],
      },
    ]);
    // На экране у такого правила слова, а не место в конфиге.
    expect(unnamedRuleRe.hasMatch('unnamed rule (route[1])'), isTrue);
    expect([for (final s in r['not_checked'] as List) (s as Map)['reason']],
        everyElement('not_downloaded'));
    expect([r['kind'], r['dns_error']], ['ip', '']);
  });

  test('dns: при включённом VPN сеть телефона — только по просьбе', () async {
    native['systemDnsQuery'] = (_) => {'server': 's', 'error': 'x'};
    Map system(Map r) => (r['answers'] as List).first as Map;
    final body = {'name': 'x.com', 'types': ['MX'], 'server': '127.0.0.1:9'};
    expect(system(await call('POST', 'dns', body: body)), {
      'source': 'system', 'server': null, 'outcome': 'not_asked',
      'elapsed_ms': null, 'intercepted': false, 'records': isEmpty,
      'empty': isEmpty, 'failed': isEmpty, 'error': '', //
    });
    expect(calls, isNot(contains('systemDnsQuery')));
    expect(system(await call('POST', 'dns', body: {...body, 'system': true}))['outcome'],
        'failed');
    native['getVpnStatus'] = (_) => 'Stopped';
    expect(system(await call('POST', 'dns', body: body))['outcome'], 'failed');
  });

  test('L×Box вне VPN: список приложений или нет туннеля', () {
    bool of(Map<String, Object?> tun) =>
        appOutsideVpn({'inbounds': [{'type': 'tun', ...tun}]});
    const own = 'com.leadaxe.lxbox';
    expect([
      of({}), of({'include_package': ['a']}), of({'include_package': ['a', own]}),
      of({'exclude_package': ['a']}), of({'exclude_package': [own]}),
      appOutsideVpn({'inbounds': [{'type': 'mixed'}]}),
    ], [false, true, false, false, true, true]);
  });

  test('неверные параметры — 400', () async {
    for (final (path, body) in <(String, Object)>[
      ('rule-sets', {'target': ''}),
      ('dns', {'name': 'x.com', 'types': ['ANY']}),
      ('dns', {'name': 'x.com', 'server': 'dns'}),
      ('whois', {'target': 'a b'}),
      ('exits', {'url': 'x.com', 'limit': 101}),
      ('exits', {'url': 'x.com', 'direct': 'yes'}),
    ]) {
      await expectLater(call('POST', path, body: body),
          throwsA(isA<BadRequest>()), reason: '$path $body');
    }
  });
}
