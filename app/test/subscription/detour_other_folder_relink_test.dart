import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/codec/chain_record.dart';
import 'package:lxbox/models/codec/source_record.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/source_chain.dart';
import 'package:lxbox/services/settings_storage.dart';

import '../parser/engine_test_setup.dart';

/// Задача 239 (update 11.12.2026) — detour на члена другой папки идёт за
/// целью: перенос члена в третью папку переписывает пару, удаление члена
/// снимает detour с уведомлением. Прежний довод запрета «чужая папка
/// переименует/удалит — цепочка молча развалится» закрыт этим.
void main() {
  // §480 — разбор исполняет секции реестра; без них конвейера нет вовсе
  // (критерий 7 спеки 480).
  setUpAll(loadEngineSections);

  late Directory tmp;
  const channel = MethodChannel('plugins.flutter.io/path_provider');

  String mainPath() => '${tmp.path}/lxbox_settings.json';

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = await Directory.systemTemp.createTemp('lxbox_chain_heal_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'getApplicationDocumentsDirectory' ||
              call.method == 'getApplicationDocumentsPath') {
            return tmp.path;
          }
          return null;
        });
    SettingsStorage.resetCacheForTesting();
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    try {
      if (tmp.existsSync()) await tmp.delete(recursive: true);
    } catch (_) {}
  });

  String nodeRaw(String name) =>
      'vless://u-$name@h.com:443?type=ws&security=tls#$name';

  /// Пишем состояние прямо в файл: контроллер поднимается уже над ним, как в
  /// `detour_direction_resync_test`.
  Future<void> seed({
    required List<Map<String, dynamic>> lists,
    required List<SourceChain> chains,
    List<Direction> directions = const [Direction(tag: 'vpn-1', label: 'Main')],
  }) async {
    await File(mainPath()).writeAsString(
      jsonEncode({
        'storage_version': 1,
        'directions_migrated': true,
        'directions': [for (final d in directions) d.toJson()],
        'sources': [...lists, for (final c in chains) chainToRecord(c)],
      }),
    );
    SettingsStorage.resetCacheForTesting();
  }

  Future<SubscriptionController> boot() async {
    final ctrl = SubscriptionController();
    await ctrl.init();
    await ctrl.rehydrationDone;
    return ctrl;
  }

  FolderServers folder(String id, List<String> names) => FolderServers(
    id: id,
    name: 'Folder $id',
    enabled: true,
    tagPrefix: '',
    detourPolicy: const DetourPolicy(),
    members: [for (final n in names) FolderMember(raw: nodeRaw(n))],
  );

  UserServer soloVia(NodeLink detour) => UserServer(
    id: 's1',
    name: 'Solo',
    enabled: true,
    tagPrefix: '',
    detourPolicy: DetourPolicy(overrideDetour: detour),
    origin: UserSource.paste,
    rawBody: nodeRaw('solo'),
  );

  NodeLink soloDetour(SubscriptionController c) => c.entries
      .map((e) => e.list)
      .whereType<UserServer>()
      .single
      .detourPolicy
      .overrideDetour;

  test('член-цель удалён → detour одиночки снят, уведомление', () async {
    await seed(
      lists: [
        sourceToRecord(soloVia(const NodeLink(folderId: 'f2', tag: 'de'))),
        sourceToRecord(folder('f2', ['de', 'nl'])),
      ],
      chains: const [],
    );
    final ctrl = await boot();
    expect(soloDetour(ctrl), const NodeLink(folderId: 'f2', tag: 'de'));
    await ctrl.removeMemberAt(1, 0);
    expect(soloDetour(ctrl), NodeLink.none);
    expect(ctrl.takeLinkNotices(), isNotEmpty);
  });

  test('член-цель перенесён в другую папку → пара переписана', () async {
    await seed(
      lists: [
        sourceToRecord(soloVia(const NodeLink(folderId: 'f2', tag: 'de'))),
        sourceToRecord(folder('f2', ['de', 'nl'])),
        sourceToRecord(folder('f3', ['fr'])),
      ],
      chains: const [],
    );
    final ctrl = await boot();
    expect(await ctrl.moveMemberToFolder(1, 0, 2), isNull);
    expect(soloDetour(ctrl), const NodeLink(folderId: 'f3', tag: 'de'));
  });
  test('член-цель переименован → пара идёт за ним', () async {
    await seed(
      lists: [
        sourceToRecord(soloVia(const NodeLink(folderId: 'f2', tag: 'de'))),
        sourceToRecord(folder('f2', ['de', 'nl'])),
      ],
      chains: const [],
    );
    final ctrl = await boot();
    expect(await ctrl.updateMemberAt(1, 0, nodeRaw('de-new')), isNull);
    expect(soloDetour(ctrl), const NodeLink(folderId: 'f2', tag: 'de-new'));
  });

  test(
    'личный detour члена на члена другой папки: переименование и удаление',
    () async {
      final home = FolderServers(
        id: 'f1',
        name: 'Home',
        enabled: true,
        tagPrefix: '',
        detourPolicy: const DetourPolicy(),
        members: [
          FolderMember(
            raw: nodeRaw('a'),
            detour: const NodeLink(folderId: 'f2', tag: 'de'),
          ),
        ],
      );
      await seed(
        lists: [
          sourceToRecord(home),
          sourceToRecord(folder('f2', ['de', 'nl'])),
        ],
        chains: const [],
      );
      final ctrl = await boot();
      NodeLink memberDetour() =>
          (ctrl.entries[0].list as FolderServers).members.single.detour;
      expect(await ctrl.updateMemberAt(1, 0, nodeRaw('de-2')), isNull);
      expect(memberDetour(), const NodeLink(folderId: 'f2', tag: 'de-2'));
      await ctrl.removeMemberAt(1, 0);
      expect(memberDetour(), NodeLink.none);
    },
  );
}
