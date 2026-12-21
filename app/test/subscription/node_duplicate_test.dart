import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/codec/source_record.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/copy_names.dart';
import 'package:lxbox/services/parser/body_decoder.dart';
import 'package:lxbox/services/parser/parse_all.dart';
import 'package:lxbox/services/builder/node_link_pool.dart'
    show subscriptionFinalTags;
import 'package:lxbox/services/server_names.dart';
import 'package:lxbox/services/settings_storage.dart';

import '../parser/engine_test_setup.dart';

/// «Duplicate» у сервера и префикс копии папки (решение владельца
/// 21.12.2026): копия под оригиналом, выключена, «X #2»; копия папки с
/// префиксом «X #2» сохраняет имена серверов.
void main() {
  setUpAll(loadEngineSections);

  late Directory tmp;
  const channel = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = await Directory.systemTemp.createTemp('lxbox_node_dup_');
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

  UserServer server(String name) => UserServer(
      id: 'u-$name',
      name: '',
      enabled: true,
      tagPrefix: '',
      detourPolicy: DetourPolicy.defaults,
      rawBody: nodeRaw(name));

  test('copy names', () {
    final taken = {'de #2'};
    expect(copyNodeName('de', taken.contains), 'de #3');
    expect(copyNodeName('de #4', taken.contains), 'de #5');
    expect(copyNodeName('nl', taken.contains), 'nl #2');
    expect(nextFolderCopyPrefix('', const []), '#2');
    expect(nextFolderCopyPrefix('🇩🇪', const []), '🇩🇪 #2');
    expect(nextFolderCopyPrefix('w #4', const []), 'w #5');
    expect(nextFolderCopyPrefix('w#4', const []), 'w #5');
    expect(nextFolderCopyPrefix('w', const ['w #2', 'x']), 'w #3');
  });

  test('server: copy below, off, X #2, persisted', () async {
    final ctrl = await boot([server('de'), server('nl')]);
    expect(await ctrl.duplicateServerAt(0), 'de #2');
    expect(await ctrl.duplicateServerAt(0), 'de #3');
    List<String> tags(SubscriptionController c) =>
        [for (final e in c.entries) e.list.nodes.first.tag];
    expect(tags(ctrl), ['de', 'de #3', 'de #2', 'nl']);
    expect(ctrl.entries[1].list.enabled, isFalse);
    expect(ctrl.entries[0].list.enabled, isTrue);
    SettingsStorage.resetCacheForTesting();
    final again = SubscriptionController();
    await again.init();
    await again.rehydrationDone;
    expect(tags(again), ['de', 'de #3', 'de #2', 'nl']);
  });

  test('folder member: copy next row, off', () async {
    final ctrl = await boot([
      FolderServers(
          id: 'f1',
          name: 'Wi-Fi',
          enabled: true,
          tagPrefix: 'w',
          detourPolicy: DetourPolicy.defaults,
          members: [
            FolderMember(raw: nodeRaw('de'), stateDirId: 'ts-de'),
            FolderMember(raw: nodeRaw('nl')),
          ]),
    ]);
    expect(await ctrl.duplicateMemberAt(0, 0), 'de #2');
    final f = ctrl.entries[0].list as FolderServers;
    expect([for (final m in f.members) m.node!.tag], ['de', 'de #2', 'nl']);
    expect(f.members[1].enabled, isFalse);
    expect(f.members[1].stateDirId, '');
  });

  test('folder copy with #N prefix keeps server names', () async {
    final ctrl = await boot([
      FolderServers(
          id: 'f1',
          name: 'Wi-Fi',
          enabled: true,
          tagPrefix: 'w',
          detourPolicy: DetourPolicy.defaults,
          members: [FolderMember(raw: nodeRaw('de'))]),
    ]);
    final at = await ctrl.duplicateFolderAt(0, 'Wi-Fi copy', tagPrefix: 'w #2');
    final cp = ctrl.entries[at!].list as FolderServers;
    expect(cp.tagPrefix, 'w #2');
    expect(cp.members.single.node!.tag, 'de');
    expect((ctrl.entries[0].list as FolderServers).tagPrefix, 'w');
  });

  test('subscription node: root server below the subscription, off', () async {
    final ctrl = await boot([
      SubscriptionServers(
          id: 's1',
          name: 'Sub',
          enabled: true,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
          url: 'https://example.com/sub'),
      server('fr'),
    ]);
    final node = parseAll(decode(nodeRaw('nl')), own: true).first;
    expect(await ctrl.duplicateSubscriptionNode(0, node), 'nl #2');
    final cp = ctrl.entries[1].list;
    expect(cp, isA<UserServer>());
    expect(cp.enabled, isFalse);
    expect(cp.nodes.first.tag, 'nl #2');
    expect(ctrl.entries[2].list.nodes.first.tag, 'fr');
  });

  // Контракт 1.1.246 (решение владельца 21.12.2026): автоматический выбор
  // имени считает занятыми итоговые теги узлов подписок. Второй «QX» подписки
  // в конфиге — «QX #2», поэтому его копия — «QX #3», одно имя в списке и в
  // конфиге. Окно «Имя уже занято» узлы подписок по-прежнему не считает.
  test(
    'subscription node: copy skips the config tags of subscription nodes',
    () async {
      final ctrl = await boot([server('fr')]);
      String raw(int i) =>
          'vless://11111111-1111-1111-1111-11111111111$i@h$i.com:443'
          '?type=ws&security=tls#QX';
      final nodes = [
        for (final i in [1, 2]) parseAll(decode(raw(i)), own: true).first,
      ];
      final sub = SubscriptionServers(
        id: 's1',
        name: 'Sub',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        url: 'https://example.com/sub',
        nodes: nodes,
      );
      final lists = <ServerList>[sub, ctrl.entries.first.list];
      expect(subscriptionFinalTags(lists), {'QX', 'QX #2'});
      expect(ServerNames.of(lists).holder(sub, 'QX #2'), isNull);
      ctrl.debugSetEntries([
        SubscriptionEntry(list: sub, nodeCount: nodes.length),
        ...ctrl.entries,
      ]);
      expect(await ctrl.duplicateSubscriptionNode(0, nodes[1]), 'QX #3');
      expect(ctrl.entries[1].list.nodes.first.tag, 'QX #3');
    },
  );
}
