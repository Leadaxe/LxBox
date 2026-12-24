import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/codec/source_record.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/source_chain.dart';
import 'package:lxbox/models/ui_msg.dart';
import 'package:lxbox/services/lx_backup.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/settings_storage/node_link_registry.dart';
import 'package:lxbox/services/subscription/node_budget.dart';

import '../parser/engine_test_setup.dart';

// Помощник WARP (`handshake_detour`) в хранении: поле записи сервера и члена
// папки идёт за узлом через перенос, копию и бэкап, ссылка — за помощником
// через переименование; удаление помощника её НЕ снимает.

String _warp(String tag) =>
    'masque://${base64Encode(utf8.encode('key-$tag'))}@162.159.198.2:443'
    '?publickey=cHVibGljLWtleQ%3D%3D&address=172.16.0.2%2F32'
    '&profile=cloudflare&vhttp=h3&mtu=1280#$tag';

String _vless(String tag) =>
    'vless://11111111-1111-1111-1111-111111111111@$tag.example:443'
    '?type=ws&security=tls#$tag';

const _de = NodeLink(tag: 'de');
const _pair = NodeLink(folderId: 'f1', tag: 'de');

UserServer _server(String id, String raw, {NodeLink helper = NodeLink.none}) =>
    sourceFromRecord({
      'kind': 'server',
      'id': id,
      'enabled': true,
      'origin': {'kind': 'uri', 'raw': raw},
      if (helper.isNotEmpty)
        'handshake_detour': {
          if (!helper.isRoot) 'folder_id': helper.folderId,
          'tag': helper.tag,
        },
    }).value! as UserServer;

FolderServers _folder(String id, List<FolderMember> members) => FolderServers(
      id: id,
      name: id.toUpperCase(),
      enabled: true,
      tagPrefix: '',
      detourPolicy: DetourPolicy.defaults,
      members: members,
    );

