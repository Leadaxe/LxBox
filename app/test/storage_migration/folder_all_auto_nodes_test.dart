import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/dns_ref.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/screens/home/home_dialogs.dart'
    show takeFolderAutoNodesNotice;
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/storage_migration/folder_all_auto_nodes.dart';

// Задача 782 W3 — разовое удаление узлов автовыбора папок в режиме «все
// узлы» (решение владельца 01.12.2026). Rule с регуляркой, явный members[],
// подписки — не трогаются; повторный старт не мигрирует.

Map<String, dynamic> _auto(String tag, Map<String, dynamic> group) =>
    {'kind': 'auto', 'tag': tag, 'enabled': true, 'group': group};

Map<String, dynamic> _doc() => {
      'storage_version': 2,
      'sources': [
        {
          'kind': 'folder',
          'id': 'F1',
          'name': 'Work',
          'nodes': [
            {'kind': 'node', 'tag': 'de-1', 'outbound': {'type': 'direct'}},
            _auto('All', {
              'group_type': 'urltest',
              'members_rule': {'include': '', 'exclude': ''},
            }),
            _auto('Rule', {
              'group_type': 'urltest',
              'members_rule': {'include': '^DE', 'exclude': ''},
            }),
            _auto('Pick', {
              'group_type': 'urltest',
              'members': [
                {'type': 'node', 'folder_id': 'F1', 'tag': 'de-1'},
              ],
            }),
            // dev-форма до 1.0.1: правило на уровне узла.
            {
              'kind': 'auto',
              'tag': 'Legacy',
              'members_rule': {'include': '', 'exclude': ''},
              'group': {'group_type': 'urltest'},
            },
          ],
        },
        {
          'kind': 'subscription',
          'id': 'S1',
          'url': 'https://example.invalid/sub',
          'nodes': [
            _auto('ProviderAll', {
              'group_type': 'urltest',
              'members_rule': {'include': '', 'exclude': ''},
            }),
          ],
        },
      ],
    };

List<String> _tags(Map<String, dynamic> src) =>
    [for (final n in src['nodes'] as List) '${(n as Map)['tag']}'];

