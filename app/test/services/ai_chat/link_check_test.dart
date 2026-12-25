// ignore_for_file: depend_on_referenced_packages

// 802 — «Проверить»: сервер чата и своя модель, у каждого своя строка и путь.
import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lxbox/services/ai_chat/chat_client.dart';
import 'package:lxbox/services/ai_chat/link_check.dart';
import 'package:lxbox/services/ai_chat/model_path.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('сервер', () {
    const at = (server: 'https://main.example', relay: 'https://backup.example/x');

    /// Ответы путей: `null` — обрыв.
    AiServerProbe probe({
      ({Duration after, bool ok})? main,
      ({Duration after, bool ok})? backup,
    }) {
      late AiServerProbe got;
      fakeAsync((async) {
        final client = AiChatClient(
          client: () => MockClient((r) async {
            final a = r.url.host == 'main.example' ? main : backup;
            if (a == null) throw const SocketException('cut');
            await Future<void>.delayed(a.after);
            return http.Response(a.ok ? '{"ok":true}' : '<html>', 200);
          }),
        );
        client.probe(at).then((r) => got = r);
        async.elapse(const Duration(seconds: 20));
      });
      return got;
    }

    ({Duration after, bool ok}) ok(int ms) =>
        (after: Duration(milliseconds: ms), ok: true);

    test('основной ответил, хотя запасной быстрее', () {
      final p = probe(main: ok(900), backup: ok(100));
      expect([p.ok, p.backup, p.url], [true, false, 'https://main.example/health']);
    });

    test('ответил только запасной', () {
      for (final main in [null, ok(6000), (after: Duration.zero, ok: false)]) {
        final p = probe(main: main, backup: ok(400));
        expect([p.ok, p.backup, p.url], [true, true, 'https://backup.example/x']);
      }
    });

    test('не ответил никто — адрес основной', () {
      final p = probe();
      expect([p.ok, p.backup, p.url], [false, false, 'https://main.example/health']);
    });
  });

  group('обе строки', () {
    late AiServerProbe server;
    late Map<String, Completer<AiModelPath>> paths;
    late int asked;
    late AiModelProbe answer;
    late AiLinkCheck check;

    const good = AiChatReply(check: {'ok': true, 'tools': true});
    const viaDirect = AiModelPath(AiPathKind.direct);
    const viaUs = AiModelPath(AiPathKind.exit,
        direction: 'vpn-1', directionName: 'Main', exit: 'US');

    setUp(() {
      server = const AiServerProbe(
          ok: true, url: 'server', took: Duration(milliseconds: 400));
      paths = {};
      asked = 0;
      answer = (reply: good, took: const Duration(seconds: 1), lostPath: null, askServer: false);
      check = AiLinkCheck(
        probeServer: () async => server,
        findPath: (url, _) => (paths[url] = Completer()).future,
      );
      addTearDown(check.dispose);
    });

    Future<void> run() => check.run(
        names: ['m'],
        askModel: (_) async {
          asked++;
          return answer;
        },
        modelUrl: 'google');

    test('всё работает, пути разные и приходят после результатов', () async {
      await run();
      expect([check.server!.ok, check.model!.reply.check?['ok'], check.running],
          [true, true, false]);
      expect([check.serverPath, check.modelPath], [null, null]);
      var told = 0;
      check.addListener(() => told++);
      paths['google']!.complete(viaUs);
      paths['server']!.complete(viaDirect);
      await pumpEventQueue();
      expect([check.serverPath!.kind, check.modelPath!.exit, told],
          [AiPathKind.direct, 'US', 2]);
    });

    test('нет сервера — модель не спрашивают, путь у строки есть', () async {
      server = const AiServerProbe(ok: false, url: 'server');
      await run();
      paths['server']!.complete(viaUs);
      await pumpEventQueue();
      expect([check.modelSkipped, check.model, asked, check.serverPath!.exit],
          [true, null, 0, 'US']);
      expect(paths.keys, ['server']);
    });

    test('несколько моделей: итог у каждой, по сервису — подошедшая', () async {
      final replies = {
        'a': const AiChatReply(
            errorCode: 'own_model_limit', error: {'model_status': 429}),
        'b': const AiChatReply(check: {'ok': true, 'tools': false}),
        'c': good,
        'd': const AiChatReply(
            errorCode: 'own_model_key', error: {'model_status': 401}),
        'e': good,
      };
      final order = <String>[];
      await check.run(
          names: replies.keys.toList(),
          askModel: (n) async {
            expect(check.asking, n);
            order.add(n);
            return (reply: replies[n]!, took: null, lostPath: null, askServer: false);
          },
          enough: (p) => p.reply.error['model_status'] == 401,
          modelUrl: 'x');
      expect(order, ['a', 'b', 'c', 'd']); // ключ не принят — дальше незачем
      expect([for (final n in order) AiLinkCheck.fits(check.models[n])],
          [false, false, true, false]);
      expect([check.model!.reply, check.asking], [good, null]);
    });

    test('нет Google — путь тот, которым запрос шёл', () async {
      answer = (
        reply: const AiChatReply(
            errorCode: 'own_model_failed', error: {'model_status': 0}),
        took: null,
        lostPath: Future.value(viaUs),
        askServer: false,
      );
      await run();
      await pumpEventQueue();
      expect([check.modelPath!.exit, paths.keys.toList()], ['US', ['server']]);
    });

    test('Google отказал — отказ и путь', () async {
      answer = (
        reply: const AiChatReply(
            errorCode: 'own_model_key', error: {'model_status': 401}),
        took: const Duration(milliseconds: 300),
        lostPath: null,
        askServer: false,
      );
      await run();
      paths['google']!.complete(viaDirect);
      await pumpEventQueue();
      expect([check.model!.reply.errorCode, check.modelPath!.kind],
          ['own_model_key', AiPathKind.direct]);
    });

    test('промокод — только сервер', () async {
      await check.run();
      expect([check.withModel, check.modelSkipped, check.model, check.server!.ok],
          [false, false, null, true]);
    });

    test('второе нажатие не запускает вторую; путь прошлой к новой не липнет',
        () async {
      final first = run();
      await run();
      await first;
      expect(asked, 1);
      final old = paths['google']!;
      await run();
      expect(asked, 2);
      old.complete(viaUs);
      await pumpEventQueue();
      expect(check.modelPath, isNull);
      // Ввод изменили — прошлый итог не о нём.
      check.clear();
      expect([check.server, check.model], [null, null]);
    });
  });
}
