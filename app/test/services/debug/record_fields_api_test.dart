import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/codec/source_record.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/services/debug/context.dart';
import 'package:lxbox/services/debug/contract/errors.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/handlers/_shared.dart'
    show tagIgnoringSpaces;
import 'package:lxbox/services/debug/handlers/chains.dart';
import 'package:lxbox/services/debug/handlers/directions.dart';
import 'package:lxbox/services/debug/handlers/folders.dart';
import 'package:lxbox/services/debug/handlers/groups.dart';
import 'package:lxbox/services/debug/handlers/nodes.dart';
import 'package:lxbox/services/debug/handlers/rules.dart';
import 'package:lxbox/services/debug/handlers/settings.dart';
import 'package:lxbox/services/debug/handlers/subs.dart';
import 'package:lxbox/services/debug/transport/request.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/pending_group_picks.dart';
import 'package:lxbox/services/settings_storage.dart';

import '../../parser/engine_test_setup.dart';

String _vless(String tag) =>
    'vless://11111111-1111-1111-1111-111111111111@$tag.example:443'
    '?type=ws&security=tls#$tag';

final _wg = jsonEncode({
  'type': 'wireguard',
  'tag': 'wg',
  'address': ['10.0.0.2/32'],
  'private_key': base64Encode(List.filled(32, 7)),
  'peers': [
    {
      'address': '192.0.2.1',
      'port': 51820,
      'public_key': base64Encode(List.filled(32, 9)),
      'allowed_ips': ['10.0.0.0/24'],
    },
  ],
});

Map<String, dynamic> _node(String raw, {String kind = 'uri'}) => {
      'kind': 'server',
      'enabled': true,
      'origin': {'kind': kind, 'raw': raw},
    };