void main() {
  late Directory tmp;
  const channel = MethodChannel('plugins.flutter.io/path_provider');

  setUpAll(loadEngineSections);

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = await Directory.systemTemp.createTemp('lxbox_handshake_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => tmp.path);
    SettingsStorage.resetCacheForTesting();
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    try {
      if (tmp.existsSync()) await tmp.delete(recursive: true);
    } catch (_) {}
  });

  Future<SubscriptionController> boot(List<ServerList> lists) async {
    await File('${tmp.path}/lxbox_settings.json').writeAsString(jsonEncode({
      'storage_version': 1,
      'directions_migrated': true,
      'directions': [const Direction(tag: 'vpn-1', label: 'Main').toJson()],
      'sources': [for (final l in lists) sourceToRecord(l)],
    }));
    SettingsStorage.resetCacheForTesting();
    final ctrl = SubscriptionController();
    await ctrl.init();
    await ctrl.rehydrationDone;
    return ctrl;
  }

  UserServer server(SubscriptionController c, String tag) => c.entries
      .map((e) => e.list)
      .whereType<UserServer>()
      .firstWhere((u) => u.nodes.first.tag == tag);

  FolderMember member(SubscriptionController c, String folder, String tag) =>
      c.entries
          .map((e) => e.list)
          .whereType<FolderServers>()
          .firstWhere((f) => f.id == folder)
          .members
          .firstWhere((m) => m.node?.tag == tag);

  test('запись: поле рядом с detour, туда и обратно, пустого поля нет', () {
    final u = _server('u1', _warp('warp'), helper: _de);
    final rec = sourceToRecord(u);
    expect(rec['handshake_detour'], {'tag': 'de'});
    final back = sourceFromRecord(rec);
    expect(back.unknownKeys, isEmpty);
    expect(back.value, u);
    expect((back.value! as UserServer).handshakeDetour, _de);
    expect(u.copyWith(handshakeDetour: NodeLink.none), isNot(u));
    expect(
        sourceToRecord(u.copyWith(handshakeDetour: NodeLink.none))
            .containsKey('handshake_detour'),
        isFalse);

    final f = _folder(
        'f1', [FolderMember(raw: _warp('warp'), handshakeDetour: _pair)]);
    final fr = sourceToRecord(f);
    expect((fr['nodes'] as List).single['handshake_detour'],
        {'folder_id': 'f1', 'tag': 'de'});
    final fb = sourceFromRecord(fr);
    expect(fb.unknownKeys, isEmpty);
    expect((fb.value! as FolderServers).members.single.handshakeDetour, _pair);
  });

  test('переименование помощника переписывает ссылку, и на диске', () async {
    final c = await boot([
      _server('u1', _warp('warp'), helper: _de),
      _server('u2', _vless('de')),
      _folder('f1', [
        FolderMember(raw: _warp('fw'), handshakeDetour: _pair),
        FolderMember(raw: _vless('de')),
      ]),
    ]);
    final at = c.entries.indexWhere((e) => e.list.id == 'f1');
    await c.updateMemberAt(at, 1, _vless('nl'));
    expect(member(c, 'f1', 'fw').handshakeDetour,
        const NodeLink(folderId: 'f1', tag: 'nl'));
    expect(server(c, 'warp').handshakeDetour, _de);

    final lists = await SettingsStorage.getServerLists();
    expect(
        lists.whereType<FolderServers>().single.members.first.handshakeDetour,
        const NodeLink(folderId: 'f1', tag: 'nl'));

    // Корневая ссылка — тем же реестром.
    final r = rewriteNodeLinks(
        [server(c, 'warp')], const <SourceChain>[], {_de: const NodeLink(tag: 'fr')});
    expect((r.lists.single as UserServer).handshakeDetour,
        const NodeLink(tag: 'fr'));
  });

  test('перенос помощника и самого WARP в папку и обратно', () async {
    final c = await boot([
      _server('u1', _warp('warp'), helper: _de),
      _server('u2', _vless('de')),
      _folder('f1', const []),
    ]);
    int at(String id) => c.entries.indexWhere((e) => e.list.id == id);
    await c.moveServerToFolder(at('u2'), at('f1'));
    expect(server(c, 'warp').handshakeDetour, _pair);
    await c.moveServerToFolder(at('u1'), at('f1'));
    expect(member(c, 'f1', 'warp').handshakeDetour, _pair);

    final folder = c.entries[at('f1')].list as FolderServers;
    await c.ungroupMemberAt(at('f1'),
        folder.members.indexWhere((m) => m.node?.tag == 'warp'));
    expect(server(c, 'warp').handshakeDetour, _pair);
    await c.ungroupMemberAt(at('f1'), 0);
    expect(server(c, 'warp').handshakeDetour, _de);
  });

  test('копия сервера и члена несёт ссылку, копия папки — свою', () async {
    final c = await boot([
      _server('u1', _warp('warp'), helper: _pair),
      _folder('f1', [
        FolderMember(raw: _warp('fw'), handshakeDetour: _pair),
        FolderMember(raw: _vless('de')),
      ]),
    ]);
    final name = await c.duplicateServerAt(0);
    expect(server(c, name!).handshakeDetour, _pair);
    final at = c.entries.indexWhere((e) => e.list.id == 'f1');
    final copy = await c.duplicateMemberAt(at, 0);
    expect(member(c, 'f1', copy!).handshakeDetour, _pair);

    final dup = await c.duplicateFolderAt(at, 'Copy');
    final f = c.entries[dup!].list as FolderServers;
    final helper = f.members.last.node!.tag;
    expect(f.members.first.handshakeDetour,
        NodeLink(folderId: f.id, tag: helper));
  });

  test('удаление помощника: ссылка висит, detour рядом — снят', () async {
    final c = await boot([
      _server('u1', _warp('warp'), helper: _pair),
      sourceFromRecord({
        ...sourceToRecord(_server('u3', _vless('us'))),
        'detour': {'folder_id': 'f1', 'tag': 'de'},
      }).value!,
      _folder('f1', [
        FolderMember(raw: _vless('de')),
        FolderMember(raw: _warp('fw'), handshakeDetour: _pair),
      ]),
    ]);
    final at = c.entries.indexWhere((e) => e.list.id == 'f1');
    await c.removeMemberAt(at, 0);
    expect(server(c, 'warp').handshakeDetour, _pair);
    expect(member(c, 'f1', 'fw').handshakeDetour, _pair);
    expect(server(c, 'us').detourPolicy.overrideDetour, NodeLink.none);

    // Кого назвать в уведомлении.
    final change = clearNodeLinks(
        [server(c, 'warp'), server(c, 'us')], const [], (l) => l == _pair);
    expect(change.handshakeCarriers, ['warp']);
    expect(change.isEmpty, isTrue);

    // Папка целиком.
    await c.removeAt(at);
    expect(server(c, 'warp').handshakeDetour, _pair);
  });

  test('Направление удалено или выключено: ссылка остаётся', () {
    const link = NodeLink(tag: 'vpn-2');
    final lists = [
      _server('u1', _warp('warp'), helper: link),
      _folder('f1', [
        FolderMember(raw: _warp('fw'), handshakeDetour: link, detour: link),
      ]),
    ];
    expect(clearDetourDirectionRefs(lists[0], 'vpn-2').healed, isNull);
    final f = clearDetourDirectionRefs(lists[1], 'vpn-2').healed!
        as FolderServers;
    expect(f.members.single.handshakeDetour, link);
    expect(f.members.single.detour, NodeLink.none);
  });

  test('переименование цепочки: ссылка идёт за ней', () {
    const link = NodeLink(tag: 'old');
    const now = NodeLink(tag: 'new');
    final u = retargetDetourRefs(
        _server('u1', _warp('warp'), helper: link), {'old': 'new'});
    expect((u.healed! as UserServer).handshakeDetour, now);
    expect(u.count, 1);
    final f = retargetDetourRefs(
        _folder('f1', [
          FolderMember(raw: _warp('fw'), handshakeDetour: link),
        ]),
        {'old': 'new'});
    expect((f.healed! as FolderServers).members.single.handshakeDetour, now);
  });

  test('петля в папке: detour на WARP, чей помощник — сам узел', () async {
    final c = await boot([
      _folder('f1', [
        FolderMember(raw: _warp('fw'), handshakeDetour: _pair),
        FolderMember(raw: _vless('de')),
      ]),
    ]);
    final refusal = await c.memberDetourRefusal(
        c.entries.single.list as FolderServers,
        1,
        const NodeLink(folderId: 'f1', tag: 'fw'));
    expect(refusal, const ErrMsg(ErrKey.detourLoopInFolder));
  });

  test('лимит узлов подписки: помощник защищён', () {
    final p = collectProtectedNodeTags(
      directions: const [],
      chains: const [],
      rules: const [],
      sources: [
        _server('u1', _warp('warp'),
            helper: const NodeLink(folderId: 's1', tag: 'de')),
        _folder('f1', [
          FolderMember(
              raw: _warp('fw'),
              handshakeDetour: const NodeLink(folderId: 's1', tag: 'nl')),
        ]),
      ],
    );
    expect(p.rawBySource['s1'], {'de', 'nl'});
  });

  group('резервная копия', () {
    Future<LxBackupFile> trip(List<ServerList> lists) async {
      final out =
          await buildLxBackup(lists: lists, rules: const [], vars: const {});
      return parseLxBackup(out.json);
    }

    test('туда и обратно: сервер и член папки', () async {
      final file = await trip([
        _server('u1', _warp('warp'), helper: _pair),
        _folder('f1', [
          FolderMember(raw: _vless('de')),
          FolderMember(raw: _warp('fw'), handshakeDetour: _pair),
        ]),
        _server('u2', _warp('warp2'), helper: _de),
        _server('u3', _vless('de')),
      ]);
      expect(file.warnings.where((w) => w.detail.contains('handshake')), isEmpty);
      final lists =
          mergeBackupServers(const [], file.servers, folders: file.folders)
              .lists;
      final folder = lists.whereType<FolderServers>().single;
      final helper = NodeLink(
          folderId: folder.id, tag: folder.members.first.node!.tag);
      UserServer root(String tag) => lists
          .whereType<UserServer>()
          .firstWhere((u) => u.nodes.first.tag == tag);
      expect(root('warp').handshakeDetour, helper);
      expect(folder.members.last.handshakeDetour, helper);
      expect(root('warp2').handshakeDetour, _de);
    });

    test('папка узнана по имени: ссылка — по карте id', () async {
      final file = await trip([
        _server('u1', _warp('warp'), helper: _pair),
        _folder('f1', [FolderMember(raw: _vless('de'))]),
      ]);
      final own = FolderServers(
        id: 'x9',
        name: 'F1',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
      );
      final lists =
          mergeBackupServers([own], file.servers, folders: file.folders).lists;
      expect(lists.whereType<UserServer>().single.handshakeDetour,
          const NodeLink(folderId: 'x9', tag: 'de'));
    });
  });
}
