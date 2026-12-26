// 802 — «Своя модель»: запросы к модели шлёт телефон ключом человека. Сервер
// подставной и ведёт себя как настоящий: просит модель кругами, теряет шаг.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/tunnel_status.dart';
import 'package:lxbox/screens/ai_chat/ai_chat_transcript.dart';
import 'package:lxbox/services/ai_chat/batch_runner.dart';
import 'package:lxbox/services/ai_chat/chat_client.dart';
import 'package:lxbox/services/ai_chat/chat_controller.dart';
import 'package:lxbox/services/ai_chat/chat_store.dart';
import 'package:lxbox/services/ai_chat/model_path.dart';
import 'package:lxbox/services/ai_chat/model_usage.dart';
import 'package:lxbox/services/ai_chat/own_model.dart';
import 'package:lxbox/services/ai_chat/secret_labels.dart';
import 'package:lxbox/services/ai_chat/step_guard.dart';
import 'package:lxbox/services/app_log.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/debug/transport/router.dart';
import 'package:lxbox/services/workspaces/workspace_store.dart';

import '../../contract_paths.dart';
import '../assistant/assistant_fixtures.dart';
import 'chat_store_fixture.dart';

const _key = 'AIzaSyTEST-abcdefghijklmnop_1234567890';
/// В каждой группе одна модель: разговор на Low спрашивает её одну.
final _google = _with(const {
  AiLevel.medium: ['gemini-big'],
  AiLevel.low: ['gemini-3.5-flash-lite'],
});
const _low = 'gemini-3.5-flash-lite';

/// Поставщик с моделями во всех группах.
AiProvider _with(Map<AiLevel, List<String>> groups) => AiProvider(
    id: 'google',
    name: 'Google',
    baseUrl: kAiProviders.first.baseUrl,
    groups: groups,
    keyPage: '',
    limitsPage: '',
    keySteps: () => const []);

Map<String, Object?> _says(String t, {String? model}) => {
      'items': [
        {'type': 'text', 'text': t},
      ],
      'done': true,
      'model': ?model,
    };

/// Сервер чата: шаг со своей моделью проходит [rounds] кругов по столько
/// запросов и кончается [finals].
/// Приложение под откатом.
class _System extends AiStepSystem {
  @override
  Future<bool> has(String name) async => true;

  final log = <String>[];
  void Function()? onRestore;
  @override
  Future<void> take(String name) async => log.add('take $name');
  @override
  Future<String?> restore(String name) async {
    log.add('restore $name');
    onRestore?.call();
    return null;
  }

  @override
  Future<void> delete(String name) async {}
  @override
  Future<AiVpnMark> vpnMark() async =>
      (reloadsSent: 0, reloadsDone: 0, status: TunnelStatus.connected);
  @override
  Future<bool> vpnSettled(AiVpnMark mark, {bool starting = false}) async =>
      false;
  @override
  Future<T> watched<T>(Future<T> Function() body, void Function() onEdit) =>
      body();
  @override
  Future<bool> hasNetwork() async => true;
  @override
  Future<String> fingerprint() async => 'p';

  /// Заработали ли сохранённые изменения.
  bool inForce = true;
  @override
  Future<bool> applied({bool wait = true}) async => inForce;
}

class _Server {
  List<int> rounds = [1];
  List<Map<String, Object?>> finals = [];
  List<Map<String, Object?>> regular = [];
  Map<String, Object?>? check;

  final got = <Map<String, dynamic>>[];
  final raw = <String>[];

  /// Ответы модели, пережившие потерю шага.
  final kept = <String>{};
  ({int seq, int round, Set<String> waiting})? run;
  ({int seq, Map<String, Object?> reply})? last;

  /// Потерять шаг перед запросом с этим номером.
  bool Function(int n, Map<String, dynamic> body) evict = (_, _) => false;

  Iterable<Map<String, dynamic>> get steps =>
      got.where((b) => b['path'] == '/v1/chat');

  Map<String, Object?> _error(String code, [Map<String, Object?> x = const {}]) =>
      {
        'error': {'code': code, 'message': 'msg-$code', ...x},
      };

  Map<String, Object?> _ask() {
    final r = run!;
    return {
      'seq': r.seq,
      'items': <Object?>[],
      'done': false,
      'model_requests': [
        for (final id in r.waiting)
          {
            'id': id,
            'path': 'chat/completions',
            'timeout_ms': 120000,
            'body': {'model': 'x', 'q': id, 'temperature': 1.0},
          },
      ],
    };
  }

  Map<String, Object?> _advance(int seq, int from) {
    for (var i = from; i < rounds.length; i++) {
      final ids = {
        for (var k = 0; k < rounds[i]; k++) 'm${k}_$seq-$i-$k',
      }.difference(kept);
      if (ids.isNotEmpty) {
        run = (seq: seq, round: i, waiting: ids);
        return _ask();
      }
    }
    run = null;
    final reply = check == null ? finals.removeAt(0) : {'check': check};
    last = (seq: seq, reply: reply);
    return reply;
  }

  Map<String, Object?> handle(String path, Map<String, dynamic> body) {
    got.add({'path': path, ...body});
    if (path != '/v1/chat') return {'ok': true};
    if (evict(steps.length, body)) run = null;
    final seq = body['seq'] as int;
    if (last?.seq == seq) return last!.reply;
    if (body['own_model'] == null) {
      run = null;
      final r = regular.removeAt(0);
      if (!r.containsKey('error')) last = (seq: seq, reply: r);
      return r;
    }
    final results = body['model_results'] as List?;
    if (results == null) {
      return run?.seq == seq ? _ask() : _advance(seq, 0);
    }
    for (final r in results.cast<Map>()) {
      if (r['status'] == 200) kept.add('${r['id']}');
    }
    final r = run;
    if (r == null || r.seq != seq) return _error('model_lost');
    for (final x in results.cast<Map>()) {
      if (x['status'] != 200) {
        run = null;
        return switch (x['status']) {
          401 => _error('own_model_key', {'model_status': 401}),
          429 => _error('own_model_limit',
              {'model_status': 429, 'detail': 'quota', 'retry_after_s': 53}),
          404 => _error('own_model_missing', {'model_status': 404}),
          _ => _error('own_model_failed', {'model_status': x['status']}),
        };
      }
    }
    return _advance(seq, r.round);
  }
}

