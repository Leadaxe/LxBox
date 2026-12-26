// Задача 822 — новый ключ в чате: на сервер уходит метка, сам ключ — нет.
// Путь настоящий: контроллер, исполнитель пачек, маршруты Debug API; подставной
// только сервер.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/tunnel_status.dart';
import 'package:lxbox/screens/ai_chat/ai_chat_text.dart';
import 'package:lxbox/screens/ai_chat/ai_chat_transcript.dart';
import 'package:lxbox/services/ai_chat/batch_runner.dart';
import 'package:lxbox/services/ai_chat/chat_client.dart';
import 'package:lxbox/services/ai_chat/chat_controller.dart';
import 'package:lxbox/services/ai_chat/chat_store.dart';
import 'package:lxbox/services/ai_chat/secret_labels.dart';
import 'package:lxbox/services/ai_chat/step_guard.dart';
import 'package:lxbox/services/app_log.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/settings_storage.dart';

import '../../contract_paths.dart';
import '../assistant/assistant_fixtures.dart';

/// Приложение под откатом — подставное: снимки и VPN тут ни при чём.
class _System extends AiStepSystem {
  @override
  Future<void> take(String name) async {}
  @override
  Future<String?> restore(String name) async => null;
  @override
  Future<void> delete(String name) async {}
  @override
  Future<bool> has(String name) async => true;
  @override
  Future<bool> applied({bool wait = true}) async => true;
  @override
  Future<AiVpnMark> vpnMark() async =>
      (reloadsSent: 0, reloadsDone: 0, status: TunnelStatus.connected);
  @override
  Future<bool> vpnLeftOff(Object? starts) async => false;
  @override
  Future<bool> vpnSettled(AiVpnMark mark, {bool starting = false}) async =>
      false;
  @override
  Future<T> watched<T>(
          Future<T> Function() body, void Function() onEdit) async =>
      body();
  @override
  Future<bool> hasNetwork() async => true;
  @override
  Future<String> fingerprint() async => 'same';
}

void main() {
  setUpAll(loadTestRegistry);

  test('создали ключ → добавили сервер: на сервер чата ушла только метка',
      () async {
    await setUpTempStorage();
    final dir = await Directory.systemTemp.createTemp('ai_keys_');
    final sub = SubscriptionController();
    await sub.init();
    DebugRegistry.I
      ..home = HomeController()
      ..sub = sub;
    final sent = <String>[];
    late AiSecretLabels labels;

    Map answer(int i) => ((((jsonDecode(sent[i]) as Map)['events'] as List)
        .single as Map)['results'] as List).single as Map;
    Map<String, Object?> run(String api, Object body) => {
          'items': [
            {
              'type': 'run',
              'id': 'b${sent.length}',
              'calls': [
                {'label': 'Step', 'method': 'POST', 'api': api, 'body': body},
              ],
            },
          ],
          'done': false,
        };
    // Ответы помощника: следующий строится по присланной ему метке.
    final replies = <Map<String, Object?> Function()>[
      () => run('/diagnostics/keys', {'kind': 'wireguard'}),
      () => run('/diagnostics/keys', {'kind': 'uuid'}),
      () => run('/subs', {
            'input': 'vless://${(answer(2)['body'] as Map)['uuid']}'
                '@new.example.com:443?security=tls#New',
          }),
      () => {
            'items': [
              {
                'type': 'text',
                'text': 'Your UUID: ${(answer(2)['body'] as Map)['uuid']}',
              },
            ],
            'done': true,
          },
    ];
    final store = AiChatStore(dir);
    final chat = AiChatController(
      system: _System(),
      times: const AiGuardTimes(
        pingEvery: Duration(milliseconds: 2),
        pingFor: Duration(milliseconds: 10),
        networkEvery: Duration(milliseconds: 2),
        networkFor: Duration(milliseconds: 10),
        lateEvery: Duration(milliseconds: 20),
        vpnGrace: Duration(milliseconds: 2),
      ),
      client: AiChatClient(
        client: () => MockClient((req) async {
          if (req.url.path != '/v1/chat') return http.Response('{"ok":true}', 200);
          sent.add(req.body);
          return http.Response.bytes(
              utf8.encode(jsonEncode({'v': 1, ...replies.removeAt(0)()})), 200);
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
      sub.dispose();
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

    final keys = answer(1)['body'] as Map, id = answer(2)['body'] as Map;
    final label = RegExp(r'^\S+KEY\d+\S+$');
    expect(keys['private_key'], matches(label));
    expect(base64.decode(keys['public_key'] as String), hasLength(32));
    expect(id['uuid'], matches(label));
    expect([keys['note'], id['note']], [kAiNewKeyNote, kAiNewKeyNote]);
    expect(answer(3)['status'], 201);

    // Настоящие значения знает только телефон: нет ни в запросах, ни в журнале.
    final private = labels.restoreBody(keys['private_key']) as String;
    final uuid = labels.restoreBody(id['uuid']) as String;
    expect([base64.decode(private).length, uuid.length], [32, 36]);
    final log = [for (final e in AppLog.I.entries) e.message].join('\n');
    for (final secret in [private, uuid]) {
      expect(sent.join('\n'), isNot(contains(secret)));
      expect(log, isNot(contains(secret)));
    }

    // В сервере, в ответе помощника и в раскрытом шаге — одно и то же значение.
    expect(jsonEncode(await SettingsStorage.exportRaw()), contains(uuid));
    final said = chat.entries.whereType<AiAnswerEntry>().last;
    expect(aiPresent(said.labels, said.text), 'Your UUID: $uuid');
    final step = chat.entries.whereType<AiRunEntry>().first;
    final shown = aiPresent(step.labels, (await chat.stepAnswer(step, 0))!);
    expect(shown, contains(private));
    expect(shown, contains(keys['public_key'] as String));

    // Метка прежняя и у ключа, который стоит в сервере; карточка говорит, что
    // он созданный; в копии разговора значения нет.
    expect(labels.mask({'uuid': uuid}), {'uuid': id['uuid']});
    final use = labels.usesOf('/subs', {'uuid': id['uuid']}).single.secret;
    expect([use.created, aiSecretName(use)], [true, 'new, made in this chat']);
    expect(aiChatTranscript(chat), isNot(contains(uuid)));

    // Перезапуск: признак на месте. Прошлая сборка читает те же пять полей.
    final saved = jsonDecode(jsonEncode(labels.toJson())) as Map<String, dynamic>;
    expect(aiPresent(AiSecretLabels.fromJson(saved), said.text),
        'Your UUID: $uuid');
    final row = (saved['secrets'] as List)
        .cast<List>()
        .firstWhere((s) => s[0] == uuid);
    expect([row.length, row[3], row[4], row[5]], [6, isA<List>(), isA<int>(), true]);
  });

  test('чужой UUID в ответе созданным не считается', () {
    final labels = AiSecretLabels();
    const uuid = '11111111-2222-4333-8444-555555555555';
    final masked = '${(labels.mask({'uuid': uuid}) as Map)['uuid']}';
    expect(aiPresent(labels, masked), isNot(contains(uuid)));
  });

  testWidgets('под ответом — кнопка, которая копирует сам ключ', (t) async {
    final labels = AiSecretLabels();
    const uuid = '99999999-2222-4333-8444-555555555555';
    labels.addCreated(uuid);
    final copied = <Object?>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') copied.add((c.arguments as Map)['text']);
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: AiChatText(aiPresent(labels, 'Key ${labels.maskText(uuid)}')))));
    await t.tap(find.text('Copy key'));
    await t.pump();
    expect(copied, [uuid]);
  });
}