void main() {
  test('удаляются только «все узлы» папок', () {
    final doc = _doc();
    final removed = dropFolderAllNodesAutoNodes(doc);
    expect(removed.map((r) => r.tag), ['All', 'Legacy']);
    expect(removed.first.folder, 'Work');
    final sources = (doc['sources'] as List).cast<Map<String, dynamic>>();
    expect(_tags(sources[0]), ['de-1', 'Rule', 'Pick']);
    expect(_tags(sources[1]), ['ProviderAll']);
  });

  group('в хранении', () {
    late Directory tmp;
    const channel = MethodChannel('plugins.flutter.io/path_provider');

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      tmp = await Directory.systemTemp.createTemp('lxbox_782_mig_');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => tmp.path);
      SettingsStorage.resetCacheForTesting();
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      SettingsStorage.resetCacheForTesting();
      try {
        if (tmp.existsSync()) await tmp.delete(recursive: true);
      } on FileSystemException {
        /* ignore */
      }
    });

    File file() => File('${tmp.path}/lxbox_settings.json');

    List<String> folderTags() {
      final doc = jsonDecode(file().readAsStringSync()) as Map;
      return _tags(((doc['sources'] as List).first as Map).cast());
    }

    test('один раз: повторный старт узел «все узлы» не трогает', () async {
      file().writeAsStringSync(jsonEncode(_doc()));
      await SettingsStorage.migrateFolderAllAutoNodesIfNeeded();
      expect(folderTags(), ['de-1', 'Rule', 'Pick']);
      // Тот же процесс без сброса кэша: читатель записей узла уже не видит.
      final folder = (await SettingsStorage.getServerLists())
          .whereType<FolderServers>()
          .single;
      final tags = [for (final m in folder.members) m.node?.tag];
      expect(tags, containsAll(['Rule', 'Pick']));
      expect(tags, isNot(contains('All')));
      expect(tags, isNot(contains('Legacy')));

      // Узел «все узлы» вернулся (например, восстановлен из бэкапа) —
      // маркер стоит, второй старт его не удаляет.
      final doc = jsonDecode(file().readAsStringSync()) as Map<String, dynamic>;
      ((doc['sources'] as List).first['nodes'] as List).add(_auto('All', {
        'group_type': 'urltest',
        'members_rule': {'include': '', 'exclude': ''},
      }));
      file().writeAsStringSync(jsonEncode(doc));
      SettingsStorage.resetCacheForTesting();
      await SettingsStorage.migrateFolderAllAutoNodesIfNeeded();
      expect(folderTags(), ['de-1', 'Rule', 'Pick', 'All']);
    });

    // Правило, route_final и DNS с целью на удалённый узел роняли сборку
    // (DanglingOutboundRef) — миграция переводит их на vpn-1, по сырому тегу
    // и по финальной форме с префиксом папки. Правило на Rule не трогается.
    test('цели на удалённый узел → vpn-1, уведомление один раз', () async {
      final doc = _doc();
      ((doc['sources'] as List).first as Map)['tag_policy'] = {'prefix': 'W '};
      file().writeAsStringSync(jsonEncode(doc));
      await SettingsStorage.saveCustomRules([
        CustomRuleTree.flat(name: 'to-all', domains: const ['a.com'], outbound: 'All'),
        CustomRuleTree.flat(
            name: 'to-all-final', domains: const ['b.com'], outbound: 'W All'),
        CustomRuleTree.flat(
            name: 'to-rule', domains: const ['c.com'], outbound: 'W Rule'),
      ]);
      await SettingsStorage.saveRouteFinal('All');
      await SettingsStorage.saveDnsServers([
        DnsServerInline(enabled: true, tag: 'doh', body: const {
          'type': 'https',
          'server': '1.1.1.1',
          'detour': 'W All',
        }),
      ]);
      SettingsStorage.resetCacheForTesting();

      await SettingsStorage.migrateFolderAllAutoNodesIfNeeded();
      SettingsStorage.resetCacheForTesting(); // всё — с диска, одной записью

      expect(folderTags(), ['de-1', 'Rule', 'Pick']);
      expect([for (final r in await SettingsStorage.getCustomRules()) r.outbound],
          ['vpn-1', 'vpn-1', 'W Rule']);
      expect(await SettingsStorage.getRouteFinal(), 'vpn-1');
      final dns = (await SettingsStorage.getDnsServers()).single;
      expect((dns as DnsServerInline).body['detour'], 'vpn-1');

      final notice = await takeFolderAutoNodesNotice();
      expect(notice, isNotNull);
      expect(notice!.nodes, [
        (tag: 'All', folder: 'Work'),
        (tag: 'Legacy', folder: 'Work'),
      ]);
      expect(notice.rules, 3); // два правила + route_final
      expect(notice.dnsServers, 1);
      expect(await takeFolderAutoNodesNotice(), isNull,
          reason: 'уведомление показывается один раз');

      SettingsStorage.resetCacheForTesting();
      await SettingsStorage.migrateFolderAllAutoNodesIfNeeded();
      expect(await takeFolderAutoNodesNotice(), isNull,
          reason: 'повторный старт уведомления не ставит');
    });

    test('удалять нечего — уведомления нет', () async {
      final doc = _doc();
      final nodes = ((doc['sources'] as List).first as Map)['nodes'] as List;
      nodes.removeWhere((n) => isFolderAllNodesAutoRecord(n));
      file().writeAsStringSync(jsonEncode(doc));
      await SettingsStorage.migrateFolderAllAutoNodesIfNeeded();
      expect(await takeFolderAutoNodesNotice(), isNull);
    });

    test('маркер после восстановления: старт узел не удаляет', () async {
      file().writeAsStringSync(jsonEncode(_doc()));
      await SettingsStorage.markFolderAllAutoNodesMigrated();
      SettingsStorage.resetCacheForTesting();
      await SettingsStorage.migrateFolderAllAutoNodesIfNeeded();
      expect(folderTags(), ['de-1', 'All', 'Rule', 'Pick', 'Legacy']);
      expect(await takeFolderAutoNodesNotice(), isNull);
    });
  });
}
