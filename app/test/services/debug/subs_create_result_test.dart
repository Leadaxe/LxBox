// 802 — ответ `POST /subs` говорит, что пришло по адресу: 201 значит «адрес
// сохранён», серверов по нему может и не быть.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/services/debug/context.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/handlers/subs.dart';
import 'package:lxbox/services/debug/transport/request.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/settings_storage.dart';

import '../../parser/engine_test_setup.dart';
import '../../storage_migration/golden_harness.dart';

void main() {
  setUpAll(loadEngineSections);
  late StorageSandbox box;
  late SubscriptionController sub;

  setUp(() async {
    box = await StorageSandbox.create();
    sub = SubscriptionController();
    await sub.init();
    DebugRegistry.I.sub = sub;
  });
  tearDown(() async {
    DebugRegistry.I.sub = null;
    await box.dispose();
  });

  Future<Map<String, dynamic>> call(String method, String path,
      [Object? body]) async {
    final r = await subsHandler(
      DebugRequest.forTest(
          method: method,
          path: path,
          body: body == null ? const [] : utf8.encode(jsonEncode(body))),
      DebugContext(
          registry: DebugRegistry.I, appStartedAt: DateTime.utc(2026, 12, 23)),
    );
    return jsonDecode(jsonEncode((r as JsonResponse).body))
        as Map<String, dynamic>;
  }

  test('подписка не вошла целиком — сказано, сколько в ней и почему', () async {
    final was = SettingsStorage.nodeBudget.value;
    addTearDown(() => SettingsStorage.nodeBudget.value = was);
    await SettingsStorage.setNodeBudget(SettingsStorage.nodeBudgetMin);
    const kept = SettingsStorage.nodeBudgetMin;
    sub.httpClientForTesting = MockClient((_) async => http.Response(
        [
          for (var i = 0; i < kept + 4; i++)
            'vless://u$i@h$i.example:443?type=ws&security=tls#N$i',
        ].join('\n'),
        200));
    final r = await call(
        'POST', '/subs', {'input': 'https://provider.example/big'});
    expect((r['nodes_count'], r['nodes_total']), (kept, kept + 4));
    expect(r['nodes_cut'], contains('only $kept of ${kept + 4} servers'));
    final one = await call('GET', '/subs/${r['id']}');
    expect(one['nodes_total'], kept + 4);
    // Прочитанное принимается обратно.
    await call('PATCH', '/subs/${r['id']}', one);
  });

  for (final (name, url, answer, count, status, problem) in [
    (
      'подписка',
      'https://provider.example/sub',
      http.Response('vless://u1@h1.example:443?type=ws&security=tls#A', 200),
      1,
      'ok',
      null,
    ),
    (
      'набор правил',
      'https://provider.example/list/telegram.srs?x=1',
      http.Response.bytes([0x53, 0x52, 0x53, 1, 2, 3, 0xff], 200),
      0,
      'failed',
      'srs_url',
    ),
    (
      'страница сайта',
      'https://provider.example/page',
      http.Response('<!doctype html><html><body>x</body></html>', 200),
      0,
      'failed',
      'web page',
    ),
    (
      'сервер ответил ошибкой',
      'https://provider.example/gone',
      http.Response('no', 404),
      0,
      'failed',
      '',
    ),
  ]) {
    test(name, () async {
      sub.httpClientForTesting = MockClient((_) async => answer);
      final r = await call('POST', '/subs', {'input': url});
      expect([r['nodes_count'], r['last_update_status']], [count, status],
          reason: '$r');
      final got = await call('GET', '/subs/${r['id']}');
      expect(got['problem'], r['problem']);
      if (problem == null) {
        expect(r.containsKey('problem'), isFalse);
        return;
      }
      expect(r['problem'], allOf(isNotEmpty, contains(problem)));
      // Прочитанное можно отправить обратно.
      await call('PATCH', '/subs/${r['id']}', got);
    });
  }
}
