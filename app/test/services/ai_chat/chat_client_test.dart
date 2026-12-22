// 802 — путь к серверу чата: сначала напрямую, через ретранслятор — когда не
// дошло или страна не обслуживается.
import 'dart:convert';
import 'dart:io';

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
      c.preferDirect();
      direct = ok;
      await c.chat(at, token, '{}');
      expect(path, ['POST chat.example']);
    });
  }

  test('путь работал и оборвался раз — следующий шаг снова напрямую', () async {
    final c = client();
    await c.chat(at, token, '{}');
    direct = null;
    await c.chat(at, token, '{}');
    path.clear();
    direct = ok;
    await c.chat(at, token, '{}');
    expect(path, ['POST chat.example']);

    // Два обрыва подряд — дальше сразу ретранслятором.
    direct = null;
    await c.chat(at, token, '{}');
    await c.chat(at, token, '{}');
    path.clear();
    await c.chat(at, token, '{}');
    expect(path, ['POST relay.example', 'GET content.example']);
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
}
