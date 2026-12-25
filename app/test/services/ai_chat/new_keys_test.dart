// Задача 822 — новый ключ в чате: на сервер уходит метка, сам ключ — нет.
// Путь настоящий: контроллер, исполнитель пачек, маршруты Debug API; подставной
// только сервер.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/services/ai_chat/batch_runner.dart';
import 'package:lxbox/services/ai_chat/chat_client.dart';
import 'package:lxbox/services/ai_chat/chat_controller.dart';
import 'package:lxbox/services/ai_chat/chat_store.dart';
import 'package:lxbox/services/ai_chat/secret_labels.dart';
import 'package:lxbox/services/app_log.dart';
import 'package:lxbox/services/debug/debug_registry.dart';

import '../../contract_paths.dart';
import '../assistant/assistant_fixtures.dart';

void main() {
  setUpAll(loadTestRegistry);

  test('закрытый ключ и UUID — метками, открытый — как есть', () async {
    await setUpTempStorage();
    final dir = await Directory.systemTemp.createTemp('ai_keys_');
    DebugRegistry.I
      ..home = HomeController()
      ..sub = SubscriptionController();
    final sent = <String>[];
    late AiSecretLabels labels;
    Map<String, Object?> run(Object body) => {
          'items': [
            {
              'type': 'run',
              'id': 'b1',
              'calls': [
                {
                  'label': 'New key',
                  'method': 'POST',
                  'api': '/diagnostics/keys',
                  'body': body,
                },
              ],
            },
          ],
          'done': false,
        };
    final replies = [
      run({'kind': 'wireguard'}),
      run({'kind': 'uuid'}),
      {
        'items': [
          {'type': 'text', 'text': 'done'},
        ],
        'done': true,
      },
    ];
    final store = AiChatStore(dir);
    final chat = AiChatController(
      client: AiChatClient(
        client: () => MockClient((req) async {
          if (req.url.path != '/v1/chat') return http.Response('{"ok":true}', 200);
          sent.add(req.body);
          return http.Response.bytes(
              utf8.encode(jsonEncode({'v': 1, ...replies.removeAt(0)})), 200);
        }),
      ),
      store: () async => store,
      turnStatisticsOn: () async {},
      runner: (l, collect) =>
          AiBatchRunner(labels: labels = l, collectSecrets: collect),
    );
    addTearDown(() async {
      await chat.saved;
      chat.dispose();
      DebugRegistry.I.home?.dispose();
      DebugRegistry.I.sub?.dispose();
      DebugRegistry.I
        ..home = null
        ..sub = null;
      await dir.delete(recursive: true);
    });
    await store.write(AiChatDeviceState(
        token: 't' * 43, active: true, permissions: const AiPermissions()));
    await chat.open();
    await chat.send('make a key');

    expect(replies, isEmpty);
    Map answer(int i) => ((((jsonDecode(sent[i]) as Map)['events'] as List)
        .single as Map)['results'] as List).single['body'] as Map;
    final keys = answer(1), id = answer(2);
    final label = RegExp(r'^\S+KEY\d+\S+$');
    expect(keys['private_key'], matches(label));
    expect(base64.decode(keys['public_key'] as String), hasLength(32));
    expect(id['uuid'], matches(label));

    // Настоящие значения знает только телефон; их нет ни в одном запросе, ни
    // в журнале.
    final real = [
      labels.restoreBody(keys['private_key']) as String,
      labels.restoreBody(id['uuid']) as String,
    ];
    expect([base64.decode(real[0]).length, real[1].length], [32, 36]);
    final log = [for (final e in AppLog.I.entries) e.message].join('\n');
    for (final secret in real) {
      expect(sent.join('\n'), isNot(contains(secret)));
      expect(log, isNot(contains(secret)));
    }
  });
}