/// Настройки, которые человек меняет на экране, меняются и через API.
void main() {
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  const native = MethodChannel('com.leadaxe.lxbox/methods');
  late Directory tmp;
  late SubscriptionController sub;

  setUpAll(loadEngineSections);

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = await Directory.systemTemp.createTemp('lxbox_record_api_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => tmp.path);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(native, (_) async => null);
    await File('${tmp.path}/lxbox_settings.json').writeAsString(jsonEncode({
      'storage_version': 4,
      'directions_migrated': true,
      'directions': [
        for (final d in const [
          Direction(tag: 'vpn-1', label: 'Main'),
          Direction(tag: 'europe', label: 'Europe', nodeFilter: 'de|nl'),
        ])
          d.toJson(),
      ],
      'sources': [
        {..._node(_vless('de')), 'id': 's-de'},
        {..._node(_wg, kind: 'json'), 'id': 's-wg'},
        {
          'kind': 'folder',
          'id': 'f1',
          'name': 'F',
          'enabled': true,
          'nodes': [
            _node(_vless('m-de')),
            _node(_vless('m-nl')),
            {
              'kind': 'auto',
              'tag': 'Auto',
              'enabled': true,
              'group': {
                'group_type': 'urltest',
                'members': [
                  {'type': 'node', 'folder_id': 'f1', 'tag': 'm-de'},
                ],
                'strategy': {'mode': 'hold', 'url': 'https://t.example/'},
              },
            },
          ],
        },
        {
          'kind': 'chain',
          'tag': 'hops',
          'enabled': true,
          'hops': [
            {'tag': 'de'},
            {'folder_id': 'f1', 'tag': 'm-nl'},
          ],
        },
      ],
    }));
    SettingsStorage.resetCacheForTesting();
    sub = SubscriptionController();
    await sub.init();
    await sub.rehydrationDone;
    DebugRegistry.I.sub = sub;
  });

  tearDown(() async {
    DebugRegistry.I.sub = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(native, null);
    try {
      if (tmp.existsSync()) await tmp.delete(recursive: true);
    } catch (_) {}
  });

  Future<dynamic> call(String method, String path, [Object? body]) async {
    final ctx = DebugContext(
        registry: DebugRegistry.I, appStartedAt: DateTime.utc(2026, 12, 26));
    final req = DebugRequest.forTest(
        method: method,
        path: path,
        body: body == null ? const [] : utf8.encode(jsonEncode(body)));
    final handler = switch (path.split('/')[1]) {
      'groups' => groupsHandler,
      'subs' => subsHandler,
      'folders' => foldersHandler,
      'chains' => chainsHandler,
      'directions' => directionsHandler,
      'nodes' => nodesHandler,
      'rules' => rulesHandler,
      _ => settingsHandler,
    };
    return ((await handler(req, ctx)) as JsonResponse).body;
  }

  Future<String> refused(String method, String path, [Object? body]) async {
    try {
      await call(method, path, body);
    } on DebugError catch (e) {
      return '${e.status} ${e.message}';
    }
    fail('$method $path $body was accepted');
  }

  test('группа: создать, состав, режим, имя, удалить', () async {
    final made = await call('POST', '/groups', {
      'tag': 'Best',
      'members': [
        'de',
        {'type': 'folder', 'folder_id': 'f1', 'filter': 'nl'},
      ],
      'strategy': {'mode': 'hold', 'interval': '5m'},
    });
    expect(made['members'], [
      {'type': 'node', 'tag': 'de'},
      {'type': 'folder', 'folder_id': 'f1', 'filter': 'nl'},
    ]);
    expect(made['strategy']['mode'], 'hold');
    // Прочитанное можно отправить обратно, правится только присланное.
    // Открытый список серверов узнаёт о правке группы и цепочки сразу.
    var told = 0;
    void count() => told++;
    sub.addListener(count);
    await call('PATCH', '/groups/Best', await call('GET', '/groups/Best'));
    expect(told, greaterThan(0));
    told = 0;
    await call('PATCH', '/chains/hops', {'enabled': true});
    expect(told, greaterThan(0));
    sub.removeListener(count);
    final next = await call('PATCH', '/groups/Best', {
      'tag': 'Top',
      'strategy': {'tolerance': 70},
      'members': ['de', 'europe'],
    });
    expect(next['tag'], 'Top');
    expect(next['strategy']['interval'], '5m');
    expect(next['strategy']['tolerance'], 70);
    final reset = await call('PATCH', '/groups/Top', {
      'strategy': {'interval': null, 'mode': null},
    });
    expect(reset['strategy']['mode'], 'failover');
    expect(reset['strategy']['interval'], '15m');
    expect(reset['strategy']['tolerance'], 70);
    expect(next['members'].last, {'type': 'direction', 'tag': 'europe'});
    expect(await call('GET', '/groups'), hasLength(1));
    // Detour через группу и её удаление.
    await call('PATCH', '/nodes/wg', {'detour': 'Top'});
    final gone = await call('DELETE', '/groups/Top');
    expect(gone['healed']['detours'], 1);
    expect(sub.entries[1].overrideDetour.isEmpty, isTrue);
    expect(await call('GET', '/groups'), isEmpty);
  });

  test('группа: негодное — отказ, ничего не записано', () async {
    for (final (body, says) in [
      ({'tag': 'vpn-1'}, '409'),
      ({'members': ['nope']}, 'member "nope"'),
      (
        {
          'members': [
            {'type': 'folder', 'folder_id': 'x'},
          ],
        },
        'no such folder'
      ),
      ({'strategy': {'mode': 'fast'}}, 'strategy.mode'),
      ({'strategy': {'interval': 'soon'}}, 'strategy.interval'),
      ({'strategy': {'speed': 1}}, 'unknown field'),
      ({'label': 'x'}, 'unknown field'),
    ]) {
      expect(await refused('POST', '/groups', body), contains(says));
    }
    expect(await call('GET', '/groups'), isEmpty);
    await call('POST', '/groups', {'tag': 'A', 'members': ['de']});
    await call('POST', '/groups', {'tag': 'B', 'members': ['A']});
    expect(
        await refused('PATCH', '/groups/A', {'members': ['B']}), contains('loop'));
  });

  test('группа внутри папки: состав, правило, параметры, имя', () async {
    Future<dynamic> patch(Object body) async =>
        (await call('PATCH', '/folders/f1/members/2', body))['member'];
    final rule = await patch({
      'group': {
        'members_rule': {'include': 'nl', 'exclude': ''},
        'strategy': {'mode': 'failover'},
      },
    });
    expect(rule['group']['members_rule']['include'], 'nl');
    expect(rule['group'].containsKey('members'), isFalse);
    expect(rule['group']['strategy']['mode'], 'failover');
    expect(rule['group']['strategy']['url'], 'https://t.example/');
    final pick = await patch({
      'tag': 'Fast',
      'group': {'members': [{'tag': 'm-nl'}]},
    });
    expect(pick['tag'], 'Fast');
    expect(pick['group']['members'].single['tag'], 'm-nl');
    const path = '/folders/f1/members/2';
    expect(
        await refused('PATCH', path, {'group': {'members': [{'tag': 'de'}]}}),
        contains('not a server of this folder'));
    expect(await refused('PATCH', path, {'tag': 'm-de'}), contains('409'));
    expect(await refused('PATCH', '/folders/f1/members/0', {'group': {}}),
        contains('only to an auto node'));
  });

  test('replace: включить, поправить, снять, занятое имя', () async {
    final on = await call('PATCH', '/subs/f1', {'replace': {}});
    expect(on['replace']['mode'], 'both');
    expect(on['replace']['tag'], 'F');
    final auto = await call('PATCH', '/subs/f1', {
      'replace': {
        'mode': 'auto',
        'tag': 'EU',
        'auto': {'interval': '3m'},
      },
    });
    expect(auto['replace']['auto']['interval'], '3m');
    expect((await call('GET', '/folders/f1'))['replace']['tag'], 'EU');
    expect(await refused('PATCH', '/subs/f1', {'replace': {'tag': 'europe'}}),
        contains('already taken'));
    expect(await refused('PATCH', '/subs/f1', {'replace': {'mode': 'x'}}),
        contains('manual|auto|both'));
    expect(await refused('PATCH', '/subs/s-de', {'replace': {}}),
        contains('only to a folder'));
    expect((await call('PATCH', '/subs/f1', {'replace': null}))['replace'],
        isNull);
  });

  test('имя сервера с другими пробелами — тот же сервер', () {
    const tags = ['JUMP  DE | A', 'x y', 'x  y'];
    expect(tagIgnoringSpaces(tags, 'JUMP DE | A'), 'JUMP  DE | A');
    expect(tagIgnoringSpaces(tags, 'x y'), 'x y');
    // Подходят двое или никто — имя как назвали, решает ядро.
    expect(tagIgnoringSpaces(tags, 'x   y'), 'x   y');
    expect(tagIgnoringSpaces(tags, 'none'), 'none');
  });

  test('прежний выбор забывает только новое Направление, не правка', () async {
    PendingGroupPicks.resetForTesting();
    Future<void> edits(String tag) async {
      for (final body in [
        {'label': 'Renamed'},
        {'enabled': false},
        {'enabled': true},
        {'node_filter': 'de'},
      ]) {
        await call('PATCH', '/directions/$tag', body);
      }
    }

    await edits('europe');
    expect(await PendingGroupPicks.read(), isEmpty);
    await call('DELETE', '/directions/europe');
    await call('POST', '/directions', {'tag': 'europe', 'label': 'Europe'});
    expect(await PendingGroupPicks.read(), {'europe': ''});
    // Сборка прошла, человек выбрал сервер сам: правка пару не возвращает.
    await PendingGroupPicks.forget('europe');
    await edits('europe');
    expect(await PendingGroupPicks.read(), isEmpty);
  });

  test('Направление без подходящих серверов: причина в ответе', () async {
    final ok = await call('POST', '/directions',
        {'tag': 'one', 'label': 'One', 'node_filter': '^m-de\$'});
    expect(ok['servers_match'], 1);
    expect((ok as Map).containsKey('warning'), isFalse);
    // Папка одной группой: её серверы видны под именем группы.
    await call('PATCH', '/subs/f1', {'replace': {'mode': 'auto', 'tag': 'EU'}});
    // Группа встала туда, где стоял её сервер (790): «серверов нет» — неправда.
    final kept =
        await call('PATCH', '/directions/one', {'node_filter': '^m-de\$'});
    expect(kept['include'], ['EU']);
    expect(kept['warning'], contains('through what is in "include"'));
    final none = await call('PATCH', '/directions/one',
        {'node_filter': '^m-de\$', 'include': <String>[]});
    expect(none['servers_match'], 0);
    expect(none['warning'], contains('one group "EU"'));
    expect(none['warning'], contains('/subs/f1 {"replace": null}'));
    // Прочитанное, с ответом записи вместе, принимается обратно.
    final eu = await call(
        'PATCH', '/directions/one', {...none as Map, 'node_filter': '^EU\$'});
    expect(eu['servers_match'], 1);
    final typo =
        await call('PATCH', '/directions/one', {'node_filter': 'nope'});
    expect(typo['warning'], contains('for example'));
    expect(typo['warning'], contains('is blocked'));
    final direct = await call('PATCH', '/directions/one',
        {'node_filter': 'none', 'include_direct': true});
    expect(direct['warning'], contains('goes DIRECTLY, past the VPN'));
    final other = await call('PATCH', '/directions/one',
        {'node_filter': '^EU\$', 'default_filter': 'zz'});
    expect(other['warning'], contains('default_filter fits none'));
    expect((await call('PATCH', '/directions/one', {'label': 'Two'}) as Map)
        .containsKey('servers_match'), isFalse);
  });

  test('переключатели узла: сервер, член папки, чужой протокол', () async {
    final r = await call(
        'PATCH', '/subs/s-wg', {'allow_lan': true, 'own_routes': true});
    expect([r['allow_lan'], r['own_routes'], r['allow_local']],
        [true, true, false]);
    expect((await call('PATCH', '/subs/s-wg', {'allow_lan': false}))['allow_lan'],
        isFalse);
    expect(await refused('PATCH', '/subs/s-de', {'allow_lan': true}),
        contains('no effect'));
    expect(await refused('PATCH', '/subs/f1', {'allow_lan': true}),
        contains('members/{idx}'));
    await call('POST', '/folders/f1/move-server', {'server_id': 's-wg'});
    final members = (await call('GET', '/folders/f1'))['members'] as List;
    final i = members.indexWhere((m) => m['tag'] == 'wg');
    final m = await call(
        'PATCH', '/folders/f1/members/$i', {'allow_gateway': true});
    expect(m['member']['allow_gateway'], isTrue);
  });

  test('цепочка переезжает в папку и обратно', () async {
    expect((await call('PATCH', '/chains/hops', {'folder_id': 'f1'}))['folder_id'],
        'f1');
    final out = await call('PATCH', '/chains/hops', {'folder_id': null});
    expect((out as Map).containsKey('folder_id'), isFalse);
    expect(await refused('PATCH', '/chains/hops', {'folder_id': 'zz'}),
        contains('no such folder'));
  });

  test('правило: дерево условий, «не», период обновления набора', () async {
    final body = {
      'type': 'logical',
      'mode': 'and',
      'rules': [
        {
          'refs': ['https://e.example/a.srs'],
        },
        {
          'domain_suffix': ['bank.example'],
          'invert': true,
        },
      ],
    };
    final r = await call('POST', '/rules', {
      'name': 'T',
      'body': body,
      'outbound': 'vpn-1',
      'update_interval_hours': 6,
    });
    final path = '/rules/${r['id']}';
    expect(r['kind'], 'srs');
    expect(r['update_interval_hours'], 6);
    expect(r['body']['rules'][1]['invert'], isTrue);
    // Прочитанное с правкой внутри дерева.
    final read = jsonDecode(jsonEncode(await call('GET', path))) as Map;
    read['body']['mode'] = 'or';
    final next = await call('PATCH', path, read);
    expect(next['body']['mode'], 'or');
    expect(next['outbound'], 'vpn-1');
    expect(
        await refused('PATCH', path, {
          'body': {'domain': ['a.example'], 'outbound': 'europe'},
        }),
        contains('at the top level in "outbound"'));
    expect(await refused('PATCH', path, {'body': {'domian': ['a.example']}}),
        contains('not a rule'));
    expect(await refused('PATCH', path, {'body': {'type': 'logical'}}),
        contains('not a rule'));
    expect(
        await refused('PATCH', path, {
          'body': {'domain': ['a.example']},
          'domains': ['b.example'],
        }),
        contains('move domains into it'));
    // Дерево из одного простого правила — снова обычное.
    final flat =
        await call('PATCH', path, {'body': {'domain': ['a.example']}});
    expect(flat['domains'], ['a.example']);
    expect((flat as Map).containsKey('body'), isFalse);
  });

  test('настройки приложения: автозапуск, кнопки, память, тема', () async {
    final before = SettingsStorage.nativePrefsGeneration.value;
    final r = await call('PUT', '/settings/app', {
      'auto_start': true,
      'notification_send': false,
      'memory_limit': '384',
      'theme': 'dark',
    });
    expect([r['auto_start'], r['notification_send'], r['notification_stop']],
        [true, false, true]);
    expect((await call('GET', '/settings/app'))['memory_limit'], '384');
    // Экран перечитывает тему сразу.
    expect(SettingsStorage.nativePrefsGeneration.value, greaterThan(before));
    expect(await refused('PUT', '/settings/app', {'theme': 'blue'}),
        contains('system, light, dark'));
    expect(await refused('PUT', '/settings/app', {}), contains('at least one'));
    // Список старой формы до конфига не доходит.
    expect(await refused('PUT', '/settings/enabled_groups', {'groups': []}),
        contains('PATCH /directions/{tag}'));
    await call('PUT', '/settings/vars/node_list_two_columns', {'value': 'false'});
    expect(SettingsStorage.nodeListTwoColumns.value, isFalse);
    await call('DELETE', '/settings/vars/node_list_two_columns');
    expect(SettingsStorage.nodeListTwoColumns.value, isTrue);
  });

  group('каждое поле записи меняется через API или названа причина', () {
    // Не настройки: считает само приложение или пишет лаунчер.
    const own = {
      'kind',
      'id',
      'warnings',
      'body',
      'sections',
      'skip_presets',
      'state_dir_id',
      'taildrop_double_copy',
      'created_at',
      'reason',
      'meta',
      'last_updated',
      'last_update_attempt',
      'last_update_status',
      'last_node_count',
      'total_node_count',
      'consecutive_fails',
      'network_nodes',
    };
    // Поле записи → вызов, если это не одноимённое поле PATCH.
    const elsewhere = {
      'detour_policy': 'PATCH /subs/{id} use_detour_servers и соседние',
      'import_rules': '/subs/{id}/rules',
      'disabled': 'POST /subs/{id}/nodes',
      'group_defaults': 'POST /action/switch-node?group=',
      'disable_taildrop_commands': 'PUT /taildrop/settings',
      'disable_taildrop_autosave': 'PUT /taildrop/settings',
      'handshake_detour': 'PATCH /nodes/{tag}',
      'warp_profile': 'PATCH /nodes/{tag}',
      'direct_via_detour': 'PATCH /nodes/{tag}',
      'nodes': '/folders/{id}/members',
      // На экране папки своих значений проверки нет: диалог правит общие.
      'ping_url': 'PUT /settings/ping_options',
      'ping_timeout_ms': 'PUT /settings/ping_options',
    };
    const names = {
      'origin': 'raw',
      'tag_policy': 'tag_prefix',
      'update': 'update_interval_hours',
    };

    // Негодный тип: известное поле отвечает о значении, неизвестное и только
    // читаемое — о самом поле.
    Future<void> check(String path, Set<String> keys, Set<String> skip,
        {String detour = 'override_detour'}) async {
      for (final k in keys) {
        if (own.contains(k) || elsewhere.containsKey(k) || skip.contains(k)) {
          continue;
        }
        final field = k == 'detour' ? detour : names[k] ?? k;
        final says = await refused('PATCH', path, {field: 12.5});
        for (final no in ['unknown field', 'read-only', 'applies only']) {
          expect(says, isNot(contains(no)), reason: '$path: $k → $field');
        }
      }
    }

    test('сервер, член папки, папка', () async {
      // Имя сервера — в тексте узла.
      await check('/subs/s-wg', kRecordServerKeys, const {'tag'});
      await check('/folders/f1/members/0', kRecordMemberKeys, const {'tag'},
          detour: 'detour');
      await check('/subs/f1', kRecordFolderKeys, const {});
    });

    test('подписка', () async {
      await call('POST', '/subs', {'input': 'http://127.0.0.1:9/none'});
      final id = sub.entries.last.id;
      await check('/subs/$id', kRecordSubscriptionKeys, const {});
    }, timeout: const Timeout(Duration(seconds: 40)));
  });
}
