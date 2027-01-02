import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/vpn/cc_channel.dart';
import 'package:lxbox/models/codec/source_record.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/template_vars.dart';
import 'package:lxbox/services/ai_chat/api_call_class.dart';
import 'package:lxbox/services/builder/core_chain_capability.dart'
    show CoreVersionCache;
import 'package:lxbox/services/debug/context.dart';
import 'package:lxbox/services/debug/contract/errors.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/handlers/folders.dart';
import 'package:lxbox/services/debug/handlers/nodes.dart';
import 'package:lxbox/services/debug/handlers/subs.dart';
import 'package:lxbox/services/debug/handlers/warp.dart';
import 'package:lxbox/services/debug/transport/request.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/usage_stats/usage_features.dart'
    show kWarpPeerPublicKey;
import 'package:lxbox/services/warp/device_ipv6.dart';

import '../../parser/engine_test_setup.dart';

String _warp(String tag, {String vhttp = 'h3'}) =>
    'masque://${base64Encode(utf8.encode('key-$tag'))}@162.159.198.2:443'
    '?publickey=cHVibGljLWtleQ%3D%3D&address=172.16.0.2%2F32'
    '&profile=cloudflare&vhttp=$vhttp&mtu=1280#$tag';

String _wgWarp(String tag) =>
    'wireguard://AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA%3D'
    '@162.159.192.1:2408'
    '?publickey=${Uri.encodeComponent(kWarpPeerPublicKey)}'
    '&address=172.16.0.2%2F32&mtu=1280#$tag';

String _vless(String tag) =>
    'vless://11111111-1111-1111-1111-111111111111@$tag.example:443'
    '?type=ws&security=tls#$tag';

Map<String, dynamic> _server(String tag, String raw) => {
      'kind': 'server',
      'id': 's-$tag',
      'enabled': true,
      'origin': {'kind': 'uri', 'raw': raw},
    };

