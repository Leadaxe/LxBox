// ignore_for_file: depend_on_referenced_packages
@Timeout(Duration(seconds: 90))
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/node_warning.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/build_records_store.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/config_dirty_check.dart';
import 'package:lxbox/services/parser/uri_parsers.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/template_loader.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../parser/engine_test_setup.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.tempRoot);
  final String tempRoot;
  @override
  Future<String?> getApplicationSupportPath() async => '$tempRoot/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$tempRoot/docs';
}

/// Записи последней сборки переживают перезапуск окна: файл рядом с
/// конфигом, метка конфига, отбраковка чужого и устаревшего.
void main() {
  late Directory tempDir;

  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadEngineSections();
    await TemplateLoader.load();
  });
  tearDownAll(unloadEngineSections);

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('lxbox_build_records_');
    await Directory('${tempDir.path}/docs').create(recursive: true);
    await Directory('${tempDir.path}/support').create(recursive: true);
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
    ConfigDirtyCheck.resetForTesting();
    BuildRecordsStore.resetForTesting();
  });

  tearDown(() async {
    SettingsStorage.resetCacheForTesting();
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  File recordsFile() =>
      File('${tempDir.path}/docs/${BuildRecordsStore.fileName}');

  WizardTemplate template() => WizardTemplate(
        groupTemplates: GroupTemplates(),
        vars: const [],
        varSections: const [],
        config: {
          'outbounds': [
            {'tag': 'direct-out', 'type': 'direct'},
            {'tag': 'block', 'type': 'block'},
          ],
          'route': {'rules': []},
        },
        selectableRules: const [],
        dnsOptions: const {},
        pingOptions: const {},
        speedTestOptions: const {},
      );

  // Источники сборки; каждый вызов даёт новые экземпляры узлов (как разбор
  // при регидрации после перезапуска).
  List<ServerList> lists() => [
        SubscriptionServers(
          id: 'sub-1',
          name: 'Main',
          enabled: true,
          tagPrefix: '',
          detourPolicy:
              const DetourPolicy(overrideDetour: NodeLink(tag: 'vpn-2')),
          url: 'https://example.com/sub',
          lastNodeCount: 2,
          nodes: [
            parseUri('vless://u-a@h-a.com:443?type=ws&security=tls#Relay A')!,
            parseUri('vless://u-b@h-b.com:443?type=ws&security=tls#Relay B')!,
          ],
        ),
        UserServer(
          id: 'u-dup',
          name: 'dup',
          enabled: true,
          tagPrefix: 'P',
          detourPolicy: DetourPolicy.defaults,
          origin: UserSource.paste,
          nodes: [
            parseUri('vless://u-1@h-1.com:443?type=ws&security=tls#Dup')!,
            parseUri('vless://u-2@h-2.com:443?type=ws&security=tls#Dup')!,
          ],
        ),
        // Члены папки с одним тегом — суффикс дедупа у второго.
        FolderServers(
          id: 'f-1',
          name: 'F',
          enabled: true,
          tagPrefix: 'F:',
          detourPolicy: const DetourPolicy(),
          members: [
            FolderMember(
                raw: 'vless://u-f1@f-1.com:443?type=ws&security=tls#Same'),
            FolderMember(
                raw: 'vless://u-f2@f-2.com:443?type=ws&security=tls#Same'),
          ],
        ),
        // Узел со звеном цепочки.
        UserServer(
          id: 'u-chain',
          name: 'chain',
          enabled: true,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
          origin: UserSource.paste,
          nodes: [
            withChained(
              parseUri('vless://u-c@h-c.com:443?type=ws&security=tls#Exit')!,
              parseUri('vless://u-h@h-h.com:443?type=ws&security=tls#Hop')!,
            ),
          ],
        ),
      ];

  // Все узлы источников по порядку: узлы списков и члены папок, со звеньями.
  List<NodeSpec> allNodes(List<ServerList> ls) => [
        for (final l in ls)
          for (final NodeSpec? root in l is FolderServers
              ? [for (final m in l.members) m.node]
              : l.nodes)
            for (NodeSpec? n = root; n != null; n = n.chained) n,
      ];

  Future<BuildResult> build(List<ServerList> ls) => buildConfig(
        lists: ls,
        template: template(),
        settings: const BuildSettings(directions: [
          Direction(tag: 'vpn-1', label: 'Main'),
          Direction(
              tag: 'vpn-2', label: 'Relay', isDetour: true, nodeFilter: 'Relay'),
        ]),
      );

  BuildRecords capture(BuildResult r, List<ServerList> ls) =>
      BuildRecords.capture(
        warningsByTag: r.nodeBuildWarningsByEmittedTag,
        sourceCodes: r.sourceBuildCodes,
        tagMap: r.nodeByEmittedTag,
        lists: ls,
      );

  Future<void> save(String config, BuildRecords records) async {
    BuildRecordsStore.stage(config, records);
    await BuildRecordsStore.configSaved(config);
  }

  // Поля записи явно: равенство RegistryWarning не видит displayParams,
  // ownerTag и applied=true.
  List<Object?> fields(NodeWarning w) {
    final r = w as RegistryWarning;
    return [
      r.code,
      r.path,
      r.value,
      r.params,
      r.displayParams,
      r.ownerTag,
      r.applied,
    ];
  }

  Map<String, List<List<Object?>>> flat(Map<String, List<NodeWarning>> m) =>
      {for (final e in m.entries) e.key: [for (final w in e.value) fields(w)]};

  test('настоящая сборка: туда-обратно все записи и карта узлов', () async {
    final before = lists();
    final r = await build(before);
    expect(r.validation.isOk, isTrue);
    expect(r.sourceBuildCodes, isNotEmpty);
    expect(r.nodeBuildWarningsByEmittedTag, isNotEmpty);
    await save(r.configJson, capture(r, before));
    expect(recordsFile().existsSync(), isTrue);

    final back = await BuildRecordsStore.loadFor(r.configJson);
    expect(back, isNotNull);
    expect(flat(back!.warningsByTag), flat(r.nodeBuildWarningsByEmittedTag));
    expect(flat(back.sourceCodes), flat(r.sourceBuildCodes));

    // Регидрация: те же источники, новые экземпляры узлов.
    final after = lists();
    final map = back.resolveTagMap(after);
    final beforeNodes = allNodes(before);
    final afterNodes = allNodes(after);
    expect(afterNodes, hasLength(beforeNodes.length));
    final expected = {
      for (final e in r.nodeByEmittedTag.entries)
        if (beforeNodes.any((n) => identical(n, e.value)))
          e.key: afterNodes[
              beforeNodes.indexWhere((n) => identical(n, e.value))],
    };
    expect(expected.length, greaterThanOrEqualTo(7));
    expect(map.keys.toSet(), expected.keys.toSet());
    for (final e in expected.entries) {
      expect(identical(map[e.key], e.value), isTrue, reason: e.key);
    }
    // Двойник с суффиксом дедупа ведёт на свой узел, не на соседа.
    final dups = [
      for (final e in map.entries)
        if (e.value.tag == 'Dup') e.key,
    ];
    expect(dups.toSet(), hasLength(2));
    final same = [
      for (final e in map.entries)
        if (e.value.tag == 'Same') e.key,
    ];
    expect(same.toSet(), hasLength(2));
  });

  test('displayParams, ownerTag и applied=false переживают запись', () async {
    const w = RegistryWarning(
      code: kNodeDetourThroughGroupCode,
      params: {'group': 'vpn-2', 'count': '1', 'tags': 'A'},
      displayParams: {'group': '⚙ VPN ②'},
      ownerTag: 'Main',
      applied: false,
    );
    await save('{"a":1}', const BuildRecords(
      warningsByTag: {'A': [w]},
      sourceCodes: {'sub-1': [w]},
    ));
    final back = await BuildRecordsStore.loadFor('{"a":1}');
    expect(fields(back!.warningsByTag['A']!.single), fields(w));
    expect(fields(back.sourceCodes['sub-1']!.single), fields(w));
  });

  test('метка не совпала с конфигом на диске → записей нет', () async {
    final ls = lists();
    final r = await build(ls);
    await save(r.configJson, capture(r, ls));
    expect(await BuildRecordsStore.loadFor('${r.configJson} '), isNull);
  });

  test('битый файл, чужой формат, закреплённый конфиг → записей нет',
      () async {
    const cfg = '{"b":1}';
    const w = RegistryWarning(code: 'unknown_key', path: 'x');
    await save(cfg, const BuildRecords(warningsByTag: {'A': [w]}));
    expect(await BuildRecordsStore.loadFor(cfg), isNotNull);

    final good = recordsFile().readAsStringSync();
    recordsFile().writeAsStringSync(good.substring(0, good.length ~/ 2));
    expect(await BuildRecordsStore.loadFor(cfg), isNull);

    final j = jsonDecode(good) as Map<String, dynamic>;
    recordsFile().writeAsStringSync(jsonEncode({...j, 'format': 99}));
    expect(await BuildRecordsStore.loadFor(cfg), isNull);
    recordsFile().writeAsStringSync(jsonEncode({...j, 'app': '0.0.1+1'}));
    expect(await BuildRecordsStore.loadFor(cfg), isNull);
    recordsFile().writeAsStringSync(jsonEncode({...j, 'workspace': 'Other'}));
    expect(await BuildRecordsStore.loadFor(cfg), isNull);

    recordsFile().writeAsStringSync(good);
    await SettingsStorage.setConfigLockedForDebug(true);
    expect(await BuildRecordsStore.loadFor(cfg), isNull);
    await SettingsStorage.setConfigLockedForDebug(false);
    expect(await BuildRecordsStore.loadFor(cfg), isNotNull);
  });

  test('неизвестный код → отброшена только эта запись; параметры целы',
      () async {
    const cfg = '{"c":1}';
    const ok = RegistryWarning(code: 'unknown_key', path: 'x');
    await save(cfg, const BuildRecords(
      warningsByTag: {
        'A': [ok, RegistryWarning(code: 'no_such_code_ever', path: 'y')],
        'B': [
          RegistryWarning(code: 'unknown_key', path: 'z', params: {'zzz': '1'}),
        ],
      },
      sourceCodes: {
        's': [ok],
      },
    ));
    final back = await BuildRecordsStore.loadFor(cfg);
    expect(flat(back!.warningsByTag), {
      'A': [fields(ok)],
      'B': [
        fields(const RegistryWarning(
            code: 'unknown_key', path: 'z', params: {'zzz': '1'})),
      ],
    });
    expect(flat(back.sourceCodes), {
      's': [fields(ok)],
    });
  });

  test('сборка без предупреждений затирает прежний набор', () async {
    const w = RegistryWarning(code: 'unknown_key', path: 'x');
    await save('{"d":1}', const BuildRecords(
      warningsByTag: {'A': [w]},
      sourceCodes: {'s': [w]},
    ));
    await save('{"d":2}', const BuildRecords());
    expect(await BuildRecordsStore.loadFor('{"d":1}'), isNull);
    final back = await BuildRecordsStore.loadFor('{"d":2}');
    expect(back, isNotNull);
    expect(back!.isEmpty, isTrue);
  });

  test('чужой текст конфига (не из сборки) удаляет файл', () async {
    const w = RegistryWarning(code: 'unknown_key', path: 'x');
    await save('{"e":1}', const BuildRecords(warningsByTag: {'A': [w]}));
    await BuildRecordsStore.configSaved('{"pasted":true}');
    expect(recordsFile().existsSync(), isFalse);
  });

  test('ссылка, чей узел не нашёлся, молча пропускается', () {
    final ls = lists();
    final records = BuildRecords.capture(
      warningsByTag: const {},
      sourceCodes: const {},
      tagMap: {'Relay A': ls[0].nodes[0], 'P Dup': ls[1].nodes[0]},
      lists: ls,
    );
    // Узел сменил тег, второй источник пропал.
    final changed = [
      (ls[0] as SubscriptionServers).copyWith(nodes: [
        parseUri('vless://u-a@h-a.com:443?type=ws&security=tls#Other')!,
      ]),
    ];
    expect(records.resolveTagMap(changed), isEmpty);
  });

  group('контроллер', () {
    SubscriptionEntry entry() => SubscriptionEntry(list: lists()[1]);

    test('после перезапуска карта тегов ведёт на узлы регидрации', () async {
      final c1 = SubscriptionController();
      await c1.init();
      c1.debugSetEntries([entry()]);
      final json = await c1.generateConfig();
      expect(json, isNotNull);
      await BuildRecordsStore.configSaved(json!);
      final keys = c1.lastEmittedTagMap.keys.toSet();
      expect(keys, hasLength(2));

      final c2 = SubscriptionController();
      await c2.init();
      c2.debugSetEntries([entry()]);
      await c2.restoreLastBuildRecords(json);
      expect(c2.lastEmittedTagMap.keys.toSet(), keys);
      final nodes = c2.entries.single.list.nodes;
      for (final n in c2.lastEmittedTagMap.values) {
        expect(nodes.any((x) => identical(x, n)), isTrue);
      }
    });

    test('свежая сборка раньше загрузки не затирается', () async {
      final c1 = SubscriptionController();
      await c1.init();
      c1.debugSetEntries([entry()]);
      final json = await c1.generateConfig();
      await BuildRecordsStore.configSaved(json!);

      final c = SubscriptionController();
      await c.init();
      c.debugSetEntries([entry()]);
      // Сборка проходит, пока файл записей уже прочитан, но не применён.
      late Map<String, NodeSpec> freshMap;
      late Map<String, List<NodeWarning>> freshWarnings;
      late Map<String, List<RegistryWarning>> freshCodes;
      c.debugBeforeRestoreApply = () async {
        c.debugBeforeRestoreApply = null;
        await c.generateConfig();
        freshMap = c.lastEmittedTagMap;
        freshWarnings = c.lastBuildWarningsByTag;
        freshCodes = c.lastSourceBuildCodes;
      };
      await c.restoreLastBuildRecords(json);
      expect(identical(c.lastEmittedTagMap, freshMap), isTrue);
      expect(identical(c.lastBuildWarningsByTag, freshWarnings), isTrue);
      expect(identical(c.lastSourceBuildCodes, freshCodes), isTrue);

      // Загрузка, начатая после сборки, применяется.
      await c.restoreLastBuildRecords(json);
      expect(identical(c.lastEmittedTagMap, freshMap), isFalse);
      expect(c.lastEmittedTagMap.keys.toSet(), freshMap.keys.toSet());
    });
  });
}
