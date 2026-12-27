// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/auto_select.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/contract/group_genus.dart';
import 'package:lxbox/services/debug/context.dart';
import 'package:lxbox/services/debug/contract/errors.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/handlers/folders.dart';
import 'package:lxbox/services/debug/handlers/subs.dart';
import 'package:lxbox/services/debug/transport/request.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/vpn/platform_channels.dart';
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

/// §238 — `/folders/*` handler поверх реального SubscriptionController
/// (temp-dir через fake path provider, как в folder_test.dart). Probe не
/// покрыт — требует native CcChannel (device-verify).
void main() {
  // §480 — разбор исполняет секции реестра; без них конвейера нет вовсе
  // (критерий 7 спеки 480).
  setUpAll(loadEngineSections);

  late Directory tempDir;
  late SubscriptionController controller;

  const uriA = 'vless://u1@h1.example:443?type=ws&security=tls#Alpha';
  const uriB = 'vless://u2@h2.example:443?type=ws&security=tls#Beta';

  DebugContext ctx() => DebugContext(
        registry: DebugRegistry.I,
        appStartedAt: DateTime.utc(2026, 7, 4),
      );

  DebugRequest req(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String> query = const {},
  }) =>
      DebugRequest.forTest(
        method: method,
        path: path,
        query: query,
        body: body == null ? const [] : utf8.encode(jsonEncode(body)),
      );

  Map<String, dynamic> asMap(DebugResponse r) =>
      (r as JsonResponse).body as Map<String, dynamic>;

  Future<String> createFolder(String name) async {
    final r = await foldersHandler(
        req('POST', '/folders', body: {'name': name}), ctx());
    expect((r as JsonResponse).status, 201);
    return (r.body as Map<String, dynamic>)['id'] as String;
  }

  Future<Map<String, dynamic>> getFolder(String id,
      {bool reveal = false}) async {
    final r = await foldersHandler(
      req('GET', '/folders/$id',
          query: reveal ? {'reveal': 'true'} : const {}),
      ctx(),
    );
    return asMap(r);
  }

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('folders_handler_');
    await Directory('${tempDir.path}/docs').create();
    await Directory('${tempDir.path}/support').create();
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
    controller = SubscriptionController();
    await controller.init();
    DebugRegistry.I.sub = controller;
  });

  tearDown(() async {
    DebugRegistry.I.sub = null;
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  test('POST /folders → 201; GET /folders — только папки', () async {
    final id = await createFolder('Proton');
    expect(id, isNotEmpty);

    // Одиночный сервер в общем списке /folders не отображается.
    await controller.addFromInput(uriA);

    final r = await foldersHandler(req('GET', '/folders'), ctx());
    final list = (r as JsonResponse).body as List;
    expect(list, hasLength(1));
    final folder = list.single as Map;
    expect(folder['id'], id);
    expect(folder['kind'], 'FolderServers');
    expect(folder['members'], isEmpty);
  });

  test('POST /folders без имени → 400', () async {
    await expectLater(
      foldersHandler(req('POST', '/folders', body: {'name': '  '}), ctx()),
      throwsA(isA<BadRequest>()),
    );
  });

  test('не-папка по id → 409, неизвестный id → 404', () async {
    await controller.addFromInput(uriA);
    final serverId = controller.entries.single.id;
    await expectLater(
      foldersHandler(req('GET', '/folders/$serverId'), ctx()),
      throwsA(isA<Conflict>()),
    );
    await expectLater(
      foldersHandler(req('GET', '/folders/nope'), ctx()),
      throwsA(isA<NotFound>()),
    );
  });

  test('POST members (paste) — сплит 1:1; raw скрыт без reveal', () async {
    final id = await createFolder('F');
    final r = await foldersHandler(
      req('POST', '/folders/$id/members', body: {'input': '$uriA\n$uriB'}),
      ctx(),
    );
    expect((r as JsonResponse).status, 201);
    final body = r.body as Map<String, dynamic>;
    expect(body['added'], 2);
    final members = (body['folder'] as Map)['members'] as List;
    expect(members, hasLength(2));
    expect((members[0] as Map)['tag'], 'Alpha');
    expect((members[0] as Map).containsKey('raw'), isFalse);

    final revealed = await getFolder(id, reveal: true);
    expect(((revealed['members'] as List)[0] as Map)['raw'], uriA);
  });

  test('POST members — input и url одновременно / ни одного → 400', () async {
    final id = await createFolder('F');
    await expectLater(
      foldersHandler(
        req('POST', '/folders/$id/members',
            body: {'input': uriA, 'url': 'https://x'}),
        ctx(),
      ),
      throwsA(isA<BadRequest>()),
    );
    await expectLater(
      foldersHandler(req('POST', '/folders/$id/members'), ctx()),
      throwsA(isA<BadRequest>()),
    );
  });

  test('§439 PATCH member detour — ссылка {folder_id?, tag}; строка терпимо; '
      'null снимает', () async {
    final id = await createFolder('F');
    await foldersHandler(
      req('POST', '/folders/$id/members', body: {'input': '$uriA\n$uriB'}),
      ctx(),
    );
    Future<Object?> patch(Object? detour) async => (asMap(await foldersHandler(
          req('PATCH', '/folders/$id/members/1', body: {'detour': detour}),
          ctx(),
        ))['member'] as Map)['detour'];

    // Пара на соседа — как пришла.
    expect(await patch({'folder_id': id, 'tag': 'Alpha'}),
        {'folder_id': id, 'tag': 'Alpha'});
    FolderServers folder() => controller.entries.single.list as FolderServers;
    expect(folder().members[1].detour, NodeLink(folderId: id, tag: 'Alpha'));

    // Строка — сырой тег соседа: S1 поднимает до пары.
    await patch(null);
    expect(await patch('Alpha'), {'folder_id': id, 'tag': 'Alpha'});

    // Строка вне папки — корневая ссылка; объект без folder_id — тоже.
    expect(await patch('jump-de'), {'tag': 'jump-de'});
    expect(await patch({'tag': 'vpn-1'}), {'tag': 'vpn-1'});

    // null и пустой тег — ссылки нет, в ответе null.
    expect(await patch(null), isNull);
    expect(folder().members[1].detour, NodeLink.none);
    expect(await patch({'tag': 'x'}), {'tag': 'x'});
    expect(await patch({'folder_id': id, 'tag': ''}), isNull);

    await expectLater(patch(42), throwsA(isA<BadRequest>()));
  });

  // NODE_LINK §3 (контракт 1.1.236) — окна у API нет: имя сразу свободное.
  test('PATCH tag_prefix: занятое вне папки имя сменяется свободным', () async {
    final a = await createFolder('A');
    final b = await createFolder('B');
    for (final (id, input) in [(a, uriA), (b, '$uriA\n$uriB')]) {
      await foldersHandler(
          req('POST', '/folders/$id/members', body: {'input': input}), ctx());
      if (id == a) {
        await subsHandler(
            req('PATCH', '/subs/$a', body: {'tag_prefix': 'F'}), ctx());
      }
    }
    List<String> tags(String id) => [
          for (final m in (controller.entries
                  .firstWhere((e) => e.list.id == id)
                  .list as FolderServers)
              .members)
            m.node!.tag,
        ];
    final was = tags(b);
    expect(was.first, tags(a).single);
    await subsHandler(
        req('PATCH', '/subs/$b', body: {'tag_prefix': 'F'}), ctx());
    expect(tags(b), ['${was.first} #2', was.last]);
    expect(tags(a), [was.first]);
  });

  // Главное Направление как цель detour: член папки и политика папки,
  // оставляющие vpn-1 без серверов, — 409, прежнее значение остаётся.
  // Префикс папки и фильтр vpn-1 по финальному тегу — как у сборки.
  test('detour на vpn-1: последний сервер vpn-1 → 409, предпоследний — можно',
      () async {
    await SettingsStorage.setDirections(const [
      Direction(
          tag: 'vpn-1', label: 'VPN ①', nodeFilter: '^F ', isDetour: true),
    ]);
    final id = await createFolder('F');
    await foldersHandler(
      req('POST', '/folders/$id/members', body: {'input': '$uriA\n$uriB'}),
      ctx(),
    );
    await subsHandler(
        req('PATCH', '/subs/$id', body: {'tag_prefix': 'F'}), ctx());
    FolderServers folder() => controller.entries.single.list as FolderServers;

    // Политика папки — все её серверы через vpn-1: отказ.
    await expectLater(
      subsHandler(
          req('PATCH', '/subs/$id', body: {'override_detour': 'vpn-1'}),
          ctx()),
      throwsA(isA<Conflict>()),
    );
    expect(folder().detourPolicy.overrideDetour, NodeLink.none);

    // Первый член — можно: второй остаётся в vpn-1.
    await foldersHandler(
      req('PATCH', '/folders/$id/members/0', body: {'detour': 'vpn-1'}),
      ctx(),
    );
    expect(folder().members[0].detour, const NodeLink(tag: 'vpn-1'));

    // Второй — последний сервер vpn-1: 409, не 400.
    await expectLater(
      foldersHandler(
        req('PATCH', '/folders/$id/members/1', body: {'detour': 'vpn-1'}),
        ctx(),
      ),
      throwsA(isA<Conflict>().having(
          (c) => c.message, 'message', contains('VPN ① without servers'))),
    );
    expect(folder().members[1].detour, NodeLink.none);

    // Фильтр vpn-1 не отбирает ничего — vpn-1 уже пуст, отказа нет.
    await SettingsStorage.setDirections(const [
      Direction(
          tag: 'vpn-1', label: 'VPN ①', nodeFilter: '^nope', isDetour: true),
    ]);
    await foldersHandler(
      req('PATCH', '/folders/$id/members/1', body: {'detour': 'vpn-1'}),
      ctx(),
    );
    expect(folder().members[1].detour, const NodeLink(tag: 'vpn-1'));
  });

  test('PATCH member: enabled / detour / raw; битый raw → 400', () async {
    final id = await createFolder('F');
    await foldersHandler(
      req('POST', '/folders/$id/members', body: {'input': '$uriA\n$uriB'}),
      ctx(),
    );

    final r1 = await foldersHandler(
      req('PATCH', '/folders/$id/members/0', body: {'enabled': false}),
      ctx(),
    );
    expect((asMap(r1)['member'] as Map)['enabled'], isFalse);

    final r2 = await foldersHandler(
      req('PATCH', '/folders/$id/members/1', body: {'detour': 'jump-de'}),
      ctx(),
    );
    // §439 — строка в запросе читается корневой ссылкой, ответ — ссылкой.
    expect((asMap(r2)['member'] as Map)['detour'], {'tag': 'jump-de'});

    await expectLater(
      foldersHandler(
        req('PATCH', '/folders/$id/members/0', body: {'raw': 'garbage'}),
        ctx(),
      ),
      throwsA(isA<BadRequest>()),
    );
    // Пустое body — тоже 400.
    await expectLater(
      foldersHandler(req('PATCH', '/folders/$id/members/0'), ctx()),
      throwsA(isA<BadRequest>()),
    );
    // Индекс вне диапазона → 404.
    await expectLater(
      foldersHandler(
        req('PATCH', '/folders/$id/members/5', body: {'enabled': true}),
        ctx(),
      ),
      throwsA(isA<NotFound>()),
    );
  });

  group('031F PATCH member: отказ ничего не меняет', () {
    late String id;
    const uriC = 'vless://u9@h9.example:443?type=ws&security=tls#Gamma';

    setUp(() async {
      id = await createFolder('F');
      await foldersHandler(
        req('POST', '/folders/$id/members', body: {'input': '$uriA\n$uriB'}),
        ctx(),
      );
    });

    /// Состояние с диска, не из памяти контроллера.
    Future<List<FolderMember>> stored() async {
      SettingsStorage.resetCacheForTesting();
      final c = SubscriptionController();
      await c.init();
      return (c.entries.single.list as FolderServers).members;
    }

    Future<Map<String, dynamic>> patch(int i, Map<String, dynamic> body) async =>
        asMap(await foldersHandler(
            req('PATCH', '/folders/$id/members/$i', body: body), ctx()));

    Future<void> refused<T extends DebugError>(
        int i, Map<String, dynamic> body) async {
      final before = await stored();
      await expectLater(patch(i, body), throwsA(isA<T>()));
      expect(await stored(), before);
    }

    test('detour на себя, в том числе под новым тегом из raw → 400', () async {
      await refused<BadRequest>(0, {
        'enabled': false,
        'detour': {'folder_id': id, 'tag': 'Alpha'},
      });
      await refused<BadRequest>(0, {
        'raw': uriC,
        'enabled': false,
        'detour': {'folder_id': id, 'tag': 'Gamma'},
      });
    });

    test('петля через соседа, ведущего на переименованный узел → 400',
        () async {
      await patch(1, {'detour': 'Alpha'});
      await refused<BadRequest>(0, {
        'raw': uriC,
        'tls': {'fragment': true},
        'detour': 'Beta',
      });
    });

    test('главное Направление без серверов → 409', () async {
      await SettingsStorage.setDirections(const [
        Direction(
            tag: 'vpn-1', label: 'VPN ①', nodeFilter: 'Beta', isDetour: true),
      ]);
      await refused<Conflict>(1, {'enabled': true, 'detour': 'vpn-1', 'raw': uriB});
      // Выключенный узел серверов не убавляет, новый тег фильтр не берёт.
      final r = await patch(1, {'raw': uriC, 'detour': 'vpn-1'});
      expect((r['member'] as Map)['detour'], {'tag': 'vpn-1'});
    });

    test('raw узлу автовыбора → 409, группа цела', () async {
      await controller.addAutoMemberToFolder(
        0,
        AutoSelectSpec(
          id: 'g',
          tag: 'Grp',
          label: 'Grp',
          genus: GroupGenus.manual,
          membership: const ExplicitMembers([]),
        ),
      );
      await refused<Conflict>(2, {'raw': uriC, 'enabled': false});
      expect((await stored())[2].node!.isGroup, isTrue);
      await refused<Conflict>(2, {'raw': uriC, 'force': true});
      // Остальные поля группы правятся как прежде.
      await patch(2, {'enabled': false});
      expect((await stored())[2].enabled, isFalse);
    });

    test('годный запрос применяется целиком, ссылка соседа идёт за узлом',
        () async {
      await patch(1, {'detour': 'Alpha'});
      await patch(0, {
        'raw': uriC,
        'enabled': false,
        'detour': {'tag': 'vpn-2'},
        'tls': {'fragment': true},
      });
      final m = await stored();
      expect(m[0].raw, uriC);
      expect(m[0].enabled, isFalse);
      expect(m[0].detour, const NodeLink(tag: 'vpn-2'));
      expect(m[0].tls.fragment, isTrue);
      expect(m[1].detour, NodeLink(folderId: id, tag: 'Gamma'));
    });

    test('raw проверяется как у одиночного сервера', () async {
      // Имя соседа по папке занято.
      await refused<Conflict>(
          0, {'raw': uriC.replaceFirst('#Gamma', '#Beta'), 'enabled': false});
      for (final raw in ['', 'garbage', '$uriC\n$uriB', '$uriC\ngarbage']) {
        await refused<BadRequest>(0, {'raw': raw, 'force': true});
      }
      const trojan = 'trojan://p@h9.example:443?security=tls#Tr';
      await refused<Conflict>(0, {'raw': trojan, 'enabled': false});
      await patch(0, {'raw': trojan, 'force': true});
      expect((await stored())[0].node!.protocol, 'trojan');
    });

    test('ядро: отказ → 422; папка изменилась за время проверки → 409',
        () async {
      const methods = MethodChannel(PlatformChannels.methods);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(methods, null));
      final raw = jsonEncode({
        'type': 'socks',
        'tag': 'S',
        'server': '192.0.2.1',
        'server_port': 1080,
      });
      var ok = false;
      Future<void> Function()? meanwhile;
      messenger.setMockMethodCallHandler(methods, (call) async {
        if (call.method != 'checkConfig') return null;
        await meanwhile?.call();
        return {'ok': ok, 'error': ok ? '' : 'bad port'};
      });
      await refused<CoreRefused>(
          0, {'raw': raw, 'enabled': false, 'force': true});

      ok = true;
      meanwhile = () => controller.removeMemberAt(0, 0);
      await expectLater(
          patch(0, {'raw': raw, 'force': true}), throwsA(isA<Conflict>()));
      expect([for (final m in await stored()) m.raw], [uriB]);

      meanwhile = null;
      await patch(0, {'raw': raw, 'force': true});
      expect((await stored()).single.raw, raw);
    });
  });

  test('§636 PATCH tls: частичная правка, null — наследовать, негодная пауза '
      '→ 400', () async {
    final id = await createFolder('F');
    await foldersHandler(
      req('POST', '/folders/$id/members', body: {'input': '$uriA\n$uriB'}),
      ctx(),
    );
    Future<Map<String, dynamic>> patchMember(Map<String, dynamic> tls) async =>
        (asMap(await foldersHandler(
          req('PATCH', '/folders/$id/members/0', body: {'tls': tls}),
          ctx(),
        ))['member'] as Map)['tls'] as Map<String, dynamic>;

    expect((await getFolder(id))['tls'], isEmpty);
    expect(await patchMember({'fragment': false, 'fallback_delay': '1s'}), {
      'fragment': false,
      'record_fragment': null,
      'fallback_delay': '1s',
      'mixed_case_sni': null,
    });
    // Ключа нет — поле не меняется; null — сброс.
    expect(await patchMember({'mixed_case_sni': true, 'fragment': null}), {
      'fragment': null,
      'record_fragment': null,
      'fallback_delay': '1s',
      'mixed_case_sni': true,
    });
    final folder = controller.entries.single.list as FolderServers;
    expect(folder.members[0].tls.mixedCaseSni, isTrue);
    expect(folder.members[1].tls.isEmpty, isTrue);

    for (final bad in <Map<String, dynamic>>[
      {'fallback_delay': 'fast'},
      {'fragment': 'yes'},
      {'unknown': true},
    ]) {
      await expectLater(patchMember(bad), throwsA(isA<BadRequest>()),
          reason: '$bad');
    }
    expect(
        (controller.entries.single.list as FolderServers)
            .members[0]
            .tls
            .fallbackDelay,
        '1s',
        reason: 'негодное тело ничего не меняет');

    // Уровень папки — PATCH /subs/{id}.
    final r = await subsHandler(
      req('PATCH', '/subs/$id', body: {
        'tls': {'record_fragment': true},
      }),
      ctx(),
    );
    expect(asMap(r)['tls'],
        containsPair('record_fragment', true));
    expect(controller.entries.single.tls.recordFragment, isTrue);
    await expectLater(
      subsHandler(
          req('PATCH', '/subs/$id', body: {
            'tls': {'fallback_delay': '500'},
          }),
          ctx()),
      throwsA(isA<BadRequest>()),
    );
  });

  test('DELETE member + reorder (полная перестановка)', () async {
    final id = await createFolder('F');
    await foldersHandler(
      req('POST', '/folders/$id/members', body: {'input': '$uriA\n$uriB'}),
      ctx(),
    );

    final r = await foldersHandler(
      req('POST', '/folders/$id/members/reorder', body: {
        'order': [1, 0],
      }),
      ctx(),
    );
    final members = ((asMap(r)['folder'] as Map)['members'] as List);
    expect((members[0] as Map)['tag'], 'Beta');

    await expectLater(
      foldersHandler(
        req('POST', '/folders/$id/members/reorder', body: {
          'order': [0, 0],
        }),
        ctx(),
      ),
      throwsA(isA<BadRequest>()),
    );

    final r2 = await foldersHandler(
        req('DELETE', '/folders/$id/members/0'), ctx());
    final left = ((asMap(r2)['folder'] as Map)['members'] as List);
    expect(left, hasLength(1));
    expect((left.single as Map)['tag'], 'Alpha');
  });

  test('DELETE member и папки: правило на сервере уходит на ?target=',
      () async {
    final id = await createFolder('F');
    await foldersHandler(
      req('POST', '/folders/$id/members', body: {'input': '$uriA\n$uriB'}),
      ctx(),
    );
    await SettingsStorage.setDirections(const [
      Direction(tag: 'vpn-1', label: 'Main'),
      Direction(tag: 'vpn-2', label: 'Aux'),
    ]);
    await SettingsStorage.saveCustomRules([
      for (final t in ['Alpha', 'Beta'])
        CustomRuleTree.flat(name: t, domains: const ['a.example'], outbound: t),
    ]);
    Future<List<String>> targets() async => [
          for (final r in await SettingsStorage.getCustomRules()) r.outbound,
        ];
    await expectLater(
      foldersHandler(
          req('DELETE', '/folders/$id/members/0', query: {'target': 'nope'}),
          ctx()),
      throwsA(isA<BadRequest>()),
    );
    expect(await targets(), ['Alpha', 'Beta']);
    final r = asMap(await foldersHandler(
        req('DELETE', '/folders/$id/members/0', query: {'target': 'vpn-2'}),
        ctx()));
    expect(r['healed'], {
      'target': 'vpn-2',
      'tags': ['Alpha'],
    });
    expect(await targets(), ['vpn-2', 'Beta']);
    // Замена не названа — отказ с тем, кто ссылается; папка цела.
    await expectLater(
      foldersHandler(req('DELETE', '/folders/$id'), ctx()),
      throwsA(isA<Conflict>()
          .having((e) => e.message, 'message', contains('rules "Beta"'))
          .having((e) => e.conflicts, 'conflicts', [
        {'kind': 'rule', 'name': 'Beta'},
      ])),
    );
    expect(await targets(), ['vpn-2', 'Beta']);
    expect((await getFolder(id))['members'], hasLength(1));
    // Выключенный сервер тоже держит правило.
    await foldersHandler(
        req('PATCH', '/folders/$id/members/0', body: {'enabled': false}),
        ctx());
    await expectLater(foldersHandler(req('DELETE', '/folders/$id/members/0'), ctx()),
        throwsA(isA<Conflict>()));
    await foldersHandler(
        req('DELETE', '/folders/$id', query: {'target': 'vpn-1'}), ctx());
    expect(await targets(), ['vpn-2', 'vpn-1']);
  });

  test('ungroup — член становится одиночным сервером после папки', () async {
    final id = await createFolder('F');
    await foldersHandler(
      req('POST', '/folders/$id/members', body: {'input': '$uriA\n$uriB'}),
      ctx(),
    );
    final r = await foldersHandler(
        req('POST', '/folders/$id/members/0/ungroup'), ctx());
    final body = asMap(r);
    expect(body['server_id'], isNotNull);
    expect(((body['folder'] as Map)['members'] as List), hasLength(1));

    final created = controller.entries
        .where((e) => e.id == body['server_id'])
        .single;
    expect(created.list, isA<UserServer>());
    expect(created.list.nodes.single.tag, 'Alpha');
  });

  test('move member в другую папку', () async {
    final a = await createFolder('A');
    final b = await createFolder('B');
    await foldersHandler(
      req('POST', '/folders/$a/members', body: {'input': uriA}),
      ctx(),
    );
    final r = await foldersHandler(
      req('POST', '/folders/$a/members/0/move', body: {'to': b}),
      ctx(),
    );
    final target = asMap(r)['folder'] as Map;
    expect(target['id'], b);
    expect((target['members'] as List), hasLength(1));
    expect((await getFolder(a))['members'], isEmpty);
  });

  test('move-server — одиночный сервер въезжает членом, запись исчезает',
      () async {
    final id = await createFolder('F');
    await controller.addFromInput(uriA);
    final serverId =
        controller.entries.where((e) => e.list is UserServer).single.id;

    final r = await foldersHandler(
      req('POST', '/folders/$id/move-server', body: {'server_id': serverId}),
      ctx(),
    );
    final folder = asMap(r)['folder'] as Map;
    expect((folder['members'] as List), hasLength(1));
    // addFromInput декорирует tag эмодзи протокола — сверяем по вхождению.
    expect(((folder['members'] as List).single as Map)['tag'],
        contains('Alpha'));
    expect(controller.entries.any((e) => e.id == serverId), isFalse);

    // Папку в папку двигать нельзя → 409 (после пред-проверок контроллер
    // отвечает "Only single servers can be moved").
    final other = await createFolder('G');
    await expectLater(
      foldersHandler(
        req('POST', '/folders/$id/move-server', body: {'server_id': other}),
        ctx(),
      ),
      throwsA(isA<Conflict>()),
    );
  });

  test('DELETE /folders/{id} — keep_servers выносит членов одиночными',
      () async {
    final id = await createFolder('F');
    await foldersHandler(
      req('POST', '/folders/$id/members', body: {'input': '$uriA\n$uriB'}),
      ctx(),
    );
    final r = await foldersHandler(
      req('DELETE', '/folders/$id', query: {'keep_servers': 'true'}),
      ctx(),
    );
    expect(asMap(r)['keep_servers'], isTrue);
    expect(controller.entries, hasLength(2));
    expect(controller.entries.every((e) => e.list is UserServer), isTrue);

    // Без keep_servers — совсем.
    final id2 = await createFolder('G');
    await foldersHandler(
      req('POST', '/folders/$id2/members', body: {'input': uriA}),
      ctx(),
    );
    await foldersHandler(req('DELETE', '/folders/$id2'), ctx());
    expect(controller.entries.any((e) => e.id == id2), isFalse);
    expect(controller.entries, hasLength(2)); // прежние два одиночных
  });
}
