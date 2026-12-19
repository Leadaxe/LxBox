// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/debug/context.dart';
import 'package:lxbox/services/debug/contract/errors.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/handlers/assistant.dart';
import 'package:lxbox/services/debug/handlers/backup.dart';
import 'package:lxbox/services/debug/handlers/chains.dart';
import 'package:lxbox/services/debug/handlers/core_reject.dart';
import 'package:lxbox/services/debug/handlers/directions.dart';
import 'package:lxbox/services/debug/handlers/folders.dart';
import 'package:lxbox/services/debug/handlers/impair.dart';
import 'package:lxbox/services/debug/handlers/mixins.dart';
import 'package:lxbox/services/debug/handlers/nodes.dart';
import 'package:lxbox/services/debug/handlers/nudges.dart';
import 'package:lxbox/services/debug/handlers/rules.dart';
import 'package:lxbox/services/debug/handlers/settings.dart';
import 'package:lxbox/services/debug/handlers/subs.dart';
import 'package:lxbox/services/debug/handlers/taildrop.dart';
import 'package:lxbox/services/debug/handlers/warp.dart';
import 'package:lxbox/services/debug/handlers/warp_quick.dart';
import 'package:lxbox/services/debug/handlers/wifi_history.dart';
import 'package:lxbox/services/debug/serializers/subs.dart';
import 'package:lxbox/services/debug/transport/request.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../../parser/engine_test_setup.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String tempRoot;
  _FakePathProvider(this.tempRoot);
  @override
  Future<String?> getApplicationSupportPath() async => '$tempRoot/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$tempRoot/docs';
}

typedef _Handler = Future<DebugResponse> Function(DebugRequest, DebugContext);
typedef _Json = Map<String, dynamic>;

const _uriA = 'vless://u1@h1.example:443?type=ws&security=tls#Alpha';
const _uriB = 'vless://u2@h2.example:443?type=ws&security=tls#Beta';
const _uriC = 'vless://u3@h3.example:443?type=ws&security=tls#Gamma';

