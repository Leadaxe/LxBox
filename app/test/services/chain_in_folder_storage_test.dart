import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/source_chain.dart';
import 'package:lxbox/models/source_entry.dart';
import 'package:lxbox/services/dns/dns_backup.dart';
import 'package:lxbox/services/lx_backup.dart';
import 'package:lxbox/services/lx_backup_import.dart';
import 'package:lxbox/services/settings_storage.dart';

import '../parser/engine_test_setup.dart';

// Цепочка в папке: в файле — узел `nodes[]` папки (форма лаунчера), в памяти
// — общий список цепочек с отметкой папки. Перенос туда и обратно, порядок
// цепочек, удаление папки, перенос между устройствами.

const _uri = 'vless://u@h.example:443?type=ws&security=tls#DE';

void main() {
  late Directory tmp;
  const channel = MethodChannel('plugins.flutter.io/path_provider');

  setUpAll(loadEngineSections);

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = await Directory.systemTemp.createTemp('lxbox_chain_folder_');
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
    } on FileSystemException {
      /* ignore */
    }
  });

  File file() => File('${tmp.path}/lxbox_settings.json');
  List<Map<String, dynamic>> sources() =>
      ((jsonDecode(file().readAsStringSync()) as Map)['sources'] as List)
          .cast<Map<String, dynamic>>();

  FolderServers folder({String id = 'F1', String name = 'Work'}) =>
      FolderServers(
        id: id,
        name: name,
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        members: [FolderMember(raw: _uri)],
      );

  Future<void> seed() async {
    await SettingsStorage.saveServerLists([folder()]);
    await SettingsStorage.addChain(tag: 'a');
    await SettingsStorage.updateChain(const SourceChain(
        tag: 'a', hops: [NodeLink(tag: 'direct-out'), NodeLink(tag: 'x')]));
  }

  test('перенос в папку: в файле цепочка — узел папки, в корне её нет',
      () async {
    await seed();
    final r = await SettingsStorage.moveChainToFolder('a', 'F1');
    expect(r.isMoved, isTrue);

    final recs = sources();
    expect(recs.map((s) => s['kind']), ['folder']);
    final nodes = (recs.single['nodes'] as List).cast<Map>();
    expect(nodes.map((n) => n['kind']), ['server', 'chain']);
    expect(nodes.last['tag'], 'a');

    // Чтение с диска заново: цепочка с отметкой папки, член папки — один.
    SettingsStorage.resetCacheForTesting();
    final chains = await SettingsStorage.getChains();
    expect(chains.single.folderId, 'F1');
    expect(chains.single.hops.length, 2);
    final lists = await SettingsStorage.getServerLists();
    expect((lists.single as FolderServers).members.length, 1);
  });

  test('правка цепочки без отметки папки папку не меняет', () async {
    await seed();
    await SettingsStorage.moveChainToFolder('a', 'F1');
    // Редактор собирает цепочку заново и о папке не знает.
    await SettingsStorage.updateChain(const SourceChain(
        tag: 'a',
        enabled: false,
        hops: [NodeLink(tag: 'direct-out'), NodeLink(tag: 'y')]));
    final c = (await SettingsStorage.getChains()).single;
    expect(c.folderId, 'F1');
    expect(c.enabled, isFalse);
    final renamed = await SettingsStorage.renameChain(
        'a', c.copyWith(tag: 'b', folderId: ''));
    expect(renamed.folderId, 'F1');
  });

  test('обратно в корень: корневая запись сразу за папкой', () async {
    await seed();
    await SettingsStorage.moveChainToFolder('a', 'F1');
    final r = await SettingsStorage.moveChainToFolder('a', '');
    expect(r.isMoved, isTrue);
    final recs = sources();
    expect(recs.map((s) => s['kind']), ['folder', 'chain']);
    expect((recs.first['nodes'] as List).length, 1);
    expect((await SettingsStorage.getChains()).single.inFolder, isFalse);
  });

  test('перенос, ломающий порядок цепочек, не выполняется', () async {
    // [a (корень), F2 (папка), b → начинается с a]: перенос b в папку F0,
    // стоящую выше a, поставил бы b выше a.
    await SettingsStorage.saveServerLists([folder(id: 'F0', name: 'Top')]);
    await SettingsStorage.addChain(tag: 'a');
    await SettingsStorage.updateChain(const SourceChain(
        tag: 'a', hops: [NodeLink(tag: 'direct-out'), NodeLink(tag: 'x')]));
    await SettingsStorage.addChain(tag: 'b');
    await SettingsStorage.updateChain(const SourceChain(
        tag: 'b', hops: [NodeLink(tag: 'a'), NodeLink(tag: 'x')]));
    final before = file().readAsStringSync();

    final r = await SettingsStorage.moveChainToFolder('b', 'F0');
    expect(r.isBlocked, isTrue);
    expect(r.violation, (chain: 'b', hop: 'a'));
    expect(file().readAsStringSync(), before);
  });

  test('папка удалена — её цепочка остаётся, в корне', () async {
    await seed();
    await SettingsStorage.moveChainToFolder('a', 'F1');
    await SettingsStorage.saveServerLists(const []);
    expect(sources().map((s) => s['kind']), ['chain']);
    SettingsStorage.resetCacheForTesting();
    final chains = await SettingsStorage.getChains();
    expect(chains.single.tag, 'a');
    expect(chains.single.inFolder, isFalse);
  });

  test('файл лаунчера: цепочка в папке читается, порядок — место папки',
      () async {
    file().writeAsStringSync(jsonEncode({
      'sources': [
        {
          'kind': 'folder',
          'id': 'F1',
          'name': 'Work',
          'enabled': true,
          'nodes': [
            {
              'kind': 'chain',
              'tag': 'in-folder',
              'enabled': true,
              'body': {'type': 'chain'},
              'hops': [
                {'tag': 'direct-out'},
                {'folder_id': 'F1', 'tag': 'DE'},
              ],
            },
            {
              'kind': 'server',
              'tag': 'DE',
              'enabled': true,
              'origin': {'kind': 'uri', 'raw': _uri},
            },
          ],
        },
        {
          'kind': 'chain',
          'tag': 'root',
          'enabled': true,
          'body': {'type': 'chain'},
          'hops': [
            {'tag': 'in-folder'},
            {'tag': 'direct-out'},
          ],
        },
      ],
    }));
    SettingsStorage.resetCacheForTesting();
    final entries = await SettingsStorage.getSourceEntries();
    expect(entries.map((e) => e.sourceKey), [
      SettingsStorage.sourceKeyForId('F1'),
      SettingsStorage.sourceKeyForChain('in-folder'),
      SettingsStorage.sourceKeyForChain('root'),
    ]);
    final chains = [
      for (final e in entries)
        if (e is ChainEntry) e.chain,
    ];
    expect(chains.first.folderId, 'F1');
    expect(chainOrderViolation(chains), isNull);
    final f = (entries.first as ContainerEntry).list as FolderServers;
    expect(f.members.length, 1);
  });

  group('перенос между устройствами', () {
    test('экспорт кладёт цепочку в папку, импорт возвращает её в папку',
        () async {
      final out = await buildLxBackup(
        lists: [folder()],
        rules: const [],
        vars: const {},
        chains: const [
          SourceChain(
              tag: 'a',
              folderId: 'F1',
              hops: [NodeLink(tag: 'direct-out'), NodeLink(tag: 'x')]),
        ],
        dns: dnsToBackup(
          servers: const [],
          rules: const [],
          strategy: '',
          dnsFinal: '',
          warnings: const [],
        ),
      );
      final recs = ((jsonDecode(out.json) as Map)['sources'] as List)
          .cast<Map<String, dynamic>>();
      expect(recs.map((s) => s['kind']), ['folder']);
      expect(
          (recs.single['nodes'] as List).map((n) => (n as Map)['kind']),
          ['server', 'chain']);

      final plan = planLxBackupImport(
        out.json,
        LxImportReceiver(lists: const [], receiverTargets: const {'vpn-1'}),
      );
      final localFolder = plan.lists.whereType<FolderServers>().single;
      final chain = plan.chains.single;
      expect(chain.tag, 'a');
      expect(chain.folderId, localFolder.id);
      expect(
          plan.file.warnings.where((w) => w.toString().contains('chain')),
          isEmpty);
    });

    test('ссылка на цепочку папки уходит лаунчеру парой и возвращается',
        () async {
      // Лаунчер находит узел папки только парой {папка, тег}; у LxBox
      // ссылка на цепочку — её имя.
      final out = await buildLxBackup(
        lists: [folder()],
        rules: const [],
        vars: const {},
        chains: const [
          SourceChain(
              tag: 'inner',
              folderId: 'F1',
              hops: [NodeLink(tag: 'direct-out'), NodeLink(tag: 'x')]),
          SourceChain(
              tag: 'outer',
              hops: [NodeLink(tag: 'inner'), NodeLink(tag: 'x')]),
        ],
        dns: dnsToBackup(
          servers: const [],
          rules: const [],
          strategy: '',
          dnsFinal: '',
          warnings: const [],
        ),
      );
      final recs = ((jsonDecode(out.json) as Map)['sources'] as List)
          .cast<Map<String, dynamic>>();
      final outer = recs.singleWhere((r) => r['tag'] == 'outer');
      expect(outer['hops'], [
        {'folder_id': 'F1', 'tag': 'inner'},
        {'tag': 'x'},
      ]);

      final plan = planLxBackupImport(
        out.json,
        LxImportReceiver(lists: const [], receiverTargets: const {'vpn-1'}),
      );
      final localId = plan.lists.whereType<FolderServers>().single.id;
      final back = plan.chains.singleWhere((c) => c.tag == 'outer');
      expect(back.hops.first, NodeLink(folderId: localId, tag: 'inner'));
    });
  });
}
