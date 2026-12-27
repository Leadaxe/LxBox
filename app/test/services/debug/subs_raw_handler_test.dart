// ignore_for_file: depend_on_referenced_packages

// 031F — `PATCH /subs/{id}` `raw`: текст одиночного сервера через тот же
// метод контроллера, что Save вкладки Source экрана узла.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/core_reject_verdict.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/dns_ref.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/source_chain.dart';
import 'package:lxbox/services/debug/context.dart';
import 'package:lxbox/services/debug/contract/errors.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/handlers/settings.dart';
import 'package:lxbox/services/debug/handlers/subs.dart';
import 'package:lxbox/services/debug/transport/request.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/template_loader.dart';
import 'package:lxbox/vpn/platform_channels.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../../parser/engine_test_setup.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => '$root/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$root/docs';
}

// Выдуманные ключи: 32 одинаковых байта.
final _priv = base64Encode(List.filled(32, 0x11));
final _pub = base64Encode(List.filled(32, 0x22));

Map<String, dynamic> _wg({
  String tag = 'wg-home',
  List<String> address = const ['10.7.0.2/32'],
  int mtu = 1420,
  List<String> allowed = const ['0.0.0.0/0'],
  String peer = '192.0.2.10',
}) =>
    {
      'type': 'wireguard',
      'tag': tag,
      'address': address,
      'mtu': mtu,
      'private_key': _priv,
      'peers': [
        {
          'address': peer,
          'port': 51820,
          'public_key': _pub,
          'allowed_ips': allowed,
        }
      ],
    };