/// 031F — ни один маршрут Debug API не теряет поле тела молча: поле, которое
/// не будет применено, — 400 с его именем, ничего не записано. Ответ `GET`
/// маршрут принимает обратно. Правила маршрутизации — в
/// `rules_strict_fields_test.dart`.
void main() {
  setUpAll(loadEngineSections);

  late Directory tempDir;
  late SubscriptionController controller;
  late String serverId;
  late String subId;
  late String folderId;
  late String mixinId;

  DebugContext ctx() => DebugContext(
        registry: DebugRegistry.I,
        appStartedAt: DateTime.utc(2026, 12, 19),
      );

  Future<Object?> call(_Handler h, String method, String path,
      {Object? body, Map<String, String> query = const {}}) async {
    final r = await h(
      DebugRequest.forTest(
        method: method,
        path: path,
        query: query,
        body: body == null ? const [] : utf8.encode(jsonEncode(body)),
      ),
      ctx(),
    );
    // Ответ в том виде, в каком его получает клиент.
    return jsonDecode(jsonEncode((r as JsonResponse).body));
  }

  Future<_Json> map(_Handler h, String method, String path,
          {Object? body, Map<String, String> query = const {}}) async =>
      await call(h, method, path, body: body, query: query) as _Json;

  /// Хранилище и память целиком.
  Future<String> snapshot() async {
    await SettingsStorage.flushToDisk();
    return jsonEncode([
      await SettingsStorage.exportRaw(),
      for (final e in controller.entries)
        e.list is FolderServers
            ? serializeFolderEntry(e, reveal: true)
            : serializeSubEntry(e, reveal: true),
    ]);
  }

  /// Отказ 400 с текстом [says]; хранилище и память прежние.
  Future<void> refused(
      _Handler h, String method, String path, Object body, Object says) async {
    final before = await snapshot();
    await expectLater(
      call(h, method, path, body: body),
      throwsA(isA<BadRequest>().having((e) => e.message, 'message',
          says is String ? contains(says) : says)),
      reason: '$method $path $body',
    );
    expect(await snapshot(), before, reason: '$method $path $body');
  }

  SubscriptionEntry entry(String id) =>
      controller.entries.firstWhere((e) => e.id == id);

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('strict_body_');
    await Directory('${tempDir.path}/docs').create();
    await Directory('${tempDir.path}/support').create();
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
    await SettingsStorage.setDirections(const [
      Direction(tag: 'vpn-1', label: 'Main'),
      Direction(
          tag: 'vpn-2',
          label: 'Second',
          include: ['vpn-1'],
          auto: DirectionAuto()),
    ]);
    controller = SubscriptionController();
    await controller.init();
    DebugRegistry.I.sub = controller;

    await controller.addFromInput(_uriA);
    serverId = controller.entries.last.id;
    await controller.addFileSubscription('$_uriA\n$_uriB', 'test.txt');
    final i = controller.entries.indexWhere((e) => e.list is SubscriptionServers);
    subId = controller.entries[i].id;
    await controller.replaceList(
        i,
        (controller.entries[i].list as SubscriptionServers).copyWith(
            url: 'https://provider.example/sub/secret-token-123456'));
    folderId = (await map(foldersHandler, 'POST', '/folders',
        body: {'name': 'Box'}))['id'] as String;
    await call(foldersHandler, 'POST', '/folders/$folderId/members',
        body: {'input': '$_uriB\n$_uriC'});
    await call(chainsHandler, 'POST', '/chains', body: {'tag': 'chain-1'});
    mixinId = (await map(mixinsHandler, 'POST', '/mixins', body: {
      'target': 'log.level',
      'op': 'set',
      'value': 'warn',
    }))['id'] as String;
  });

  tearDown(() async {
    DebugRegistry.I.sub = null;
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } on FileSystemException {
      // фоновая запись кэша подписки могла дописать файл
    }
  });

  // ─── опечатка ─────────────────────────────────────────────────────────────

  /// Годное тело каждого маршрута с телом; `{…}` — id записей [setUp].
  final routes = <(_Handler, String, String, _Json)>[
    (subsHandler, 'POST', '/subs', {'input': _uriC}),
    (subsHandler, 'PATCH', '/subs/{server}', {'name': 'New'}),
    (subsHandler, 'PATCH', '/subs/{sub}', {'update_interval_hours': 5}),
    (subsHandler, 'PATCH', '/subs/{folder}', {'enabled': false}),
    (subsHandler, 'POST', '/subs/reorder', {'order': <String>[]}),
    (subsHandler, 'POST', '/subs/{sub}/rules', {'action': 'disable'}),
    (subsHandler, 'POST', '/subs/{sub}/rules/reorder', {'order': <int>[]}),
    (nodesHandler, 'PATCH', '/nodes/Alpha', {'detour': null}),
    (foldersHandler, 'POST', '/folders', {'name': 'X'}),
    (foldersHandler, 'POST', '/folders/{folder}/members', {'input': _uriA}),
    (foldersHandler, 'PATCH', '/folders/{folder}/members/0', {'enabled': false}),
    (foldersHandler, 'POST', '/folders/{folder}/members/reorder', {
      'order': [1, 0]
    }),
    (foldersHandler, 'POST', '/folders/{folder}/members/0/move', {'to': '{folder}'}),
    (foldersHandler, 'POST', '/folders/{folder}/move-server', {'server_id': '{server}'}),
    (foldersHandler, 'POST', '/folders/{folder}/probe', {'timeout_ms': 100}),
    (directionsHandler, 'POST', '/directions', {'label': 'Germany'}),
    (directionsHandler, 'PATCH', '/directions/vpn-2', {'label': 'Germany'}),
    (directionsHandler, 'POST', '/directions/reorder', {
      'order': ['vpn-1', 'vpn-2']
    }),
    (chainsHandler, 'POST', '/chains', {'tag': 'chain-9'}),
    (chainsHandler, 'PATCH', '/chains/chain-1', {'enabled': false}),
    (mixinsHandler, 'POST', '/mixins', {'target': 'log', 'op': 'set', 'value': <String, Object>{}}),
    (mixinsHandler, 'PATCH', '/mixins/{mixin}', {'enabled': false}),
    (mixinsHandler, 'POST', '/mixins/reorder', {
      'order': ['{mixin}']
    }),
    (rulesHandler, 'POST', '/rules/reorder', {'order': <String>[]}),
    (rulesHandler, 'POST', '/rules/move', {'id': 'x', 'after': null}),
    (settingsHandler, 'PUT', '/settings/route_final', {'outbound': 'vpn-1'}),
    (settingsHandler, 'PUT', '/settings/node_sort', {'mode': 'manual', 'order': ['a']}),
    (settingsHandler, 'PUT', '/settings/enabled_groups', {
      'groups': ['vpn-1']
    }),
    (settingsHandler, 'PUT', '/settings/vpn_mode', {'proxy_port': 2080}),
    (settingsHandler, 'PUT', '/settings/vars/dns_strategy', {'value': 'ipv4_only'}),
    (settingsHandler, 'PUT', '/settings/dns_options/servers', {'servers': <Object>[]}),
    (settingsHandler, 'PUT', '/settings/dns_options/rules', {'rules': <Object>[]}),
    (settingsHandler, 'PUT', '/settings/config_locked', {'locked': true}),
    (settingsHandler, 'PUT', '/settings/core_logs_enabled', {'enabled': true}),
    (settingsHandler, 'PUT', '/settings/core_logs_verbose', {'enabled': true}),
    (settingsHandler, 'PUT', '/settings/node_budget', {'value': 900}),
    (settingsHandler, 'PUT', '/settings/ping_options', {'url': 'https://a.example'}),
    (settingsHandler, 'PUT', '/settings/ping_options/groups/vpn-1', {'timeout_ms': 100}),
    (settingsHandler, 'PUT', '/settings/tun_apps', {'mode': 'off', 'packages': <String>[]}),
    (settingsHandler, 'PUT', '/settings/vpn/allow_bypass', {'enabled': true}),
    (settingsHandler, 'PUT', '/settings/vpn/keep_on_exit', {'enabled': true}),
    (settingsHandler, 'PUT', '/settings/vpn/background_mode', {'mode': 'lazy'}),
    (backupHandler, 'POST', '/backup/import', {
      'storage': {
        'vars': {'x': 'y'}
      }
    }),
    (warpHandler, 'POST', '/warp', {'forceNew': true}),
    (warpQuickHandler, 'POST', '/warp/quick', {'retry': 'awg'}),
    (wifiHistoryHandler, 'POST', '/wifi_history', {'ssid': 'Office'}),
    (wifiHistoryHandler, 'DELETE', '/wifi_history', {'ssid': 'Office'}),
    (taildropHandler, 'POST', '/taildrop/send', {'tag': 'ts', 'peer': 'b', 'text': 'hi'}),
    (taildropHandler, 'POST', '/taildrop/inbox/save', {'tag': 'ts', 'index': 0}),
    (taildropHandler, 'POST', '/taildrop/inbox/delete', {'tag': 'ts', 'index': 0}),
    (taildropHandler, 'POST', '/taildrop/inbox/cancel', {'tag': 'ts', 'index': 0}),
    (taildropHandler, 'PUT', '/taildrop/settings', {'tag': 'ts', 'autosave': true}),
    (nudgesHandler, 'POST', '/nudges/preview', {
      'id': 'n',
      'i18n': {
        'en': {'title': 'T', 'message': 'M'}
      }
    }),
    (impairHandler, 'POST', '/impair/imp/schedule', {'entries': <Object>[]}),
    (coreRejectHandler, 'POST', '/core_reject/prompt', {'answer': 'stop'}),
    (coreRejectHandler, 'POST', '/core_reject/enable', {'tag': 'Alpha'}),
    (assistantHandler, 'POST', '/assistant/check-url', {'url': 'https://a.example'}),
    (assistantHandler, 'POST', '/assistant/check-exit', {'direction': 'vpn-1'}),
    (assistantHandler, 'POST', '/assistant/exit', {'direction': 'vpn-1', 'exit': 'A'}),
    (assistantHandler, 'POST', '/assistant/connection', {'id': 'A', 'enabled': true}),
  ];

  String fill(String s) => s
      .replaceAll('{server}', serverId)
      .replaceAll('{sub}', subId)
      .replaceAll('{folder}', folderId)
      .replaceAll('{mixin}', mixinId);

  for (final (h, method, path, body) in routes) {
    test('$method $path: неизвестное поле → 400, ничего не записано', () async {
      final filled = jsonDecode(fill(jsonEncode(body))) as _Json;
      await refused(h, method, fill(path), {...filled, 'zzz_typo': 1},
          allOf(contains('unknown field(s) zzz_typo'), contains('allowed: ')));
    });
  }

  test('тело читает только общая проверка полей', () {
    // Новый маршрут обязан пройти через `strictBody`. Исключения сверяют поля
    // сами: правила (свой разбор по виду) и `/impair/{tag}/set`, чьё тело
    // целиком уходит в ядро.
    final hits = <String>[];
    for (final f in Directory('lib/services/debug/handlers').listSync()) {
      if (f is! File) continue;
      final n = 'jsonBodyAsMap('.allMatches(f.readAsStringSync()).length;
      if (n > 0) hits.add('${f.uri.pathSegments.last}:$n');
    }
    expect(hits..sort(), ['_body.dart:1', 'impair.dart:1', 'rules.dart:2']);
  });

  // ─── вложенные поля ───────────────────────────────────────────────────────

  test('опечатка внутри объекта → 400 с путём', () async {
    for (final (h, method, path, body, at) in <(_Handler, String, String, _Json, String)>[
      (directionsHandler, 'PATCH', '/directions/vpn-2', {'auto': {'zzz': 1}}, 'auto'),
      (directionsHandler, 'POST', '/directions', {'auto': {'balancer': {'zzz': 1}}}, 'auto.balancer'),
      (settingsHandler, 'PUT', '/settings/ping_options', {'groups': {'vpn-1': {'zzz': 1}}}, 'groups.vpn-1'),
      (settingsHandler, 'PUT', '/settings/ping_options', {'presets': [{'zzz': 1}]}, 'presets[0]'),
      (settingsHandler, 'PUT', '/settings/dns_options/servers', {
        'servers': [{'kind': 'user', 'tag': 'd', 'body': <String, Object>{}, 'zzz': 1}]
      }, 'servers[0]'),
      (settingsHandler, 'PUT', '/settings/dns_options/rules', {
        'rules': [{'kind': 'user', 'name': 'r', 'body': <String, Object>{}, 'zzz': 1}]
      }, 'rules[0]'),
      (warpHandler, 'POST', '/warp', {'obfuscate': true, 'quicParams': {'zzz': 1}}, 'quicParams'),
      (nudgesHandler, 'POST', '/nudges/preview', {'id': 'n', 'i18n': {'en': {'title': 'T', 'message': 'M', 'zzz': 1}}}, 'i18n.en'),
      (nudgesHandler, 'POST', '/nudges/preview', {
        'id': 'n',
        'i18n': {'en': {'title': 'T', 'message': 'M', 'links': [{'label': 'L', 'url': 'U', 'zzz': 1}]}}
      }, 'i18n.en.links[0]'),
      (subsHandler, 'PATCH', '/subs/$subId', {'identity': {'zzz': 1}}, 'identity'),
    ]) {
      await refused(h, method, path, body, '$at: unknown field(s) zzz');
    }
  });

  // ─── поле не к месту ──────────────────────────────────────────────────────

  test('поля подписки у сервера и папки → 400', () async {
    for (final id in [serverId, folderId]) {
      for (final (k, v) in <(String, Object?)>[
        ('url', 'https://new.example/sub'),
        ('update_interval_hours', 5),
        ('on_update_action', 'none'),
        ('import_rules_enabled', false),
        ('identity', {'hwid': 'x'}),
      ]) {
        await refused(subsHandler, 'PATCH', '/subs/$id', {'name': 'New', k: v},
            'field "$k" applies only to a subscription');
      }
    }
  });

  test('поле, которое этот запрос не применит, → 400', () async {
    await refused(foldersHandler, 'POST', '/folders/$folderId/members',
        {'url': 'https://a.example', 'name_fallback': 'x'}, 'name_fallback');
    await refused(warpHandler, 'POST', '/warp',
        {'quicParams': {'jc': 4}}, '"obfuscate": true');
    await refused(taildropHandler, 'POST', '/taildrop/send',
        {'tag': 'ts', 'peer': 'b', 'text': 'hi', 'name': 'a.txt'}, 'name');
    await refused(taildropHandler, 'POST', '/taildrop/inbox/save',
        {'tag': 'ts', 'name': 'a', 'index': 0}, 'exactly one of');
    await refused(nudgesHandler, 'POST', '/nudges/preview', {
      'id': 'n',
      'i18n': {
        'en': {'title': 'T', 'message': 'M'},
        'ru': {'title': 'Т'}
      }
    }, 'i18n.ru');
    await refused(settingsHandler, 'PUT', '/settings/dns_options/rules', {
      'rules': [{'kind': 'preset', 'ref': 'p', 'enabled': false}]
    }, 'rules[0].enabled');
    await refused(settingsHandler, 'PUT', '/settings/dns_options/servers', {
      'servers': [{'kind': 'user', 'tag': 'a', 'body': {'tag': 'b', 'type': 'udp'}}]
    }, 'servers[0].body.tag');
  });

  test('force принимают оба маршрута правки узла, но только вместе с raw',
      () async {
    for (final (h, path, name) in <(_Handler, String, String)>[
      (subsHandler, '/subs/$serverId', 'Delta'),
      (foldersHandler, '/folders/$folderId/members/1', 'Echo'),
    ]) {
      final trojan = 'trojan://p@h4.example:443?security=tls#$name';
      for (final body in [
        {'force': true},
        {'force': true, 'enabled': false},
      ]) {
        await refused(h, 'PATCH', path, body, 'only together with "raw"');
      }
      await call(h, 'PATCH', path, body: {'raw': trojan, 'force': true});
      // Прочитанный текст с `force` и без других полей — тоже сохранение.
      await call(h, 'PATCH', path, body: {'raw': trojan, 'force': true});
    }
    expect(entry(serverId).list.nodes.single.protocol, 'trojan');
    expect((entry(folderId).list as FolderServers).members[1].node!.protocol,
        'trojan');
  });

  test('верное имя поля подсказано', () async {
    await refused(chainsHandler, 'POST', '/chains', {'label': 'Home'}, 'use "tag"');
    for (final k in ['idle_timeout', 'strip_evasion', 'strip']) {
      await refused(chainsHandler, 'PATCH', '/chains/chain-1', {k: '1m'}, '"$k" was removed');
    }
    await refused(subsHandler, 'PATCH', '/subs/$serverId', {'title': 'New'}, 'use "name"');
    await refused(subsHandler, 'PATCH', '/subs/$serverId', {
      'detour_policy': {'use_detour_servers': true}
    }, 'top level');
  });

  test('POST /directions с негодным полем не оставляет Направления', () async {
    await refused(directionsHandler, 'POST', '/directions',
        {'label': 'X', 'enabled': 'yes'}, 'enabled');
    await refused(directionsHandler, 'POST', '/directions',
        {'label': 'X', 'node_filter': '('}, 'node_filter');
  });

  // ─── обратная отправка ────────────────────────────────────────────────────

  test('ответ GET принимается обратно и ничего не меняет', () async {
    await SettingsStorage.savePingOptions({
      'url': 'https://a.example',
      'timeout_ms': 100,
      'presets': [
        {'id': 'a', 'name': 'A', 'url': 'https://a.example'}
      ],
      'groups': {
        'vpn-1': {'url': 'https://b.example', 'timeout_ms': 50}
      },
      'concurrency': 4,
    });
    await SettingsStorage.setNodeSort('manual', ['a', 'b']);
    await SettingsStorage.setNodeBudget(900);
    await SettingsStorage.saveEnabledGroups({'vpn-1'});
    await SettingsStorage.setTunApps(
        const TunAppsConfig(mode: 'allow', packages: ['org.example.a']));
    await call(subsHandler, 'POST', '/subs/$subId/rules', body: {
      'conditions': [
        {'path': 'tag', 'op': 'contains', 'pattern': 'X'}
      ],
      'action': 'disable',
    });
    for (final (h, get, put, path) in <(_Handler, String, String, String)>[
      (subsHandler, 'GET', 'PATCH', '/subs/$serverId'),
      (subsHandler, 'GET', 'PATCH', '/subs/$subId'),
      (subsHandler, 'GET', 'PATCH', '/subs/$subId/rules/0'),
      (foldersHandler, 'GET', 'PATCH', '/folders/$folderId'),
      (directionsHandler, 'GET', 'PATCH', '/directions/vpn-1'),
      (directionsHandler, 'GET', 'PATCH', '/directions/vpn-2'),
      (chainsHandler, 'GET', 'PATCH', '/chains/chain-1'),
      (settingsHandler, 'GET', 'PUT', '/settings/node_sort'),
      (settingsHandler, 'GET', 'PUT', '/settings/enabled_groups'),
      (settingsHandler, 'GET', 'PUT', '/settings/node_budget'),
      (settingsHandler, 'GET', 'PUT', '/settings/ping_options'),
      (settingsHandler, 'GET', 'PUT', '/settings/ping_options/groups/vpn-1'),
      (settingsHandler, 'GET', 'PUT', '/settings/tun_apps'),
    ]) {
      for (final reveal in ['false', 'true']) {
        final shown = await map(h, get, path, query: {'reveal': reveal});
        final before = await snapshot();
        // Запись папки правит `PATCH /subs/{id}`.
        await call(h == foldersHandler ? subsHandler : h, put,
            path.replaceFirst('/folders/', '/subs/'),
            body: shown);
        expect(await snapshot(), before, reason: '$put $path reveal=$reveal');
      }
    }
  });

  test('член папки, миксин и режим VPN принимаются обратно', () async {
    final before = await snapshot();
    for (final reveal in ['false', 'true']) {
      final folder = await map(foldersHandler, 'GET', '/folders/$folderId',
          query: {'reveal': reveal});
      await call(foldersHandler, 'PATCH', '/folders/$folderId/members/1',
          body: (folder['members'] as List)[1]);
    }
    final mixin =
        (await call(mixinsHandler, 'GET', '/mixins') as List).single as _Json;
    await call(mixinsHandler, 'PATCH', '/mixins/$mixinId', body: mixin);
    expect(await snapshot(), before);

    final mode = (await map(settingsHandler, 'GET', '/settings/vpn_mode'))[
        'vpn_mode'] as _Json;
    final r = await map(settingsHandler, 'PUT', '/settings/vpn_mode', body: {
      ...mode,
      'proxy_username': 'joe',
    });
    expect((r['vpn_mode'] as _Json)['proxy_username'], 'joe');
    await refused(settingsHandler, 'PUT', '/settings/vpn_mode',
        {'proxy_user': 'a', 'proxy_username': 'b'}, 'proxy_username');
  });

  test('ответ записи принимается следующей правкой', () async {
    final s = await map(subsHandler, 'PATCH', '/subs/$serverId', body: {'name': 'One'});
    await call(subsHandler, 'PATCH', '/subs/$serverId', body: {...s, 'name': 'Two'});
    expect(entry(serverId).name, 'Two');
    final d = await map(directionsHandler, 'PATCH', '/directions/vpn-2', body: {'label': 'One'});
    await call(directionsHandler, 'PATCH', '/directions/vpn-2', body: {...d, 'label': 'Two'});
    expect((await SettingsStorage.getDirections()).last.label, 'Two');
  });

  test('замаскированный адрес подписки не затирает настоящий', () async {
    final shown = await map(subsHandler, 'GET', '/subs/$subId');
    expect(shown['url'], isNot(contains('secret-token')));
    await call(subsHandler, 'PATCH', '/subs/$subId',
        body: {...shown, 'name': 'Renamed'});
    expect((entry(subId).list as SubscriptionServers).url,
        'https://provider.example/sub/secret-token-123456');
    expect(entry(subId).name, 'Renamed');
    await call(subsHandler, 'PATCH', '/subs/$subId',
        body: {'url': 'https://new.example/sub'});
    expect((entry(subId).list as SubscriptionServers).url,
        'https://new.example/sub');
  });

  test('прочитанный raw не проходит путь сохранения: сломанный член', () async {
    // Текст не разбирается: сохранение отклонило бы его и без изменений.
    final entryOf = entry(folderId);
    final folder = entryOf.list as FolderServers;
    await controller.replaceList(
        controller.entries.indexOf(entryOf),
        folder.copyWith(members: [
          ...folder.members,
          FolderMember(raw: 'broken text'),
        ]));
    final shown = ((await map(foldersHandler, 'GET', '/folders/$folderId',
        query: {'reveal': 'true'}))['members'] as List)
        .last as _Json;
    expect(shown['broken'], isTrue);
    await call(foldersHandler, 'PATCH', '/folders/$folderId/members/2',
        body: {...shown, 'enabled': false});
    final m = (entry(folderId).list as FolderServers).members.last;
    expect((m.raw, m.enabled), ('broken text', false));
    // Один `raw` — просьба сохранить текст: проверяется как прежде.
    await refused(foldersHandler, 'PATCH', '/folders/$folderId/members/2',
        {'raw': 'broken text'}, 'raw');
  });

  test('изменённое поле только для чтения → 400', () async {
    await refused(subsHandler, 'PATCH', '/subs/$serverId', {'allow_lan': true}, 'allow_lan');
    await refused(subsHandler, 'PATCH', '/subs/$serverId', {'kind': 'FolderServers'}, 'kind');
    await refused(foldersHandler, 'PATCH', '/folders/$folderId/members/1',
        {'index': 0, 'enabled': false}, 'index');
    await refused(directionsHandler, 'PATCH', '/directions/vpn-2',
        {'tag': 'vpn-7', 'label': 'X'}, 'immutable');
    await refused(chainsHandler, 'PATCH', '/chains/chain-1',
        {'folder_id': folderId}, 'folder_id');
  });

  test('записи DNS хранения принимаются обратно, и с ключом старой сборки', () async {
    final servers = [
      {'kind': 'user', 'tag': 'a', 'enabled': true, 'body': {'type': 'udp', 'server': '192.0.2.1'}},
      {'kind': 'template', 'tag': 'b', 'enabled': true, 'vars': {'x': 'y'}, 'description': 'd'},
      {'kind': 'preset', 'ref': 'p:t', 'enabled': false},
    ];
    final rules = [
      {'kind': 'user', 'name': 'r', 'enabled': true, 'body': {'server': 'a'}},
      {'kind': 'srs', 'name': 's', 'id': 'i', 'srsUrl': 'u', 'server': 'a', 'rule': {'x': 1}, 'body': {'y': 1}, 'enabled': false},
      {'kind': 'preset', 'ref': 'p', 'enabled': true},
      {'kind': 'template', 'name': 't', 'enabled': true},
    ];
    await call(settingsHandler, 'PUT', '/settings/dns_options/servers', body: {'servers': servers});
    await call(settingsHandler, 'PUT', '/settings/dns_options/rules', body: {'rules': rules});
    final before = await snapshot();
    final dns = (await SettingsStorage.exportRaw())['dns'] as Map;
    await call(settingsHandler, 'PUT', '/settings/dns_options/servers', body: {'servers': dns['servers']});
    await call(settingsHandler, 'PUT', '/settings/dns_options/rules', body: {'rules': dns['rules']});
    expect(await snapshot(), before);
  });

  // ─── импорт бэкапа ────────────────────────────────────────────────────────

  test('POST /backup/import: отброшенные ключи перечислены', () async {
    final r = await map(backupHandler, 'POST', '/backup/import', body: {
      'app': 'lxbox',
      'kind': 'backup',
      'created_at': '2026-12-19T00:00:00Z',
      'source_app_version': '1',
      'vpn_settings': {'keep_on_exit': true, 'zzz': 1},
    });
    expect((r['applied'] as Map)['vpn_settings_dropped'], ['zzz']);
  });
}
