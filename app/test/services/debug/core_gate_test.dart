// Правка через Debug API и AI-чат, с которой ядро не примет конфиг, не
// сохраняется; ядро здесь подставное и судит настоящий собранный конфиг.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/ai_chat/batch_runner.dart';
import 'package:lxbox/services/ai_chat/data_kinds.dart';
import 'package:lxbox/services/ai_chat/secret_labels.dart';
import 'package:lxbox/services/debug/context.dart';
import 'package:lxbox/services/debug/contract/errors.dart';
import 'package:lxbox/services/debug/core_gate.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/edit_routes.dart';
import 'package:lxbox/services/debug/handlers/help.dart';
import 'package:lxbox/services/debug/transport/request.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/debug/transport/server.dart'
    show buildDebugRouter;
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/vpn/box_vpn_client.dart';

import '../../contract_paths.dart';
import '../assistant/assistant_fixtures.dart';

const _channel = MethodChannel('com.leadaxe.lxbox/methods');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SubscriptionController sub;
  late List<String> saved;
  late int asked;

  /// Чем ядро отвечает на конфиг: текст отказа, `''` — принято, `null` —
  /// молчит.
  late Future<String?> Function(String config) core;

  setUpAll(loadTestRegistry);
  setUp(() async {
    await setUpTempStorage();
    SettingsStorage.configDirty = false;
    saved = [];
    asked = 0;
    core = (c) async => c.contains('bad.test')
        ? 'parse route.rules[0]: bad domain'
        : '';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      if (call.method != 'saveConfig') return null;
      saved.add('${(call.arguments as Map)['config']}');
      return true;
    });
    DebugRegistry.I.home = HomeController();
    DebugRegistry.I.sub = sub = SubscriptionController();
    await sub.init();
    await sub.rehydrationDone;
  });
  tearDown(() async {
    await SettingsStorage.settleSavesForTesting();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
    DebugRegistry.I.home?.dispose();
    DebugRegistry.I.sub?.dispose();
    DebugRegistry.I.home = null;
    DebugRegistry.I.sub = null;
    SettingsStorage.configDirty = false;
  });

  Future<CoreCheck?> check(String config) async {
    asked++;
    final r = await core(config);
    return r == null ? null : CoreCheck(ok: r.isEmpty, error: r);
  }

  Future<({int status, Map<String, dynamic> body})> api(String route,
      [Object? body]) async {
    final at = route.indexOf(' ');
    final uri = Uri.parse(route.substring(at + 1));
    try {
      final r = await coreGated(buildDebugRouter().handle, check: check)(
        DebugRequest.forTest(
          method: route.substring(0, at),
          path: uri.path,
          query: uri.queryParameters,
          body: body == null ? const [] : utf8.encode(jsonEncode(body)),
        ),
        DebugContext(
            registry: DebugRegistry.I, appStartedAt: DateTime.utc(2026)),
      );
      final b = jsonDecode(jsonEncode((r as JsonResponse).body));
      return (
        status: r.status,
        body: b is Map<String, dynamic> ? b : {'list': b}
      );
    } on DebugError catch (e) {
      return (
        status: e.status,
        body: jsonDecode(jsonEncode(e.toJson())) as Map<String, dynamic>
      );
    }
  }

  Map<String, Object?> rule(String domain, [String? name]) => {
        'kind': 'inline',
        'name': name ?? domain,
        'domains': [domain],
        'outbound': 'direct-out',
      };

  Future<List<String>> ruleNames() async =>
      [for (final r in await SettingsStorage.getCustomRules()) r.name];

  Future<String> stored() async =>
      jsonEncode(await SettingsStorage.exportRaw());

  group('одна правка', () {
    test('негодная — 422 со словами ядра и полем, настройки прежние', () async {
      await api('POST /rules', rule('good.test'));
      final before = await stored();
      SettingsStorage.configDirty = false;
      final r = await api('POST /rules', rule('bad.test'));
      expect(r.status, 422);
      expect(r.body['error']['message'],
          contains('parse route.rules[0]: bad domain'));
      expect(r.body['error']['message'], contains('Nothing was changed'));
      expect(r.body['field'], 'rule');
      expect(await stored(), before);
      expect(SettingsStorage.configDirty, isFalse);
      expect(saved, isEmpty);
    });

    test('поле PATCH называет, только если оно одно', () async {
      final id = (await api('POST /rules', rule('good.test'))).body['id'];
      final one = await api('PATCH /rules/$id', {
        'domains': ['bad.test']
      });
      expect((one.status, one.body['field']), (422, 'domains'));
      final two = await api('PATCH /rules/$id', {
        'domains': ['bad.test'],
        'name': 'x',
      });
      expect(two.status, 422);
      expect(two.body.containsKey('field'), isFalse);
    });

    test('годная сохраняется; с rebuild — и конфиг, одной сборкой', () async {
      final r = await api('POST /rules?rebuild=true', rule('good.test'));
      expect(r.status, 201);
      expect(r.body['rebuilt'], true);
      expect(await ruleNames(), contains('good.test'));
      expect(asked, 1);
      expect(saved.single, contains('good.test'));
      expect(SettingsStorage.configDirty, isFalse);
      expect(r.body.keys.where((k) => k.startsWith('core_')), isEmpty);
    });

    test('без rebuild конфиг не пишется и остаётся устаревшим', () async {
      expect((await api('POST /rules', rule('good.test'))).status, 201);
      expect(saved, isEmpty);
      expect(SettingsStorage.configDirty, isTrue);
    });

    test('ядро молчит — сохранено, в ответе сказано', () async {
      core = (_) async => null;
      final r = await api('POST /rules', rule('bad.test'));
      expect(r.status, 201);
      expect(r.body['core_check'], contains('did not answer'));
      expect(await ruleNames(), contains('bad.test'));
    });

    test('конфиг не принимался и раньше — сохранено, старая ошибка названа',
        () async {
      core = (_) async => 'old trouble';
      final r = await api('POST /rules', rule('good.test'));
      expect(r.status, 201);
      expect(r.body['core_error_before'], contains('old trouble'));
      expect(await ruleNames(), contains('good.test'));
    });

    test('удаление, выключение и перестановка ядра не касаются', () async {
      core = (_) async => null;
      final id = (await api('POST /rules', rule('bad.test'))).body['id'];
      core = (_) async => 'no';
      asked = 0;
      expect((await api('PATCH /rules/$id', {'enabled': false})).status, 200);
      expect((await api('DELETE /rules/$id')).status, 200);
      expect(asked, 0);
      expect(await ruleNames(), isNot(contains('bad.test')));
    });

    test('переменная не из конфига идёт мимо проверки', () async {
      expect(
          (await api('PUT /settings/vars/haptic_enabled', {'value': 'false'}))
              .status,
          200);
      expect(asked, 0);
    });

    test('ошибка самого вызова — как прежде, ядро не спрашивают', () async {
      final r = await api('POST /rules', {'kind': 'nonsense'});
      expect(r.status, 400);
      expect(asked, 0);
    });
  });

  group('правка человека, пока ядро думает', () {
    test('не теряется, когда правку API приняли', () async {
      var first = true;
      core = (_) async {
        if (first) {
          first = false;
          await SettingsStorage.setVar('dns_strategy', 'ipv4_only');
        }
        return '';
      };
      expect((await api('POST /rules', rule('good.test'))).status, 201);
      expect(await SettingsStorage.getVar('dns_strategy', ''), 'ipv4_only');
      expect(await ruleNames(), contains('good.test'));
      expect(asked, 2, reason: 'правка повторена поверх новых настроек');
    });

    test('не теряется, когда правке API отказано', () async {
      core = (c) async {
        await SettingsStorage.setVar('dns_strategy', 'ipv4_only');
        return c.contains('bad.test') ? 'no' : '';
      };
      expect((await api('POST /rules', rule('bad.test'))).status, 422);
      expect(await SettingsStorage.getVar('dns_strategy', ''), 'ipv4_only');
      expect(await ruleNames(), isNot(contains('bad.test')));
    });

    test('в списке серверов — тоже', () async {
      await sub.addFolder('Mine');
      var first = true;
      core = (_) async {
        if (first) {
          first = false;
          await sub.renameAt(0, 'Renamed');
        }
        return '';
      };
      expect((await api('POST /folders', {'name': 'Second'})).status,
          lessThan(300));
      expect([for (final e in sub.entries) e.name], ['Renamed', 'Second']);
    });

    test('меняют без остановки — 409, правка не сохранена', () async {
      var n = 0;
      core = (_) async {
        await SettingsStorage.setVar('tun_mtu', '${1300 + n++}');
        return '';
      };
      final r = await api('POST /rules', rule('good.test'));
      expect(r.status, 409);
      expect(await ruleNames(), isNot(contains('good.test')));
    });

    test('экран не видит правку до ответа ядра', () async {
      Object? seen;
      core = (_) async {
        seen = sub.entries.length;
        return '';
      };
      await api('POST /folders', {'name': 'New'});
      expect(seen, 0);
      expect(sub.entries, hasLength(1));
    });
  });

  group('серверы', () {
    String ss(String name) =>
        'ss://YWVzLTEyOC1nY206cGFzcw==@192.0.2.${name.length}:8388#$name';

    /// Ядро называет первый узел с «Bad» в имени, как настоящее.
    Future<String?> named(String config) async {
      final outs = (jsonDecode(config) as Map)['outbounds'] as List;
      for (final (i, o) in outs.indexed) {
        final tag = '${(o as Map)['tag']}';
        if (tag.contains('Bad') && o['type'] == 'shadowsocks') {
          return 'initialize outbound[$i] shadowsocks[$tag]: bad key';
        }
      }
      return '';
    }

    test('единственный негодный — отказ', () async {
      core = named;
      final r = await api('POST /subs', {'input': ss('Bad')});
      expect(r.status, 422);
      expect(r.body['error']['message'], contains('bad key'));
      expect(r.body['field'], 'input');
      expect(sub.entries, isEmpty);
    });

    test('среди годных — сохранён выключенным, с причиной', () async {
      core = named;
      final folder =
          (await api('POST /folders', {'name': 'F'})).body['id'] as String?;
      final id = folder ?? sub.entries.single.id;
      final r = await api('POST /folders/$id/members',
          {'input': '${ss('Good')}\n${ss('Bad')}'});
      expect(r.status, 201);
      expect([for (final x in r.body['core_rejected'] as List) x['reason']],
          ['bad key']);
      final members = (sub.entries.single.list as FolderServers).members;
      expect([for (final m in members) m.enabled], [true, false]);
    });

    test('негодный сервер был и раньше — чужой правке не мешает', () async {
      core = (_) async => null;
      await api('POST /subs', {'input': ss('Bad')});
      core = named;
      final r = await api('POST /rules', rule('good.test'));
      expect(r.status, 201);
      expect(r.body['core_error_before'], contains('bad key'));
      expect(sub.entries.single.enabled, isTrue);
    });
  });

  group('пачка AI-чата', () {
    Future<List<AiCallResult>> batch(List<AiCall> calls) => AiBatchRunner(
          labels: AiSecretLabels(),
          collectSecrets: () async {},
          coreCheck: check,
        ).run(calls, consent: {...AiDataKind.values}, approved: true);

    AiCall call(String route, [Object? body]) {
      final at = route.indexOf(' ');
      return AiCall(
          method: route.substring(0, at),
          api: route.substring(at + 1),
          body: body);
    }

    test('одна негодная — не сохранено ничего, виновник назван', () async {
      final before = await stored();
      final r = await batch([
        call('POST /rules', rule('a.test')),
        call('POST /rules', rule('bad.test')),
        call('POST /rules', rule('c.test')),
      ]);
      expect([for (final x in r) x.status], [0, 422, 0]);
      final text = '${(r[1].body as Map)['error']['message']}';
      expect(text, contains('parse route.rules[0]: bad domain'));
      expect(text, contains('Nothing of these 3 changes was saved'));
      expect(r[0].toJson()['note'], contains('not saved'));
      expect(await stored(), before);
      expect(saved, isEmpty);
    });

    test('годная — одна проверка и одна запись конфига', () async {
      final r = await batch([
        call('POST /rules', rule('a.test')),
        call('GET /rules'),
        call('POST /rules', rule('b.test')),
      ]);
      expect([for (final x in r) x.status], [201, 200, 201]);
      expect(jsonEncode(r[1].body), contains('a.test'),
          reason: 'чтение видит правку той же пачки');
      expect(r.last.rebuild?.status, 200);
      expect(asked, 1);
      expect(saved, hasLength(1));
      expect(await ruleNames(), containsAll(['a.test', 'b.test']));
    });

    test('негодное промежуточное состояние не мешает', () async {
      core = (c) async =>
          c.contains('left.test') != c.contains('right.test') ? 'no pair' : '';
      final r = await batch([
        call('POST /rules', rule('left.test')),
        call('POST /rules', rule('right.test')),
      ]);
      expect([for (final x in r) x.status], [201, 201]);
      expect(await ruleNames(), containsAll(['left.test', 'right.test']));
    });

    test('перезапуск после отказа не выполняется', () async {
      final r = await batch([
        call('POST /rules', rule('bad.test')),
        call('POST /action/reload-vpn'),
      ]);
      expect(r[0].status, 422);
      expect(r[1].skipped, isTrue);
    });
  });

  test('каждый изменяющий вызов настроек отнесён к проверке или к исключению',
      () async {
    final r = await helpHandler(
        DebugRequest.forTest(path: '/help', query: {'format': 'json'}),
        DebugContext(
            registry: DebugRegistry.I, appStartedAt: DateTime.utc(2026)));
    // Не через копию: сеть, действующее сразу и то, чего нет в конфиге.
    const others = {
      'POST /subs/{id}/refresh', // узлы от провайдера
      'POST /subs/{id}/rules', // правила разбора подписки
      'PATCH /subs/{id}/rules/{idx}',
      'DELETE /subs/{id}/rules/{idx}',
      'POST /subs/{id}/rules/reorder',
      'POST /folders/{id}/probe',
      'POST /nodes/test',
      'PUT /settings/app', // настройки самого приложения
      'PUT /settings/node_sort',
      'PUT /settings/config_locked',
      'PUT /settings/ping_options',
      'PUT /settings/ping_options/groups/{tag}',
      'DELETE /settings/ping_options/groups/{tag}',
      'PUT /settings/core_logs_enabled',
      'PUT /settings/core_logs_verbose',
      'PUT /settings/vpn/allow_bypass',
      'PUT /settings/vpn/allow_tailscale_ssh',
      'PUT /settings/vpn/keep_on_exit',
      'PUT /settings/vpn/background_mode',
      'POST /settings/rebuild-config',
      'DELETE /settings/vars/{key}',
    };
    const areas = {
      'rules', 'subs', 'nodes', 'directions', 'mixins', 'chains', 'folders',
      'settings', //
    };
    final unknown = <String>[];
    for (final e in ((r as JsonResponse).body as Map)['endpoints'] as List) {
      final path = '${(e as Map)['path']}'.split('?').first;
      if (!areas.contains(path.split('/')[1])) continue;
      for (final m in '${e['method']}'.split('|')) {
        final route = '$m $path';
        if (m == 'GET' ||
            kCheckedEdits.containsKey(route) ||
            kFreeEdits.contains(route) ||
            others.contains(route)) {
          continue;
        }
        unknown.add(route);
      }
    }
    expect(unknown, isEmpty);
  });
}
