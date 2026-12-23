// 802 — исполнитель пачек AI-чата: порядок, остановка, согласие, метки, одна
// пересборка.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/services/ai_chat/batch_runner.dart';
import 'package:lxbox/services/ai_chat/data_kinds.dart';
import 'package:lxbox/services/ai_chat/secret_labels.dart';
import 'package:lxbox/services/ai_chat/secret_sources.dart';
import 'package:lxbox/services/debug/contract/errors.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/debug/transport/router.dart';
import 'package:lxbox/services/settings_storage.dart';

import '../../contract_paths.dart';
import '../assistant/assistant_fixtures.dart';

void main() {
  const d = '⟦testtest⟧';
  const all = {...AiDataKind.values};
  late AiSecretLabels labels;
  late List<String> seen;
  late Map<String, DebugResponse Function(String body)> answers;

  setUpAll(loadTestRegistry);
  setUp(() async {
    await setUpTempStorage();
    SettingsStorage.configDirty = false;
    labels = AiSecretLabels(delimiter: d);
    seen = [];
    answers = {};
    DebugRegistry.I.home = HomeController();
    DebugRegistry.I.sub = SubscriptionController();
  });
  tearDown(() {
    DebugRegistry.I.home?.dispose();
    DebugRegistry.I.sub?.dispose();
    DebugRegistry.I.home = null;
    DebugRegistry.I.sub = null;
    SettingsStorage.configDirty = false;
  });

  /// Подставной API: записывает, что пришло, отвечает из [answers].
  AiBatchRunner fake({int max = kAiMaxResultBytes}) {
    final router = Router();
    for (final p in ['/rules', '/subs', '/action', '/config', '/logs',
      '/files', '/assistant', '/device']) {
      router.mount(p, (req, ctx) async {
        final body = utf8.decode(req.body);
        seen.add('${req.method} ${req.uri}${body.isEmpty ? '' : ' $body'}');
        final a = answers['${req.method} ${req.path}'];
        return a == null ? const JsonResponse({'ok': true}) : a(body);
      });
    }
    return AiBatchRunner(
      labels: labels,
      collectSecrets: AiSecretCollector(labels).collect,
      router: router,
      maxResultBytes: max,
    );
  }

  AiCall call(String route, [Object? body]) {
    final i = route.indexOf(' ');
    return AiCall(
        method: route.substring(0, i), api: route.substring(i + 1), body: body);
  }

  DebugResponse dirty(String _) {
    SettingsStorage.configDirty = true;
    return const JsonResponse({'id': 'r1'}, status: 201);
  }

  DebugResponse clean(String _) {
    SettingsStorage.configDirty = false;
    return const JsonResponse({'ok': true});
  }

  DebugResponse conflict(String _) => const ErrorResponse(Conflict('locked'));

  test('чтения идут подряд, ошибка их не останавливает', () async {
    answers['GET /rules/x'] = conflict;
    final r = await fake().run(
        [call('GET /rules/x'), call('GET /rules')],
        consent: all, approved: false);
    expect([for (final x in r) x.status], [409, 200]);
  });

  test('изменение без карточки не выполняется', () async {
    final runner = fake();
    await expectLater(
        runner.run([call('POST /rules')], consent: all, approved: false),
        throwsStateError);
    expect(seen, isEmpty);
  });

  test('пачка с изменением встаёт на первой ошибке', () async {
    answers['POST /subs'] = conflict;
    final r = await fake().run(
        [call('POST /rules'), call('POST /subs'), call('POST /rules')],
        consent: all, approved: true);
    expect([for (final x in r) x.toJson()], [
      {'status': 200, 'body': {'ok': true}},
      {
        'status': 409,
        'body': {
          'error': {'code': 'conflict', 'message': 'locked'}
        }
      },
      {'status': 0, 'skipped': true},
    ]);
    expect(seen, hasLength(2));
  });

  group('always', () {
    AiCall always(String route) => AiCall.fromJson({
          'method': route.split(' ').first,
          'api': route.split(' ').last,
          'always': true,
        })!;

    test('идёт после ошибки, остальные после него — нет', () async {
      answers['POST /subs'] = conflict;
      final r = await fake().run([
        call('POST /subs'),
        call('POST /rules'),
        always('POST /action/stop-vpn'),
        call('POST /rules'),
      ], consent: all, approved: true);
      expect([for (final x in r) x.status], [409, 0, 200, 0]);
      expect(seen, ['POST /subs', 'POST /action/stop-vpn']);
    });

    test('без ошибки — обычный вызов по порядку', () async {
      final r = await fake().run(
          [always('POST /action/stop-vpn'), call('POST /rules')],
          consent: all, approved: true);
      expect([for (final x in r) x.status], [200, 200]);
    });

    test('ошибка самого always останавливает обычные', () async {
      answers['POST /action/stop-vpn'] = conflict;
      final r = await fake().run(
          [always('POST /action/stop-vpn'), call('POST /rules')],
          consent: all, approved: true);
      expect([for (final x in r) x.status], [409, 0]);
    });

    test('после неудачной пересборки VPN возвращается', () async {
      answers['POST /rules'] = dirty;
      answers['POST /action/rebuild-config'] = conflict;
      final r = await fake().run([
        call('POST /rules'),
        call('POST /action/reload-vpn'),
        call('POST /subs'),
        always('POST /action/start-vpn?wait=20'),
      ], consent: all, approved: true);
      expect([for (final x in r) x.status], [201, 0, 0, 200]);
      expect(r.first.rebuild?.status, 409);
      expect(seen, [
        'POST /rules',
        'POST /action/rebuild-config',
        'POST /action/start-vpn?wait=20',
      ]);
    });

    test('пересборка перед самим always не удалась — он всё равно идёт',
        () async {
      answers['POST /rules'] = dirty;
      answers['POST /action/rebuild-config'] = conflict;
      final r = await fake().run([
        call('POST /rules'),
        always('POST /action/reconnect'),
        call('POST /subs'),
      ], consent: all, approved: true);
      expect([for (final x in r) x.status], [201, 200, 0]);
      expect(r.first.rebuild?.status, 409);
    });

    test('отказ до начала — не выполняется ничего', () {
      final r = fake().refuse([
        call('POST /subs', {'input': '${d}KEY9$d'}),
        always('POST /action/start-vpn'),
      ], all);
      expect([for (final x in r!) x.status], [400, 0]);
      expect(seen, isEmpty);
    });

    test('согласие и карточка — как у любого вызова', () async {
      final c = always('POST /action/start-vpn');
      expect(AiBatchRunner.needsCard([c]), isTrue);
      await expectLater(
          fake().run([c], consent: all, approved: false), throwsStateError);
      expect(
          fake().refuse(
              [always('GET /logs'), call('POST /rules')], const {})!.first.status,
          403);
    });

    test('в чтениях ничего не меняет', () async {
      answers['GET /rules/x'] = conflict;
      final r = await fake().run(
          [call('GET /rules/x'), always('GET /subs'), call('GET /rules')],
          consent: all, approved: false);
      expect([for (final x in r) x.status], [409, 200, 200]);
    });
  });

  group('согласие', () {
    test('чтение вида без согласия — отказ, остальные идут', () async {
      final r = await fake().run(
          [call('GET /logs?level=error'), call('GET /rules')],
          consent: {AiDataKind.config}, approved: false);
      expect(r.first.toJson(), {
        'status': 403,
        'body': {'error': 'consent_required', 'what': 'logs'},
      });
      expect(r.last.status, 200);
      expect(seen, ['GET /rules']);
    });

    test('изменение без согласия отказывается до карточки', () {
      final r = fake().refuse(
          [call('POST /rules'), call('POST /subs')], {AiDataKind.logs});
      expect([for (final x in r!) x.status], [403, 0]);
      expect(seen, isEmpty);
    });
  });

  group('метки', () {
    const url = 'https://sub.example.com/private-path/abcdef';
    String label() => labels.maskText(url, message: true);

    test('в чтении метка — отказ, вызов не уходит', () async {
      final l = label();
      final r = await fake().run([
        call('POST /assistant/check-url', {'url': 'https://x.example/?k=$l'}),
        call('GET /rules?q=${Uri.encodeQueryComponent(l)}'),
      ], consent: all, approved: false);
      for (final x in r) {
        expect(x.toJson(), {
          'status': 400,
          'body': {'error': 'secret label in a read'},
        });
      }
      expect(seen, isEmpty);
    });

    test('в одобренной пачке встаёт ключ, в ответе снова метка', () async {
      answers['POST /subs'] = (b) => JsonResponse({'got': b}, status: 201);
      final l = label();
      final r = await fake()
          .run([call('POST /subs', {'input': l})], consent: all, approved: true);
      expect(seen.first, 'POST /subs {"input":"$url"}');
      expect(jsonEncode(r.single.toJson()), isNot(contains('private-path')));
      expect('${(r.single.body as Map)['got']}', contains(l));
    });

    test('неизвестная метка — отказ до карточки', () {
      final r = fake().refuse([
        call('POST /subs', {'input': '${d}KEY9$d'}),
      ], all);
      expect(r!.single.status, 400);
    });

    test('ключ узла из хранилища не уходит и в тексте файла', () async {
      await SettingsStorage.setVar('debug_token', 'tok-0123456789abcdef');
      answers['GET /files/crash'] = (_) =>
          BytesResponse(utf8.encode('panic: tok-0123456789abcdef'));
      final r = await fake().run([call('GET /files/crash?name=a')],
          consent: all, approved: false);
      expect('${r.single.body}', startsWith('panic: '));
      expect('${r.single.body}', isNot(contains('tok-0123')));
    });
  });

  test('журнал уходит как есть', () async {
    await SettingsStorage.setVar('debug_token', 'tok-0123456789abcdef');
    answers['GET /logs'] =
        (_) => const JsonResponse([{'message': 'tok-0123456789abcdef'}]);
    final r = await fake()
        .run([call('GET /logs')], consent: all, approved: false);
    expect('${r.single.body}', contains('tok-0123456789abcdef'));
  });

  test('двоичный ответ — только размер', () async {
    answers['GET /files/srs'] = (_) => BytesResponse([0, 255, 254, 1]);
    final r = await fake().run([call('GET /files/srs?ruleId=a')],
        consent: all, approved: false);
    expect(r.single.body, {'binary': true, 'size': 4});
  });

  test('слишком большой ответ чтения — 413, изменения — его статус', () async {
    DebugResponse big(String _) => JsonResponse({'x': 'y' * 500});
    answers['GET /rules'] = big;
    answers['POST /rules'] = big;
    final a = await fake(max: 200)
        .run([call('GET /rules')], consent: all, approved: false);
    expect(a.single.status, 413);
    final b = await fake(max: 200)
        .run([call('POST /rules')], consent: all, approved: true);
    expect(b.single.status, 200);
    expect((b.single.body as Map)['size'], greaterThan(200));
  });

  test('адрес с хостом и чужой метод не выполняются', () async {
    final r = await fake().run(
        [call('GET //evil.example/rules'), call('GET https://evil.example/')],
        consent: all, approved: false);
    expect([for (final x in r) x.status], [400, 400]);
    expect(fake().refuse([call('OPTIONS /rules')], all)!.single.status, 400);
  });

  group('пересборка', () {
    const rebuild = 'POST /action/rebuild-config';
    const reload = 'POST /action/reload-vpn';
    setUp(() {
      answers['POST /rules'] = dirty;
      answers[rebuild] = clean;
    });

    test('одна, перед перезапуском', () async {
      final r = await fake().run([
        call('POST /rules?rebuild=true&at=1'),
        call('POST /rules?rebuild=true'),
        call(reload),
      ], consent: all, approved: true);
      expect(seen, ['POST /rules?at=1', 'POST /rules', rebuild, reload]);
      expect([for (final x in r) x.rebuild?.status], [null, 200, null]);
    });

    test('без перезапуска — после последнего изменения', () async {
      final r = await fake().run([call('POST /rules'), call('GET /rules')],
          consent: all, approved: true);
      expect(seen, ['POST /rules', 'GET /rules', rebuild]);
      expect(r.last.toJson()['rebuild'], {
        'status': 200,
        'body': {'ok': true},
      });
    });

    test('без изменений конфига её нет', () async {
      await fake().run([call('POST /action/stop-vpn')],
          consent: all, approved: true);
      expect(seen, ['POST /action/stop-vpn']);
    });

    test('не удалась — перезапуска нет', () async {
      answers[rebuild] = conflict;
      final r = await fake().run([call('POST /rules'), call(reload)],
          consent: all, approved: true);
      expect(seen, ['POST /rules', rebuild]);
      expect(r.first.status, 201);
      expect(r.first.rebuild!.status, 409);
      expect(r.last.skipped, isTrue);
    });

    test('после ошибки посреди пачки сделанное пересобирается', () async {
      answers['POST /subs'] = conflict;
      final r = await fake().run(
          [call('POST /rules'), call('POST /subs'), call(reload)],
          consent: all, approved: true);
      expect(seen, ['POST /rules', 'POST /subs', rebuild]);
      expect([for (final x in r) x.status], [201, 409, 0]);
    });

    test('настройки меняли до пачки — перезапуск сначала пересобирает',
        () async {
      SettingsStorage.configDirty = true;
      final r =
          await fake().run([call(reload)], consent: all, approved: true);
      expect(seen, [rebuild, reload]);
      expect(r.single.rebuild!.status, 200);
    });

    test('записанный целиком конфиг перезапуск не стирает', () async {
      SettingsStorage.configDirty = true;
      final runner = fake();
      await runner.run([call('PUT /config', {'log': {}}), call(reload)],
          consent: all, approved: true);
      await runner.run([call(reload)], consent: all, approved: true);
      expect(seen, ['PUT /config {"log":{}}', reload, reload]);
    });

    test('своя пересборка модели не повторяется', () async {
      await fake().run([call('POST /rules'), call(rebuild), call(reload)],
          consent: all, approved: true);
      expect(seen, ['POST /rules', rebuild, reload]);
    });
  });

  test('настоящий роутер: правило создаётся и читается', () async {
    final runner = AiBatchRunner(
      labels: labels,
      collectSecrets: AiSecretCollector(labels).collect,
    );
    final r = await runner.run([
      call('POST /rules', {
        'name': 'Chat',
        'kind': 'inline',
        'packages': ['org.example.chat'],
      }),
    ], consent: all, approved: true);
    expect(r.single.status, 201);
    // Пересборка сеет правила пресетов — своё ищется по имени.
    expect([for (final x in await SettingsStorage.getCustomRules()) x.name],
        contains('Chat'));
    expect(r.single.rebuild, isNotNull);
    final list =
        await runner.run([call('GET /rules')], consent: all, approved: false);
    expect([for (final x in list.single.body as List) (x as Map)['name']],
        contains('Chat'));
  });
}
