// 802 — точечные вызовы для DNS-серверов и правил DNS: меняется одна запись,
// остальные лежат в файле настроек теми же байтами и в том же порядке.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/services/debug/context.dart';
import 'package:lxbox/services/debug/contract/errors.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/handlers/rules.dart';
import 'package:lxbox/services/debug/handlers/settings.dart';
import 'package:lxbox/services/debug/transport/request.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/template_loader.dart';

import '../../parser/engine_test_setup.dart';
import '../../storage_migration/golden_harness.dart';

typedef _Json = Map<String, dynamic>;

_Json _user(String tag, [_Json body = const {}, _Json more = const {}]) => {
      'kind': 'user',
      'tag': tag,
      'enabled': true,
      'body': {'type': 'udp', 'server': '9.9.9.9', ...body},
      ...more,
    };

_Json _tpl(String tag, {bool on = true, _Json more = const {}}) =>
    {'kind': 'template', 'tag': tag, 'enabled': on, ...more};

_Json _rule(String name, String server, {bool on = true, _Json? body}) => {
      'kind': 'user',
      'name': name,
      'enabled': on,
      'body': {
        ...body ?? {'domain_suffix': ['.$name']},
        'server': server,
      },
    };

void main() {
  setUpAll(loadEngineSections);
  late StorageSandbox box;

  setUp(() async {
    box = await StorageSandbox.create();
    TemplateLoader.invalidate();
  });
  tearDown(() async {
    DebugRegistry.I.sub = null;
    await box.dispose();
  });

  /// Записи с ключами, которых кодек не знает, и запись незнакомого вида.
  final servers = <_Json>[
    _user('keep', {}, {'old_key': [1, 2], 'color': 'red'}),
    {'kind': 'alien', 'x': 1},
    _tpl('google_doh', more: {'vars': {'no_such': 'v'}, 'z': 0}),
    _user('mine', {'server': '1.1.1.1'}, {'legacy': true}),
    _tpl('cloudflare_dot', on: false),
    _tpl('google_udp'),
  ];
  final rules = <_Json>[
    {..._rule('corp', 'keep'), 'old_key': 'x'},
    {'kind': 'alien', 'y': 2},
    _rule('', 'keep', body: {'domain': ['a.example']}),
    _rule('', 'keep', body: {'domain': ['b.example']}),
    _rule('twin', 'keep', body: {'domain': ['c.example']}),
    _rule('twin', 'keep', body: {'domain': ['d.example']}),
    _rule('off', 'mine', on: false),
  ];

  Future<void> store({
    List<_Json>? dnsServers,
    List<_Json>? dnsRules,
    _Json vars = const {},
    List<_Json> routing = const [],
    List<_Json> mixins = const [],
  }) async {
    await box.settingsFile.writeAsString(jsonEncode({
      'storage_version': 3,
      'vars': {
        'dns_final': 'keep',
        'dns_default_domain_resolver': 'keep',
        ...vars,
      },
      'rules': routing,
      'mixins': mixins,
      'dns': {
        'servers': dnsServers ?? servers,
        'rules': dnsRules ?? rules,
        'extra': {'kept': true},
      },
    }));
    resetStorageCaches();
  }

  Future<_Json> file() async {
    await SettingsStorage.flushToDisk();
    return jsonDecode(await box.settingsFile.readAsString()) as _Json;
  }

  /// Записи списка текстом: сравниваются байты, а не значения.
  Future<List<String>> lines(String list) async => [
        for (final r in ((await file())['dns'] as Map)[list] as List)
          jsonEncode(r),
      ];

  Future<_Json> call(String method, String path,
      [Object? body, Map<String, String> query = const {}]) async {
    final routing = path.startsWith('/rules/p');
    final r = await (routing ? rulesHandler : settingsHandler)(
      DebugRequest.forTest(
        method: method,
        path: routing ? path : '/settings/dns_options$path',
        query: query,
        body: body == null ? const [] : utf8.encode(jsonEncode(body)),
      ),
      DebugContext(
          registry: DebugRegistry.I, appStartedAt: DateTime.utc(2026, 12, 23)),
    );
    return jsonDecode(jsonEncode((r as JsonResponse).body)) as _Json;
  }

  String j(Object? v) => jsonEncode(v);

  /// Отказ с текстом [says]; в файле ничего не изменилось.
  Future<DebugError> refused<T extends DebugError>(
      String method, String path, Object? body, List<String> says,
      [Map<String, String> query = const {}]) async {
    final before = await file();
    DebugError? error;
    try {
      await call(method, path, body, query);
    } on DebugError catch (e) {
      error = e;
    }
    expect(error, isA<T>(), reason: '$method $path: ${error?.message}');
    for (final t in says) {
      expect(error!.message, contains(t));
    }
    expect(j(await file()), j(before));
    return error!;
  }

  List<Object?> conflicts(DebugError e) => [
        for (final c in (e as Conflict).conflicts!) '${c['kind']}:${c['name']}',
      ];

  Future<String> keyOf(int index) async =>
      (await _dnsRules(call))[index]['key'] as String;

  group('серверы: соседние записи и порядок прежние', () {
    setUp(store);
    final was = [for (final x in servers) j(x)];

    test('добавить', () async {
      final r = await call('POST', '/servers', {
        'kind': 'user',
        'tag': 'new',
        'body': {'type': 'udp', 'server': '8.8.4.4'},
      });
      expect([r['ok'], r['tag'], r['kind'], r['enabled']],
          [true, 'new', 'user', true]);
      final now = await lines('servers');
      expect(now.take(was.length), was);
      expect(now, hasLength(was.length + 1));
      expect(((await file())['dns'] as Map)['extra'], {'kept': true});
      expect(await lines('rules'), [for (final x in rules) j(x)]);
      expect(r['index'], was.length);
      final mid = await call(
          'POST', '/servers', {..._user('mid'), 'after': 'google_doh'});
      expect(mid['index'], 3);
      expect((mid['record'] as Map).containsKey('after'), isFalse);
      expect((await lines('servers'))..removeAt(3), now);
      expect((await call('POST', '/servers', {..._user('top'), 'after': null}))['index'], 0);
      await refused<Conflict>(
          'POST', '/servers', _user('new'), ['already in the list']);
      await refused<BadRequest>('POST', '/servers', _tpl('no_such'),
          ['catalog', 'quad9_doh']);
    });

    test('изменить: только присланные поля, остальные ключи записи целы',
        () async {
      final r = await call('PATCH', '/servers/mine', {
        'body': {'server_port': 5353, 'server': '1.0.0.1'},
        'description': 'My',
      });
      expect((r['record'] as Map)['body'],
          {'type': 'udp', 'server': '1.0.0.1', 'server_port': 5353});
      final now = await lines('servers');
      expect(now[3], j({
        ...servers[3],
        'body': {'type': 'udp', 'server': '1.0.0.1', 'server_port': 5353},
        'description': 'My',
      }));
      expect([...now]..removeAt(3), [...was]..removeAt(3));

      await call('PATCH', '/servers/mine',
          {'body': {'server_port': null, 'server': '1.1.1.1'}, 'description': null});
      expect(await lines('servers'), was);

      await call('PATCH', '/servers/google_udp', {'vars': {'dns_ip': '8.8.4.4'}});
      await refused<BadRequest>('PATCH', '/servers/google_udp',
          {'vars': {'dns_ip': '1.2.3.4'}}, ['server.vars.dns_ip', '8.8.8.8']);
      await refused<BadRequest>('PATCH', '/servers/google_udp',
          {'vars': {'ip': '8.8.8.8'}}, ['vars.ip', 'dns_ip']);
      await refused<BadRequest>(
          'PATCH', '/servers/google_udp', {'body': {}}, ['body']);
      await refused<NotFound>('PATCH', '/servers/nope', {'enabled': true}, ['keep']);
    });

    test('выключить и включить', () async {
      final off = await call('PATCH', '/servers/mine', {'enabled': false});
      expect(off['enabled'], false);
      final now = await lines('servers');
      expect(now[3], j({...servers[3], 'enabled': false}));
      expect([...now]..removeAt(3), [...was]..removeAt(3));
      expect((await call('PATCH', '/servers/mine', {'enabled': true}))['enabled'],
          true);
      expect(await lines('servers'), was);
    });

    test('удалить', () async {
      await call('DELETE', '/servers/google_udp');
      expect(await lines('servers'), was.take(5));
    });

    test('переставить', () async {
      final r =
          await call('POST', '/servers/move', {'tag': 'google_udp', 'after': 'keep'});
      expect(r['order'],
          ['keep', 'google_udp', 'google_doh', 'mine', 'cloudflare_dot']);
      expect(await lines('servers'), [was[0], was[5], ...was.sublist(1, 5)]);
      await call('POST', '/servers/move', {'tag': 'google_udp', 'after': null});
      expect(await lines('servers'), [was[5], ...was.take(5)]);
      await refused<BadRequest>('POST', '/servers/move',
          {'tag': 'keep', 'after': 'keep'}, ['differ']);
      await refused<BadRequest>('POST', '/servers/move', {'tag': 'keep'}, ['after']);
    });
  });

  test('списка ещё нет — серверы шаблона не пропадают', () async {
    await box.settingsFile.writeAsString(jsonEncode({'storage_version': 1}));
    resetStorageCaches();
    await call('POST', '/servers', _user('new'));
    final tags = [
      for (final x in ((await call('GET', '/servers'))['servers'] as List))
        (x as Map)['tag'],
    ];
    expect(tags, containsAll(['dns_shield', 'google_doh', 'new']));
  });

  group('правила: соседние записи и порядок прежние', () {
    setUp(store);
    final was = [for (final x in rules) j(x)];

    test('добавить', () async {
      final r = await call('POST', '/rules', {
        'kind': 'user',
        'name': 'new',
        'body': {'domain': ['n.example'], 'server': 'mine'},
      });
      expect([r['index'], r['name'], r['enabled']], [0, 'new', true]);
      expect((await lines('rules')).skip(1), was);
      await refused<Conflict>('POST', '/rules', r['record'], ['already']);
      final mid =
          await call('POST', '/rules', {..._rule('mid', 'mine'), 'after': 'corp'});
      expect(mid['index'], 2);
      expect((await lines('rules')).skip(3), was.skip(1));
      await refused<BadRequest>(
          'POST', '/rules', _rule('x', 'nope'), ['no DNS server "nope"']);
      await refused<BadRequest>('POST', '/rules', {
        'kind': 'user',
        'name': 'x',
        'body': {'rule_set': 'nope', 'server': 'mine'},
      }, ['no rule set "nope"']);
      // Выключенный сервер годится, но об этом сказано.
      final off = await call('POST', '/rules', _rule('x', 'cloudflare_dot'));
      expect(off['note'], contains('"cloudflare_dot" is off'));
      // Короткое имя сервера и набора пресета — полное в ответе и хранилище.
      final short = await call('POST', '/rules', {
        'kind': 'user',
        'name': 'short',
        'body': {'rule_set': ['geoip-ru'], 'server': 'yandex_doh'},
      });
      expect((short['record'] as Map)['body'], {
        'rule_set': ['ru-direct:geoip-ru'],
        'server': 'ru-direct:yandex_doh',
      });
      await refused<BadRequest>(
          'POST', '/rules', {'kind': 'preset', 'ref': 'ru-direct'}, ['by itself']);
    });

    test('изменить', () async {
      await call('PATCH', '/rules/corp',
          {'body': {'domain_suffix': ['.corp', '.lan']}});
      final now = await lines('rules');
      expect(now[0], j({
        ...rules[0],
        'body': {'domain_suffix': ['.corp', '.lan'], 'server': 'keep'},
      }));
      expect(now.skip(1), was.skip(1));
    });

    test('выключить и включить: адрес прежний', () async {
      final key = await keyOf(2);
      final off = await call('PATCH', '/rules/$key', {'enabled': false});
      expect([off['key'], off['enabled'], off['index']], [key, false, 2]);
      expect(([...await lines('rules')]..removeAt(2)), [...was]..removeAt(2));
      await call('PATCH', '/rules/$key', {'enabled': true});
      expect(await lines('rules'), was);
    });

    test('удалить', () async {
      await call('DELETE', '/rules/${await keyOf(3)}');
      expect(await lines('rules'), [...was]..removeAt(3));
    });

    test('переставить', () async {
      await call('POST', '/rules/move',
          {'rule': await keyOf(6), 'after': await keyOf(0)});
      expect(await lines('rules'), [was[0], was[6], ...was.sublist(1, 6)]);
      await call('POST', '/rules/move', {'rule': 'off', 'after': null});
      expect(await lines('rules'), [was[6], ...was.take(6)]);
    });

    test('имя подходит двум правилам — 409 с перечнем', () async {
      final e = await refused<Conflict>('DELETE', '/rules/twin', null, ['2 DNS rules']);
      final keys = [for (final c in (e as Conflict).conflicts!) c['key']];
      expect(keys, [await keyOf(4), await keyOf(5)]);
      await call('DELETE', '/rules/${keys.last}');
      expect(await lines('rules'), [...was]..removeAt(5));
    });

    test('несколько вызовов подряд: место сдвинулось, адрес нет', () async {
      final keys = [for (var i = 0; i < rules.length; i++) await keyOf(i)];
      await call('DELETE', '/rules/${keys[0]}');
      await call('POST', '/rules', _rule('first', 'mine'));
      await call('PATCH', '/rules/${keys[2]}', {'enabled': false});
      await call('DELETE', '/rules/${keys[3]}');
      await call('POST', '/rules/move', {'rule': keys[5], 'after': null});
      expect(await lines('rules'), [
        was[5],
        j(_rule('first', 'mine')),
        was[1],
        j({...rules[2], 'enabled': false}),
        was[4],
        was[6],
      ]);
      // Правило ушло: его адрес не попадает в то, что встало на его место.
      await refused<NotFound>('DELETE', '/rules/${keys[3]}', null, ['GET']);
    });
  });

  test('одинаковые правила: у каждого свой адрес, чужим он не становится',
      () async {
    final a = _rule('a', 'keep'), off = _rule('a', 'keep', on: false);
    await store(dnsRules: [a, _rule('b', 'keep'), off, a]);
    final keys = [for (var i = 0; i < 4; i++) await keyOf(i)];
    final base = keys[0].substring(0, keys[0].length - 5);
    expect([keys[0], keys[2], keys[3]],
        ['$base-1of3', '$base-2of3', '$base-3of3']);
    for (final x in ['a', base]) {
      final e = await refused<Conflict>('DELETE', '/rules/$x', null, ['3 DNS']);
      expect([for (final c in (e as Conflict).conflicts!) c['key']],
          [keys[0], keys[2], keys[3]]);
    }
    await refused<Conflict>(
        'POST', '/rules/move', {'rule': keys[0], 'after': keys[3]}, ['swap']);
    await refused<Conflict>(
        'PATCH', '/rules/b', a..remove('kind'), ['already in the list']);
    a['kind'] = 'user';
    await call('DELETE', '/rules/${keys[2]}');
    expect(await lines('rules'), hasLength(3));
    // Осталось два: прежний адрес третьего ко второму не подходит.
    await refused<NotFound>('DELETE', '/rules/${keys[2]}', null, ['GET']);
    await refused<NotFound>('DELETE', '/rules/${keys[3]}', null, ['GET']);
    await call('DELETE', '/rules/$base-2of2');
    expect(await keyOf(0), base);
  });

  group('сервер, на который ссылаются', () {
    final all = <_Json>[
      _user('old'),
      _user('next'),
      _user('dep', {'server': 'dns.example', 'domain_resolver': 'old'}),
      _user('dep2', {
        'server': 'dns.example',
        'domain_resolver': {'server': 'old', 'strategy': 'ipv4_only'},
      }),
      _user('grp', {'type': 'group', 'servers': ['old', 'next']}),
      _user('grp2', {'type': 'group', 'servers': ['old', 'dep2']}),
      _tpl('safe_dns_dot', more: {'vars': {'dom_resolver': 'old'}}),
      _user('fake', {'type': 'fakeip'}),
      _tpl('google_udp', on: false),
    ];
    final routing = <_Json>[
      {
        'kind': 'inline',
        'id': 'r1',
        'name': 'Work',
        'enabled': true,
        'body': {'domain_suffix': ['.work'], 'outbound': 'vpn-1'},
        'dns': {'enabled': true, 'serverTag': 'old'},
        'resolve': {'only': false, 'serverTag': 'old'},
      },
    ];
    final mixins = <_Json>[
      {
        'id': 'm1', 'name': 'Mix', 'enabled': true, 'target': 'route', 'op': 'merge',
        'value': {'default_domain_resolver': {'server': 'old'}},
      },
      {
        'id': 'm2', 'name': 'Addr', 'enabled': true, 'target': 'outbounds',
        'op': 'append',
        'value': {'type': 'socks', 'tag': 's', 'server': 'old', 'server_port': 1},
      },
    ];

    setUp(() async {
      await store(
        dnsServers: all,
        dnsRules: [_rule('corp', 'old'), _rule('off', 'old', on: false)],
        vars: {'dns_final': 'old', 'dns_default_domain_resolver': 'old'},
        routing: routing,
        mixins: mixins,
      );
      final sub = SubscriptionController();
      await sub.init();
      DebugRegistry.I.sub = sub;
      await sub.addFromInput(jsonEncode({
        'type': 'trojan',
        'tag': 'node',
        'server': 'h.example',
        'server_port': 443,
        'password': 'p',
        'tls': {'enabled': true},
        'domain_resolver': 'old',
      }));
    });

    const everyRef = [
      'dns_final:null', 'dns_default_domain_resolver:null',
      'dns_rule:corp', 'dns_rule:off',
      'dns_server:dep', 'dns_server:dep2', 'dns_group:grp', 'dns_group:grp2',
      'dns_server:safe_dns_dot', 'rule:Work', 'mixin:Mix', 'node:node',
    ];

    test('без замены — 409 с перечнем всех мест', () async {
      final e = await refused<Conflict>(
          'DELETE', '/servers/old', null, ['?target=', 'next']);
      expect(conflicts(e), everyRef);
      expect(e.message, isNot(contains('fake')));
      final got = await call('GET', '/servers/old');
      expect(got['used_by'], hasLength(everyRef.length));
      expect(got['turn_off_needs_target'], true);
    });

    test('негодная замена — 400: выключена, fakeip, держится на удаляемом',
        () async {
      for (final t in ['google_udp', 'fake', 'dep', 'old', 'nope']) {
        await refused<BadRequest>('DELETE', '/servers/old', null,
            ['target "$t"', 'next'], {'target': t});
      }
    });

    test('с заменой — всё на ней тем же вызовом', () async {
      final r = await call('DELETE', '/servers/old', null, {'target': 'next'});
      final moved = r['moved'] as Map;
      expect(moved['target'], 'next');
      expect([for (final x in moved['refs'] as List) '${x['kind']}:${x['name']}'],
          everyRef);
      final f = await file();
      expect(f['vars'], containsPair('dns_final', 'next'));
      expect(f['vars'], containsPair('dns_default_domain_resolver', 'next'));
      final byTag = {
        for (final x in (f['dns'] as Map)['servers'] as List) x['tag']: x as Map,
      };
      expect(byTag.keys, isNot(contains('old')));
      expect(byTag['next'], all[1]);
      expect(byTag['dep']!['body']['domain_resolver'], 'next');
      expect(byTag['dep2']!['body']['domain_resolver'],
          {'server': 'next', 'strategy': 'ipv4_only'});
      expect(byTag['grp']!['body']['servers'], ['next']);
      expect(byTag['grp2']!['body']['servers'], ['next', 'dep2']);
      expect(byTag['safe_dns_dot']!['vars'], {'dom_resolver': 'next'});
      expect([for (final x in (f['dns'] as Map)['rules'] as List) x['body']['server']],
          ['next', 'next']);
      final work = (f['rules'] as List).single as Map;
      expect(work['dns']['serverTag'], 'next');
      expect(work['resolve']['serverTag'], 'next');
      final mix = (f['mixins'] as List).cast<Map>();
      expect(mix[0]['value'], {'default_domain_resolver': {'server': 'next'}});
      // Адрес сервера, совпавший с тегом, — не ссылка.
      expect(mix[1]['value'], (mixins[1]['value']));
      expect(jsonEncode(f['sources']), contains('next'));
      expect((await call('GET', '/servers/next'))['used_by'],
          hasLength(everyRef.length));
    });

    test('выключение — то же правило; группа с живыми членами не держит',
        () async {
      final e = await refused<Conflict>('PATCH', '/servers/old',
          {'enabled': false}, ['turned off', '?target=']);
      expect(conflicts(e), [
        for (final r in everyRef)
          if (!r.startsWith('dns_group') && r != 'dns_rule:off') r,
      ]);
      final r = await call(
          'PATCH', '/servers/old', {'enabled': false}, {'target': 'next'});
      expect([r['enabled'], r['turn_off_needs_target']], [false, false]);
      expect([for (final x in r['used_by'] as List) '${x['kind']}:${x['name']}'],
          ['dns_rule:off', 'dns_group:grp', 'dns_group:grp2']);
    });

    test('новое имя — ссылки идут за ним', () async {
      final r = await call('PATCH', '/servers/old', {'tag': 'renamed'});
      expect(r['tag'], 'renamed');
      expect(r['used_by'], hasLength(everyRef.length));
      await refused<NotFound>('GET', '/servers/old', null, ['renamed']);
      await refused<Conflict>(
          'PATCH', '/servers/renamed', {'tag': 'next'}, ['already']);
    });
  });

  test('последний включённый член группы: выключить нельзя, пустую не включить',
      () async {
    await store(dnsServers: [
      _user('keep'),
      _user('a'),
      _user('b', {}, {'enabled': false}),
      _user('grp', {'type': 'group', 'servers': ['a', 'b']}),
    ], dnsRules: []);
    final e = await refused<Conflict>(
        'PATCH', '/servers/a', {'enabled': false}, ['dns_group "grp"']);
    expect(conflicts(e), ['dns_group:grp']);
    await call('PATCH', '/servers/grp', {'enabled': false});
    await call('PATCH', '/servers/a', {'enabled': false});
    await refused<Conflict>(
        'PATCH', '/servers/grp', {'enabled': true}, ['no enabled servers']);
  });

  test('член группы из шаблона: замена не поможет, подсказано выключить',
      () async {
    await store(
        dnsServers: [_user('keep'), _tpl('google_doh'), _tpl('quad9_doh'), _tpl('dns_shield')],
        dnsRules: []);
    for (final q in [<String, String>{}, {'target': 'keep'}]) {
      final e = await refused<Conflict>('DELETE', '/servers/google_doh', null,
          ['dns_group "dns_shield"', '{"enabled": false}'], q);
      expect((e as Conflict).conflicts!.single['fixed'], true);
    }
    await call('PATCH', '/servers/google_doh', {'enabled': false});
  });

  group('записи пресета', () {
    setUp(() => store(
          dnsServers: [
            _user('keep'),
            {'kind': 'preset', 'ref': 'ru-direct:dns_ru', 'enabled': true},
            {'kind': 'preset', 'ref': 'ru-direct:yandex_udp', 'enabled': true},
          ],
          dnsRules: [
            {'kind': 'preset', 'ref': 'ru-direct', 'enabled': true},
            {'kind': 'preset', 'ref': 'vowifi', 'enabled': true},
            _rule('corp', 'keep'),
          ],
          routing: [
            {
              'kind': 'preset', 'id': 'p1', 'ref': 'ru-direct', 'enabled': true,
              'vars': {'dns_ip': '77.88.8.1'},
            },
            {'kind': 'preset', 'id': 'p2', 'ref': 'vowifi', 'enabled': true},
          ],
        ));

    test('удаление и выключение — 400 с вызовом, который это делает', () async {
      const exact = 'PATCH /rules/p1 '
          '{"vars_values":{"dns_ip":"77.88.8.1","dns_enable":"false"}}';
      const server = '/servers/ru-direct:dns_ru';
      await refused<BadRequest>('DELETE', server, null, [exact]);
      await refused<BadRequest>('PATCH', server, {'enabled': false}, [exact]);
      await refused<BadRequest>('DELETE', '/rules/ru-direct', null, [exact]);
      await refused<BadRequest>(
          'PATCH', '/rules/ru-direct', {'enabled': false}, [exact]);
      await refused<BadRequest>('PATCH', '/rules/vowifi', {'enabled': false},
          ['PATCH /rules/p2 {"enabled": false}']);

      // Названный вызов работает и прочие значения не стирает.
      await call('PATCH', '/rules/p1',
          jsonDecode(exact.substring(exact.indexOf('{'))));
      expect(((await file())['rules'] as List).first['vars'],
          {'dns_ip': '77.88.8.1', 'dns_enable': 'false'});
      await refused<BadRequest>(
          'DELETE', '/rules/ru-direct', null, ['already off']);
      expect([for (final r in await _dnsRules(call)) r['enabled']],
          [false, true, true]);
    });

    test('правила пресетов двигаются вместе', () async {
      await call('POST', '/rules/move', {'rule': 'vowifi', 'after': 'corp'});
      expect([for (final r in await _dnsRules(call)) r['name']],
          ['corp', 'ru-direct', 'vowifi']);
      await call('POST', '/rules/move', {'rule': 'corp', 'after': 'ru-direct'});
      expect([for (final r in await _dnsRules(call)) r['name']],
          ['ru-direct', 'vowifi', 'corp']);
    });

    test('своя правка сервера пресета удаляется в сервер пресета', () async {
      await store(
        dnsServers: [_user('keep'), _user('ru-direct:dns_ru')],
        dnsRules: [],
        routing: [
          {'kind': 'preset', 'id': 'p1', 'ref': 'ru-direct', 'enabled': true},
        ],
      );
      final r = await call('DELETE', '/servers/ru-direct:dns_ru');
      expect([r['action'], r['kind']], ['dns-server-reset', 'preset']);
    });
  });

  test('готовый вызов для FakeIP делает то же, что переключатель', () async {
    await store(vars: {'resolve_enabled': 'false'}, routing: [
      {'kind': 'preset', 'id': 'p1', 'ref': 'fakeip', 'enabled': true},
    ]);
    await call('PATCH', '/rules/p1', {'vars_values': {'dns_enable': 'false'}});
    expect(await SettingsStorage.getVar('resolve_enabled', ''), 'true');
    await call('PATCH', '/rules/p1', {'vars_values': {'dns_enable': 'true'}});
    expect(await SettingsStorage.getVar('resolve_enabled', ''), 'false');
  });

  test('негодное не сохраняется: член группы fakeip, имя члена группы шаблона, '
      'замена fakeip для правки конфига, правило по набору', () async {
    await store(dnsServers: [
      _user('keep'),
      _user('fake', {'type': 'fakeip'}),
      _user('used'),
      _user('google_doh'),
      _tpl('dns_shield'),
    ], dnsRules: [], mixins: [
      {
        'id': 'm', 'name': 'Mix', 'enabled': true, 'target': 'dns.final',
        'op': 'set', 'value': 'used',
      },
    ]);
    await refused<BadRequest>(
        'POST', '/servers', _user('g', {'type': 'group', 'servers': ['fake']}),
        ['"fake" (fakeip)']);
    await refused<Conflict>(
        'PATCH', '/servers/google_doh', {'tag': 'mine'}, ['dns_shield']);
    await refused<BadRequest>(
        'DELETE', '/servers/used', null, ['keep'], {'target': 'fake'});
    await refused<BadRequest>('POST', '/rules', {
      'kind': 'srs', 'id': 'x', 'name': 's', 'srsUrl': 'https://a.example/a.srs',
      'body': {'server': 'keep'},
    }, ['POST /rules', 'srs_url']);
  });

  test('PUT списка называет то, чего в нём больше нет', () async {
    await store();
    final a = await call('PUT', '/servers', {'servers': [servers[0]]});
    expect(a['removed'], ['google_doh', 'mine', 'cloudflare_dot', 'google_udp']);
    final unnamed = await keyOf(3);
    final b = await call('PUT', '/rules', {'rules': [rules[0], rules[2], rules[4]]});
    expect(b['removed'], [unnamed, 'twin', 'off']);
  });
}

Future<List<_Json>> _dnsRules(
        Future<_Json> Function(String, String) call) async =>
    ((await call('GET', '/rules'))['rules'] as List).cast<_Json>();
