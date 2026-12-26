// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lxbox/config/consts.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/codec/source_record.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/parser/uri_parsers.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/subscription/input_helpers.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../parser/engine_test_setup.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String tempRoot;
  _FakePathProvider(this.tempRoot);
  @override
  Future<String?> getApplicationSupportPath() async => '$tempRoot/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$tempRoot/docs';
}

/// Папка через запись `sources[]` и обратно — путь хранения (§439).
FolderServers _storageRoundTrip(FolderServers f) =>
    sourceFromRecord(sourceToRecord(f)).value! as FolderServers;

/// §234 — папки серверов: модель (members ↔ nodes), операции контроллера
/// (состав, перенос, вынос, снапшот по URL) и сборка конфига.
void main() {
  // §480 — разбор исполняет секции реестра; без них конвейера нет вовсе
  // (критерий 7 спеки 480).
  setUpAll(loadEngineSections);

  late Directory tempDir;

  const uriA = 'vless://u1@h1.example:443?type=ws&security=tls#Alpha';
  const uriB = 'vless://u2@h2.example:443?type=ws&security=tls#Beta';
  const uriUnnamed = 'vless://u3@h3.example:443?type=ws&security=tls';
  const uriUnnamed2 = 'vless://u4@h4.example:443?type=ws&security=tls';

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('folder_');
    await Directory('${tempDir.path}/docs').create();
    await Directory('${tempDir.path}/support').create();
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
  });

  tearDown(() async {
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  group('§234 FolderServers model', () {
    test('запись sources[] round-trip: members, enabled-флаги, created_at', () {
      final original = FolderServers(
        id: 'f-1',
        name: 'Proton',
        enabled: true,
        tagPrefix: 'pr-',
        detourPolicy: const DetourPolicy(overrideDetour: NodeLink(tag: 'jump-1')),
        createdAt: DateTime.utc(2026, 7, 4),
        members: [
          FolderMember(raw: uriA),
          FolderMember(raw: uriB, enabled: false),
        ],
      );

      final j = sourceToRecord(original);
      expect(j['kind'], 'folder');
      expect((j['nodes'] as List).map((n) => (n as Map)['tag']),
          ['Alpha', 'Beta']);

      final rt = _storageRoundTrip(original);
      expect(rt, original);
      expect(rt.id, 'f-1');
      expect(rt.name, 'Proton');
      expect(rt.tagPrefix, 'pr-');
      expect(rt.detourPolicy, original.detourPolicy);
      expect(rt.createdAt, original.createdAt);
      expect(rt.members, hasLength(2));
      expect(rt.members[0].raw, uriA);
      expect(rt.members[0].enabled, isTrue);
      expect(rt.members[1].enabled, isFalse);
    });

    test('§284 ping_url/ping_timeout_ms: round-trip + copyWith сохраняет', () {
      final f = FolderServers(
        id: 'f-2',
        name: 'WARP GENERATOR',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        members: [FolderMember(raw: uriA)],
        pingUrl: 'https://1.1.1.1/cdn-cgi/trace',
        pingTimeoutMs: 3000,
      );
      // backup-инвариант: поля переживают запись хранения.
      final rt = _storageRoundTrip(f);
      expect(rt.pingUrl, 'https://1.1.1.1/cdn-cgi/trace');
      expect(rt.pingTimeoutMs, 3000);

      // copyWith без ping-аргументов НЕ теряет поля.
      final kept = f.copyWith(members: [FolderMember(raw: uriB)]);
      expect(kept.pingUrl, 'https://1.1.1.1/cdn-cgi/trace');
      expect(kept.pingTimeoutMs, 3000);

      // clearPing сбрасывает в null (→ глобальный ping при тесте).
      final cleared = f.copyWith(clearPing: true);
      expect(cleared.pingUrl, isNull);
      expect(cleared.pingTimeoutMs, isNull);
      expect(sourceToRecord(cleared).containsKey('ping_url'), isFalse);

      // Папка без ping-полей → null (берётся глобальное).
      final plain = FolderServers(
        id: 'f-3',
        name: 'Plain',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
      );
      expect(plain.pingUrl, isNull);
      expect(_storageRoundTrip(plain).pingUrl, isNull);
    });

    test('nodes = только включённые члены (builder-контракт)', () {
      final folder = FolderServers(
        id: 'f-1',
        name: 'F',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        members: [
          FolderMember(raw: uriA),
          FolderMember(raw: uriB, enabled: false),
        ],
      );
      expect(folder.nodes, hasLength(1));
      expect(folder.nodes.single.tag, 'Alpha');
      expect(folder.disabledCount, 1);
    });

    test('битый raw → node null, член переживает round-trip', () {
      final folder = FolderServers(
        id: 'f-1',
        name: 'F',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        members: [FolderMember(raw: 'garbage-not-a-config')],
      );
      expect(folder.members.single.node, isNull);
      expect(folder.nodes, isEmpty);

      final record = sourceToRecord(folder);
      expect(((record['nodes'] as List).single as Map)['kind'], 'unsupported');
      final rt = _storageRoundTrip(folder);
      expect(rt.members.single.raw, 'garbage-not-a-config');
      expect(rt.members.single.node, isNull);
    });
  });

  group('§234 folder ops (controller)', () {
    Future<SubscriptionController> makeController() async {
      final c = SubscriptionController();
      await c.init();
      return c;
    }

    test('addFolder + addMembersToFolder: вход сплитится на членов 1:1',
        () async {
      final c = await makeController();
      await c.addFolder('Proton');
      expect(c.entries.single.list, isA<FolderServers>());

      final err = await c.addMembersToFolder(0, '$uriA\n$uriB');
      expect(err, isNull);

      final folder = c.entries.single.list as FolderServers;
      expect(folder.members, hasLength(2));
      expect(folder.members[0].node!.tag, 'Alpha');
      expect(folder.members[1].node!.tag, 'Beta');
      // Каждый член — самодостаточный фрагмент, не всё тело.
      expect(folder.members[0].raw, contains('u1@h1.example'));
      expect(folder.members[0].raw, isNot(contains('u2@h2.example')));
    });

    test('nameFallback: безымянные ноды получают имя файла + суффикс коллизии',
        () async {
      final c = await makeController();
      await c.addFolder('F');
      final err = await c.addMembersToFolder(0, '$uriUnnamed\n$uriUnnamed2',
          nameFallback: 'proton-nl');
      expect(err, isNull);

      final folder = c.entries.single.list as FolderServers;
      expect(folder.members[0].node!.tag, 'proton-nl');
      expect(folder.members[1].node!.tag, 'proton-nl 2');
      // Именованная нода имя файла НЕ получает.
      final err2 =
          await c.addMembersToFolder(0, uriA, nameFallback: 'ignored');
      expect(err2, isNull);
      final folder2 = c.entries.single.list as FolderServers;
      expect(folder2.members[2].node!.tag, 'Alpha');
    });

    // §456 — переименование пишет `tag` записи; ссылка `vpn://` остаётся
    // как пришла (жалоба: Save отвечал «Could not parse server config»).
    test('vpn://: Save и переименование не меняют источник, имя переживает '
        'перезагрузку', () async {
      final key = base64.encode(List<int>.filled(32, 7));
      final ini = '[Interface]\nPrivateKey = $key\nAddress = 10.8.1.4/32\n\n'
          '[Peer]\nPublicKey = $key\nAllowedIPs = 0.0.0.0/0\n'
          'Endpoint = example.com:666\n';
      final raw =
          'vpn://${base64Url.encode(utf8.encode(ini)).replaceAll('=', '')}';
      final c = await makeController();
      await c.addFromInput(raw);
      UserServer server(SubscriptionController c) =>
          c.entries.single.list as UserServer;

      // Эмодзи по умолчанию — имя записи, ссылка не меняется.
      expect(server(c).rawBody, raw);
      expect(await c.updateConnectionAt(0, [raw]), isNull);
      expect(server(c).nodes.single.tag, '🏠 WireGuard');

      expect(await c.updateConnectionAt(0, [raw], nameHint: 'Kazan'), isNull);
      expect(await c.updateConnectionAt(0, [raw]), isNull);
      expect(server(c).rawBody, raw);

      final reloaded = await makeController();
      expect(server(reloaded).nodes.single.tag, 'Kazan');
      expect(server(reloaded).rawBody, raw);
    });

    // §456 — у профиля из нескольких контейнеров `tag` записи называет только
    // первый узел.
    test('vpn:// с двумя контейнерами: имя записи — только у первого',
        () async {
      final key = base64.encode(List<int>.filled(32, 7));
      Map<String, Object> container(String name, String host) => {
            'container': name,
            'awg': {
              'last_config': jsonEncode({
                'config': '[Interface]\nPrivateKey = $key\n'
                    'Address = 10.8.1.4/32\n\n[Peer]\nPublicKey = $key\n'
                    'AllowedIPs = 0.0.0.0/0\nEndpoint = $host:666\n',
              }),
            },
          };
      final json = jsonEncode({
        'containers': [
          container('amnezia-awg', 'a.example.com'),
          container('amnezia-awg2', 'b.example.com'),
        ],
      });
      final raw = 'vpn://${base64Url.encode(utf8.encode(json))}';
      final c = await makeController();
      await c.addFromInput(raw);
      List<String> tags(SubscriptionController c) =>
          [for (final n in (c.entries.single.list as UserServer).nodes) n.tag];
      final before = tags(c);
      expect(before, hasLength(2));

      expect(await c.updateConnectionAt(0, [raw], nameHint: 'Kazan'), isNull);
      expect(tags(c), ['Kazan', before[1]]);
      expect(tags(await makeController()), ['Kazan', before[1]]);
    });

    // Путь пользователя: ссылка из буфера (`addFromInput`), в том числе с
    // `#именем`.
    test('vpn://…#имя из буфера: имя доходит до узла и переживает '
        'перезагрузку', () async {
      final key = base64.encode(List<int>.filled(32, 7));
      final ini = '[Interface]\nPrivateKey = $key\nAddress = 10.8.1.4/32\n\n'
          '[Peer]\nPublicKey = $key\nAllowedIPs = 0.0.0.0/0\n'
          'Endpoint = example.com:666\n';
      final raw =
          'vpn://${base64Url.encode(utf8.encode(ini)).replaceAll('=', '')}'
          '#%F0%9F%8F%A0%20Kazan';
      expect(isAmneziaVpnLink(raw), isTrue);
      final c = await makeController();
      await c.addFromInput(raw);
      final server = c.entries.single.list as UserServer;
      expect(server.nodes.single.tag, '🏠 Kazan');
      expect(server.rawBody, raw);
      final reloaded = await makeController();
      expect((reloaded.entries.single.list as UserServer).nodes.single.tag,
          '🏠 Kazan');
    });

    test('toggleMemberAt выключает ноду члена из nodes', () async {
      final c = await makeController();
      await c.addFolder('F');
      await c.addMembersToFolder(0, '$uriA\n$uriB');
      await c.toggleMemberAt(0, 1);

      final folder = c.entries.single.list as FolderServers;
      expect(folder.members[1].enabled, isFalse);
      expect(folder.nodes.map((n) => n.tag), ['Alpha']);
      expect(c.entries.single.nodeCount, 1);
    });

    test('updateMemberAt: битый raw → откат с ошибкой, член не тронут',
        () async {
      final c = await makeController();
      await c.addFolder('F');
      await c.addMembersToFolder(0, uriA);

      final err = await c.updateMemberAt(0, 0, 'not-a-valid-config');
      expect(err, isNotNull);
      final folder = c.entries.single.list as FolderServers;
      expect(folder.members.single.raw, uriA);

      final ok = await c.updateMemberAt(0, 0, uriB);
      expect(ok, isNull);
      final folder2 = c.entries.single.list as FolderServers;
      expect(folder2.members.single.node!.tag, 'Beta');
    });

    test('deleteFolderAt(keepServers: true) выносит членов одиночными',
        () async {
      final c = await makeController();
      await c.addFolder('F');
      await c.addMembersToFolder(0, '$uriA\n$uriB');
      await c.toggleMemberAt(0, 1); // Beta off

      await c.deleteFolderAt(0, keepServers: true);
      expect(c.entries, hasLength(2));
      final a = c.entries[0].list as UserServer;
      final b = c.entries[1].list as UserServer;
      expect(a.nodes.single.tag, 'Alpha');
      expect(a.enabled, isTrue);
      expect(b.nodes.single.tag, 'Beta');
      expect(b.enabled, isFalse); // per-member toggle сохранён
    });

    test('deleteFolderAt(keepServers: true): авто-узел удаляется, '
        'пустым одиночным не выносится', () async {
      final c = await makeController();
      await c.addFolder('F');
      await c.addMembersToFolder(0, uriA);
      await c.addAutoMemberToFolder(
          0, AutoSelectSpec(id: 'g', tag: 'Fast', label: 'Fast'));
      await c.addMembersToFolder(0, uriB);

      await c.deleteFolderAt(0, keepServers: true);
      expect(c.entries.map((e) => (e.list as UserServer).nodes.single.tag),
          ['Alpha', 'Beta']);
      final saved = await SettingsStorage.getServerLists();
      expect(saved.map((l) => l.nodes.single.tag), ['Alpha', 'Beta']);
    });

    test('ungroupMemberAt: авто-узел остаётся в папке (no-op)', () async {
      final c = await makeController();
      await c.addFolder('F');
      await c.addAutoMemberToFolder(
          0, AutoSelectSpec(id: 'g', tag: 'Fast', label: 'Fast'));

      await c.ungroupMemberAt(0, 0);
      expect(c.entries, hasLength(1));
      final folder = c.entries.single.list as FolderServers;
      expect(folder.members.single.node, isA<AutoSelectSpec>());
    });

    test('deleteFolderAt(keepServers: false) удаляет всё', () async {
      final c = await makeController();
      await c.addFolder('F');
      await c.addMembersToFolder(0, uriA);
      await c.deleteFolderAt(0, keepServers: false);
      expect(c.entries, isEmpty);
    });

    test('ungroupMemberAt → одиночный сервер сразу после папки', () async {
      final c = await makeController();
      await c.addFolder('F');
      await c.addMembersToFolder(0, '$uriA\n$uriB');
      await c.ungroupMemberAt(0, 0);

      expect(c.entries, hasLength(2));
      final folder = c.entries[0].list as FolderServers;
      expect(folder.members.single.node!.tag, 'Beta');
      final standalone = c.entries[1].list as UserServer;
      expect(standalone.nodes.single.tag, 'Alpha');
      // Личные настройки папки НЕ наследуются.
      expect(standalone.tagPrefix, isEmpty);
      expect(standalone.detourPolicy, DetourPolicy.defaults);
    });

    test('moveServerToFolder: одиночный сервер становится членом, '
        'личные prefix/policy отброшены', () async {
      final c = await makeController();
      await c.addFromInput(uriA);
      expect(c.entries.single.list, isA<UserServer>());
      // Личный префикс, который должен быть отброшен при переносе.
      c.entries.single.tagPrefix = 'my-';
      await c.persistSources();
      await c.addFolder('F');

      final err = await c.moveServerToFolder(0, 1);
      expect(err, isNull);
      expect(c.entries, hasLength(1));
      final folder = c.entries.single.list as FolderServers;
      // addFromInput добавил авто-эмодзи (§090) — сверяем по суффиксу.
      expect(folder.members.single.node!.tag, endsWith('Alpha'));
      expect(folder.tagPrefix, isEmpty); // папочный prefix, не серверный
    });

    test('moveMemberToFolder переносит члена между папками', () async {
      final c = await makeController();
      await c.addFolder('A');
      await c.addFolder('B');
      await c.addMembersToFolder(0, '$uriA\n$uriB');

      final err = await c.moveMemberToFolder(0, 0, 1);
      expect(err, isNull);
      final a = c.entries[0].list as FolderServers;
      final b = c.entries[1].list as FolderServers;
      expect(a.members.single.node!.tag, 'Beta');
      expect(b.members.single.node!.tag, 'Alpha');
    });

    test('reorderMember меняет порядок членов', () async {
      final c = await makeController();
      await c.addFolder('F');
      await c.addMembersToFolder(0, '$uriA\n$uriB');
      await c.reorderMember(0, 1, 0);
      final folder = c.entries.single.list as FolderServers;
      expect(folder.members.map((m) => m.node!.tag), ['Beta', 'Alpha']);
    });

    test('addUrlSnapshotToFolder: fetch один раз, подписка НЕ создаётся',
        () async {
      final c = await makeController();
      c.httpClientForTesting = MockClient(
          (req) async => http.Response('$uriA\n$uriB', 200, headers: {
                'profile-update-interval': '12',
              }));
      await c.addFolder('F');

      final err =
          await c.addUrlSnapshotToFolder(0, 'https://example.com/sub');
      expect(err, isNull);
      // Единственная запись — папка (никакой SubscriptionServers).
      expect(c.entries, hasLength(1));
      final folder = c.entries.single.list as FolderServers;
      expect(folder.members, hasLength(2));
      // Персист выжил round-trip (raw самодостаточен).
      final lists = await SettingsStorage.getServerLists();
      final saved = lists.single as FolderServers;
      expect(saved.nodes.map((n) => n.tag), ['Alpha', 'Beta']);
    });

    test('§237 setMemberDetour + detour переживает move/ungroup', () async {
      final c = await makeController();
      await c.addFromInput(uriA);
      // Личный detour одиночного сервера.
      final us = c.entries.single.list as UserServer;
      await c.replaceList(
          0,
          us.copyWith(
              detourPolicy:
                  DetourPolicy.defaults
                      .copyWith(overrideDetour: const NodeLink(tag: 'Jump'))));
      await c.addFolder('F');

      // Перенос в папку сохраняет личный detour в member.detour.
      await c.moveServerToFolder(0, 1);
      var folder = c.entries.single.list as FolderServers;
      expect(folder.members.single.detour, const NodeLink(tag: 'Jump'));

      // setMemberDetour меняет и персистит.
      await c.setMemberDetour(0, 0, const NodeLink(tag: 'Jump2'));
      folder = c.entries.single.list as FolderServers;
      expect(folder.members.single.detour, const NodeLink(tag: 'Jump2'));
      final saved =
          (await SettingsStorage.getServerLists()).single as FolderServers;
      expect(saved.members.single.detour, const NodeLink(tag: 'Jump2'));

      // Вынос обратно — detour возвращается в overrideDetour одиночного.
      await c.ungroupMemberAt(0, 0);
      final back = c.entries[1].list as UserServer;
      expect(back.detourPolicy.overrideDetour, const NodeLink(tag: 'Jump2'));
    });

    test('вынос и перенос: сервер идёт через тот же detour, что в папке',
        () async {
      const jump = NodeLink(tag: 'Jump');
      Future<SubscriptionController> withFolder(DetourPolicy policy) async {
        SettingsStorage.resetCacheForTesting();
        final c = await makeController();
        await c.addFolder('F');
        await c.addMembersToFolder(c.entries.length - 1, '$uriA\n$uriB');
        await c.replaceList(
            c.entries.length - 1,
            (c.entries.last.list as FolderServers)
                .copyWith(detourPolicy: policy));
        return c;
      }

      final use = DetourPolicy.defaults.copyWith(overrideDetour: jump);
      final c = await withFolder(use);
      final f = c.entries.length - 1;
      await c.setMemberDetour(f, 1, const NodeLink(tag: 'Own'));
      // Вынос члена с личным detour и без него.
      await c.ungroupMemberAt(f, 1);
      await c.ungroupMemberAt(f, 0);
      final out = [
        for (final e in c.entries.skip(f + 1)) e.detourPolicy.overrideDetour.tag,
      ];
      expect(out, ['Jump', 'Own']);

      // Перенос: у новой папки своего detour нет — едет личным, есть — её.
      final two = await withFolder(use);
      final from = two.entries.length - 1;
      await two.addFolder('G');
      await two.moveMemberToFolder(from, 0, from + 1);
      expect(
          (two.entries.last.list as FolderServers).members.single.detour, jump);
      await two.replaceList(
          from + 1,
          (two.entries.last.list as FolderServers).copyWith(
              detourPolicy: DetourPolicy.defaults
                  .copyWith(overrideDetour: const NodeLink(tag: 'G'))));
      await two.moveMemberToFolder(from, 0, from + 1);
      expect(
          (two.entries.last.list as FolderServers).members.last.detour.isEmpty,
          isTrue);

      // Выключенный detour папки остаётся выключенным.
      final off = await withFolder(use.copyWith(useDetourServers: false));
      await off.deleteFolderAt(off.entries.length - 1, keepServers: true);
      expect(off.entries.last.detourPolicy.useDetourServers, isFalse);
    });

    test('§578/§656 setNodeRecordFlag: одиночный и член папки, персист и пометка',
        () async {
      final c = await makeController();
      await c.addFromInput(uriA);
      c.configDirty = false;
      expect(await c.setNodeRecordFlag(0, null, NodeRecordFlag.skipTailscalePresets, true), isNull);
      expect((c.entries.single.list as UserServer).skipTailscalePresets, isTrue);
      expect(c.configDirty, isTrue);
      expect(
          ((await SettingsStorage.getServerLists()).single as UserServer)
              .skipTailscalePresets,
          isTrue);

      await c.addFolder('F');
      await c.moveServerToFolder(0, 1);
      c.configDirty = false;
      expect(await c.setNodeRecordFlag(0, 0, NodeRecordFlag.skipTailscalePresets, false), isNull);
      var folder = c.entries.single.list as FolderServers;
      expect(folder.members.single.skipTailscalePresets, isFalse);
      expect(c.configDirty, isTrue);
      expect(await c.setNodeRecordFlag(0, 0, NodeRecordFlag.skipTailscalePresets, true), isNull);
      final saved =
          (await SettingsStorage.getServerLists()).single as FolderServers;
      expect(saved.members.single.skipTailscalePresets, isTrue);
      // Член вне диапазона и папка как одиночный — ошибка, без записи.
      expect(await c.setNodeRecordFlag(0, 5, NodeRecordFlag.skipTailscalePresets, true), isNotNull);
      expect(await c.setNodeRecordFlag(0, null, NodeRecordFlag.skipTailscalePresets, true), isNotNull);

      // §656 — поля allow_* тем же путём, каждое своё.
      expect(
          await c.setNodeRecordFlag(0, 0, NodeRecordFlag.allowGateway, true),
          isNull);
      final m = ((await SettingsStorage.getServerLists()).single
              as FolderServers)
          .members
          .single;
      expect([m.allowLocal, m.allowLan, m.allowGateway, m.skipTailscalePresets],
          [false, false, true, true]);
    });

    test('§239 setMemberDetour: self и цикл отклоняются, интра хранится парой',
        () async {
      final c = await makeController();
      await c.addFolder('F');
      await c.addMembersToFolder(0, '$uriA\n$uriB');
      var folder = c.entries.single.list as FolderServers;
      NodeLink member(String tag) => NodeLink(folderId: folder.id, tag: tag);

      // self
      expect(await c.setMemberDetour(0, 0, member('Alpha')), isNotNull);
      // интра-ребро A→B ок, хранится парой {id папки, сырой тег} (D-112)
      expect(await c.setMemberDetour(0, 0, member('Beta')), isNull);
      folder = c.entries.single.list as FolderServers;
      expect(folder.members[0].detour, member('Beta'));
      // замыкающее B→A — отказ
      expect(await c.setMemberDetour(0, 1, member('Alpha')), isNotNull);
      folder = c.entries.single.list as FolderServers;
      expect(folder.members[1].detour, isEmpty);
    });

    test('§236 setMembersEnabled/removeMembersAt/applyMembersOrder', () async {
      final c = await makeController();
      await c.addFolder('F');
      await c.addMembersToFolder(0, '$uriA\n$uriB\n$uriUnnamed');

      await c.setMembersEnabled(0, {0, 2}, false);
      var folder = c.entries.single.list as FolderServers;
      expect(folder.members.map((m) => m.enabled), [false, true, false]);
      expect(folder.nodes.map((n) => n.tag), ['Beta']);

      // Перестановка: [2,0,1]; кривые перестановки игнорируются.
      await c.applyMembersOrder(0, [2, 0, 1]);
      folder = c.entries.single.list as FolderServers;
      expect(folder.members[1].node!.tag, 'Alpha');
      await c.applyMembersOrder(0, [0, 0, 1]); // дубль — no-op
      await c.applyMembersOrder(0, [0]); // не та длина — no-op
      folder = c.entries.single.list as FolderServers;
      expect(folder.members.length, 3);

      await c.removeMembersAt(0, {0, 2});
      folder = c.entries.single.list as FolderServers;
      expect(folder.members.single.node!.tag, 'Alpha');
    });

    test('rename/toggle папки через общие пути контроллера', () async {
      final c = await makeController();
      await c.addFolder('Old');
      await c.renameAt(0, 'New');
      expect(c.entries.single.name, 'New');
      await c.toggleAt(0);
      expect(c.entries.single.enabled, isFalse);
      expect((c.entries.single.list as FolderServers).name, 'New');
    });
  });

  group('§234 buildConfig с папкой', () {
    final template = WizardTemplate(
      // §267 — group_templates: vpn-1 Направление (direct+auto), auto-подгруппа.
      groupTemplates: GroupTemplates(
        direction: DirectionTemplate(
          include: const ['direct', 'auto'],
          options: const {'interrupt_exist_connections': true},
        ),
        auto: AutoTemplate(
          options: const {'url': 'https://x', 'interval': '30s'},
        ),
        defaultDirections: [
          DefaultDirection(tag: 'vpn-1', label: 'vpn-1', defaultEnabled: true),
        ],
      ),
      vars: const [],
      varSections: const [],
      config: {
        'outbounds': [
          {'tag': 'direct-out', 'type': 'direct'},
        ],
        'route': {'rules': []},
      },
      selectableRules: const [],
      dnsOptions: const {},
      pingOptions: const {},
      speedTestOptions: const {},
    );

    List<String> outboundTags(BuildResult r) =>
        ((r.config['outbounds'] as List?) ?? const [])
            .map((o) => (o as Map)['tag'] as String)
            .toList();

    test('включённые члены эмитятся с префиксом папки, выключенный — нет',
        () async {
      final folder = FolderServers(
        id: 'f-1',
        name: 'Proton',
        enabled: true,
        tagPrefix: 'pr:',
        detourPolicy: DetourPolicy.defaults,
        members: [
          FolderMember(raw: uriA),
          FolderMember(raw: uriB, enabled: false),
        ],
      );

      final result = await buildConfig(
        lists: [folder],
        template: template,
        settings: const BuildSettings(
          userVars: {'clash_api': '127.0.0.1:9090'},
          enabledGroups: {'vpn-1', kAutoOutboundTag},
        ),
      );

      expect(result.validation.isOk, true,
          reason: result.validation.issues.join('\n'));
      final tags = outboundTags(result);
      expect(tags, contains('pr: Alpha'));
      expect(tags.where((t) => t.contains('Beta')), isEmpty);
    });

    test('§237 личный detour члена + политика папки (use/append/replace/none)',
        () async {
      // Целевые outbound'ы detour'ов — одиночные серверы Jump/Jump2.
      UserServer jump(String tag, String host) => UserServer(
            id: 'u-$tag',
            name: tag,
            enabled: true,
            tagPrefix: '',
            detourPolicy: DetourPolicy.defaults,
            origin: UserSource.manual,
            nodes: [
              parseUri(
                  'vless://ju@$host:443?type=ws&security=tls#$tag')!,
            ],
          );

      FolderServers folderWith(DetourPolicy policy) => FolderServers(
            id: 'f-1',
            name: 'F',
            enabled: true,
            tagPrefix: '',
            detourPolicy: policy,
            members: [
              FolderMember(raw: uriA, detour: const NodeLink(tag: 'Jump')), // личный detour
              FolderMember(raw: uriB), // без личного
            ],
          );

      Future<Map<String, String?>> detoursFor(DetourPolicy policy) async {
        final result = await buildConfig(
          lists: [folderWith(policy), jump('Jump', 'j1'), jump('Jump2', 'j2')],
          template: template,
          settings: const BuildSettings(
            userVars: {'clash_api': '127.0.0.1:9090'},
            enabledGroups: {'vpn-1', kAutoOutboundTag},
          ),
        );
        expect(result.validation.isOk, true,
            reason: result.validation.issues.join('\n'));
        final map = <String, String?>{};
        for (final o in (result.config['outbounds'] as List)) {
          final m = o as Map;
          map[m['tag'] as String] = m['detour'] as String?;
        }
        return map;
      }

      // Use (дефолт): личный применяется, без личного — ничего.
      var d = await detoursFor(DetourPolicy.defaults);
      expect(d['Alpha'], 'Jump');
      expect(d['Beta'], isNull);

      // Append (Replace OFF): личный побеждает, папочный — тем, у кого нет.
      d = await detoursFor(
          const DetourPolicy(overrideDetour: NodeLink(tag: 'Jump2')));
      expect(d['Alpha'], 'Jump');
      expect(d['Beta'], 'Jump2');

      // Replace ON: папочный переписывает всех.
      d = await detoursFor(const DetourPolicy(
          overrideDetour: NodeLink(tag: 'Jump2'), chainMode: DetourChainMode.replace));
      expect(d['Alpha'], 'Jump2');
      expect(d['Beta'], 'Jump2');

      // None: без detour вообще (личный тоже снят).
      d = await detoursFor(const DetourPolicy(useDetourServers: false));
      expect(d['Alpha'], isNull);
      expect(d['Beta'], isNull);
    });

    test('§239 интра-цепочки: append к хвосту, exempt, циклы, register-гейт',
        () async {
      UserServer jump(String tag, String host) => UserServer(
            id: 'u-$tag',
            name: tag,
            enabled: true,
            tagPrefix: '',
            detourPolicy: DetourPolicy.defaults,
            origin: UserSource.manual,
            nodes: [
              parseUri('vless://ju@$host:443?type=ws&security=tls#$tag')!,
            ],
          );

      const uriC = 'vless://u5@h5.example:443?type=ws&security=tls#Gamma';

      Future<
          ({
            Map<String, String?> detours,
            List<String> selector,
            List<String> warnings,
          })> run(FolderServers folder) async {
        final result = await buildConfig(
          lists: [folder, jump('Jump', 'j1')],
          template: template,
          settings: const BuildSettings(
            userVars: {'clash_api': '127.0.0.1:9090'},
            enabledGroups: {'vpn-1', kAutoOutboundTag},
          ),
        );
        expect(result.validation.isOk, true,
            reason: result.validation.issues.join('\n'));
        final detours = <String, String?>{};
        for (final o in (result.config['outbounds'] as List)) {
          final m = o as Map;
          detours[m['tag'] as String] = m['detour'] as String?;
        }
        final selectorRaw = ((result.config['outbounds'] as List)
                .firstWhere((o) => (o as Map)['tag'] == 'vpn-1')
            as Map)['outbounds'] as List;
        final selector = selectorRaw.cast<String>();
        return (
          detours: detours,
          selector: selector,
          warnings: result.emitWarnings,
        );
      }

      // Интра-ссылка — пара {id этой папки, сырой тег} (D-112).
      NodeLink intra(String tag) => NodeLink(folderId: 'f-1', tag: tag);

      FolderServers folder({
        DetourPolicy policy = DetourPolicy.defaults,
        NodeLink aDetour = const NodeLink(folderId: 'f-1', tag: 'Beta'),
        NodeLink bDetour = NodeLink.none,
      }) =>
          FolderServers(
            id: 'f-1',
            name: 'F',
            enabled: true,
            tagPrefix: 'pr:',
            detourPolicy: policy,
            members: [
              FolderMember(raw: uriA, detour: aDetour),
              FolderMember(raw: uriB, detour: bDetour),
              FolderMember(raw: uriC),
            ],
          );

      // 1. Интра-ссылка резолвится в display; append папки достаётся хвосту
      //    (B без личного) → цепочка A→B→Jump целиком.
      var r = await run(folder(
          policy: const DetourPolicy(overrideDetour: NodeLink(tag: 'Jump'))));
      expect(r.detours['pr: Alpha'], 'pr: Beta');
      expect(r.detours['pr: Beta'], 'Jump');
      expect(r.detours['pr: Gamma'], 'Jump');

      // 2. Register-гейт: B (интра-цель) скрыт из селектора по умолчанию…
      expect(r.selector, isNot(contains('pr: Beta')));
      expect(r.selector, contains('pr: Alpha'));
      // …и возвращается тогглом registerDetourServers.
      r = await run(folder(
          policy: const DetourPolicy(
              overrideDetour: NodeLink(tag: 'Jump'), registerDetourServers: true)));
      expect(r.selector, contains('pr: Beta'));

      // 3. Папочный override в СВОЕГО члена: exempt-закрытие цели.
      //    override = пара на Alpha, A личный → B: exempt = {A, B} →
      //    A сохраняет личный, B direct; C → 'pr: Alpha'.
      r = await run(folder(policy: DetourPolicy(overrideDetour: intra('Alpha'))));
      expect(r.detours['pr: Gamma'], 'pr: Alpha');
      expect(r.detours['pr: Alpha'], 'pr: Beta'); // exempt: личный сохранён
      expect(r.detours['pr: Beta'], isNull); // exempt-хвост: direct

      // 4. Replace ON с интра-целью: все → цель, кроме exempt-цепочки цели.
      r = await run(folder(
          policy: DetourPolicy(
              overrideDetour: intra('Beta'), chainMode: DetourChainMode.replace)));
      expect(r.detours['pr: Alpha'], 'pr: Beta');
      expect(r.detours['pr: Gamma'], 'pr: Beta');
      expect(r.detours['pr: Beta'], isNull); // цель exempt — не сама в себя

      // 5. Кольцо из ручного бэкапа — fail-closed (NODE_LINK §5.1): оба
      //    участника выпадают с предупреждением, напрямую не уходят.
      r = await run(folder(aDetour: intra('Beta'), bDetour: intra('Alpha')));
      expect(r.detours.containsKey('pr: Alpha'), isFalse);
      expect(r.detours.containsKey('pr: Beta'), isFalse);
      expect(r.detours['pr: Gamma'], isNull);
      expect(r.warnings.where((w) => w.contains('loops back')), hasLength(2));
    });

    test('выключенная папка не эмитит ничего', () async {
      final folder = FolderServers(
        id: 'f-1',
        name: 'Proton',
        enabled: false,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        members: [FolderMember(raw: uriA)],
      );

      final result = await buildConfig(
        lists: [folder],
        template: template,
        settings: const BuildSettings(
          userVars: {'clash_api': '127.0.0.1:9090'},
          enabledGroups: {'vpn-1', kAutoOutboundTag},
        ),
      );

      final tags = outboundTags(result);
      expect(tags.where((t) => t.contains('Alpha')), isEmpty);
    });
  });
}
