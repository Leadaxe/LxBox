import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/auto_select.dart';
import 'package:lxbox/models/codec/source_record.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/source_replace.dart';
import 'package:lxbox/services/settings_storage.dart';

import '../parser/engine_test_setup.dart';

/// Задача 806 — копия папки с серверами: сразу под оригиналом, выключена,
/// ссылки внутри папки ведут в копию, внешние — как были; у серверов копии
/// свои имена (NODE_LINK §3); свёртка и
/// `state_dir_id` не копируются; оригинал не меняется.
void main() {
  setUpAll(loadEngineSections);

  late Directory tmp;
  const channel = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = await Directory.systemTemp.createTemp('lxbox_folder_dup_');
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

  final source = FolderServers(
    id: 'f1',
    name: 'Wi-Fi',
    enabled: true,
    tagPrefix: 'w-',
    detourPolicy: const DetourPolicy(
        overrideDetour: NodeLink(folderId: 'f1', tag: 'de')),
    pingUrl: 'http://1.1.1.1',
    replace: const SourceReplace(mode: ReplaceMode.manual, tag: 'Wi-Fi pick'),
    members: [
      FolderMember(raw: nodeRaw('de'), stateDirId: 'ts-de'),
      FolderMember(
          raw: nodeRaw('nl'),
          enabled: false,
          detour: const NodeLink(folderId: 'f1', tag: 'de')),
      FolderMember(
          raw: nodeRaw('fr'), detour: const NodeLink(folderId: 'f9', tag: 'x')),
      FolderMember.auto(AutoSelectSpec(
        id: 'g',
        tag: 'Best',
        label: 'Best',
        membership: ExplicitMembers(const [
          NodeLink(folderId: 'f1', tag: 'de'),
          NodeLink(folderId: 'f1', tag: 'fr'),
        ]),
        params: const AutoSelectParams(),
      )),
    ],
  );
  final other = FolderServers(
    id: 'f9',
    name: 'Other',
    enabled: true,
    tagPrefix: '',
    detourPolicy: const DetourPolicy(),
    members: [FolderMember(raw: nodeRaw('x'))],
  );

  test('копия под оригиналом, выключена, ссылки внутри папки — в копию',
      () async {
    final ctrl = await boot([source, other]);
    final before = ctrl.entries[0].list as FolderServers;

    final at = await ctrl.duplicateFolderAt(0, 'Mobile');
    expect(at, 1);
    expect(ctrl.entries.length, 3);
    expect((ctrl.entries[2].list as FolderServers).id, 'f9');

    final copy = ctrl.entries[1].list as FolderServers;
    expect(copy.id, isNot('f1'));
    expect(copy.name, 'Mobile');
    expect(copy.enabled, isFalse);
    expect(copy.tagPrefix, 'w-');
    expect(copy.pingUrl, 'http://1.1.1.1');
    expect(copy.replace, isNull);
    expect(copy.detourPolicy.overrideDetour,
        NodeLink(folderId: copy.id, tag: 'de #2'));

    final m = copy.members;
    expect(m.length, 4);
    expect([for (final x in m.take(3)) x.node!.tag], ['de #2', 'nl #2', 'fr #2']);
    expect([for (final x in m) x.enabled], [true, false, true, true]);
    expect(m[0].stateDirId, '');
    expect(m[1].detour, NodeLink(folderId: copy.id, tag: 'de #2'));
    expect(m[2].detour, const NodeLink(folderId: 'f9', tag: 'x'));
    final g = m[3].node as AutoSelectSpec;
    expect((g.membership as ExplicitMembers).members, [
      NodeLink(folderId: copy.id, tag: 'de #2'),
      NodeLink(folderId: copy.id, tag: 'fr #2'),
    ]);

    // На диске копия тоже сразу за оригиналом: новая запись иначе уходит в
    // конец общего списка, и после перезапуска копия оказывалась внизу.
    expect(await SettingsStorage.getSourceKeys(), [
      SettingsStorage.sourceKeyForId('f1'),
      SettingsStorage.sourceKeyForId(copy.id),
      SettingsStorage.sourceKeyForId('f9'),
    ]);

    // Оригинал не тронут.
    expect(ctrl.entries[0].list, before);
    expect((ctrl.entries[0].list as FolderServers).members[0].stateDirId,
        'ts-de');
  });

  test('копия переживает перезапуск', () async {
    final ctrl = await boot([source]);
    await ctrl.duplicateFolderAt(0, 'Mobile');
    final copyId = (ctrl.entries[1].list as FolderServers).id;

    SettingsStorage.resetCacheForTesting();
    final again = SubscriptionController();
    await again.init();
    await again.rehydrationDone;
    final copy = again.entries[1].list as FolderServers;
    expect(copy.id, copyId);
    expect(copy.name, 'Mobile');
    expect(copy.enabled, isFalse);
    expect(copy.members.length, 4);
    expect(copy.members[1].detour, NodeLink(folderId: copyId, tag: 'de #2'));
  });

  // Тот же сдвиг был у вынесенных из папки серверов: на экране рядом с
  // папкой, на диске — в конце списка, после перезапуска — внизу.
  test('Move out of folder: сервер на диске сразу за папкой', () async {
    final ctrl = await boot([source, other]);
    await ctrl.ungroupMemberAt(0, 0);
    final outId = ctrl.entries[1].list.id;
    expect(ctrl.entries[1].list, isA<UserServer>());
    expect(await SettingsStorage.getSourceKeys(), [
      SettingsStorage.sourceKeyForId('f1'),
      SettingsStorage.sourceKeyForId(outId),
      SettingsStorage.sourceKeyForId('f9'),
    ]);
  });

  test('удаление папки с Keep servers: серверы на диске на месте папки',
      () async {
    final ctrl = await boot([
      source,
      other,
      FolderServers(
        id: 'f8',
        name: 'Last',
        enabled: true,
        tagPrefix: '',
        detourPolicy: const DetourPolicy(),
      ),
    ]);
    // Порядок: f1 (source), f9, f8. Удаляем f9 с серверами.
    await ctrl.deleteFolderAt(1, keepServers: true);
    final keptId = ctrl.entries[1].list.id;
    expect(await SettingsStorage.getSourceKeys(), [
      SettingsStorage.sourceKeyForId('f1'),
      SettingsStorage.sourceKeyForId(keptId),
      SettingsStorage.sourceKeyForId('f8'),
    ]);
  });

  test('не папка → null, ничего не меняется', () async {
    final ctrl = await boot([source]);
    expect(await ctrl.duplicateFolderAt(5, 'X'), isNull);
    expect(ctrl.entries.length, 1);
  });
}
