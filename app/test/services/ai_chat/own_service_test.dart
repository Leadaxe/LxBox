import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/ai_chat/chat_store.dart';
import 'package:lxbox/services/ai_chat/model_path.dart';
import 'package:lxbox/services/ai_chat/own_model.dart';
import 'package:lxbox/services/usage_stats/usage_sender.dart';

final _google = kAiProviders.firstWhere((p) => p.id == 'google');
final _custom = kAiProviders.firstWhere((p) => p.custom);

AiOwnModel _own(String url,
        {String key = 'service-key-1', List<String> low = const ['a', 'b']}) =>
    AiOwnModel(
        provider: _custom.at(url).withModels({AiLevel.low: low}), key: key);

void main() {
  /// Подставной сервис: что пришло и что ответить.
  late HttpServer server;
  late List<String> got;
  late void Function(HttpRequest r) answer;

  Future<HttpServer> listen(void Function(HttpRequest r) on) async {
    final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => s.close(force: true));
    s.listen(on);
    return s;
  }

  void reply(HttpRequest r, int status, [Object? body]) {
    r.response.statusCode = status;
    if (body != null) r.response.write(jsonEncode(body));
    r.response.close();
  }

  setUp(() async {
    aiProviders = kAiProviders;
    // Соседний тест мог поднять привязку Flutter, а с ней поддельную сеть.
    final was = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = was);
    got = [];
    answer = (r) => reply(r, 404);
    server = await listen((r) {
      got.add('${r.method} ${r.uri.path} '
          '${r.headers.value('authorization')}');
      answer(r);
    });
  });

  String at(String path) => 'http://127.0.0.1:${server.port}$path';

  group('режим Proxy: к модели — через свой прокси', () {
    setUp(() {
      final was = aiOwnProxyPath;
      addTearDown(() => aiOwnProxyPath = was);
      aiOwnProxyPath = () async => UsagePath.localProxy(
          '127.0.0.1:${server.port}',
          user: 'me', password: 'p@s%s:x');
    });

    Map<String, dynamic> request(String text) => {
          'id': 'm1',
          'path': 'chat/completions',
          'body': {
            'messages': [
              {'role': 'user', 'content': text},
            ],
          },
        };

    test('список и запрос с телом, логин прокси, ключ — сервису', () async {
      final seen = <String>[];
      answer = (r) async {
        final login = r.headers.value('proxy-authorization') ?? '';
        final body = await utf8.decodeStream(r);
        seen.add('${r.method} ${r.uri} '
            '${login.isEmpty ? '' : utf8.decode(base64.decode(login.split(' ').last))} '
            '${body.contains('привет')}');
        reply(r, 200, {
          'data': [
            {'id': 'a'},
          ],
          'choices': [],
        });
      };
      final own = _own('http://model.example.invalid/v1');
      expect((await aiListModels(own)).models.single.name, 'a');
      final r = await AiModelCaller(retryDelays: const [])
          .ask(own, request('привет'));
      expect(r['status'], 200);
      expect(seen, [
        'GET http://model.example.invalid/v1/models me:p@s%s:x false',
        'POST http://model.example.invalid/v1/chat/completions me:p@s%s:x true',
      ]);
      expect(got.every((x) => x.endsWith('Bearer service-key-1')), isTrue);
    });

    test('https: туннель через прокси; не вышло — мимо VPN не идём', () async {
      final lines = <String>[];
      final proxy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(proxy.close);
      proxy.listen((s) => s.listen((b) {
            lines.add(latin1.decode(b).split('\r\n').first);
            s.destroy();
          }, onError: (_) {}));
      aiOwnProxyPath =
          () async => UsagePath.localProxy('127.0.0.1:${proxy.port}');
      final paths = <String>[];
      final caller = AiModelCaller(
          retryDelays: const [],
          findPath: (u, _) async {
            paths.add(u);
            return const AiModelPath(AiPathKind.exit, exit: 'NL');
          });
      final r = await caller.ask(
          _own('https://model.example.invalid:${server.port}/v1', low: ['a']),
          request('x'));
      expect(r['status'], 0);
      expect(lines, isNotEmpty);
      expect(lines.toSet(),
          {'CONNECT model.example.invalid:${server.port} HTTP/1.1'});
      expect((await caller.lostPath)?.exit, 'NL');
      expect(got, isEmpty);
    });

    test('напрямую: модель на телефоне и в домашней сети, туннель, нет пути, сбой поиска',
        () async {
      answer = (r) => reply(r, 200, {
            'data': [
              {'id': 'a'},
            ],
          });
      expect((await aiListModels(_own(at('/v1')))).models, hasLength(1));
      expect(got.single, startsWith('GET /v1/models'));

      final far = Uri.parse('https://a.example/v1');
      for (final own in [
        'localhost', '[::1]', '127.0.0.2', //
        '192.168.1.5', '10.0.0.7', '172.16.0.1', '172.31.255.1',
        '169.254.3.4', '[fd12::5]', '[fe80::1]', '[::ffff:192.168.1.5]',
        'ollama', 'nas.local',
      ]) {
        expect(await aiModelProxy(Uri.parse('http://$own:1/v1')), isNull,
            reason: own);
      }
      for (final out in [
        '172.32.0.1', '172.15.0.1', '192.169.0.1', '11.0.0.1', '8.8.8.8', //
        '[2001:4860::1]', '[::ffff:8.8.8.8]', 'local.example',
      ]) {
        expect(await aiModelProxy(Uri.parse('http://$out:1/v1')), isNotNull,
            reason: out);
      }
      expect(await aiModelProxy(far), isNotNull);
      aiOwnProxyPath = () async => const UsagePath.plain();
      expect(await aiModelProxy(far), isNull);
      aiOwnProxyPath = () async => null; // VPN выключен или прокси только SOCKS
      expect(await aiModelProxy(far), isNull);
      aiOwnProxyPath = () async => throw StateError('x');
      expect(await aiModelProxy(far), isNull);
    });
  });

  test('адрес: пробелы, косая черта и хвосты убираются', () {
    for (final (raw, want) in [
      (' https://a.example/v1/ ', 'https://a.example/v1'),
      ('https://a.example/v1/chat/completions', 'https://a.example/v1'),
      ('https://a.example/v1/chat/completions/', 'https://a.example/v1'),
      ('https://a.example/v1/models', 'https://a.example/v1'),
      ('a.example', 'https://a.example'),
      ('http://192.168.1.5:11434/v1', null),
      ('https://a.example/v1?key=x#y', 'https://a.example/v1'),
      ('', null),
      ('ftp://a.example', null),
      ('abc def', null),
      ('abcdef', null),
      ('HTTP://ollama/v1', null),
      ('localhost:11434/v1', 'https://localhost:11434/v1'),
      ('https://user:pass@a.example', null),
      ('https://', null),
    ]) {
      expect(aiCleanUrl(raw), want, reason: raw);
    }
  });

  test('имя модели — то, что примет сервер чата', () {
    for (final n in ['gpt-5', 'a/b:free', '~x@1+2.3_4', 'm' * 120]) {
      expect(aiModelNameOk(n), isTrue, reason: n);
    }
    for (final n in ['', 'a b', 'модель', 'm' * 121, 'a"b']) {
      expect(aiModelNameOk(n), isFalse, reason: n);
    }
  });

  test('очередь: вниз по силе, одну модель дважды не спрашивают', () {
    final p = _custom.withModels(const {
      AiLevel.high: ['x', 'a'],
      AiLevel.low: ['a', 'b'],
    });
    expect(p.levels, [AiLevel.low, AiLevel.high]);
    expect(p.queueFrom(AiLevel.high), ['x', 'a', 'b']);
    expect(p.queueFrom(AiLevel.medium), ['a', 'b']);
    expect(_custom.nearest(AiLevel.high), AiLevel.high); // пусто — не падает
  });

  test('место ключа — схема, хост и порт, путь не в счёт', () {
    String place(String u) => _custom.at(u).place;
    expect(place('https://a.example/v1'), place('https://a.example/v2'));
    for (final u in [
      'http://a.example/v1',
      'https://b.example/v1',
      'https://a.example:8443/v1',
    ]) {
      expect(place(u), isNot(place('https://a.example/v1')), reason: u);
    }
    expect(place(_google.baseUrl), isNot(_google.place));
  });

  group('на диске', () {
    test('Google: нетронутые модели не пишутся, свои — остаются', () {
      final plain = AiOwnModel(provider: _google, key: 'k');
      expect(plain.toJson().keys, ['provider', 'key', 'level', 'on']);
      final mine = plain.withProvider(
          _google.withModels(const {AiLevel.low: ['mine']}));
      final back = AiOwnModel.fromJson(jsonDecode(jsonEncode(mine.toJson())))!;
      expect(back.provider.groups, {AiLevel.low: ['mine']});
      expect(back.provider.baseUrl, _google.baseUrl);
      expect(back.provider.preset.same(_google), isTrue);
    });

    test('сохранённый http:// — выключен, введённое остаётся', () {
      Map<String, Object?> file(bool ownOnly) => {
            'token': 't',
            'active': true,
            'own_only': ownOnly,
            'own_model': {
              'provider': 'custom',
              'url': 'http://192.168.1.5:11434/v1',
              'models': {
                'low': ['m'],
              },
              'key': 'k',
              'on': true,
            },
          };
      final s = AiChatDeviceState.fromJson(file(true));
      expect([s.own, s.active, s.ownDraft!.key, s.ownDraft!.on],
          [null, false, 'k', false]);
      expect(s.ownDraft!.provider.baseUrl, 'http://192.168.1.5:11434/v1');
      // С промокодом чат остаётся.
      expect(AiChatDeviceState.fromJson(file(false)).active, isTrue);
    });

    test('запись прежней версии читается как была', () {
      final s = AiChatDeviceState.fromJson({
        'token': 't',
        'active': true,
        'own_model': {
          'provider': 'google', 'key': 'k', 'level': 'medium', 'on': true, //
        },
      });
      expect([s.own!.key, s.own!.level, s.own!.on, s.services],
          ['k', AiLevel.medium, true, isEmpty]);
      expect(s.own!.provider.same(_google), isTrue);
    });

    test('свой адрес: туда и обратно; без Low — не подключён', () {
      final own = _own('https://a.example/v1');
      final back = AiOwnModel.fromJson(jsonDecode(jsonEncode(own.toJson())))!;
      expect([back.provider.same(own.provider), back.key, back.provider.title],
          [true, 'service-key-1', 'a.example']);
      final empty = own.withProvider(own.provider.withModels(const {}));
      expect(AiOwnModel.fromJson(empty.toJson()), isNull);
      expect(AiOwnModel.fromJson(empty.toJson(), draft: true), isNotNull);
    });
  });

  group('список моделей', () {
    test('имена без models/, негодные пропущены, функции — если сказано',
        () async {
      answer = (r) => reply(r, 200, {
            'data': [
              {'id': 'models/gemini-x'},
              {
                'id': 'y',
                'supported_parameters': ['tools', 'seed'],
                'context_length': 32768,
              },
              {'id': 'z', 'supported_parameters': ['seed']},
              {'id': 'bad name'},
              {'name': 'no id'},
            ],
          });
      final r = await aiListModels(_own(at('/v1')));
      expect(r.models, [
        (name: 'gemini-x', tools: null, small: false),
        (name: 'y', tools: true, small: true),
        (name: 'z', tools: false, small: false),
      ]);
      expect([r.url, got],
          [at('/v1'), ['GET /v1/models Bearer service-key-1']]);
    });

    test('по адресу 404 — ищет рядом и называет адрес', () async {
      answer = (r) => r.uri.path == '/v1beta/openai/models'
          ? reply(r, 200, {'data': [{'id': 'a'}]})
          : reply(r, 404);
      final r = await aiListModels(_own(at('')));
      expect([r.url, r.models.single.name], [at('/v1beta/openai'), 'a']);
      expect(got, hasLength(3));
    });

    test('на угаданном /v1 — 401: ищет дальше; не ответил никто — ключ', () async {
      // Так отвечает Google на адрес без пути.
      answer = (r) => switch (r.uri.path) {
            '/v1/models' => reply(r, 401),
            '/v1beta/openai/models' => reply(r, 200, {'data': [{'id': 'a'}]}),
            _ => reply(r, 404),
          };
      var r = await aiListModels(_own(at('')));
      expect([r.url, r.models.length, r.refused],
          [at('/v1beta/openai'), 1, false]);
      answer = (r) => reply(r, r.uri.path == '/v1/models' ? 403 : 404);
      r = await aiListModels(_own(at('')));
      expect([r.url, r.models, r.refused], [at(''), isEmpty, true]);
    });

    test('ключ не принят; список сломан; сервиса нет', () async {
      answer = (r) => reply(r, 400, {
            'error': {'message': 'Please pass a valid API key.'},
          });
      expect((await aiListModels(_own(at('/v1')))).refused, isTrue);
      got.clear();
      answer = (r) => reply(r, 401);
      var r = await aiListModels(_own(at('/v1')));
      expect([r.refused, r.models, got.length], [true, isEmpty, 1]);
      for (final body in [null, 'text', {'data': 'x'}, {'data': []}]) {
        answer = (r) => reply(r, 200, body);
        r = await aiListModels(_own(at('/v1')));
        expect([r.refused, r.models], [false, isEmpty], reason: '$body');
      }
      final url = at('/v1');
      await server.close(force: true);
      expect((await aiListModels(_own(url))).models, isEmpty);
    });

    test('за перенаправлением с ключом не идёт', () async {
      final other = <String>[];
      final far = await listen((r) {
        other.add('${r.uri}');
        reply(r, 200, {'data': [{'id': 'a'}]});
      });
      answer = (r) {
        r.response.headers
            .set('location', 'http://127.0.0.1:${far.port}/v1/models');
        reply(r, 302);
      };
      expect((await aiListModels(_own(at('/v1')))).models, isEmpty);
      expect(other, isEmpty);
    });

    test('без ключа: свой адрес спрашивают без заголовка, известный — нет',
        () async {
      final auth = <String?>[];
      answer = (r) {
        auth.add(r.headers.value('authorization'));
        reply(r, 200, {'data': [{'id': 'a'}]});
      };
      final own = _own(at('/v1'), key: '');
      expect((await aiListModels(own)).models, hasLength(1));
      await AiModelCaller(retryDelays: const [])
          .ask(own, {'id': 'q', 'path': 'chat/completions', 'body': {'x': 1}});
      expect(auth, [null, null]);
      await aiListModels(_own(''));
      expect(auth, hasLength(2));

      AiOwnModel at0(String url) => _own(url, key: '');
      expect(at0('https://a.example/v1').complete, isTrue);
      expect(AiOwnModel.fromJson(at0('https://a.example/v1').toJson()),
          isNotNull);
      expect(at0('https://api.openai.com/v1').withVia(true).complete, isFalse);
      expect(AiOwnModel(provider: _google, key: '').complete, isFalse);
    });
  });

  group('запрос к модели', () {
    Future<Map<String, Object?>> ask(AiOwnModel own) =>
        AiModelCaller(retryDelays: const [])
            .ask(own, {'id': 'q', 'path': 'chat/completions', 'body': {'x': 1}});

    test('первая отказала — отвечает вторая; 402 и 403 — тоже отказ модели',
        () async {
      for (final status in [429, 402, 403, 404, 500]) {
        final asked = <Object?>[];
        answer = (r) async {
          final j = jsonDecode(await utf8.decodeStream(r)) as Map;
          asked.add(j['model']);
          j['model'] == 'a' ? reply(r, status) : reply(r, 200, {'ok': true});
        };
        final r = await ask(_own(at('/v1')));
        expect([asked, r['status']], [['a', 'b'], 200], reason: '$status');
      }
    });

    test('слова отказа — человеку, без ключа; глубина раздумий — только Gemini',
        () async {
      final bodies = <Map>[];
      answer = (r) async {
        final j = jsonDecode(await utf8.decodeStream(r)) as Map;
        bodies.add(j);
        reply(r, 403, {
          'error': {'message': 'Plan of service-key-1 has no ${j['model']}'},
        });
      };
      final caller = AiModelCaller(retryDelays: const []);
      final r = await caller.ask(
          _own(at('/v1'), low: ['gemini-x', 'other']), {
        'id': 'q',
        'path': 'chat/completions',
        'body': {'reasoning_effort': 'low'},
      });
      expect([r['status'], r['body']], [403, null]);
      expect(caller.lastWords, 'Plan of *** has no other');
      expect([for (final b in bodies) b['reasoning_effort']], ['low', null]);
    });

    test('подпись мыслей: Gemini её получает, чужая модель нет, в любом порядке',
        () async {
      const signed = {
        'id': 'c1',
        'function': {'name': 'f', 'arguments': '{}'},
        'extra_content': {
          'google': {'thought_signature': 'sig'},
        },
      };
      final request = {
        'id': 'q',
        'path': 'chat/completions',
        'body': {
          'reasoning_effort': 'low',
          'messages': [
            {'role': 'user', 'content': 'hi'},
            {'role': 'assistant', 'content': null, 'tool_calls': [signed]},
            {'role': 'tool', 'tool_call_id': 'c1', 'content': 'ok'},
          ],
        },
      };
      final before = jsonEncode(request);
      final plain = {...signed}..remove('extra_content');
      for (final low in [
        ['gemini-x', 'other', 'gemini-y'],
        ['other', 'gemini-x'],
      ]) {
        final got = <Object?, Object?>{};
        answer = (r) async {
          final j = jsonDecode(await utf8.decodeStream(r)) as Map;
          final messages = j['messages'] as List;
          expect([messages.first, messages.last], [
            {'role': 'user', 'content': 'hi'},
            {'role': 'tool', 'tool_call_id': 'c1', 'content': 'ok'},
          ]);
          got[j['model']] = [
            j['reasoning_effort'],
            ((messages[1] as Map)['tool_calls'] as List).single,
          ];
          reply(r, 429);
        };
        await AiModelCaller(retryDelays: const [])
            .ask(_own(at('/v1'), low: low), request);
        expect(got, {
          for (final m in low)
            m: m == 'other' ? [null, plain] : ['low', signed],
        });
      }
      expect(jsonEncode(request), before); // запрос сервера не тронут
    });

    test('ключ не принят — вторую не спрашивает', () async {
      answer = (r) => reply(r, 401);
      expect((await ask(_own(at('/v1'))))['status'], 401);
      expect(got, ['POST /v1/chat/completions Bearer service-key-1']);
    });
  });

  test('другие сервисы: по одной записи на место, не больше десяти', () {
    var s = const AiChatDeviceState();
    for (var i = 0; i < 12; i++) {
      s = s.copyWith(services: s.servicesWith(_own('https://h$i.example/v1')));
    }
    expect(s.services, hasLength(AiChatDeviceState.kServices));
    s = s.copyWith(
        services: s.servicesWith(_own('https://h11.example/v2', key: 'new')));
    expect([s.services.length, s.services.first.key],
        [AiChatDeviceState.kServices, 'new']);
    final back = AiChatDeviceState.fromJson(
        jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>);
    expect([for (final x in back.services) x.provider.title],
        [for (final x in s.services) x.provider.title]);
  });
}