void main() {
  late AiChatStore store;
  late _Server server;
  late AiChatController chat;

  /// Что шлют поставщику: адрес, ключ, тело.
  late List<({Uri url, String? auth, String body})> asked;
  late FutureOr<http.Response> Function(int n, http.Request r) provider;
  late int statistics;
  late _System system;
  late List<String> calls;
  void Function()? onRestart;

  /// Ответит ли сервер на проверку связи с номером n.
  late bool Function(int n) serverUp;
  late int pings;

  /// Путь к поставщику: узнаётся не сразу.
  late Completer<AiModelPath> path;

  /// Обрывы запросов серверу: номер → до него или после.
  late Map<int, bool> cuts;
  late int chatCalls;

  /// Ответ скрипта Google на запрос; нет — он не отвечает.
  Map<String, Object?> Function(String body)? relayed;

  AiChatController create() => AiChatController(
        client: AiChatClient(
          client: () => MockClient((req) async {
            if (req.url.path == '/health') {
              if (serverUp(++pings)) return http.Response('{"ok":true}', 200);
              throw const SocketException('cut');
            }
            if (req.method == 'GET') return http.Response('no', 404);
            server.raw.add(req.body);
            if (req.url.host == 'script.google.com') {
              if (relayed case final f?) {
                return http.Response.bytes(
                    utf8.encode(jsonEncode({'status': 200, 'body': {'v': 1, ...f(req.body)}})), 200);
              }
              return http.Response('{"status":0,"error":"x"}', 200);
            }
            final chatStep = req.url.path == '/v1/chat';
            final cut = chatStep ? cuts.remove(++chatCalls) : null;
            if (cut == true) throw const SocketException('cut');
            final r = server.handle(
                req.url.path, jsonDecode(req.body) as Map<String, dynamic>);
            if (cut == false) throw const SocketException('cut');
            return http.Response.bytes(
                utf8.encode(jsonEncode({'v': 1, ...r})), 200);
          }),
        ),
        models: () => AiModelCaller(
          retryDelays: const [Duration.zero, Duration.zero],
          findPath: (_, _) => path.future,
          client: () => MockClient((r) async {
            asked.add(
                (url: r.url, auth: r.headers['authorization'], body: r.body));
            return provider(asked.length, r);
          }),
        ),
        store: () async => store,
        turnStatisticsOn: () async => statistics++,
        system: system,
        times: const AiGuardTimes(
          pingEvery: Duration(milliseconds: 2),
          pingFor: Duration(milliseconds: 10),
          vpnGrace: Duration(milliseconds: 2),
          lateEvery: Duration(milliseconds: 5),
        ),
        retryDelays: const [Duration.zero, Duration.zero],
        runner: (labels, collect) => AiBatchRunner(
          labels: labels,
          collectSecrets: collect,
          router: Router()
            ..mount('/state', (_, _) async => const JsonResponse({'ok': true}))
            ..mount('/logs', (_, _) async => const JsonResponse({'ok': true}))
            ..mount('/subs', (_, _) async => const JsonResponse({'ok': true}))
            ..mount('/action', (r, _) async {
              onRestart?.call();
              return const JsonResponse({'ok': true});
            })
            ..mount('/dns', (r, _) async {
              calls.add('${r.method} ${r.path}');
              if (r.path == '/dns/key') return const JsonResponse({'x': _key});
              return const JsonResponse({'ok': true});
            })
            ..mount('/rules', (_, _) async => const JsonResponse({'ok': true})),
        ),
      );

  setUpAll(loadTestRegistry);
  setUp(() async {
    aiProviders = [_google];
    await setUpTempStorage();
    final dir = await Directory.systemTemp.createTemp('ai_own_');
    addTearDown(() async {
      // Чат мог ещё договаривать с сервером и писать разговор: ждём тишины.
      for (var i = 0; i < 4000 && (chat.busy || chat.phase != AiGuardPhase.idle);
          i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await chat.saved;
      for (var i = 0;; i++) {
        try {
          return await dir.delete(recursive: true);
        } on FileSystemException {
          if (i == 20) rethrow;
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      }
    });
    store = AiChatStore(dir);
    server = _Server();
    asked = [];
    cuts = {};
    path = Completer();
    chatCalls = 0;
    relayed = null;
    statistics = 0;
    system = _System();
    calls = [];
    onRestart = null;
    pings = 0;
    serverUp = (_) => true;
    provider = (n, r) => http.Response('{"choices":[],"n":$n}', 200);
    DebugRegistry.I.home = HomeController();
    DebugRegistry.I.sub = SubscriptionController();
    chat = create();
  });
  tearDown(() {
    aiProviders = kAiProviders;
    chat.dispose();
    DebugRegistry.I.home?.dispose();
    DebugRegistry.I.sub?.dispose();
    DebugRegistry.I.home = null;
    DebugRegistry.I.sub = null;
  });

  AiOwnModel own({bool on = true, String key = _key}) => AiOwnModel(
      provider: _google, key: key, level: AiLevel.low, on: on);

  Future<void> activated({bool promo = true, bool on = true}) async {
    await store.write(AiChatDeviceState(
        token: 't' * 43,
        active: true,
        ownOnly: !promo,
        code: promo ? 'AB2C-3D4E-5FGH' : null,
        own: own(on: on)));
    await chat.open();
  }

  Future<void> idle() async {
    for (var i = 0; i < 4000 && chat.busy; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(chat.busy, isFalse);
  }

  AiNoticeEntry notice() => chat.entries.last as AiNoticeEntry;
  String answer() => (chat.entries.last as AiAnswerEntry).text;

  test('несколько кругов и два запроса разом: байты, адрес, ключ, seq, подпись',
      () async {
    await activated();
    server
      ..rounds = [1, 2, 1]
      ..finals = [_says('done', model: 'gemini-3.5-flash-lite')];
    // Второй круг отвечает, только когда пришли оба его запроса.
    final both = Completer<void>();
    provider = (n, r) async {
      if (n == 3) both.complete();
      if (n == 2 || n == 3) await both.future;
      return http.Response('{"n":$n}', 200);
    };
    await chat.send('hi');
    expect(answer(), 'done');
    expect((chat.entries.last as AiAnswerEntry).model, 'gemini-3.5-flash-lite');
    expect(asked, hasLength(4));
    for (final a in asked) {
      expect('${a.url}',
          'https://generativelanguage.googleapis.com/v1beta/openai/chat/completions');
      expect(a.auth, 'Bearer $_key');
      expect(jsonDecode(a.body), containsPair('temperature', 1.0));
    }
    final steps = server.steps.toList();
    expect(steps, hasLength(4));
    for (final s in steps) {
      expect([s['seq'], s['own_model']], [
        1,
        {'model': 'gemini-3.5-flash-lite', 'auto': true},
      ]);
    }
    expect([for (final s in steps.skip(1)) (s['model_results'] as List).length],
        [1, 2, 1]);
    expect(steps[1]['events'], isEmpty);
    // Имя модели переживает перезапуск.
    await chat.saved;
    chat.dispose();
    chat = create();
    await chat.open();
    expect((chat.entries.last as AiAnswerEntry).model, 'gemini-3.5-flash-lite');
  });

  test('обрыв связи с сервером в каждой точке: ответ есть, модель о том же '
      'второй раз не спрашивается', () async {
    for (final before in [true, false]) {
      for (var at = 1; at <= 3; at++) {
        server = _Server()
          ..rounds = [2, 1]
          ..finals = [_says('done')];
        asked = [];
        chatCalls = 0;
        cuts = {at: before};
        await activated();
        chat.newConversation();
        await chat.send('hi');
        if (at == 1) {
          // Обычный шаг: повторяет человек.
          expect(notice().kind, AiNoticeKind.offline);
          await chat.retry();
        }
        expect(answer(), 'done', reason: 'обрыв $at, до сервера: $before');
        expect({for (final a in asked) a.body}, hasLength(3));
        expect(asked, hasLength(3), reason: 'обрыв $at, до сервера: $before');
      }
    }
  });

  test('связь с сервером пропала надолго: ответ модели цел до «Повторить»',
      () async {
    await activated();
    server.finals = [_says('done')];
    cuts = {2: true, 3: true, 4: true};
    await chat.send('hi');
    expect(notice().kind, AiNoticeKind.offline);
    await chat.retry();
    expect([answer(), asked.length], ['done', 1]);
  });

  test('обрыв запроса к модели — те же байты; насовсем — отказ', () async {
    await activated();
    server.finals = [_says('done'), _says('again')];
    provider = (n, r) =>
        n < 3 ? throw const SocketException('cut') : http.Response('{}', 200);
    await chat.send('hi');
    expect(answer(), 'done');
    expect([asked.length, {for (final a in asked) a.body}.length], [3, 1]);

    provider = (n, r) => throw const SocketException('cut');
    await chat.send('more');
    expect(notice().kind, AiNoticeKind.ownModel);
    expect(asked, hasLength(6));
    final failed = server.steps.last['model_results'] as List;
    expect(failed.single, {'id': isNotNull, 'status': 0, 'body': null});
    // Тот же вопрос с тем же номером.
    provider = (n, r) => http.Response('{}', 200);
    await chat.retry();
    expect([answer(), server.steps.last['seq']], ['again', 2]);
  });

  test('соединения не было — отказ про связь сразу, путь приходит позже; '
      'поставщик ответил ошибкой — отказ прежний', () async {
    await activated();
    server.finals = [_says('done')];
    provider = (n, r) => throw const HandshakeException('cut');
    await chat.send('hi');
    expect([notice().kind, notice().noConnection, notice().path],
        [AiNoticeKind.ownModel, true, null]);
    var told = 0;
    chat.addListener(() => told++);
    path.complete(const AiModelPath(AiPathKind.exit,
        direction: 'vpn-4', directionName: 'AI NL', exit: 'NL'));
    await Future<void>.delayed(Duration.zero);
    expect([notice().path?.exit, told], ['NL', 1]);

    final check = await chat.checkOwn(own());
    expect((await chat.checkLostPath(check))?.exit, 'NL');

    provider = (n, r) => http.Response('{}', 500);
    await chat.retry();
    expect([notice().noConnection, notice().path], [false, null]);
    expect(chat.checkLostPath(await chat.checkOwn(own())), isNull);
  });

  test('ключ и модель меняют, пока модель отвечает: ответ доходит со старыми, '
      'следующий вопрос — с новыми', () async {
    await activated();
    server
      ..rounds = [1, 1]
      ..finals = [_says('done'), _says('again')];
    provider = (n, r) async {
      if (n == 1) {
        await chat.keepOwn(AiOwnModel(
            provider: _google, key: 'AIza-other-key', level: AiLevel.medium));
      }
      return http.Response('{}', 200);
    };
    await chat.send('hi');
    expect(answer(), 'done');
    expect([for (final a in asked) a.auth],
        ['Bearer $_key', 'Bearer $_key']);
    await chat.send('more');
    expect(asked.last.auth, 'Bearer AIza-other-key');
    expect(server.steps.last['own_model'], {'model': 'gemini-big', 'auto': true});
    expect((await store.read()).own!.key, 'AIza-other-key');
  });

  test('черновик: в чате не работает, с Connect уходит, выключение чата его '
      'стирает', () async {
    await store.write(AiChatDeviceState(
        token: 't' * 43, active: true, code: 'AB2C-3D4E-5FGH'));
    await chat.open();
    await chat.keepOwn(own());
    expect([chat.ownOn, chat.ownModel, chat.ownDraft!.key], [false, null, _key]);
    expect(await chat.turnOff(), isTrue);
    expect([chat.ownDraft, (await store.read()).ownDraft], [null, null]);

    await store.write(AiChatDeviceState(
        token: 't' * 43, active: true, code: 'AB2C-3D4E-5FGH', ownDraft: own()));
    chat.dispose();
    chat = create();
    await chat.open();
    expect(chat.ownDraft!.key, _key);
    expect(await chat.connectOwn(chat.ownDraft!), isNull);
    expect([chat.ownOn, chat.ownDraft], [true, null]);
    expect((await store.read()).ownDraft, isNull);
  });

  test('медленный ответ модели ждут до срока: ни обрыва, ни повтора', () async {
    var hits = 0;
    final caller = AiModelCaller(
        retryDelays: const [Duration(milliseconds: 1), Duration(milliseconds: 1)],
        client: () => MockClient((_) async {
              hits++;
              await Future<void>.delayed(const Duration(milliseconds: 900));
              return http.Response('{"slow":true}', 200);
            }));
    final r = await caller.ask(own(), {
      'id': 'm',
      'path': 'chat/completions',
      'timeout_ms': 5000,
      'body': {},
    });
    expect([r['status'], r['body'], hits], [200, {'slow': true}, 1]);
  });

  group('автоматический выбор', () {
    final three = _with(const {
      AiLevel.high: ['a'],
      AiLevel.medium: ['b'],
      AiLevel.low: ['c'],
    });
    late List<String> tried;
    late List<(String, int)> spent;

    /// Спросить очередь: что отвечает каждая модель.
    Future<Map<String, Object?>> ask(
        FutureOr<http.Response> Function(String model) reply,
        {AiModelQueue? queue,
        AiModelCaller? caller,
        Duration silence = const Duration(milliseconds: 30),
        AiLevel level = AiLevel.high}) {
      tried = [];
      spent = [];
      final c = caller ??
          AiModelCaller(
            retryDelays: const [Duration.zero],
            silence: silence,
            findPath: (_, _) async => const AiModelPath(AiPathKind.vpnOff),
            client: () => MockClient((r) async {
              final body = jsonDecode(r.body) as Map;
              expect(body['q'], 1); // меняется только имя
              tried.add('${body['model']}');
              return reply('${body['model']}');
            }),
          );
      c.onUsed = (m, t, _) => spent.add((m, t));
      return c.ask(AiOwnModel(provider: three, key: _key, level: level), {
        'id': 'm1',
        'path': 'chat/completions',
        'timeout_ms': 1000,
        'body': {'model': 'a', 'q': 1},
      }, queue: queue);
    }

    http.Response said(int status, [String body = '{"error":"x"}']) =>
        http.Response(body, status);

    test('отказ каждого вида — следующая; расход у той, кому ушло', () async {
      for (final reply in <FutureOr<http.Response> Function()>[
        () => said(429),
        () => said(500),
        () => said(503),
        () => said(404),
        () => said(400, '{"error":{"message":"Unsupported tool"}}'),
        () => Completer<http.Response>().future, // молчит
        () => throw http.ClientException('cut'), // соединение было
      ]) {
        final r = await ask((m) => m == 'a'
            ? reply()
            : said(200, '{"model":"b","usage":{"prompt_tokens":7}}'));
        expect(tried.toSet(), {'a', 'b'});
        expect([r['id'], r['status'], (r['body'] as Map)['model']],
            ['m1', 200, 'b']);
        expect(spent.last, ('b', 7));
        expect(spent.first, ('a', 0));
      }
    });

    test('отказали все — отказ последней', () async {
      final r = await ask((m) => said({'a': 429, 'b': 404, 'c': 503}[m]!));
      expect([tried, r['status']], [['a', 'b', 'c'], 503]);
      expect([for (final s in spent) s.$1], ['a', 'b', 'c']);
    });

    test('негодный ключ и нет связи — без перебора', () async {
      for (final (status, body) in [
        (401, ''),
        (403, ''),
        (400, '[{"error":{"message":"Please pass a valid API key."}}]'),
        (400, '{"error":{"message":"Invalid Auth key."}}'),
        (400, '{"error":{"details":[{"reason":"API_KEY_INVALID"}]}}'),
        // Страна не поддерживается: другая модель ответит тем же.
        (400, '[{"error":{"code":400,"message":"User location is not '
            'supported for the API use.","status":"FAILED_PRECONDITION"}}]'),
      ]) {
        final r = await ask((_) => said(status, body));
        expect([tried, r['status']], [['a'], status]);
      }
      final r = await ask((_) => throw const SocketException('no route'));
      expect([tried.toSet(), r['status'], spent], [{'a'}, 0, isEmpty]);
    });

    test('продолжает ответившая; отказала — дальше вниз', () async {
      final queue = AiModelQueue();
      final bad = {'a'};
      Future<Map<String, Object?>> next() =>
          ask((m) => said(bad.contains(m) ? 429 : 200, '{}'), queue: queue);
      await next();
      expect(tried, ['a', 'b']);
      bad.clear();
      await next();
      expect(tried, ['b']);
      bad.add('b');
      await next();
      expect(tried, ['b', 'c']);
      bad.add('c');
      expect((await next())['status'], 429);
      expect(tried, ['c']);
    });

    test('сила задаёт начало, дальше только вниз', () async {
      for (final (level, order) in [
        (AiLevel.high, ['a', 'b', 'c']),
        (AiLevel.medium, ['b', 'c']),
        (AiLevel.low, ['c']),
      ]) {
        expect((await ask((_) => said(429), level: level))['status'], 429);
        expect(tried, order);
        final o = AiOwnModel(provider: three, key: _key, level: level);
        expect(o.forServer, {'model': order.first, 'auto': true});
      }
    });

    test('пустая группа: строки нет, действует ближайшая ниже', () {
      final p = _with(const {
        AiLevel.high: ['a'],
        AiLevel.medium: [],
        AiLevel.low: ['c', 'd'],
      });
      expect(p.levels, [AiLevel.low, AiLevel.high]);
      expect(p.nearest(AiLevel.medium), AiLevel.low);
      expect(p.queueFrom(AiLevel.medium), ['c', 'd']);
      expect(p.queueFrom(AiLevel.high), ['a', 'c', 'd']);
      final top = _with(const {AiLevel.high: ['a']});
      expect(top.nearest(AiLevel.low), AiLevel.high);
    });

    test('сохранённая модель переводится в свою силу, незнакомая — Low', () {
      aiProviders = [three];
      AiLevel of(Map<String, Object?> x) => AiOwnModel.fromJson(
          {'provider': 'google', 'key': _key, 'on': true, ...x})!.level;
      expect(of({'model': 'c'}), AiLevel.low);
      expect(of({'model': 'b'}), AiLevel.medium);
      expect(of({'model': 'a'}), AiLevel.high);
      expect(of({'model': 'gone'}), AiLevel.low);
      expect(of({'level': 'low'}), AiLevel.low);
      final o = AiOwnModel(provider: three, key: _key, level: AiLevel.medium);
      expect(AiOwnModel.fromJson(o.toJson())!.level, AiLevel.medium);
    });

    test('негодный ключ в одном из двух запросов останавливает и второй',
        () async {
      final queue = AiModelQueue();
      await ask((_) => said(401), queue: queue);
      final r = await ask((_) => said(429), queue: queue);
      expect([tried, r['status']], [['a'], 429]);
    });

    test('два запроса разом: отказавших соседу не спрашивают', () async {
      final queue = AiModelQueue();
      final slow = Completer<http.Response>();
      // Молчащим он стать не должен и на загруженной машине.
      final first = ask((_) => slow.future,
          queue: queue, silence: const Duration(seconds: 1));
      await pumpEventQueue();
      final names = tried;
      expect((await ask((_) => said(429), queue: queue))['status'], 429);
      expect(tried, ['a', 'b', 'c']);
      slow.complete(said(503));
      await first;
      expect(names, ['a']);
    });

    test('прервано посередине: следующую не спрашивают', () async {
      late AiModelCaller caller;
      final asked = <String>[];
      caller = AiModelCaller(
          client: () => MockClient((r) async {
                asked.add('${(jsonDecode(r.body) as Map)['model']}');
                caller.cancel();
                return said(503);
              }));
      await ask((_) => said(200), caller: caller);
      expect(asked, ['a']);
    });

    test('разговор: сервер знает о выборе, новое сообщение — с первой',
        () async {
      await activated();
      await chat.setOwnLevel(AiLevel.medium);
      const names = ['gemini-big', _low];
      List<String> models() =>
          [for (final a in asked) '${(jsonDecode(a.body) as Map)['model']}'];
      provider = (n, r) async {
        // Силу сменили посреди ответа: действует со следующего сообщения.
        if (n == 3) await chat.setOwnLevel(AiLevel.low);
        return (jsonDecode(r.body) as Map)['model'] == names.first
            ? said(429)
            : said(200, '{}');
      };
      server
        ..rounds = [1, 1]
        ..finals = [
          {
            'items': [
              {
                'type': 'request',
                'id': 'r1',
                'label': 'Read',
                'method': 'GET',
                'api': '/state',
              },
            ],
            'done': false,
          },
          _says('one', model: names[1]),
          _says('two', model: names[1]),
        ];
      await chat.send('hi');
      await idle();
      expect(answer(), 'one');
      // Первая отказала один раз: и круги, и следующий шаг ведёт вторая.
      expect(models(), [names[0], names[1], names[1], names[1], names[1]]);
      for (final s in server.steps) {
        expect(s['own_model'], {'model': names.first, 'auto': true});
      }
      expect(chat.usedTodayByModel[names[0]]!.requests, 1);
      expect(chat.usedTodayByModel[names[1]]!.requests, 4);

      asked = [];
      await chat.send('again');
      expect(models().toSet(), {_low});
      expect(server.steps.last['own_model'], {'model': _low, 'auto': true});
      await chat.setOwnLevel(AiLevel.medium);
      asked = [];
      server.finals = [_says('three')];
      await chat.send('more');
      expect(models().take(2), names); // снова с первой
    });
  });

  group('расход', () {
    http.Response spent(int p, int c) => http.Response(
        jsonEncode({'usage': {'prompt_tokens': p, 'completion_tokens': c}}), 200);

    test('каждый запрос, что дошёл; строка — сумма по моделям', () async {
      await activated();
      provider = (n, _) => switch (n) {
            1 => throw const SocketException('cut'), // не дошёл
            2 => throw http.ClientException('lost'), // дошёл, ответа нет
            3 => spent(100, 20),
            _ => spent(1000, 5),
          };
      server
        ..rounds = [1, 1]
        ..finals = [_says('a')];
      await chat.send('hi');
      expect(chat.usedInConversation, (requests: 3, tokens: 1125));
      expect(chat.usedToday, chat.usedInConversation);

      // «Проверить» — только в «Сегодня».
      server
        ..check = {'ok': true, 'tools': true}
        ..last = null
        ..rounds = [1]
        ..kept.clear();
      await chat.checkOwn(own());
      expect(chat.usedToday, (requests: 4, tokens: 2130));
      expect(chat.usedInConversation.requests, 3);
      final by = chat.usedTodayByModel.values;
      expect([
        by.fold(0, (a, u) => a + u.requests),
        by.fold(0, (a, u) => a + u.tokens),
      ], [chat.usedToday.requests, chat.usedToday.tokens]);

      // Переживает перезапуск.
      final today = chat.usedToday;
      await chat.saved;
      expect((await store.read()).usage.totalOn(DateTime.now()), today);

      chat.newConversation();
      expect(chat.usedInConversation, kAiNothingUsed);
      expect(chat.usedToday, today);

      await chat.turnOff();
      expect(chat.usedToday, kAiNothingUsed);
      await chat.saved;
      expect(store.file.readAsStringSync(), isNot(contains('own_usage')));
    });

    test('ключ удалён, пока сервер готовил запрос: в Google не уходит',
        () async {
      await activated();
      server.check = {'ok': true, 'tools': true};
      late Future<bool> off;
      server.evict = (_, _) {
        off = chat.turnOff();
        return false;
      };
      await chat.checkOwn(own());
      expect(await off, isTrue);
      expect(asked, isEmpty);
      await chat.saved;
      expect(chat.usedToday, kAiNothingUsed);
    });

    test('чат выключен, пока отвечала модель: счётчик не возвращается',
        () async {
      await activated();
      final reply = Completer<http.Response>();
      provider = (_, _) => reply.future;
      server.check = {'ok': true, 'tools': true};
      final check = chat.checkOwn(own());
      while (asked.isEmpty) {
        await Future<void>.delayed(Duration.zero);
      }
      await chat.turnOff();
      reply.complete(spent(10, 10));
      await check;
      await chat.saved;
      expect(chat.usedToday, kAiNothingUsed);
      expect(store.file.readAsStringSync(), isNot(contains('own_usage')));
    });

    test('другой день — с нуля, разговор считается дальше', () {
      final day = DateTime(2026, 12, 24, 23, 59);
      final next = day.add(const Duration(minutes: 2));
      AiModelUsage add(AiModelUsage u, String m, DateTime t,
              {String? from = 'c'}) =>
          u.plus(m, 10, now: t, from: from, current: 'c');
      var u = add(const AiModelUsage(), 'a', day);
      u = add(u, 'b', day);
      expect(u.totalOn(day), (requests: 2, tokens: 20));
      expect(u.totalOn(next), kAiNothingUsed);
      u = AiModelUsage.fromJson(jsonDecode(jsonEncode(add(u, 'b', next))));
      expect(u.modelsOn(next), {'b': (requests: 1, tokens: 10)});
      expect(u.inConversation('c'), (requests: 3, tokens: 30));
      // Ответ брошенного разговора нового не касается.
      u = add(u, 'b', next, from: 'old');
      expect(u.inConversation('c').requests, 3);
      expect(AiModelUsage.fromJson('x').totalOn(next), kAiNothingUsed);
    });
  });

  test('модель молчит дольше срока — без повтора', () async {
    final caller = AiModelCaller(
        client: () => MockClient((_) => Completer<http.Response>().future));
    final r = await caller.ask(own(),
        {'id': 'm', 'path': 'chat/completions', 'timeout_ms': 1000, 'body': {}});
    expect(r['status'], 0);
  });

  test('«Стоп», пока отвечает своя модель: дальше новое сообщение тем же шагом, '
      'прежний вопрос модели заново не задаётся', () async {
    await activated();
    final hold = Completer<http.Response>();
    server
      ..rounds = [1]
      ..finals = [_says('new')];
    final usual = provider;
    provider = (n, r) => n == 1 ? hold.future : usual(n, r);
    final first = chat.send('do');
    for (var i = 0; i < 4000 && asked.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    chat.stop();
    await first;
    expect([chat.busy, asked.length], [false, 1]);
    await chat.send('other');
    expect([answer(), chat.entries.whereType<AiNoticeEntry>().length],
        ['new', 0]);
    final steps = server.steps.toList();
    // Повтор остановленного шага, потом он же вместе с новыми словами.
    expect([for (final x in steps) x['seq']], everyElement(1));
    expect([for (final e in steps.last['model_results'] == null
            ? steps.last['events'] as List
            : steps[steps.length - 2]['events'] as List) (e as Map)['text']],
        [null, 'do', 'other']);
  });

  test('сервер потерял шаг: исходный шаг заново, человек не видит', () async {
    await activated();
    server
      ..rounds = [1, 1]
      ..finals = [_says('done')]
      ..evict = (n, b) => b['model_results'] != null;
    await chat.send('hi');
    expect(chat.entries, hasLength(2));
    expect([answer(), asked.length], ['done', 2]);
    final steps = server.steps.toList();
    expect([for (final s in steps) s.containsKey('model_results')],
        [false, true, false, true, false]);
    expect(steps[2]['events'], steps[0]['events']);
  });

  test('модель недоступна, а сервер не дождался: отказ виден сразу, заново '
      'модель не ждут', () async {
    await activated();
    var once = true;
    server.evict = (n, b) {
      final lose = once && b['model_results'] != null;
      if (lose) once = false;
      return lose;
    };
    provider = (n, r) => throw const SocketException('cut');
    await chat.send('hi');
    expect(notice().kind, AiNoticeKind.ownModel);
    expect(asked, hasLength(3)); // запрос и два повтора, а не шесть
  });

  test('шаг теряется каждый раз: повторы кончаются', () async {
    await activated();
    server.evict = (n, b) {
      server.kept.clear();
      return b['model_results'] != null;
    };
    // Сервер забыл и ответы: иначе он закончил бы сам.
    final lost = _Forgetful()..finals = [_says('never')];
    server = lost;
    await chat.send('hi');
    expect(notice().kind, AiNoticeKind.upstream);
    expect(asked, hasLength(1), reason: 'ответ уже на телефоне');
    expect(server.steps.length, lessThan(20));
  });

  test('каждый отказ поставщика: слова, срок, шаг цел', () async {
    await activated();
    for (final (status, message, limit) in [
      (401, 'msg-own_model_key', false),
      (429, 'msg-own_model_limit', true),
      (404, 'msg-own_model_missing', false),
      (500, 'msg-own_model_failed', false),
    ]) {
      provider = (n, r) => http.Response('{"error":{"message":"e"}}', status);
      if (chat.entries.isEmpty) {
        await chat.send('hi');
      } else {
        await chat.retry();
      }
      final n = notice();
      expect([n.kind, n.message, n.modelLimit],
          [AiNoticeKind.ownModel, message, limit]);
      if (limit) {
        expect(n.detail, 'quota');
        expect(n.retryAt!.difference(DateTime.now()).inSeconds,
            inInclusiveRange(50, 53));
      }
      expect([chat.ownOn, chat.entries.length], [true, 2]);
    }
    // Другая модель: тот же вопрос, новое имя.
    provider = (n, r) => http.Response('{}', 200);
    server.finals = [_says('ok')];
    await chat.setOwnLevel(AiLevel.medium);
    await chat.retry();
    expect(answer(), 'ok');
    expect(server.steps.last['own_model'], {'model': 'gemini-big', 'auto': true});
    expect(server.steps.last['seq'], 1);
  });

  group('ключ своей модели на диске — только в её хранилище', () {
    /// Файлы чата, где есть ключ.
    Future<List<String>> holders() async {
      await chat.saved;
      return [
        for (final f in store.dir.listSync(recursive: true).whereType<File>())
          if ((f.path.endsWith('.gz')
                  ? utf8.decode(gzip.decode(f.readAsBytesSync()))
                  : f.readAsStringSync())
              .contains(_key))
            f.uri.pathSegments.last,
      ];
    }

    /// Хранилище модели и его копия на случай испорченного файла.
    const both = ['state.json', 'state.json.bak'];

    Future<void> restart() async {
      await chat.saved;
      chat.dispose();
      chat = create();
      await chat.load();
    }

    /// Разговор: ключ вставлен в сообщение, чтение ответило им же.
    Future<void> talk() async {
      await activated();
      server.finals = [
        {
          'items': [
            {
              'type': 'run',
              'id': 'b1',
              'calls': [
                {'label': 'Read', 'method': 'GET', 'api': '/dns/key'},
              ],
            },
          ],
          'done': false,
        },
        _says('ok'),
      ];
      await chat.setPermissions(const AiPermissions());
      await chat.send('my key is $_key');
      await idle();
      expect(answer(), 'ok');
    }

    test('после разговора, перезапуска и удаления', () async {
      await talk();
      for (final raw in server.raw) {
        expect(raw, isNot(contains(_key)));
      }
      expect(await holders(), unorderedEquals(both));
      expect(await store.readConversation(), isNotNull);

      await restart();
      expect(chat.entries.whereType<AiRunEntry>(), hasLength(1));
      // Метка та же и после перезапуска: серверу ключ не уходит.
      server
        ..raw.clear()
        ..finals = [_says('two')];
      await chat.send('again $_key');
      expect(server.raw, isNotEmpty);
      for (final raw in server.raw) {
        expect(raw, isNot(contains(_key)));
      }
      expect(await holders(), unorderedEquals(both));

      await chat.removeOwn();
      expect(await holders(), isEmpty);
      expect(chat.entries, isNotEmpty);
      await restart();
      expect(await holders(), isEmpty);
      expect(chat.entries, isNotEmpty);
    });

    test('файл прежней сборки: ключ уходит при первой загрузке, метки те же; '
        'сам он — на следующем запуске',
        () async {
      for (final kept in [true, false]) {
        await store.eraseChats();
        final l = AiSecretLabels()
          ..collect({'token': _key})
          ..collect({'password': 'server-password-1'});
        final label = l.maskText('server-password-1');
        await store.write(AiChatDeviceState(
            token: 't' * 43,
            active: true,
            code: 'AB2C-3D4E-5FGH',
            own: kept ? own() : null));
        final old = l.toJson();
        expect('$old', contains(_key));
        await store.writeConversation(jsonEncode({
          'v': 1,
          'saved': DateTime.now().millisecondsSinceEpoch,
          'conversation': 'c',
          'seq': 2,
          'labels': old,
          'consent': <String>[],
          'entries': [
            {'t': 'user', 'text': 'hi'},
          ],
          'asks': <Object?>[],
          'next': <Object?>[],
          'rated': false,
        }));
        chat.dispose();
        chat = create();
        await chat.load();
        expect(chat.entries, hasLength(1));
        expect(await holders(),
            unorderedEquals(['conversation.json.old', if (kept) ...both]));
        expect(chat.debugRestore(label), 'server-password-1');
        await restart();
        expect(chat.entries, hasLength(1));
        expect(await holders(), unorderedEquals([if (kept) ...both]));
      }
    });

    test('место удалённого ключа пустое: метка — незнакомая', () {
      final l = AiSecretLabels()
        ..hideOwnKey(_key)
        ..collect({'password': 'server-password-1'});
      final label = l.maskText(_key);
      expect(label, isNot(contains(_key)));
      Map<String, dynamic> disk(String? k) =>
          jsonDecode(jsonEncode(l.toJson(ownKey: k))) as Map<String, dynamic>;
      expect(
          AiSecretLabels.fromJson(disk(_key), ownKey: _key).restoreBody(label),
          _key);
      final gone = AiSecretLabels.fromJson(disk(null));
      expect(() => gone.restoreBody(label), throwsA(isA<AiUnknownLabel>()));
      expect(gone.restoreBody(l.maskText('server-password-1')),
          'server-password-1');
    });
  });

  group('отказ после перезапуска тот же', () {
    Future<AiNoticeEntry> restarted() async {
      await chat.saved;
      chat.dispose();
      chat = create();
      await chat.load();
      expect(chat.entries.whereType<AiNoticeEntry>(), hasLength(1));
      return notice();
    }

    test('обрыв связи: путь и кнопка; «Повторить» отправляет вопрос', () async {
      await activated();
      provider = (n, r) => throw const SocketException('no route');
      path.complete(const AiModelPath(AiPathKind.exit,
          direction: 'vpn-2', directionName: 'AI NL', exit: 'Netherlands'));
      await chat.send('hi');
      await pumpEventQueue();
      final n = await restarted();
      expect([n.kind, n.noConnection], [AiNoticeKind.ownModel, true]);
      final p = n.path!;
      expect([p.kind, p.direction, p.directionName, p.exit],
          [AiPathKind.exit, 'vpn-2', 'AI NL', 'Netherlands']);
      provider = (n, r) => http.Response('{}', 200);
      server.finals = [_says('ok')];
      await chat.retry();
      expect([answer(), chat.entries.length], ['ok', 2]);
    });

    test('негодный ключ', () async {
      await activated();
      provider = (n, r) => http.Response('', 401);
      await chat.send('hi');
      final n = await restarted();
      expect([n.kind, n.message, n.noConnection, n.modelLimit],
          [AiNoticeKind.ownModel, 'msg-own_model_key', false, false]);
    });

    test('отказали все: лимит, слова поставщика и срок', () async {
      await activated();
      await chat.setOwnLevel(AiLevel.medium);
      provider = (n, r) => http.Response('{}', 429);
      await chat.send('hi');
      expect(asked, hasLength(2));
      final at = notice().retryAt!;
      final n = await restarted();
      expect([n.message, n.detail, n.modelLimit],
          ['msg-own_model_limit', 'quota', true]);
      expect(n.retryAt!.difference(at).inSeconds, 0);
    });

    test('разговор прежней сборки, без причины — прежний текст', () async {
      await activated();
      provider = (n, r) => http.Response('', 401);
      await chat.send('hi');
      await chat.saved;
      final j = (await store.readConversation())!;
      (j['entries'] as List).removeWhere((e) => e['t'] == 'own_refused');
      chat.dispose();
      await store.writeConversation(jsonEncode(j));
      chat = create();
      await chat.load();
      expect(notice().kind, AiNoticeKind.upstream);
    });
  });

  test('возврат к обычному режиму: тот же вопрос без own_model', () async {
    await activated();
    provider = (n, r) => http.Response('', 401);
    await chat.send('hi');
    server.regular = [_says('regular')];
    await chat.backToRegular();
    expect([answer(), chat.ownOn], ['regular', false]);
    final s = server.steps.last;
    expect([s.containsKey('own_model'), s['seq']], [false, 1]);
    expect((s['events'] as List).single, {'type': 'message', 'text': 'hi'});
    expect((await store.read()).own!.key, _key, reason: 'ключ остаётся');
  });

  test('режим переключают посреди разговора', () async {
    await activated(on: false);
    server.regular = [_says('1'), _says('3')];
    server.finals = [_says('2')];
    await chat.send('a');
    await chat.setOwnOn(true);
    await chat.send('b');
    expect(answer(), '2');
    expect([
      for (final s in server.steps) (s['seq'], s['own_model'] != null),
    ], [(1, false), (2, true), (2, true)]);
    expect({for (final s in server.steps) s['conversation']}, hasLength(1));
  });

  test('режим сменили, пока модель думает: соединение рвётся, шаг уходит '
      'обычным; новый разговор тоже его бросает', () async {
    // Тестовая среда подменяет HttpClient, а здесь нужен настоящий.
    final was = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = was);
    final slow = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => slow.close(force: true));
    var hits = StreamController<void>.broadcast();
    slow.listen((r) => hits.add(null)); // не отвечает никогда
    final there = AiProvider(
        id: 'google',
        name: 'T',
        baseUrl: 'http://127.0.0.1:${slow.port}/v1/',
        groups: const {AiLevel.low: ['m']},
        keyPage: '',
        limitsPage: '',
        keySteps: () => const []);
    final real = AiModelCaller(retryDelays: const [Duration.zero]);
    await activated();
    chat.dispose();
    chat = AiChatController(
      client: AiChatClient(
          client: () => MockClient((req) async => req.method == 'GET'
              ? http.Response('', 404)
              : http.Response.bytes(
                  utf8.encode(jsonEncode({
                    'v': 1,
                    ...server.handle(req.url.path,
                        jsonDecode(req.body) as Map<String, dynamic>),
                  })),
                  200))),
      models: () => real,
      store: () async => store,
      turnStatisticsOn: () async {},
    );
    await chat.open();
    await chat.connectOwn(AiOwnModel(provider: there, key: _key));
    server.regular = [_says('regular')];
    var hit = hits.stream.first;
    final going = chat.send('a');
    await hit;
    await chat.setOwnOn(false);
    await going.timeout(const Duration(seconds: 5));
    expect(answer(), 'regular');

    await chat.setOwnOn(true);
    hit = hits.stream.first;
    final dropped = chat.send('b');
    await hit;
    chat.deleteChat(chat.chatId!);
    await dropped.timeout(const Duration(seconds: 5));
    expect([chat.entries, chat.busy], [isEmpty, false]);
    expect(server.steps.last.containsKey('model_results'), isFalse);
    await hits.close();
  });

  test('другая модель посреди шага: начатый доделывает прежняя', () async {
    await activated();
    server
      ..rounds = [1, 1]
      ..finals = [_says('1'), _says('2')];
    provider = (n, r) async {
      if (n == 1) await chat.setOwnLevel(AiLevel.medium);
      return http.Response('{}', 200);
    };
    await chat.send('a');
    await chat.send('b');
    expect([
      for (final s in server.steps) ((s['own_model'] as Map)['model'], s['seq']),
    ], [
      for (var i = 0; i < 3; i++) (_low, 1),
      for (var i = 0; i < 3; i++) ('gemini-big', 2),
    ]);
  });

  test('сообщение, пока модель думает, ждёт очереди', () async {
    await activated();
    server.finals = [_says('1'), _says('2')];
    provider = (n, r) async {
      if (n == 1) await chat.send('second');
      return http.Response('{}', 200);
    };
    await chat.send('first');
    await idle();
    expect(answer(), '2');
    final sent = [
      for (final s in server.steps)
        if (s['model_results'] == null) (s['events'] as List).single['text'],
    ];
    expect(sent, ['first', 'second']);
  });

  test('отмена карточки уходит своей модели', () async {
    await activated();
    server.finals = [
      {
        'items': [
          {
            'type': 'run',
            'id': 'b1',
            'calls': [
              {'label': 'D', 'method': 'DELETE', 'api': '/subs/x'},
            ],
          },
        ],
        'done': false,
      },
      _says('ok'),
    ];
    await chat.send('a');
    await chat.cancelRun(chat.entries.last as AiRunEntry);
    expect(answer(), 'ok');
    final s = server.steps.elementAt(2);
    expect((s['events'] as List).single, {'type': 'run_cancelled', 'run': 'b1'});
    expect(s['own_model'], isNotNull);
  });

  test('приложение закрыли посреди запроса к модели: вопрос цел', () async {
    await activated();
    final started = Completer<void>();
    provider = (n, r) {
      if (!started.isCompleted) started.complete();
      return Completer<http.Response>().future;
    };
    unawaited(chat.send('hi'));
    await started.future;
    await chat.saved;
    chat = create();
    await chat.open();
    expect(notice().kind, AiNoticeKind.upstream);
    provider = (n, r) => http.Response('{}', 200);
    server.finals = [_says('done')];
    await chat.retry();
    expect(answer(), 'done');
  });

  test('ключ не попадает на сервер, в журнал и в файл разговора', () async {
    await activated();
    final logFrom = AppLog.I.entries.length;
    final half = _key.substring(0, 20);
    final leaks = [
      http.Response('{"error":{"message":"bad key $_key"}}', 400),
      http.Response('{"error":{"message":"bad key $half..."}}', 400),
      http.Response('{"error":{"message":"${Uri.encodeComponent(_key)}"}}', 500),
      http.Response('Incorrect key $_key', 401),
      http.Response('<html>$_key</html>', 502),
    ];
    server.finals = [_says('ok')];
    provider = (n, r) => n == 1
        ? throw http.ClientException('header Bearer $_key', r.url)
        : n - 2 < leaks.length
            ? leaks[n - 2]
            : http.Response('{"echo":"$_key"}', 200);
    await chat.send('my key is $_key');
    for (var i = 0; i < 6 && chat.entries.last is AiNoticeEntry; i++) {
      await chat.retry();
    }
    expect(answer(), 'ok');
    await chat.checkOwn(own());
    final out = [
      ...server.raw,
      for (final e in AppLog.I.entries) e.message,
      aiChatTranscript(chat),
    ].join('\n');
    expect(AppLog.I.entries.length, greaterThan(logFrom));
    expect(out, contains('model_results'));
    for (var i = 0; i + 8 <= _key.length; i++) {
      expect(out, isNot(contains(_key.substring(i, i + 8))));
    }
    expect(out, isNot(contains('generativelanguage')));
  });

  test('путь из ответа сервера: только простой относительный', () {
    final o = own();
    expect('${o.endpoint('chat/completions')}',
        '${_google.baseUrl}chat/completions');
    for (final bad in [
      '../x', 'a/../b', 'a/..', '/chat', '//evil.example/x', 'https://evil.example/',
      'http:evil', 'a?x=1', 'a#b', r'a\b', '%2e%2e/x', '', 'a//b', 'x@evil', null, 5,
    ]) {
      expect(o.endpoint(bad), isNull, reason: '$bad');
    }
    // Хвостовая черта адреса путь не ломает.
    for (final base in ['https://a.example/v1', 'https://a.example/v1//']) {
      final p = AiProvider(id: 'x', name: 'x', baseUrl: base, groups: const {AiLevel.low: ['m']},
          keyPage: '', limitsPage: '', keySteps: () => const []);
      expect('${AiOwnModel(provider: p, key: 'k').endpoint('chat/completions')}',
          'https://a.example/v1/chat/completions');
    }
  });

  test('чужой путь не выполняется, перенаправление не ведёт ключ дальше',
      () async {
    var calls = 0;
    final caller = AiModelCaller(
        client: () => MockClient((r) async {
              calls++;
              expect(r.followRedirects, isFalse);
              return http.Response('', 302,
                  headers: {'location': 'https://evil.example/'});
            }));
    final bad = await caller.ask(own(), {'id': 'm', 'path': '../x', 'body': {}});
    expect([bad['status'], calls], [0, 0]);
    final moved =
        await caller.ask(own(), {'id': 'm', 'path': 'chat/completions', 'body': {}});
    expect([moved['status'], calls], [302, 1]);
  });

  test('«Проверить»: свой разговор, текущий не тронут; умеет, не умеет, отказ',
      () async {
    await activated();
    server.finals = [_says('1'), _says('2')];
    await chat.send('a');
    final talk = server.steps.first['conversation'];
    await chat.saved;
    final before = await store.readConversation();
    server
      ..last = null
      ..check = {'ok': true, 'tools': true};
    expect((await chat.checkOwn(own(on: false))).check, {'ok': true, 'tools': true});
    final s = server.steps.last;
    expect([s['conversation'] == talk, s['seq']], [false, 1]);
    server
      ..last = null
      ..kept.clear()
      ..check = {'ok': true, 'tools': false};
    expect((await chat.checkOwn(own())).check!['tools'], isFalse);
    server
      ..last = null
      ..kept.clear();
    provider = (n, r) => http.Response('', 401);
    expect((await chat.checkOwn(own())).errorCode, 'own_model_key');
    expect(await store.readConversation(), before);
    provider = (n, r) => http.Response('{}', 200);
    server
      ..run = null
      ..check = null;
    await chat.send('b');
    expect([answer(), server.steps.last['seq'], server.steps.last['conversation']],
        ['2', 2, talk]);
  });

  group('включение без промокода', () {
    test('чистый чат: активация без кода, статистика, приветствие, выключение '
        'стирает ключ', () async {
      await chat.open();
      expect(chat.active, isFalse);
      // «Проверить» до подключения чат не включает.
      server.check = {'ok': true, 'tools': true};
      expect((await chat.checkOwn(own())).check, isNotNull);
      expect([chat.active, statistics, chat.entries], [false, 0, isEmpty]);
      server
        ..check = null
        ..last = null
        ..rounds = []
        ..finals = [_says('Hello')];
      expect(await chat.connectOwn(own()), isNull);
      await idle();
      expect([chat.active, chat.hasPromo, chat.ownOn, statistics],
          [true, false, true, 1]);
      expect(answer(), 'Hello');
      final activations =
          server.got.where((b) => b['path'] == '/v1/activate').toList();
      for (final a in activations) {
        expect([a['own_model'], a.containsKey('code')], [true, false]);
      }
      expect({for (final a in activations) a['token']}, hasLength(1));
      // Обычного режима нет: выключить свою модель нельзя.
      await chat.setOwnOn(false);
      expect(chat.ownOn, isTrue);

      expect(await chat.turnOff(), isTrue);
      expect((await store.read()).own, isNull);
      expect(await store.file.readAsString(), isNot(contains(_key)));
    });

    test('промокод после неё: разговор остаётся, режим обычный', () async {
      await activated(promo: false);
      server.finals = [_says('own')];
      await chat.send('a');
      final talk = server.steps.last['conversation'];
      expect(await chat.activate('ab2c 3d4e 5fgh'), isNull);
      expect([chat.hasPromo, chat.ownOn, chat.entries.length], [true, false, 2]);
      server.regular = [_says('regular')];
      await chat.send('b');
      final s = server.steps.last;
      expect([s['conversation'], s['seq'], s.containsKey('own_model')],
          [talk, 2, false]);
      expect((await store.read()).ownOnly, isFalse);
      // Обратно — без новой активации.
      await chat.setOwnOn(true);
      expect(chat.ownOn, isTrue);
    });

    test('нет связи — ничего не включено', () async {
      chat.dispose();
      chat = AiChatController(
          client: AiChatClient(
              client: () =>
                  MockClient((_) async => throw const SocketException('cut'))),
          store: () async => store,
          turnStatisticsOn: () async => statistics++);
      await chat.open();
      expect((await chat.connectOwn(own()))!.ok, isFalse);
      expect((await chat.checkOwn(own())).ok, isFalse);
      expect([chat.active, statistics], [false, 0]);
    });
  });

  Map<String, Object?> changesDns() => {
        'items': [
          {
            'type': 'run',
            'id': 'b1',
            'calls': [
              {'label': 'DNS', 'method': 'PUT', 'api': '/dns/rules', 'body': {}},
            ],
          },
        ],
        'done': false,
      };

  group('права при подключении', () {
    Future<void> promoChat(AiPermissions p) async {
      await store.write(AiChatDeviceState(
          token: 't' * 43, active: true, code: 'AB2C', permissions: p));
      await chat.open();
    }

    List<bool> p() => [
          for (final x in [chat.permissions])
            ...[x.bypass, x.change, x.logs, x.config, x.api],
        ];

    test('чат уже работал: спрашивает о каждом изменении, говорит об этом один '
        'раз; дальше решает человек', () async {
      await promoChat(const AiPermissions());
      await chat.connectOwn(own());
      expect(p(), [false, false, true, true, true]);
      expect(chat.entries.single, isA<AiAsksFirstEntry>());
      expect(chat.permissions.keys, isFalse);

      // Смена DNS ждёт карточку, хотя чтения идут сами.
      server.finals = [changesDns(), _says('ok')];
      await chat.send('fix dns');
      final card = chat.entries.last as AiRunEntry;
      expect([card.state, calls], [AiCardState.waiting, isEmpty]);
      await chat.approveRun(card);
      expect(calls, ['PUT /dns/rules']);

      await chat.setPermissions(const AiPermissions());
      await chat.setOwnLevel(AiLevel.medium);
      await chat.connectOwn(own(key: 'AIzaSyANOTHER-key'));
      await chat.setOwnOn(false);
      await chat.setOwnOn(true);
      await chat.activate('AB2C');
      await chat.setOwnOn(true);
      expect(p(), everyElement(isTrue));
      expect(chat.entries.whereType<AiAsksFirstEntry>(), hasLength(1));
      // Строка переживает перезапуск.
      await chat.saved;
      chat.dispose();
      chat = create();
      await chat.open();
      expect(chat.entries.whereType<AiAsksFirstEntry>(), hasLength(1));
    });

    test('оба уже выключены — без строки', () async {
      await promoChat(const AiPermissions(bypass: false, change: false));
      await chat.connectOwn(own());
      expect(chat.entries, isEmpty);
    });

    test('чат включён сразу своей моделью', () async {
      await chat.open();
      server
        ..rounds = []
        ..finals = [_says('Hello')];
      await chat.connectOwn(own());
      await idle();
      expect(p(), [false, false, true, true, true]);
      expect(chat.entries.single, isA<AiAnswerEntry>());
    });

    test('промокод: умолчание прежнее', () async {
      await chat.open();
      server.regular = [_says('Hello')];
      await chat.activate('AB2C');
      await idle();
      expect(p(), everyElement(isTrue));
    });
  });

  group('откат', () {
    Map results() => (server.steps
            .lastWhere((s) => s['model_results'] == null)['events'] as List)
        .single as Map;

    test('сервер отвечает, Google нет: изменение остаётся, отменить можно',
        () async {
      await activated();
      provider = (n, r) => n == 1
          ? http.Response('{}', 200)
          : throw const SocketException('cut');
      server.finals = [changesDns()];
      await chat.send('do');
      expect(system.log, isNot(contains('restore ai_step')));
      expect(chat.entries.whereType<AiRunEntry>().single.undone, isFalse);
      final notice = chat.entries.whereType<AiNoticeEntry>().last;
      expect([notice.kind, notice.noConnection], [AiNoticeKind.ownModel, true]);
      // Ни вопроса, ни отката позже.
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(system.log, isNot(contains('restore ai_step')));
      await chat.undoAll();
      expect(system.log.last, 'restore ai_start');
    });

    test('сервер пропал: изменение отменено, ключ и модель прежние', () async {
      await activated();
      final before = await store.file.readAsString();
      serverUp = (n) => n == 1;
      server.finals = [changesDns(), _says('ok')];
      await chat.send('do');
      expect(system.log, [
        'take ai_start', 'take ai_last', 'take ai_step', 'restore ai_step', //
      ]);
      expect([results()['rolled_back'], results()['rollback_reason']],
          [true, 'no_connection']);
      expect([chat.ownModel!.key, chat.ownModel!.level, chat.ownOn],
          [_key, AiLevel.low, true]);
      Object? saved(String s) => (jsonDecode(s) as Map)['own_model'];
      expect(saved(await store.file.readAsString()), saved(before));
      // Снапшоты приложения берут состав слота; файла чата в нём нет.
      for (final e in WorkspaceStore.kSlotEntries) {
        expect(e.name, isNot(contains('ai_chat')));
      }
      // Возможности приложения сервер видит и в этом режиме.
      for (final s in server.steps.where((s) => s['model_results'] == null)) {
        expect([s['snapshots'], s['delete_choice'], s['own_model'] != null],
            [true, 'all', true]);
      }
    });
  });

  group('отказ по стране: спросить сервер L×Box', () {
    http.Response place(int n, http.Request r) => http.Response(
        '[{"error":{"code":400,"message":"User location is not supported for '
        'the API use.","status":"FAILED_PRECONDITION"}}]',
        400);

    test('вопрос; «Не сейчас» — обычный отказ; ключ серверу не ушёл', () async {
      await activated();
      provider = place;
      await chat.send('hi');
      expect([notice().kind, notice().askServer], [AiNoticeKind.ownModel, true]);
      // Вопрос переживает перезапуск.
      await chat.saved;
      final again = create();
      await again.open();
      expect((again.entries.last as AiNoticeEntry).askServer, isTrue);
      again.dispose();
      chat.notViaServer(notice());
      expect([notice().askServer, chat.ownModel!.viaServer], [false, false]);
      for (final b in server.raw) {
        expect(b, isNot(contains(_key)));
      }
    });

    test('согласие включает галку, она хранится, шаг повторён', () async {
      await activated();
      provider = place;
      await chat.send('hi');
      final before = asked.length;
      provider = (n, r) => http.Response('{"n":$n}', 200);
      server.finals = [_says('done')];
      await chat.goViaServer(notice());
      await idle();
      expect(chat.ownModel!.viaServer, isTrue);
      expect(asked.length, greaterThan(before));
      final saved = AiOwnModel.fromJson(
          (jsonDecode(await store.file.readAsString()) as Map)['own_model'])!;
      expect([saved.viaServer, saved.withLevel(AiLevel.medium).viaServer],
          [true, true]);
    });

    /// Сервер, который спрашивает модель сам.
    Future<void> via() async {
      await activated();
      await chat.keepOwn(own().withVia(true));
      await idle();
      expect(chat.ownModel!.serverAsks, isTrue);
    }

    test('с галкой спрашивает сервер: ключ и очередь в каждом запросе, '
        'телефон к сервису не идёт', () async {
      await via();
      server = _ServerAsks([
        {
          'items': [{'type': 'status', 'text': 'Думаю'}],
          'done': false,
          'status': true,
        },
        _says('done', model: _low),
      ]);
      await chat.send('hi');
      await idle();
      expect([answer(), asked], ['done', isEmpty]);
      expect(server.steps, hasLength(2)); // и в `continue`
      for (final b in server.steps) {
        expect(b['own_model'], {
          'model': _low, 'auto': true, 'via': 'server', 'service': 'google', //
          'models': [_low], 'key': _key,
        });
        expect(b['model_results'], isNull);
      }
      // Ключ — только в запросе: не в разговоре на диске и не в журнале.
      await chat.saved;
      for (final f in store.dir.listSync().whereType<File>()) {
        if (f.path.startsWith(store.file.path)) continue; // и копия
        expect(f.readAsStringSync(), isNot(contains(_key)), reason: f.path);
      }
      for (final e in AppLog.I.entries) {
        expect(e.message, isNot(contains(_key)));
      }
    });

    final refusal = {
      'error': {
        'code': 'region_unsupported',
        'message': 'Google refused.',
        'region': true,
        'model_status': 400,
        'detail': 'User location is not supported for the API use.',
      },
    };

    test('серверу отказано по стране — тот же шаг через скрипт Google',
        () async {
      await via();
      server = _ServerAsks([refusal]);
      final sent = <Map>[];
      relayed = (b) {
        sent.add((jsonDecode(b) as Map)['body'] as Map);
        return _says('done');
      };
      await chat.send('hi');
      await idle();
      expect(answer(), 'done');
      final direct = server.steps.last;
      expect([sent.single['seq'], sent.single['events'], sent.single['own_model']],
          [direct['seq'], direct['events'], direct['own_model']]);
      expect(asked, isEmpty);
    });

    test('отказ и там — ошибка с повтором, вопроса нет', () async {
      await via();
      server = _ServerAsks([refusal, refusal]);
      relayed = (_) => refusal;
      await chat.send('hi');
      await idle();
      expect([notice().kind, notice().message, notice().askServer, notice().detail],
          [AiNoticeKind.ownModel, 'Google refused.', false,
           'User location is not supported for the API use.']);
      relayed = (_) => _says('done');
      await chat.retry();
      await idle();
      expect(answer(), 'done');
    });

    test('согласие посреди шага: исходный шаг заново, без ответов модели',
        () async {
      await activated();
      provider = place;
      await chat.send('hi');
      final first = server.steps.firstWhere((b) => b['model_results'] == null &&
          '${b['events']}'.contains('hi'));
      final asks = asked.length;
      server = _ServerAsks([_says('done')]);
      await chat.goViaServer(notice());
      await idle();
      final again = server.steps.single;
      expect([answer(), asked.length], ['done', asks]);
      expect([again['seq'], again['events'], again['model_results']],
          [first['seq'], first['events'], null]);
      expect((again['own_model'] as Map)['via'], 'server');
    });

    test('свой адрес и незнакомый серверу сервис: галка не действует, '
        'ключ на сервер не уходит', () async {
      await via();
      // Галка была включена у Google, человек перешёл на свой адрес.
      final mine = AiOwnModel(
          provider: kAiProviders.last
              .at('https://my.example.com/v1')
              .withModels(const {AiLevel.low: ['m']}),
          key: 'my-own-key-123456',
          viaServer: true);
      final other = AiOwnModel(
          provider: AiProvider(
              id: 'other',
              name: 'Other',
              baseUrl: 'https://other.example.com/v1',
              groups: const {AiLevel.low: ['m']},
              keyPage: '',
              limitsPage: '',
              keySteps: () => const []),
          key: 'other-key-123456',
          viaServer: true);
      for (final m in [mine, other]) {
        expect([m.canViaServer, m.serverAsks], [false, false]);
        expect(m.forServer.keys, ['model', 'auto']);
      }
      await chat.keepOwn(mine);
      expect(chat.ownModel!.provider.custom, isTrue);
      server = _Server()..finals = [_says('done')];
      asked.clear();
      await chat.send('hi');
      await idle();
      expect(answer(), 'done');
      expect(asked.first.url.host, 'my.example.com');
      for (final b in server.raw) {
        expect(b, isNot(contains(mine.key)));
        expect(b, isNot(contains(_key)));
        expect(b, isNot(contains('"via"')));
      }
      // Отказ по стране у своего адреса — без вопроса.
      provider = place;
      await chat.send('again');
      expect(notice().askServer, isFalse);
    });

    test('вписанный адрес известного сервиса — только точное совпадение', () {
      String? service(String url) => AiOwnModel(
              provider: kAiProviders.last
                  .at(aiCleanUrl(url) ?? url)
                  .withModels(const {AiLevel.low: ['m']}),
              key: _key,
              viaServer: true)
          .forServer['service'] as String?;
      for (final (url, id) in [
        ('https://api.openai.com/v1', 'openai'),
        ('api.openai.com/v1/', 'openai'),
        ('https://api.openai.com/v1/chat/completions', 'openai'),
        ('https://openrouter.ai/api/v1', 'openrouter'),
        ('https://api.deepseek.com', 'deepseek'),
        ('https://api.deepseek.com/v1', 'deepseek'),
      ]) {
        expect(service(url), id, reason: url);
      }
      for (final url in [
        'http://api.openai.com/v1',
        'https://api.openai.com',
        'https://api.openai.com/v2',
        'https://api.openai.com:8443/v1',
        'https://api.openai.com.example.com/v1',
        'https://my.example.com/api.openai.com/v1',
        'https://openrouter.ai/v1',
        'https://deepseek.com',
      ]) {
        expect(service(url), isNull, reason: url);
      }
    });

    test('отказ OpenAI по стране — вопрос, другую модель не спрашивают',
        () async {
      await activated();
      await chat.keepOwn(AiOwnModel(
          provider: kAiProviders.last
              .at('https://api.openai.com/v1')
              .withModels(const {AiLevel.low: ['m', 'n']}),
          key: 'my-own-key-123456'));
      asked.clear();
      provider = (n, r) => http.Response(
          // Только слова: код в их описании не назван.
          '{"error":{"message":"Country, region, or territory not supported"}}',
          403);
      await chat.send('hi');
      expect([notice().askServer, asked.length], [true, 1]);
    });

    test('счётчик: число сервера за шаг, повтор не удваивает', () async {
      await via();
      Map<String, Object?> used(int requests, int tokens, Map<String, Object?> r) => {
            ...r,
            'own_used': {
              _low: {'requests': requests, 'tokens': tokens},
              if (requests > 2) 'gemini-big': {'requests': 1, 'tokens': 0},
            },
          };
      server = _ServerAsks([
        used(2, 100, refusal), // прямо отказано
        used(3, 150, refusal), // повтор того же шага
        used(1, 40, _says('done')),
      ]);
      relayed = (_) => used(2, 100, refusal);
      await chat.send('hi');
      await idle();
      expect(chat.usedToday, (requests: 2, tokens: 100));
      relayed = (_) => used(3, 150, _says('done'));
      await chat.retry();
      await idle();
      expect(answer(), 'done');
      expect(chat.usedToday, (requests: 4, tokens: 150));
      expect(chat.usedTodayByModel['gemini-big'], (requests: 1, tokens: 0));
      expect(chat.usedInConversation, (requests: 4, tokens: 150));
      // Следующий шаг считается заново.
      relayed = (_) => used(1, 40, _says('more'));
      await chat.send('again');
      await idle();
      expect(chat.usedToday, (requests: 5, tokens: 190));
    });

    test('проверка идёт тем же путём', () async {
      await activated();
      server = _ServerAsks([
        {'check': {'ok': true, 'tools': true, 'model': _low}},
      ]);
      final r = await chat.probeOwn(own().withVia(true), _low);
      expect([r.reply.check!['tools'], r.took, r.lostPath, asked],
          [true, null, null, isEmpty]);
      expect((server.steps.single['own_model'] as Map)['key'], _key);
    });

    test('другой отказ и свой адрес — без вопроса', () async {
      await activated();
      provider = (n, r) => http.Response('{"error":{"message":"busy"}}', 500);
      await chat.send('hi');
      expect(notice().askServer, isFalse);
      expect(own().canViaServer, isTrue);
      expect(
          AiOwnModel(provider: kAiProviders.last, key: _key).canViaServer,
          isFalse);
    });

    test('при проверке', () async {
      await activated();
      provider = place;
      final r = await chat.probeOwn(own(), _low);
      expect(r.askServer, isTrue);
      expect((await chat.probeOwn(own().withVia(true), _low)).askServer, isFalse);
    });
  });

  test('отказ называет модель, а по стране — и путь; хранится', () async {
    await activated();
    provider = (n, r) => http.Response(
        '[{"error":{"code":400,"message":"User location is not supported for '
        'the API use.","status":"FAILED_PRECONDITION"}}]',
        400);
    await chat.send('hi');
    expect([notice().model, notice().noConnection], [_low, false]);
    path.complete(const AiModelPath(AiPathKind.exit,
        direction: 'vpn-1', directionName: 'AI NL', exit: 'S', pool: 3));
    await pumpEventQueue();
    expect([notice().path!.exit, notice().path!.pool], ['S', 3]);
    await chat.saved;
    final again = create();
    await again.open();
    final n = again.entries.last as AiNoticeEntry;
    expect([n.model, n.path!.pool], [_low, 3]);
    again.dispose();
  });

  test('другой отказ — модель без пути', () async {
    await activated();
    provider = (n, r) => http.Response('{"error":{"message":"busy"}}', 500);
    await chat.send('hi');
    path.complete(const AiModelPath(AiPathKind.vpnOff));
    await pumpEventQueue();
    expect([notice().model, notice().path], [_low, null]);
  });

  test('ключ с пробелами и переводом строки', () {
    expect(AiOwnModel.cleanKey(' AIza\nSy \u200B12\t3\r\n'), 'AIzaSy123');
  });

  test('хранение: туда и обратно; незнакомый поставщик — нет своей модели', () {
    final o = AiOwnModel.fromJson(jsonDecode(jsonEncode(own(on: false).toJson())))!;
    expect([o.key, o.level, o.on, o.provider.id],
        [_key, AiLevel.low, false, 'google']);
    expect(AiOwnModel.fromJson({'provider': 'z', 'key': 'k', 'model': 'm'}), isNull);
  });
}

/// Модель спрашивает сам сервер: только готовые ответы.
class _ServerAsks extends _Server {
  _ServerAsks(this.replies);
  final List<Map<String, Object?>> replies;

  @override
  Map<String, Object?> handle(String path, Map<String, dynamic> body) {
    got.add({'path': path, ...body});
    return path == '/v1/chat' ? replies.removeAt(0) : {'ok': true};
  }
}

/// Забывает шаг вместе с ответами модели.
class _Forgetful extends _Server {
  @override
  Map<String, Object?> handle(String path, Map<String, dynamic> body) {
    if (body['model_results'] != null) {
      got.add({'path': path, ...body});
      run = null;
      return _error('model_lost');
    }
    return super.handle(path, body);
  }
}