const _uriA = 'vless://u1@h1.example:443?type=ws&security=tls#Alpha';
const _uriB = 'vless://u2@h2.example:443?type=ws&security=tls#Beta';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const methods = MethodChannel(PlatformChannels.methods);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Directory tmp;
  late SubscriptionController sub;

  /// Ответ ядра на `checkConfig`: `null` — принято.
  String? coreError;
  var checked = <Map<String, dynamic>>[];
  String? savedConfig;

  setUpAll(() async {
    await loadEngineSections();
    await TemplateLoader.load();
  });

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('subs_raw_');
    await Directory('${tmp.path}/docs').create();
    await Directory('${tmp.path}/support').create();
    PathProviderPlatform.instance = _FakePathProvider(tmp.path);
    SettingsStorage.resetCacheForTesting();
    coreError = null;
    checked = [];
    savedConfig = null;
    messenger.setMockMethodCallHandler(methods, (call) async {
      switch (call.method) {
        case 'checkConfig':
          checked.add(jsonDecode((call.arguments as Map)['config'] as String)
              as Map<String, dynamic>);
          return {'ok': coreError == null, 'error': coreError ?? ''};
        case 'saveConfig':
          savedConfig = (call.arguments as Map)['config'] as String?;
          return true;
      }
      return null;
    });
    sub = SubscriptionController();
    await sub.init();
    DebugRegistry.I.sub = sub;
  });

  tearDown(() async {
    DebugRegistry.I
      ..sub = null
      ..home = null;
    messenger.setMockMethodCallHandler(methods, null);
    SettingsStorage.resetCacheForTesting();
    try {
      if (tmp.existsSync()) await tmp.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  Future<Map<String, dynamic>> call(String method, String path,
      {Map<String, dynamic>? body, Map<String, String> query = const {}}) async {
    final r = await subsHandler(
      DebugRequest.forTest(
        method: method,
        path: path,
        query: query,
        body: body == null ? const [] : utf8.encode(jsonEncode(body)),
      ),
      DebugContext(
          registry: DebugRegistry.I, appStartedAt: DateTime.utc(2026, 12, 19)),
    );
    return jsonDecode(jsonEncode((r as JsonResponse).body))
        as Map<String, dynamic>;
  }

  Future<String> create(String input) async =>
      (await call('POST', '/subs', body: {'input': input}))['id'] as String;

  Future<Map<String, dynamic>> patch(String id, Map<String, dynamic> body,
          {Map<String, String> query = const {}}) =>
      call('PATCH', '/subs/$id', body: body, query: query);

  /// Состояние с диска, не из памяти контроллера.
  Future<List<ServerList>> stored() async {
    SettingsStorage.resetCacheForTesting();
    final c = SubscriptionController();
    await c.init();
    return [for (final e in c.entries) e.list];
  }

  Future<String> storedJson() async => jsonEncode([
        for (final l in await stored())
          {
            'id': l.id,
            'name': l.name,
            'enabled': l.enabled,
            'prefix': l.tagPrefix,
            'raw': l is UserServer ? l.rawBody : null,
            'tags': [for (final n in l.nodes) n.tag],
            'detour': l.detourPolicy.overrideDetour.tag,
            'tls': '${l.tls.toJson()}',
          }
      ]);

  /// Отказ со статусом [T], и на диске ничего не изменилось.
  Future<T> refused<T extends DebugError>(
      String id, Map<String, dynamic> body) async {
    final before = await storedJson();
    Object? err;
    try {
      await patch(id, body);
    } catch (e) {
      err = e;
    }
    expect(err, isA<T>(), reason: '$body');
    expect(await storedJson(), before, reason: '$body');
    expect(jsonEncode((err! as DebugError).toJson()), isNot(contains(_priv)));
    return err as T;
  }

  Future<String> tagAt(int i) async => (await sub.serverTargetTagsAt(i)).single;

  /// Правило, DNS, detour соседа и цепочка — на узел [tag].
  Future<void> referTo(String tag, String neighbourId) async {
    // ignore: invalid_use_of_visible_for_testing_member
    await SettingsStorage.setDirections([
      const Direction(tag: 'vpn-1', label: 'Main'),
      const Direction(tag: 'vpn-2', label: 'Aux'),
    ]);
    await SettingsStorage.saveCustomRules([
      CustomRuleTree.flat(
          name: 'r1', domains: const ['a.example'], outbound: tag),
    ]);
    await SettingsStorage.saveDnsServers([
      DnsServerInline(
        enabled: true,
        tag: 'doh',
        body: {'type': 'https', 'server': '192.0.2.53', 'detour': tag},
      ),
    ]);
    await SettingsStorage.setChains([
      SourceChain(
          tag: 'ch',
          hops: [const NodeLink(tag: 'direct-out'), NodeLink(tag: tag)]),
    ]);
    await patch(neighbourId, {
      'override_detour': {'tag': tag}
    });
  }

  Future<void> expectRefs(String tag, int neighbour) async {
    expect((await SettingsStorage.getCustomRules()).single.outbound, tag);
    expect(
        ((await SettingsStorage.getDnsServers()).single as DnsServerInline)
            .body['detour'],
        tag);
    expect((await SettingsStorage.getChains()).single.hops.last.tag, tag);
    expect((await stored())[neighbour].detourPolicy.overrideDetour.tag, tag);
  }

  group('/settings/mtu', () {
    Future<Map<String, dynamic>> mtu([Map<String, dynamic>? body]) async {
      final r = await settingsHandler(
        DebugRequest.forTest(
          method: body == null ? 'GET' : 'PUT',
          path: '/settings/mtu',
          body: body == null ? const [] : utf8.encode(jsonEncode(body)),
        ),
        DebugContext(
            registry: DebugRegistry.I, appStartedAt: DateTime.utc(2026, 12, 19)),
      );
      return jsonDecode(jsonEncode((r as JsonResponse).body))
          as Map<String, dynamic>;
    }

    test('узел: меняется только mtu, остальное и имя на месте', () async {
      final id = await create(jsonEncode(_wg()));
      await create(_uriA); // без своего MTU в список не попадает
      expect(await mtu(), {
        'tun': 9000,
        'nodes': [
          {
            'node': 'wg-home',
            'type': 'wireguard',
            'mtu': 1420,
            'source_id': id,
            'editable': true,
          },
        ],
      });
      final r = await mtu({'node': 'wg-home', 'mtu': 1280});
      expect([r['before'], r['mtu']], [1420, 1280]);
      final raw = ((await stored()).first as UserServer).rawBody;
      final n = (await mtu())['nodes'] as List;
      expect((n.single as Map)['mtu'], 1280);
      for (final part in [_priv, _pub, '10.7.0.2/32', '192.0.2.10', '51820']) {
        expect(raw, contains(part));
      }
    });

    test('интерфейс VPN', () async {
      expect((await mtu({'tun': 1400}))['tun'], 1400);
      expect((await mtu())['tun'], 1400);
    });

    test('негодное: ничего не записано', () async {
      await create(jsonEncode(_wg()));
      final before = await storedJson();
      for (final b in [
        {'tun': 500},
        {'node': 'wg-home', 'mtu': 100},
        {'node': 'wg-home'},
        {'tun': 1400, 'node': 'wg-home', 'mtu': 1280},
        <String, dynamic>{},
      ]) {
        await expectLater(mtu(b), throwsA(isA<BadRequest>()), reason: '$b');
      }
      await expectLater(
          mtu({'node': 'no such', 'mtu': 1280}), throwsA(isA<NotFound>()));
      expect(await storedJson(), before);
      expect((await mtu())['tun'], 9000);
    });
  });

  test('WireGuard: чтение → правка address, mtu, allowed_ips → отправка; '
      'id, место, выключенность, detour, tls и ссылки сохранены', () async {
    final first = await create(_uriA);
    final id = await create(jsonEncode(_wg()));
    final last = await create(_uriB);
    final tag = await tagAt(1);
    await patch(id, {
      'override_detour': {'tag': 'vpn-2'},
      'tls': {'fragment': true},
    });
    await referTo(tag, last);
    await patch(id, {'enabled': false});

    final got = await call('GET', '/subs/$id', query: {'reveal': 'true'});
    final node =
        jsonDecode(got['raw'] as String) as Map<String, dynamic>;
    node['address'] = ['10.7.0.9/32', 'fd00::9/128'];
    node['mtu'] = 1280;
    ((node['peers'] as List).first as Map)['allowed_ips'] = [
      '10.7.0.0/24',
      '192.0.2.0/24',
    ];
    final raw = jsonEncode(node);
    final res = await patch(id, {'raw': raw}, query: {'reveal': 'true'});

    expect(res['id'], id);
    expect(res['raw'], raw);
    expect(res.containsKey('raw_extras_dropped'), isFalse);

    final lists = await stored();
    expect([for (final l in lists) l.id], [first, id, last]);
    final s = lists[1] as UserServer;
    expect(s.rawBody, raw);
    expect(s.enabled, isFalse);
    expect(s.detourPolicy.overrideDetour.tag, 'vpn-2');
    expect(s.tls.fragment, isTrue);
    expect(s.nodes.single.tag, tag);
    await expectRefs(tag, 2);

    // Ядру на проверку ушло новое тело.
    final ep = (checked.last['endpoints'] as List).single as Map;
    expect(ep['mtu'], 1280);
    expect(ep['address'], ['10.7.0.9/32', 'fd00::9/128']);
    expect(((ep['peers'] as List).single as Map)['allowed_ips'],
        ['10.7.0.0/24', '192.0.2.0/24']);
  });

  test('без reveal ответ не несёт raw и ключей', () async {
    final id = await create(jsonEncode(_wg()));
    final res = await patch(id, {'raw': jsonEncode(_wg(mtu: 1300))});
    expect(res.containsKey('raw'), isFalse);
    expect(jsonEncode(res), isNot(contains(_priv)));
  });

  test('смена тега в raw — как Save на экране: узел и ссылки переименованы',
      () async {
    final id = await create(jsonEncode(_wg()));
    final other = await create(_uriA);
    await referTo(await tagAt(0), other);
    await patch(id, {'raw': jsonEncode(_wg(tag: 'wg-office'))});
    final tag = await tagAt(0);
    expect(tag, contains('wg-office'));
    await expectRefs(tag, 1);
  });

  // Правила и DNS на сервер с префиксом не указывают (задача 790) — здесь
  // только ссылки на узел: цепочка и detour соседа.
  test('raw вместе с tag_prefix: ссылки доходят до итогового тега', () async {
    final id = await create(jsonEncode(_wg()));
    final other = await create(_uriA);
    await referTo(await tagAt(0), other);
    await patch(id,
        {'raw': jsonEncode(_wg(tag: 'wg-office')), 'tag_prefix': 'NEW'});
    final lists = await stored();
    final tag = 'NEW ${lists.first.nodes.single.tag}';
    expect(tag, contains('wg-office'));
    expect((await SettingsStorage.getChains()).single.hops.last.tag, tag);
    expect(lists[1].detourPolicy.overrideDetour.tag, tag);
  });

  test('негодный raw → 400, прежний узел цел', () async {
    final id = await create(jsonEncode(_wg()));
    final a = jsonEncode(_wg());
    final b = jsonEncode(_wg(tag: 'b', peer: '192.0.2.11'));
    for (final raw in [
      '',
      '  \n ',
      'garbage',
      'https://provider.example/sub',
      '{"type":',
      '{"a":1}',
      '[]',
      '{"outbounds":[{"type":"selector","tag":"g","outbounds":["x"]}]}',
      // Несколько узлов: массив, документ, ссылки; негодный второй — тоже.
      '[$a,$b]',
      '{"endpoints":[$a,$b]}',
      '$_uriA\n$_uriB',
      '$_uriA\nvless://',
      '$_uriA\ngarbage',
      '{"outbounds":[{"type":"vless","tag":"bad"}],"endpoints":[$a]}',
    ]) {
      await refused<BadRequest>(id, {'raw': raw});
    }
    for (final raw in [null, 5, _wg()]) {
      await refused<BadRequest>(id, {'raw': raw});
    }
  });

  test('годный raw с негодным другим полем → ничего не изменено', () async {
    final id = await create(jsonEncode(_wg()));
    final raw = jsonEncode(_wg(mtu: 1280));
    for (final bad in <Map<String, dynamic>>[
      {'enabled': 'yes'},
      {'name': 1},
      {'tag_prefix': 1},
      {'update_interval_hours': '6'},
      {'override_detour': 5},
      {'register_detour_servers': 1},
      {'register_detour_in_auto': 1},
      {'use_detour_servers': 1},
      {'replace_detour_chain': 1},
      {'detour_only_missing': 1},
      {'replace_detour_chain': true, 'detour_only_missing': true},
      {'on_update_action': 'nope'},
      {'import_rules_enabled': 1},
      {'identity': 5},
      {
        'identity': {'nope': 1}
      },
      {
        'identity': {'hwid': 1}
      },
      {'url': 1},
      {
        'tls': {'fallback_delay': 'fast'}
      },
    ]) {
      await refused<BadRequest>(
          id, {'raw': raw, 'tag_prefix': 'P', 'enabled': false, ...bad});
    }
  });

  test('режим detour: флаги тела, ответ GET /subs и /folders, запись на диск',
      () async {
    final now = DateTime.utc(2026, 12, 23);
    sub.debugSetEntries([
      SubscriptionEntry(
          list: SubscriptionServers(
        id: 'sub-1',
        name: 'Sub',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        url: 'https://example.com/sub',
        lastUpdated: now,
      )),
      SubscriptionEntry(
          list: FolderServers(
        id: 'fold-1',
        name: 'Fold',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
      )),
    ]);
    // Тело → режим после него; каждый шаг начинается с итога прошлого.
    const steps = <(Map<String, dynamic>, DetourChainMode)>[
      ({'detour_only_missing': true}, DetourChainMode.onlyMissing),
      ({'replace_detour_chain': false}, DetourChainMode.onlyMissing),
      ({'replace_detour_chain': true}, DetourChainMode.replace),
      ({'detour_only_missing': false}, DetourChainMode.replace),
      ({'detour_only_missing': true}, DetourChainMode.onlyMissing),
      (
        {'replace_detour_chain': false, 'detour_only_missing': false},
        DetourChainMode.append
      ),
      ({'name': 'N'}, DetourChainMode.append),
    ];
    for (final id in ['sub-1', 'fold-1']) {
      for (final (body, mode) in steps) {
        await patch(id, body);
        final got = await call('GET', '/subs/$id');
        final policy = got['detour_policy'] as Map;
        expect(policy['replace_detour_chain'], mode == DetourChainMode.replace,
            reason: '$id $body');
        expect(
            policy['detour_only_missing'], mode == DetourChainMode.onlyMissing,
            reason: '$id $body');
        final disk = (await stored()).singleWhere((l) => l.id == id);
        expect(disk.detourPolicy.chainMode, mode, reason: '$id $body');
        // Ответ, присланный обратно, режим не меняет.
        await patch(id, got);
        expect(
            sub.entries.singleWhere((e) => e.id == id).detourChainMode, mode);
      }
    }
  });

  test('подписка: негодное поле не оставляет применённых соседних', () async {
    sub.debugSetEntries([
      SubscriptionEntry(
          list: SubscriptionServers(
        id: 's1',
        name: 'Old',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        url: 'https://provider.example/sub',
      )),
    ]);
    await sub.persistSources();
    await refused<BadRequest>(
        's1', {'name': 'New', 'on_update_action': 'nope'});
    await sub.persistSources();
    expect((await stored()).single.name, 'Old');
  });

  test('raw у подписки и папки → 409 с подсказкой, соседние поля не применены',
      () async {
    await sub.addFolder('F');
    final folder = sub.entries.single.id;
    final e = await refused<Conflict>(
        folder, {'name': 'New', 'raw': jsonEncode(_wg())});
    expect(e.message, contains('/folders/$folder/members/{idx}'));

    sub.debugSetEntries([
      SubscriptionEntry(
          list: SubscriptionServers(
        id: 's1',
        name: 'S',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        url: 'https://provider.example/sub',
      )),
    ]);
    await sub.persistSources();
    final s = await refused<Conflict>(
        's1', {'name': 'New', 'raw': jsonEncode(_wg())});
    expect(s.message, contains('subscription'));
  });

  test('ядро отвергло JSON-узел → 422, прежний узел цел', () async {
    final id = await create(jsonEncode(_wg()));
    coreError = 'bad mtu';
    final e =
        await refused<CoreRefused>(id, {'raw': jsonEncode(_wg(mtu: 1))});
    expect(e.message, contains('bad mtu'));
    expect(e.field, 'raw');
  });

  test('другой тип протокола → 409, с force узел заменён', () async {
    final id = await create(_uriA);
    final raw = jsonEncode(_wg());
    final e = await refused<Conflict>(id, {'raw': raw, 'enabled': false});
    expect(e.message, allOf(contains('vless'), contains('force')));
    await refused<Conflict>(id, {'raw': raw, 'force': false});
    // force не снимает остальные отказы.
    await refused<BadRequest>(id, {'raw': 'garbage', 'force': true});
    await patch(id, {'raw': raw, 'force': true});
    expect((await stored()).single.nodes.single.protocol, 'wireguard');
  });

  test('имя занято другим сервером → 409 со свободным именем', () async {
    await create('vless://u1@h1.example:443?type=ws&security=tls#Busy');
    const raw = 'vless://u2@h2.example:443?type=ws&security=tls';
    final id = await create('$raw#Own');
    final busy = (await stored()).first.nodes.single.tag;
    final named = '$raw#${Uri.encodeComponent(busy)}';
    for (final force in [false, true]) {
      final e = await refused<Conflict>(
          id, {'raw': named, 'enabled': false, 'force': force});
      expect(e.toJson()['suggested'], '$busy #2');
    }
    await patch(id, {'raw': '$raw#${Uri.encodeComponent('$busy #2')}'});
    expect((await stored()).last.nodes.single.tag, '$busy #2');
  });

  test('ядро не ответило → узел сохраняется', () async {
    final id = await create(jsonEncode(_wg()));
    messenger.setMockMethodCallHandler(methods, null);
    await patch(id, {'raw': jsonEncode(_wg(mtu: 1280))});
    expect(((await stored()).single as UserServer).rawBody, contains('1280'));
  });

  test('узел с вердиктом ядра: новое тело включает его, явный enabled сильнее',
      () async {
    final id = await create(jsonEncode(_wg()));
    Future<UserServer> rejected(Map<String, dynamic> body) async {
      final list = sub.entries.single.list as UserServer;
      sub.debugSetEntries([
        SubscriptionEntry(
            list: list.copyWith(
                enabled: false,
                warnings: [StoredWarning.coreRejected('bad mtu')])),
      ]);
      await patch(id, body);
      return (await stored()).single as UserServer;
    }

    final on = await rejected({'raw': jsonEncode(_wg(mtu: 1280))});
    expect(on.enabled, isTrue);
    expect(on.warnings, isEmpty);
    final off =
        await rejected({'raw': jsonEncode(_wg(mtu: 1300)), 'enabled': false});
    expect(off.enabled, isFalse);
    expect(off.rawBody, contains('1300'));
  });

  test('ссылка и .conf принимаются; узел со звеном detour — один узел',
      () async {
    final id = await create(_uriA);
    await patch(id, {'raw': _uriB});
    expect((await stored()).single.nodes.single.tag, contains('Beta'));

    final conf = '[Interface]\nPrivateKey = $_priv\nAddress = 10.7.0.2/32\n\n'
        '[Peer]\nPublicKey = $_pub\nAllowedIPs = 0.0.0.0/0\n'
        'Endpoint = 192.0.2.10:51820\n';
    await patch(id, {'raw': conf, 'force': true});
    expect((await stored()).single.nodes.single.protocol, 'wireguard');

    final hop = jsonEncode({
      'outbounds': [
        {
          'type': 'socks',
          'tag': 'main',
          'server': '192.0.2.1',
          'server_port': 1080,
          'detour': 'hop',
        },
        {
          'type': 'socks',
          'tag': 'hop',
          'server': '192.0.2.2',
          'server_port': 1080,
        },
      ],
    });
    await patch(id, {'raw': hop, 'force': true});
    final got = await call('GET', '/subs/$id', query: {'reveal': 'true'});
    expect(got['raw'], hop);
    await patch(id, {'raw': got['raw']});
    expect(((await stored()).single as UserServer).rawBody, hop);
  });

  test('запись с двумя узлами: прочитанный raw принимается обратно, '
      'третий узел → 400', () async {
    final id = await create(_uriA);
    expect(await sub.updateConnectionAt(0, ['$_uriA\n$_uriB']), isNull);
    final got = await call('GET', '/subs/$id', query: {'reveal': 'true'});
    await patch(id, {'raw': got['raw']});
    expect((await stored()).single.nodes, hasLength(2));
    // Массив из двух тел записался бы одним узлом.
    await refused<BadRequest>(id, {
      'raw': '[${jsonEncode(_wg())},'
          '${jsonEncode(_wg(tag: 'b', peer: '192.0.2.11'))}]'
    });
    await refused<BadRequest>(id, {
      'raw': '$_uriA\n$_uriB\n'
          'vless://u3@h3.example:443?type=ws&security=tls#Gamma'
    });
  });

  test('конфиг с route вокруг узла: остаётся узел, ответ об этом говорит',
      () async {
    final id = await create(jsonEncode(_wg()));
    final res = await patch(id, {
      'raw': jsonEncode({
        'endpoints': [_wg(mtu: 1280)],
        'route': {'final': 'wg-home'},
      })
    });
    expect(res['raw_extras_dropped'], isTrue);
    final s = (await stored()).single as UserServer;
    expect(jsonDecode(s.rawBody), {
      'endpoints': [_wg(mtu: 1280)]
    });
  });

  test('сборки не было: причина названа', () async {
    final home = HomeController();
    addTearDown(home.dispose);
    DebugRegistry.I.home = home;
    final id = await create(jsonEncode(_wg()));
    await SettingsStorage.setConfigLockedForDebug(true);
    addTearDown(() => SettingsStorage.setConfigLockedForDebug(false));
    final res = await patch(id, {'raw': jsonEncode(_wg(mtu: 1280))},
        query: {'rebuild': 'true'});
    expect(res['rebuilt'], isFalse);
    expect(res['rebuild_error'], contains('config is locked'));
  });

  test('rebuild=true собирает конфиг с новым телом узла', () async {
    final home = HomeController();
    addTearDown(home.dispose);
    DebugRegistry.I.home = home;
    final id = await create(jsonEncode(_wg()));
    final res = await patch(
        id, {'raw': jsonEncode(_wg(mtu: 1280, allowed: ['10.7.0.0/24']))},
        query: {'rebuild': 'true'});
    expect(res['rebuilt'], isTrue, reason: '${res['rebuild_error']}');
    final ep = ((jsonDecode(savedConfig!) as Map)['endpoints'] as List)
        .cast<Map>()
        .singleWhere((e) => e['type'] == 'wireguard');
    expect(ep['mtu'], 1280);
    expect(((ep['peers'] as List).single as Map)['allowed_ips'],
        ['10.7.0.0/24']);
  });
}
