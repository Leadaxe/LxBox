// ignore_for_file: depend_on_referenced_packages

// 802 — путь к серверу чата: сначала напрямую, через ретранслятор — когда не
// дошло или страна не обслуживается.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lxbox/services/ai_chat/chat_client.dart';

void main() {
  const at = (server: 'https://chat.example', relay: 'https://relay.example/exec');
  final token = 't' * 43;
  const ok = {'v': 1, 'items': <Object?>[], 'done': true};
  const region = {
    'v': 1,
    'error': {'code': 'region_unsupported', 'message': 'no'},
  };
  late List<String> path;
  late List<Map> bodies;
  late Object? direct; // null — обрыв
  late Object? relay;

  AiChatClient client() => AiChatClient(
        client: () => MockClient((req) async {
          path.add('${req.method} ${req.url.host}');
          if (req.url.host == 'chat.example') {
            if (direct == null) throw const SocketException('cut');
            return http.Response(
                direct is String ? direct! as String : jsonEncode(direct), 200);
          }
          if (req.url.host == 'relay.example') {
            expect(req.followRedirects, isFalse);
            expect(req.headers['authorization'], isNull);
            bodies.add(jsonDecode(req.body) as Map);
            return http.Response('', 302,
                headers: {'location': 'https://content.example/echo?x=1'});
          }
          if (relay == null) throw const SocketException('cut');
          return http.Response(jsonEncode(relay), 200);
        }),
      );

  setUp(() {
    path = [];
    bodies = [];
    direct = ok;
    relay = {'status': 200, 'body': ok};
  });

  test('напрямую дошло — ретранслятор не нужен', () async {
    expect((await client().chat(at, token, '{}'))!.done, isTrue);
    expect(path, ['POST chat.example']);
  });

  test('ошибка сервера с кодом — ответ, а не повод идти иначе', () async {
    direct = {
      'v': 1,
      'error': {'code': 'code_limit', 'message': 'm'},
    };
    expect((await client().chat(at, token, '{}'))!.errorCode, 'code_limit');
    expect(path, ['POST chat.example']);
  });

  for (final (name, value) in [
    ('обрыв', null),
    ('чужая страница', '<html>blocked</html>'),
    ('страна не обслуживается', region),
  ]) {
    test('$name — через ретранслятор, за ответом GET', () async {
      direct = value;
      final c = client();
      final r = await c.chat(at, token, '{"seq":3}');
      expect(r!.errorCode, isNull);
      expect(path,
          ['POST chat.example', 'POST relay.example', 'GET content.example']);
      expect(bodies.single, {
        'path': '/v1/chat',
        'token': token,
        'body': {'seq': 3},
      });
      // До конца разговора — сразу ретранслятором, новый снова пробует прямой.
      path.clear();
      await c.chat(at, token, '{}');
      expect(path, ['POST relay.example', 'GET content.example']);
      path.clear();
      c.onRelay = false;
      direct = ok;
      await c.chat(at, token, '{}');
      expect(path, ['POST chat.example']);
    });
  }

  test('раз перешёл на ретранслятор — до конца разговора им, хотя прямой путь '
      'ожил', () async {
    final c = client();
    await c.chat(at, token, '{}');
    direct = null;
    await c.chat(at, token, '{}');
    expect(c.onRelay, isTrue);
    path.clear();
    direct = ok;
    await c.chat(at, token, '{}');
    expect(path, ['POST relay.example', 'GET content.example']);
    c.onRelay = false; // новый разговор
    path.clear();
    await c.chat(at, token, '{}');
    expect(path, ['POST chat.example']);
  });

  test('код ответа сервера приходит внутри конверта', () async {
    direct = null;
    relay = {
      'status': 404,
      'body': {
        'v': 1,
        'error': {'code': 'code_invalid', 'message': 'm'},
      },
    };
    final r = await client().activate(at, code: 'A', token: token, app: {});
    expect(r!.errorCode, 'code_invalid');
    expect(bodies.single.containsKey('token'), isFalse);
  });

  test('обоими путями не дошло — связи нет', () async {
    direct = null;
    relay = {'status': 0, 'error': 'upstream unreachable'};
    expect(await client().chat(at, token, '{}'), isNull);
    relay = null;
    expect(await client().chat(at, token, '{}'), isNull);
  });

  test('страна не обслуживается ни одним путём — её ответ', () async {
    direct = region;
    relay = {'status': 403, 'body': region};
    expect((await client().chat(at, token, '{}'))!.errorCode,
        'region_unsupported');
  });

  group('разговор на ретрансляторе: прямой путь не спрашивается',
      () {
    late List<Object?> answers; // ответы ретранслятора по очереди
    AiChatClient c() => AiChatClient(
        relayRetries: const [
          Duration(milliseconds: 5),
          Duration(milliseconds: 5),
        ],
        client: () => MockClient((req) async {
              path.add(req.url.host.split('.').first);
              if (req.url.host == 'chat.example') {
                return http.Response(jsonEncode(region), 403);
              }
              final r = answers.removeAt(0);
              if (r == null) throw const SocketException('reset');
              return http.Response(jsonEncode({'status': 200, 'body': r}), 200);
            }));

    test('ретранслятор спрошен снова, отказ человеку не показан', () async {
      answers = [ok, null, ok, ok];
      final x = c();
      await x.chat(at, token, '{}');
      path.clear();
      expect((await x.chat(at, token, '{}'))!.errorCode, isNull);
      expect(path, ['relay', 'relay']);
      path.clear();
      await x.chat(at, token, '{}');
      expect(path, ['relay']);
    });

    test('так и не ответил — «нет связи», а не «страна»', () async {
      answers = [ok, null, null, null];
      final x = c();
      await x.chat(at, token, '{}');
      path.clear();
      expect(await x.chat(at, token, '{}'), isNull);
      expect(path, ['relay', 'relay', 'relay']);
    });

    test('проверка перед откатом: живой /health закрытого прямого адреса не '
        'считается, оборванный раз ретранслятор отвечает со второй попытки',
        () async {
      answers = [ok];
      var relayPings = 0;
      final x = AiChatClient(
          client: () => MockClient((req) async {
                if (req.url.path == '/health') {
                  return http.Response('{"ok":true}', 200);
                }
                if (req.url.host == 'chat.example') {
                  return http.Response(jsonEncode(region), 403);
                }
                if (req.method == 'GET') {
                  if (++relayPings == 1) throw const SocketException('reset');
                  return http.Response('{"ok":true}', 200);
                }
                return http.Response(
                    jsonEncode({'status': 200, 'body': answers.removeAt(0)}),
                    200);
              }));
      await x.chat(at, token, '{}');
      expect(await x.ping(at), isFalse);
      expect(await x.ping(at), isTrue);
    });

    test('и ретранслятор отказал по стране — отказ, без повторов', () async {
      answers = [ok, region];
      final x = c();
      await x.chat(at, token, '{}');
      path.clear();
      expect((await x.chat(at, token, '{}'))!.errorCode, 'region_unsupported');
      expect(path, ['relay']);
    });

    test('запрос ретранслятору потерялся: через срок он спрошен ещё раз',
        () async {
      var n = 0;
      final x = AiChatClient(
          otherPathAfter: const Duration(milliseconds: 30),
          client: () => MockClient((req) async {
                path.add(req.url.host.split('.').first);
                if (++n == 1) return Completer<http.Response>().future;
                return http.Response(
                    jsonEncode({'status': 200, 'body': ok}), 200);
              }))
        ..onRelay = true;
      expect((await x.chat(at, token, '{}'))!.done, isTrue);
      expect(path, ['relay', 'relay']);
    });

    test('ретранслятор молчит — конец тоже на 150 с', () {
      fakeAsync((time) {
        var silent = false;
        final x = AiChatClient(
            client: () => MockClient((req) async {
                  if (req.url.host == 'chat.example') {
                    return http.Response(jsonEncode(region), 403);
                  }
                  if (silent) return Completer<http.Response>().future;
                  return http.Response(
                      jsonEncode({'status': 200, 'body': ok}), 200);
                }));
        x.chat(at, token, '{}');
        time.elapse(const Duration(seconds: 1));
        silent = true;
        var ended = false;
        x.chat(at, token, '{}').then((r) => ended = r == null);
        time.elapse(const Duration(seconds: 149));
        expect(ended, isFalse);
        time.elapse(const Duration(seconds: 2));
        expect(ended, isTrue);
      });
    });

    test('новый разговор: один обрыв ретранслятора — ещё не отказ', () async {
      answers = [null, ok];
      final x = c();
      expect((await x.chat(at, token, '{}'))!.errorCode, isNull);
      expect([path, x.onRelay], [['chat', 'relay', 'relay'], true]);
    });

    test('ретранслятор не ответил ни разу — отказ по стране после повторов',
        () async {
      answers = [null, null, null];
      expect((await c().chat(at, token, '{}'))!.errorCode, 'region_unsupported');
      expect(path, ['chat', 'relay', 'relay', 'relay']);
    });

    test('отметку ставит только шаг разговора: не включение и не проверка',
        () async {
      answers = [
        {'v': 1, 'ok': true},
        ok, ok, //
      ];
      final x = c();
      await x.activate(at, code: 'A', token: token, app: {});
      expect(x.onRelay, isFalse);
      await x.chat(at, token, '{}', talk: false);
      expect(x.onRelay, isFalse);
      await x.chat(at, token, '{}');
      expect(x.onRelay, isTrue);
      path.clear();
      answers = [ok];
      await x.chat(at, token, '{}', talk: false);
      expect(path, ['chat', 'relay']); // проверка снова с прямого
    });
  });

  group('первый путь молчит: шаг уходит и вторым', () {
    late Completer<Map<String, Object?>?> byDirect; // null — обрыв
    late Completer<Map<String, Object?>?> byRelay;
    late List<String> closed;

    Map<String, Object?> says(String x) => {
          ...ok,
          'items': [
            {'type': 'text', 'text': x},
          ],
        };
    String? text(AiChatReply? r) => r?.items.firstOrNull?['text'] as String?;

    AiChatClient waiting() => AiChatClient(
          otherPathAfter: const Duration(milliseconds: 30),
          client: () => _Closing(MockClient((req) async {
            if (req.url.host == 'content.example') {
              final r = await byRelay.future;
              if (r == null) throw const SocketException('cut');
              return http.Response(jsonEncode({'status': 200, 'body': r}), 200);
            }
            path.add(req.url.host.split('.').first);
            if (req.url.host == 'relay.example') {
              return http.Response('', 302,
                  headers: {'location': 'https://content.example/echo?x=1'});
            }
            final r = await byDirect.future;
            if (r == null) throw const SocketException('cut');
            return http.Response(jsonEncode(r), 200);
          }), () => closed.add('x')),
        );
    Future<void> pause([int ms = 80]) =>
        Future<void>.delayed(Duration(milliseconds: ms));

    /// Шаг ушёл и вторым путём.
    Future<void> second() async {
      for (var i = 0; i < 1000 && !path.contains('relay'); i++) {
        await pause(5);
      }
      expect(path, contains('relay'));
    }

    setUp(() {
      byDirect = Completer();
      byRelay = Completer();
      closed = [];
    });

    test('ответил сразу — второго пути нет', () async {
      byDirect.complete(says('a'));
      expect(text(await waiting().chat(at, token, '{}')), 'a');
      await pause();
      expect(path, ['chat']);
    });

    test('второй раньше: его ответ, дальше идём им; опоздавший отброшен',
        () async {
      final c = waiting();
      var answers = 0;
      final r = c.chat(at, token, '{}').then((x) {
        answers++;
        return x;
      });
      await second();
      expect(path, ['chat', 'relay']);
      byRelay.complete(says('relay'));
      expect(text(await r), 'relay');
      expect(closed, isNotEmpty);
      byDirect.complete(says('late'));
      await pause();
      expect(answers, 1);
      path.clear();
      expect(text(await c.chat(at, token, '{}')), 'relay');
      expect(path, ['relay']);
      // Новый разговор — снова напрямую.
      c.onRelay = false;
      path.clear();
      expect(text(await c.chat(at, token, '{}')), 'late');
      expect(path, ['chat']);
    });

    test('первый раньше, хотя второй уже послан: остаёмся на прямом', () async {
      final c = waiting();
      final r = c.chat(at, token, '{}');
      await second();
      byDirect.complete(says('direct'));
      expect(text(await r), 'direct');
      path.clear();
      await c.chat(at, token, '{}');
      expect(path, ['chat']);
    });

    test('второй путь отказал сразу — ждём первый', () async {
      final r = waiting().chat(at, token, '{}');
      byRelay.complete(null);
      await second();
      byDirect.complete(says('direct'));
      expect(text(await r), 'direct');
    });

    test('отказ модели — это ответ: второй путь обрывается', () async {
      final r = waiting().chat(at, token, '{}');
      await second();
      byDirect.complete({
        'v': 1,
        'error': {'code': 'own_model_failed', 'message': 'm'},
      });
      expect((await r)!.errorCode, 'own_model_failed');
      expect(path, ['chat', 'relay']);
      expect(closed, hasLength(greaterThanOrEqualTo(2)));
    });

    test('оба оборвались — связи нет; «Стоп» обрывает оба', () async {
      final r = waiting().chat(at, token, '{}');
      await second();
      byRelay.complete(null);
      byDirect.complete(null);
      expect(await r, isNull);

      byDirect = Completer();
      byRelay = Completer();
      closed.clear();
      path.clear();
      final c = waiting();
      final stopped = c.chat(at, token, '{}');
      await second();
      c.cancel();
      expect(await stopped, isNull);
      expect(closed, hasLength(2));
      byDirect.complete(says('late'));
      byRelay.complete(says('late'));
      await pause();
    });

    test('оба молчат — конец в срок прямого пути', () {
      fakeAsync((time) {
        final c = AiChatClient(
            client: () => MockClient((_) => Completer<http.Response>().future));
        var ended = false;
        c.chat(at, token, '{}').then((r) {
          expect(r, isNull);
          ended = true;
        });
        time.elapse(const Duration(seconds: 149));
        expect(ended, isFalse);
        time.elapse(const Duration(seconds: 2));
        expect(ended, isTrue);
      });
    });
  });
}

class _Closing extends http.BaseClient {
  _Closing(this.inner, this.onClose);
  final http.Client inner;
  final void Function() onClose;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest r) => inner.send(r);
  @override
  void close() => onClose();
}
