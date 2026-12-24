// 802 — `wait` у загрузки подписок: ответ после разбора, а не до загрузки.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/services/debug/context.dart';
import 'package:lxbox/services/debug/contract/errors.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/handlers/action.dart';
import 'package:lxbox/services/debug/handlers/action_params.dart';
import 'package:lxbox/services/debug/handlers/help.dart';
import 'package:lxbox/services/debug/handlers/subs.dart';
import 'package:lxbox/services/debug/handlers/vpn_wait.dart';
import 'package:lxbox/services/debug/serializers/subs.dart';
import 'package:lxbox/services/debug/transport/request.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/subscription/auto_updater.dart';

import '../../parser/engine_test_setup.dart';
import '../../storage_migration/golden_harness.dart';

void main() {
  setUpAll(loadEngineSections);
  late StorageSandbox box;
  late SubscriptionController sub;
  late Future<http.Response> Function() answer;
  late int hits;

  String body(int n) => [
        for (var i = 0; i < n; i++)
          'vless://u$i@h$i.example:443?type=ws&security=tls#N$i',
      ].join('\n');

  DebugRequest request(String path, Map<String, String> query, Object? body) =>
      DebugRequest.forTest(
          method: 'POST',
          path: path,
          query: query,
          body: body == null ? const [] : utf8.encode(jsonEncode(body)));

  Future<Map<String, dynamic>> call(String path,
      {Map<String, String> query = const {}, Object? body}) async {
    final ctx = DebugContext(
        registry: DebugRegistry.I, appStartedAt: DateTime.utc(2026, 12, 24));
    final req = request(path, query, body);
    final r = path.startsWith('/subs')
        ? await subsHandler(req, ctx)
        : await actionHandler(req, ctx);
    return jsonDecode(jsonEncode((r as JsonResponse).body))
        as Map<String, dynamic>;
  }

  late String id;
  setUp(() async {
    box = await StorageSandbox.create();
    sub = SubscriptionController();
    await sub.init();
    hits = 0;
    answer = () async => http.Response(body(1), 200);
    sub.httpClientForTesting = MockClient((_) {
      hits++;
      return answer();
    });
    DebugRegistry.I.sub = sub;
    DebugRegistry.I.autoUpdater = AutoUpdater(sub);
    id = (await call('/subs', body: {'input': 'https://p.example/sub'}))['id']
        as String;
  });
  tearDown(() async {
    DebugRegistry.I.sub = null;
    DebugRegistry.I.autoUpdater?.dispose();
    DebugRegistry.I.autoUpdater = null;
    await box.dispose();
  });

  Future<http.Response> slow(int n) => Future.delayed(
      const Duration(milliseconds: 150), () => http.Response(body(n), 200));

  test('одна подписка: без wait — до загрузки, с wait — после разбора',
      () async {
    answer = () => slow(3);
    expect(await call('/subs/$id/refresh'),
        {'ok': true, 'action': 'subs-refresh', 'id': id});
    expect(sub.entries.single.nodeCount, 1);
    // Уже загружается: второго запроса нет, ответ — когда кончится первая.
    final r = await call('/subs/$id/refresh', query: {'wait': 'true'});
    expect([r['nodes_count'], r['last_update_status'], r['changed'], hits],
        [3, 'ok', true, 2]);
    expect(r['last_update_at'], isNotNull);
    // Без своего имени — то, что человек видит в списке.
    expect(r['title'], 'p.example');
    final shown = serializeSubEntry(sub.entries.single, reveal: false);
    expect([shown['title'], shown['shown_as']], ['', 'p.example']);
    final again = await call('/subs/$id/refresh', body: {'wait': true});
    expect([again['changed'], hits], [false, 3]);
  });

  test('не загрузилась — ошибка, прежние серверы названы', () async {
    answer = () async => http.Response('no', 404);
    await expectLater(
        call('/subs/$id/refresh', query: {'wait': '30'}),
        throwsA(isA<UpstreamError>().having((e) => e.message, 'message',
            allOf(contains('the previous servers stay: 1'), contains('404')))));
    // Причина названа, адрес подписки в ней — нет.
    answer = () async => throw http.ClientException(
        'broken', Uri.parse('https://p.example/sub?token=SECRET'));
    await expectLater(
        call('/subs/$id/refresh', query: {'wait': '30'}),
        throwsA(isA<UpstreamError>().having((e) => e.message, 'message',
            allOf(contains('broken'), isNot(contains('SECRET'))))));
  });

  test('не успела — «ещё идёт», загрузка доходит до конца', () async {
    final go = Completer<http.Response>();
    answer = () => go.future;
    await expectLater(
        call('/subs/$id/refresh', query: {'wait': '1'}),
        throwsA(isA<StillLoading>()
            .having((e) => [e.status, e.code], 'код', [504, 'still_loading'])));
    go.complete(http.Response(body(2), 200));
    for (var i = 0; i < 100 && sub.entries.single.nodeCount != 2; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(sub.entries.single.nodeCount, 2);
  });

  test('все подписки: force из тела, итог по каждой', () async {
    // Срок обновления не подошёл: без force никого не грузит, и это видно.
    final idle = await call('/action/refresh-subs', query: {'wait': 'true'});
    expect([idle['force'], idle['loaded'], idle['skipped']], [false, isEmpty, 1]);
    answer = () => slow(4);
    final r = await call('/action/refresh-subs',
        body: {'force': true, 'wait': true});
    expect([r['force'], r['changed'], r['failed'], r['skipped']],
        [true, 1, 0, 0]);
    expect((r['loaded'] as List).single,
        allOf(containsPair('id', id), containsPair('nodes_count', 4)));
    // Без wait ответ прежний, а force из тела не теряется.
    expect(await call('/action/refresh-subs', body: {'force': true}),
        {'ok': true, 'action': 'refresh-subs', 'force': true});
    await Future<void>.delayed(const Duration(milliseconds: 40));
    await expectLater(
        call('/action/refresh-subs', query: {'wait': 'true'}),
        throwsA(isA<Conflict>())); // идёт прежний проход
    await Future<void>.delayed(const Duration(milliseconds: 400));
  });

  test('негодное — 400', () async {
    for (final (path, body) in [
      ('/subs/$id/refresh', {'wait': 0}),
      ('/subs/$id/refresh', {'wait': 61}),
      ('/subs/$id/refresh', {'force': true}),
      ('/action/refresh-subs', {'wait': 'soon'}),
      ('/action/refresh-subs', {'force': 'maybe'}),
    ]) {
      await expectLater(call(path, body: body), throwsA(isA<BadRequest>()),
          reason: '$path $body');
    }
  });

  test('проход по всем: отказала часть — видно какая; отказали все — ошибка',
      () async {
    await call('/subs', body: {'input': 'https://q.example/sub'});
    sub.httpClientForTesting = MockClient((r) async => r.url.host == 'q.example'
        ? http.Response('no', 404)
        : http.Response(body(2), 200));
    final r = await call('/action/refresh-subs',
        query: {'force': 'true', 'wait': 'true'});
    expect([r['ok'], r['failed']], [true, 1]);
    expect([
      for (final x in r['loaded'] as List) (x as Map)['last_update_status'],
    ], ['ok', 'failed']);
    answer = () async => http.Response('no', 404);
    sub.httpClientForTesting = MockClient((_) => answer());
    await expectLater(
        call('/action/refresh-subs', query: {'force': 'true', 'wait': 'true'}),
        throwsA(isA<UpstreamError>()));
  });

  test('проход по всем: лишнее в теле не мешает, но названо', () async {
    expect(await call('/action/refresh-subs', body: {'force': false, 'x': 1}), {
      'ok': true, 'action': 'refresh-subs', 'force': false, 'ignored': ['x'], //
    });
    await Future<void>.delayed(const Duration(milliseconds: 40));
    final r = await call('/action/refresh-subs',
        query: {'wait': 'true'}, body: ['force']);
    expect(r['ignored'], ['the body: not a JSON object']);
  });

  test('параметры /action из тела: известные из справки, адрес главнее', () {
    List<Object> of(String path, Object? body,
        [Map<String, String> query = const {}]) {
      final p = actionParams(request(path, query, body));
      return [p.req.query, p.ignored];
    }

    expect(of('/action/reload-vpn', {'wait': 30, 'foo': 1, 'bar': null}),
        [{'wait': '30'}, ['foo', 'bar']]);
    expect(of('/action/reload-vpn', {'wait': 30}, {'wait': '5'}),
        [{'wait': '5'}, isEmpty]);
    expect(of('/action/switch-node', {'tag': '🇩🇪 A&B', 'group': ['x']}),
        [{'tag': '🇩🇪 A&B'}, ['group']]);
    // Тело — сам конфиг.
    expect(of('/action/check-config', {'outbounds': []}), [isEmpty, isEmpty]);
    expect(vpnWaitBudget(request('/action/reload-vpn', {}, {'wait': 30})),
        const Duration(seconds: 30));
  });

  test('удаление: параметры из тела не теряются, непонятое — отказ', () {
    DebugRequest del(String path, Object? body,
            [Map<String, String> query = const {}]) =>
        deleteParams(DebugRequest.forTest(
            method: 'DELETE',
            path: path,
            query: query,
            body: body == null ? const [] : utf8.encode(jsonEncode(body))));
    // Без этого папка удалялась вместе с серверами.
    expect(del('/folders/x', {'keep_servers': true}).qBool('keep_servers'), isTrue);
    expect(del('/directions/vpn-2', {'target': 'vpn-3'}).q('target'), 'vpn-3');
    expect(del('/subs/x', {'target': 'a'}, {'target': 'b'}).q('target'), 'b');
    expect(del('/folders/x/members/0', {'rebuild': true}).qBool('rebuild'), isTrue);
    for (final (path, body) in [
      ('/folders/x', {'keep': true}),
      ('/folders/x', {'keep_servers': [true]}),
      ('/workspaces/x', {'force': true}),
    ]) {
      expect(
          () => del(path, body),
          throwsA(isA<BadRequest>().having((e) => e.message, 'message',
              allOf(startsWith('nothing was deleted: '),
                  contains((body as Map).keys.single as String)))),
          reason: path);
    }
    // Своё тело читает сам вызов.
    expect(del('/wifi_history', {'ssid': 'a'}).query, isEmpty);
  });

  test('каждый параметр, который читает /action, назван в справке', () {
    final source = File('lib/services/debug/handlers/action.dart')
        .readAsStringSync();
    final read = {
      for (final m in RegExp(
              r"(?:req\.q\w*|requiredQuery)\(\s*'(\w+)'|req\.query\['(\w+)'\]")
          .allMatches(source))
        m[1] ?? m[2]!,
    };
    final named = {
      for (final m in RegExp(r"'(/action/[\w-]+)' =>").allMatches(source))
        ...helpParamsOf('POST', m[1]!),
    };
    expect(read.length, greaterThan(8));
    expect(read.difference(named), isEmpty);
  });

  test('предел запроса растёт на время ожидания', () {
    int extra(String path, {Map<String, String> query = const {}, Object? body}) =>
        vpnWaitBudget(request(path, query, body)).inSeconds;
    expect([
      extra('/subs/x/refresh'),
      extra('/subs/x/refresh', query: {'wait': 'true'}),
      extra('/subs/x/refresh', body: {'wait': 20}),
      extra('/action/refresh-subs', query: {'wait': '60'}),
      extra('/action/refresh-subs', query: {'wait': 'x'}),
      extra('/subs/x', query: {'wait': 'true'}),
      extra('/action/reload-vpn', query: {'wait': '30'}),
    ], [0, 45, 20, 60, 0, 0, 30]);
  });
}