/// `PATCH /nodes/{tag}` `{"handshake_detour": ...}` — помощник узла WARP.
void main() {
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory tmp;
  late SubscriptionController sub;

  setUpAll(loadEngineSections);

  Future<SubscriptionController> boot() async {
    SettingsStorage.resetCacheForTesting();
    final c = SubscriptionController();
    await c.init();
    await c.rehydrationDone;
    return DebugRegistry.I.sub = c;
  }

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = await Directory.systemTemp.createTemp('lxbox_handshake_api_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => tmp.path);
    final folder = FolderServers(
      id: 'f1',
      name: 'F',
      enabled: true,
      tagPrefix: '',
      detourPolicy: DetourPolicy.defaults,
      members: [
        FolderMember(raw: _warp('m-warp')),
        FolderMember(raw: _vless('m-de')),
        FolderMember(raw: _wgWarp('m-wg')),
      ],
    );
    await File('${tmp.path}/lxbox_settings.json').writeAsString(jsonEncode({
      'storage_version': 4,
      'directions_migrated': true,
      'directions': [
        for (final d in const [
          Direction(tag: 'vpn-1', label: 'Main'),
          Direction(tag: 'europe', label: 'Europe', nodeFilter: 'de|nl'),
          Direction(tag: 'open', label: 'Open', includeDirect: true),
          Direction(tag: 'shut', label: 'Shut', includeBlock: true),
          Direction(
              tag: 'void',
              label: 'Void',
              nodeFilter: 'nothing',
              includeDirect: true),
        ])
          d.toJson(),
      ],
      'sources': [
        _server('warp', _warp('warp')),
        _server('warp2', _warp('warp2', vhttp: 'h2')),
        _server('de', _vless('de')),
        _server('nl', _vless('nl')),
        _server('wg', _wgWarp('wg')),
        sourceToRecord(folder),
        {'kind': 'chain', 'tag': 'chain', 'enabled': true, 'hops': const []},
      ],
    }));
    sub = await boot();
  });

  tearDown(() async {
    DebugRegistry.I.sub = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    try {
      if (tmp.existsSync()) await tmp.delete(recursive: true);
    } catch (_) {}
  });

  DebugContext ctx() => DebugContext(
      registry: DebugRegistry.I, appStartedAt: DateTime.utc(2026, 12, 26));
  DebugRequest req(String method, String path, [Object? body]) =>
      DebugRequest.forTest(
          method: method,
          path: path,
          body: body == null ? const [] : utf8.encode(jsonEncode(body)));
  Map<String, dynamic> map(DebugResponse r) =>
      (r as JsonResponse).body as Map<String, dynamic>;
  Future<Map<String, dynamic>> patch(String tag, Object body) async =>
      map(await nodesHandler(req('PATCH', '/nodes/$tag', body), ctx()));
  Future<String> refused(String tag, Object? to) async {
    try {
      await patch(tag, {'handshake_detour': to});
    } on DebugError catch (e) {
      return '${e.status} ${e.message}';
    }
    fail('$tag → $to was saved');
  }

  UserServer server(String tag) =>
      sub.entries.firstWhere((e) => e.id == 's-$tag').list as UserServer;
  FolderServers folder() =>
      sub.entries.firstWhere((e) => e.id == 'f1').list as FolderServers;

  test('одиночный сервер: сервер, Направление, член папки, снятие', () async {
    for (final (to, link) in [
      ('de', {'tag': 'de'}),
      ('europe', {'tag': 'europe'}),
      (
        {'folder_id': 'f1', 'tag': 'm-de'},
        {'folder_id': 'f1', 'tag': 'm-de'}
      ),
    ]) {
      final r = await patch('warp', {'handshake_detour': to});
      expect(r['handshake_detour'], link);
      expect(r.containsKey('detour'), isFalse);
    }
    // Пережило перезапуск.
    sub = await boot();
    expect(server('warp').handshakeDetour.tag, 'm-de');
    final off = await patch('warp', {'handshake_detour': null});
    expect(off['handshake_detour'], isNull);
    expect(server('warp').handshakeDetour.isEmpty, isTrue);
  });

  test('Направление с Direct годится; ответ говорит, что выбран Direct',
      () async {
    final none = await patch('warp', {'handshake_detour': 'void'});
    expect(none['warning'], contains('no server fits "void"'));
    // VPN выключен — выбор неизвестен.
    final off = await patch('warp', {'handshake_detour': 'open'});
    expect(off['handshake_detour'], {'tag': 'open'});
    expect(off.containsKey('direct_selected'), isFalse);
    expect(off.containsKey('warning'), isFalse);

    final home = HomeController();
    DebugRegistry.I.home = home;
    addTearDown(() {
      DebugRegistry.I.home = null;
      home.dispose();
    });
    CcGroup group(String tag, String selected) => CcGroup(
        tag: tag, type: 'Selector', selectable: true, selected: selected,
        isExpand: false, items: const []);
    home.debugSeedNodeState(group: 'vpn-1', activeNode: 'de');
    for (final (selected, inner, direct) in [
      ('direct-out', 'de', true),
      ('de', 'direct-out', false),
      ('in', 'direct-out', true),
      ('in', 'de', false),
    ]) {
      home.debugSetCcGroups([group('open', selected), group('in', inner)]);
      final r = await patch('warp', {'handshake_detour': 'open'});
      expect(r['direct_selected'], direct, reason: '$selected/$inner');
      expect(r.containsKey('note'), direct);
    }
    home.debugSetCcGroups([group('open', '')]);
    final unknown = await patch('warp', {'handshake_detour': 'open'});
    expect(unknown.containsKey('direct_selected'), isFalse);
  });

  test('член папки: сосед по голому тегу и группа', () async {
    final r = await patch('m-warp', {'handshake_detour': 'm-de'});
    expect(r['handshake_detour'], {'folder_id': 'f1', 'tag': 'm-de'});
    expect(folder().members.first.handshakeDetour.tag, 'm-de');
    await patch('m-warp', {'handshake_detour': 'europe'});
    expect(folder().members.first.handshakeDetour.tag, 'europe');
    await patch('m-warp', {'handshake_detour': null});
    expect(folder().members.first.handshakeDetour.isEmpty, isTrue);
  });

  test('неподходящее — отказ с причиной, ничего не записано', () async {
    expect(await refused('de', 'nl'), contains('works only with Cloudflare'));
    expect(await refused('warp2', 'de'), contains('only over HTTP/3'));
    expect(await refused('warp', 'nope'), contains('cannot be a handshake'));
    expect(await refused('warp', 'chain'), contains('it is a chain'));
    expect(await refused('warp', 'shut'), contains('include_block'));
    expect(await refused('warp', 'warp'), contains('through itself'));
    await patch('de', {'detour': 'warp'});
    expect(await refused('warp', 'de'), contains('would make a loop'));
    expect(server('warp').handshakeDetour.isEmpty, isTrue);
  });

  test('вместе с обычным detour не живёт, оба отказа говорят, что снять',
      () async {
    await patch('warp', {'detour': 'nl'});
    expect(await refused('warp', 'de'), contains('{"detour": null}'));
    await patch('warp', {'detour': null});
    await patch('warp', {'handshake_detour': 'de'});
    await expectLater(
        patch('warp', {'detour': 'nl'}),
        throwsA(isA<BadRequest>().having((e) => e.message, 'message',
            contains('{"handshake_detour": null}'))));
    await expectLater(patch('warp', {'detour': null, 'handshake_detour': null}),
        throwsA(isA<BadRequest>()));
    expect(server('warp').handshakeDetour.tag, 'de');
    // Соседние вызовы: прочитанное принимают, другое — чем это ставится.
    for (final (handler, path) in [
      (subsHandler, '/subs/s-warp'),
      (foldersHandler, '/folders/f1/members/0'),
    ]) {
      await expectLater(
          handler(
              req('PATCH', path, {
                'enabled': true,
                'handshake_detour': {'tag': 'nl'},
              }),
              ctx()),
          throwsA(isA<BadRequest>().having((e) => e.message, 'message',
              contains('PATCH /nodes/{tag}'))));
    }
    await subsHandler(
        req('PATCH', '/subs/s-warp', {
          'enabled': true,
          'handshake_detour': {'tag': 'de'},
        }),
        ctx());
  });

  group('ключ в тексте узла', () {
    String body(String type, String tag) => jsonEncode({
          'type': type,
          'tag': tag,
          'server': '162.159.198.2',
          'server_port': 443,
          'private_key': base64Encode(utf8.encode('key-$tag')),
          'public_key': 'cHVibGljLWtleQ==',
          if (type == 'masque')
            'ip': '172.16.0.2/32'
          else
            'address': ['172.16.0.2/32'],
          'profile': 'cloudflare',
          'handshake_detour': 'de',
        });
    final says = throwsA(isA<BadRequest>().having((e) => e.message, 'message',
        contains('PATCH /nodes/{tag} {"handshake_detour"')));

    for (final type in ['masque', 'masque-client']) {
      test('$type: raw — 400 и чем это ставится', () async {
        await expectLater(
            subsHandler(
                req('PATCH', '/subs/s-warp', {'raw': body(type, 'warp')}),
                ctx()),
            says);
        await expectLater(
            foldersHandler(
                req('PATCH', '/folders/f1/members/0',
                    {'raw': body(type, 'm-warp')}),
                ctx()),
            says);
      });
    }

    test('новый сервер, старая и новая форма: ссылка убрана и названа',
        () async {
      for (final type in ['masque', 'masque-client']) {
        for (final r in [
          map(await subsHandler(
              req('POST', '/subs', {'input': body(type, 'w-$type')}), ctx())),
          map(await foldersHandler(
              req('POST', '/folders/f1/members',
                  {'input': body(type, 'w-$type')}),
              ctx())),
        ]) {
          expect(r['links_removed'], [
            {
              'tag': 'w-$type',
              'field': 'handshake_detour',
              'target': 'de',
            },
          ]);
          expect(r['links_note'], contains('PATCH /nodes/{tag}'));
        }
      }
      final plain = map(await subsHandler(
          req('POST', '/subs', {'input': _vless('us')}), ctx()));
      expect(plain.containsKey('links_removed'), isFalse);
    });
  });

  test('в AI-чате это изменение, которое откат возвращает', () {
    expect(aiUndoReturns('PATCH', '/nodes/warp'), isTrue);
  });

  test('handshake_detour_mode: хранится, auto снимает, чужое — отказ', () async {
    for (final tag in ['warp', 'm-warp']) {
      NodeSpec node() => [for (final e in sub.entries) ...e.list.nodes]
          .firstWhere((n) => n.tag == tag);
      for (final v in ['h3', 'h2', 'auto']) {
        final r = await patch(tag, {'handshake_detour_mode': v});
        expect(r['handshake_detour_mode'], v);
        sub = await boot(); // прочитано с диска
        expect(node().emit(TemplateVars.empty).map['handshake_detour_mode'],
            v == 'auto' ? null : v);
      }
    }
    await expectLater(patch('warp', {'handshake_detour_mode': 'h1'}),
        throwsA(isA<BadRequest>()));
    await expectLater(patch('de', {'handshake_detour_mode': 'h3'}),
        throwsA(isA<BadRequest>()));
  });

  group('handshake_detour_warmup', () {
    Future<Map<String, dynamic>> set(String tag, Object? on) =>
        patch(tag, {'handshake_detour_warmup': on});

    test('сервер и член папки: true и false хранятся, auto снимает ключ',
        () async {
      for (final tag in ['warp', 'm-warp']) {
        NodeSpec node() => [for (final e in sub.entries) ...e.list.nodes]
            .firstWhere((n) => n.tag == tag);
        Object? key() =>
            node().emit(TemplateVars.empty).map['handshake_detour_warmup'];
        expect(key(), isNull);
        for (final v in [false, true]) {
          final r = await set(tag, v);
          expect(r['handshake_detour_warmup'], v);
          expect(key(), v, reason: tag);
          sub = await boot(); // прочитано с диска
          expect(key(), v, reason: tag);
        }
        final r = await set(tag, 'auto');
        expect(r['handshake_detour_warmup'], 'auto');
        expect(key(), isNull, reason: tag);
      }
    });

    test('не WARP, чужое значение и нет узла — отказ', () async {
      await expectLater(set('de', false), throwsA(isA<BadRequest>()));
      await expectLater(set('warp', 'no'), throwsA(isA<BadRequest>()));
      await expectLater(set('warp', null), throwsA(isA<BadRequest>()));
      await expectLater(set('none', false), throwsA(isA<NotFound>()));
    });
  });

  test('warp_profile: ставится, снимается и видно в чтении; чужое — отказ',
      () async {
    bool? stored(String tag) => tag == 'wg'
        ? server('wg').warpProfile
        : folder().members.last.warpProfile;
    for (final tag in ['wg', 'm-wg']) {
      for (final v in [true, false, null]) {
        final r = await patch(tag, {'warp_profile': v});
        expect(r['warp_profile'], v);
        sub = await boot(); // прочитано с диска
        expect(stored(tag), v, reason: '$tag $v');
      }
    }
    await patch('wg', {'warp_profile': true});
    final list = jsonEncode(
        ((await subsHandler(req('GET', '/subs'), ctx())) as JsonResponse).body);
    expect(list, contains('"warp_profile":true'));
    // Поставить можно, но ответ говорит, что на этом ядре не действует.
    CoreVersionCache.resetForTest('1.15.0-lx.1-rc.14');
    addTearDown(CoreVersionCache.resetForTest);
    expect((await patch('wg', {'warp_profile': true}))['warning'],
        contains('needs VPN core'));
    expect((await patch('wg', {'warp_profile': false}))['warning'], isNull);
    for (final (tag, v) in [('de', true), ('warp', true), ('wg', 'yes')]) {
      await expectLater(
          patch(tag, {'warp_profile': v}), throwsA(isA<BadRequest>()));
    }
  });

  test('sni: в ссылке меняется только имя, null снимает; чужое — отказ',
      () async {
    String raw() => server('warp').rawBody;
    final was = raw();
    expect((await patch('warp', {'sni': 'max.ru'}))['sni'], 'max.ru');
    expect(raw().replaceFirst('&sni=max.ru', ''), was);
    await patch('warp', {'sni': 'a.example'});
    expect(raw().replaceFirst('&sni=a.example', ''), was);
    await patch('warp', {'sni': null});
    expect(raw(), was);
    await patch('m-warp', {'sni': 'max.ru'});
    expect((folder().members.first.node as MasqueSpec).sni, 'max.ru');
    // Тело JSON: прочие ключи TLS остаются.
    await patch('warp', {'handshake_detour_warmup': false});
    await patch('warp', {'sni': 'max.ru'});
    final body = jsonDecode(raw()) as Map;
    expect([body['handshake_detour_warmup'], (body['tls'] as Map)['server_name']],
        [false, 'max.ru']);
    for (final (tag, sni) in [('de', 'a.example'), ('warp', 'https://a b')]) {
      await expectLater(patch(tag, {'sni': sni}), throwsA(isA<BadRequest>()));
    }
  });

  test('vhttp: в ссылке меняется только версия, auto возвращает; подсказка '
      'про адрес; с помощником h2 и чужое — отказ', () async {
    String raw() => server('warp').rawBody;
    String rest() => raw().replaceFirst(RegExp(r'&vhttp=\w+'), '');
    await patch('warp', {'handshake_detour': null});
    final was = rest();
    for (final v in ['h2', 'h3', 'auto']) {
      final r = await patch('warp', {'vhttp': v});
      expect(r['vhttp'], v);
      expect((server('warp').nodes.first as MasqueSpec).vhttp, v);
      expect(rest(), was);
      await patch('m-warp', {'handshake_detour': null});
      expect((await patch('m-warp', {'vhttp': v}))['vhttp'], v);
      expect((folder().members.first.node as MasqueSpec).vhttp, v);
    }
    await patch('warp', {'vhttp': 'h2'});
    final bad = await patch('warp', {'server': '162.159.198.1', 'port': 443});
    expect(bad['server'], '162.159.198.1');
    expect(bad['http_hint'], {
      'text': 'This address works only over HTTP/3.',
      'use': {'server': '162.159.198.2', 'port': 443},
    });
    expect((await patch('warp', {'server': '162.159.198.2'}))['http_hint'],
        isNull);
    // Блок вместо адреса: в узел идёт случайный адрес из него.
    final block = await patch('warp', {'server': '162.159.198.0/24'});
    expect(block['server'], startsWith('162.159.198.'));
    expect(block['server'], isNot(contains('/')));
    expect(server('warp').nodes.first.server, block['server']);
    expect(block['http_hint'], isNull);
    expect(((await patch('warp', {'vhttp': 'h3'}))['http_hint'] as Map)['text'],
        'This address works only over HTTP/2.');
    await patch('warp', {'server': '162.159.198.2', 'port': 443});
    await patch('warp', {'vhttp': 'h2'});
    await expectLater(
        patch('warp', {'handshake_detour': 'de'}),
        throwsA(isA<BadRequest>().having(
            (e) => e.message, 'message', contains('"vhttp": "auto"'))));
    expect((await patch('warp', {'vhttp': null}))['vhttp'], 'auto');
    await patch('warp', {'handshake_detour': 'de'});
    for (final (tag, v) in [('warp', 'h2'), ('warp', 'h1'), ('de', 'h3')]) {
      await expectLater(patch(tag, {'vhttp': v}), throwsA(isA<BadRequest>()));
    }
  });

  test('server и port: ставятся вместе и по одному, возвращаются; '
      '/warp/servers — списки и подсказка; чужое — отказ', () async {
    String raw() => server('warp').rawBody;
    Future<Map<String, dynamic>> servers(String tag) async =>
        jsonDecode(jsonEncode((await warpHandler(
                DebugRequest.forTest(path: '/warp/servers', query: {'tag': tag}),
                ctx()) as JsonResponse)
            .body)) as Map<String, dynamic>;

    final was = raw();
    expect((await servers('warp'))['nat64'], isNull);
    final gateway =
        (((await servers('warp'))['nat64_list'] as List).first as Map);
    final r = await patch('warp', {'server': gateway['server'], 'port': 500});
    expect([r['server'], r['port']], [gateway['server'], 500]);
    final now = await servers('warp');
    expect([now['server'], now['port'], now['nat64']],
        [gateway['server'], 500, gateway['nat64']]);
    expect((now['detour_hint'] as Map)['kind'], isNotNull);
    await patch('warp', {'server': '162.159.198.2'});
    await patch('warp', {'port': 443});
    expect(raw(), was);
    // WireGuard: блок из списка, свои адрес и порт, обратно.
    final wg = server('wg').rawBody;
    final lists = await servers('wg');
    for (final b in (lists['blocks'] as List).cast<Map>()) {
      final r = await patch('wg', {'server': b['block']});
      expect(r['server'], isNot(contains('/')));
      expect('${r['server']}'.contains(':'), b['needs_ipv6'] == true);
      expect(server('wg').nodes.first.server, r['server']);
    }
    expect((lists['blocks'] as List).last,
        {'block': '162.159.193.0/24', 'zero_trust': true});
    final own = await patch('wg', {'server': '203.0.113.7', 'port': 12345});
    expect([own['server'], own['port']], ['203.0.113.7', 12345]);
    await patch('wg', {'server': '162.159.192.1', 'port': 2408});
    expect(server('wg').rawBody, wg);
    await expectLater(patch('wg', {'server': '162.159.198.0/24'}),
        throwsA(isA<BadRequest>()));
    // В сети нет IPv6: с Handshake detour совета поставить Detour нет.
    final networks = DeviceIpv6.networks;
    addTearDown(() => DeviceIpv6.networks = networks);
    DeviceIpv6.networks = () async => const [
          {'type': 'wifi', 'internet': true, 'default': true},
        ];
    await patch('warp', {'server': gateway['server']});
    final plain = await servers('warp');
    expect(plain['ipv6_warning'], contains('Add an IPv4 WARP server in Detour'));
    expect((plain['detour_hint'] as Map)['kind'], 'noIpv6');
    await patch('warp', {'server': '162.159.198.2'});
    await patch('warp', {'handshake_detour': 'de'});
    await patch('warp', {'server': gateway['server']});
    final helped = await servers('warp');
    expect(helped['ipv6_warning'],
        contains('will not open with a handshake detour'));
    expect(helped.containsKey('detour_hint'), isFalse);
    await patch('warp', {'handshake_detour': null});
    await patch('warp', {'server': '162.159.198.2'});
    for (final (tag, body) in <(String, Map<String, Object?>)>[
      ('de', {'port': 500}),
      ('warp', {'server': '1.2.3.4:500'}),
      ('warp', {'server': '162.159.192.0/24'}),
      ('warp', {'server': null}),
      ('warp', {'port': 0}),
      ('warp', {'port': 500, 'sni': 'max.ru'}),
    ]) {
      await expectLater(patch(tag, body), throwsA(isA<BadRequest>()));
    }
  });
}
