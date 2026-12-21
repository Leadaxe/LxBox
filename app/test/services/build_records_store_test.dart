// ignore_for_file: depend_on_referenced_packages
@Timeout(Duration(seconds: 90))
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/auto_select.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/node_warning.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/source_replace.dart';
import 'package:lxbox/services/build_records_store.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/config_dirty_check.dart';
import 'package:lxbox/services/contract/group_genus.dart';
import 'package:lxbox/services/parser/body_decoder.dart';
import 'package:lxbox/services/parser/parse_all.dart';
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

  // --- Карта групп ---------------------------------------------------------

  AutoSelectSpec manual(String tag, String folderId) => AutoSelectSpec(
        id: 'g-$tag',
        tag: tag,
        label: tag,
        genus: GroupGenus.manual,
        membership: ExplicitMembers([
          NodeLink(folderId: folderId, tag: 'A'),
          NodeLink(folderId: folderId, tag: 'B'),
        ]),
        manualDefault: 'A',
      );

  // Ручная группа папки.
  FolderServers pickFolder() => FolderServers(
        id: 'f-pick',
        name: 'F',
        enabled: true,
        tagPrefix: 'F:',
        detourPolicy: const DetourPolicy(),
        members: [
          FolderMember(raw: 'vless://u1@1.1.1.1:443?type=tcp&security=none#A'),
          FolderMember(raw: 'vless://u2@2.2.2.2:443?type=tcp&security=none#B'),
          FolderMember.auto(manual('Pick', 'f-pick')),
        ],
      );

  // Группа папки без префикса с тегом двойника Направления `vpn-1-auto`.
  FolderServers twinFolder() => FolderServers(
        id: 'f-twin',
        name: 'T',
        enabled: true,
        tagPrefix: '',
        detourPolicy: const DetourPolicy(),
        members: [
          FolderMember(raw: 'vless://u3@3.3.3.3:443?type=tcp&security=none#A'),
          FolderMember(raw: 'vless://u4@4.4.4.4:443?type=tcp&security=none#B'),
          FolderMember.auto(manual('vpn-1-auto', 'f-twin')),
        ],
      );

  // Подписка со свёрткой и selector из тела; выбор члена в `groupDefaults`.
  const subBody = '{"outbounds":['
      '{"type":"vless","tag":"s-a","server":"sa.example","server_port":443,'
      '"uuid":"11111111-1111-1111-1111-111111111111"},'
      '{"type":"vless","tag":"s-b","server":"sb.example","server_port":443,'
      '"uuid":"22222222-2222-2222-2222-222222222222"},'
      '{"type":"selector","tag":"sgrp","outbounds":["s-a","s-b"],'
      '"default":"s-a"}]}';
  SubscriptionServers foldSub() => SubscriptionServers(
        id: 's-fold',
        name: 'sub',
        enabled: true,
        tagPrefix: 'S:',
        detourPolicy: DetourPolicy.defaults,
        url: 'https://example.com/fold',
        replace: const SourceReplace(mode: ReplaceMode.both, tag: 'Fold'),
        groupDefaults: const {'sgrp': 's-b'},
        nodes: parseAll(decode(subBody)),
      );

  List<ServerList> groupLists() => [pickFolder(), twinFolder(), foldSub()];

  Future<BuildResult> buildGroups(List<ServerList> ls) => buildConfig(
        lists: [
          for (final l in ls)
            l is SubscriptionServers ? l.withGroupDefaultsApplied() : l,
        ],
        template: template(),
        settings: const BuildSettings(directions: [
          Direction(tag: 'vpn-1', label: 'Main', auto: DirectionAuto()),
        ]),
      );

  test('карта групп: туда-обратно на настоящей сборке', () async {
    final before = groupLists();
    final r = await buildGroups(before);
    expect(r.validation.isOk, isTrue, reason: r.validation.issues.join('\n'));
    expect(r.groupByEmittedTag, hasLength(3));
    // Двойник Направления занял `vpn-1-auto`: группа папки — с суффиксом.
    expect(r.groupByEmittedTag.keys, isNot(contains('vpn-1-auto')));
    final records = BuildRecords.capture(
      warningsByTag: const {},
      sourceCodes: const {},
      tagMap: r.nodeByEmittedTag,
      groupMap: r.groupByEmittedTag,
      lists: before,
    );
    await save(r.configJson, records);
    final back = await BuildRecordsStore.loadFor(r.configJson);

    final after = groupLists();
    final map = back!.resolveGroupMap(after);
    expect(map.keys.toSet(), r.groupByEmittedTag.keys.toSet());
    for (final e in r.groupByEmittedTag.entries) {
      final g = map[e.key]!;
      expect(g.tag, e.value.tag, reason: e.key);
      expect(g.manualDefault, e.value.manualDefault, reason: e.key);
      expect(g.poolBadge, e.value.poolBadge, reason: e.key);
      expect(g.isManual, e.value.isManual, reason: e.key);
    }
    // Группы папок — живые члены после регидрации.
    for (final f in after.whereType<FolderServers>()) {
      final live = f.members.last.node!;
      expect(map.values.any((g) => identical(g, live)), isTrue);
    }
    // Выбор подписки — как у сборки (`groupDefaults`), не из тела.
    final sgrp = map.values.singleWhere((g) => g.tag == 'sgrp');
    expect(sgrp.manualDefault, 's-b');
  });

  test('файл формата 1 отбрасывается', () async {
    const cfg = '{"v1":1}';
    await save(cfg, const BuildRecords());
    final j = jsonDecode(recordsFile().readAsStringSync())
        as Map<String, dynamic>;
    expect(j['format'], 2);
    recordsFile().writeAsStringSync(jsonEncode({...j, 'format': 1}
      ..remove('groups')));
    expect(await BuildRecordsStore.loadFor(cfg), isNull);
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
      late Map<String, AutoSelectSpec> freshGroupMap;
      c.debugBeforeRestoreApply = () async {
        c.debugBeforeRestoreApply = null;
        await c.generateConfig();
        freshMap = c.lastEmittedTagMap;
        freshWarnings = c.lastBuildWarningsByTag;
        freshCodes = c.lastSourceBuildCodes;
        freshGroupMap = c.lastEmittedGroupMap;
      };
      await c.restoreLastBuildRecords(json);
      expect(identical(c.lastEmittedTagMap, freshMap), isTrue);
      expect(identical(c.lastBuildWarningsByTag, freshWarnings), isTrue);
      expect(identical(c.lastSourceBuildCodes, freshCodes), isTrue);

      expect(identical(c.lastEmittedGroupMap, freshGroupMap), isTrue);

      // Загрузка, начатая после сборки, применяется.
      await c.restoreLastBuildRecords(json);
      expect(identical(c.lastEmittedTagMap, freshMap), isFalse);
      expect(c.lastEmittedTagMap.keys.toSet(), freshMap.keys.toSet());
    });

    String groupTagOf(SubscriptionController c, String raw) => c
        .lastEmittedGroupMap.entries
        .singleWhere((e) => e.value.tag == raw)
        .key;
    String nodeTagOf(SubscriptionController c, String raw) => c
        .lastEmittedTagMap.entries
        .singleWhere((e) => e.value.tag == raw)
        .key;

    for (final live in [false, true]) {
      test('после восстановления выбор члена ручной группы запоминается '
          '(live=$live)', () async {
        final c1 = SubscriptionController();
        await c1.init();
        c1.debugSetEntries([
          SubscriptionEntry(list: pickFolder()),
          SubscriptionEntry(list: foldSub()),
        ]);
        final json = await c1.generateConfig();
        await BuildRecordsStore.configSaved(json!);

        final c2 = SubscriptionController();
        await c2.init();
        c2.debugSetEntries([
          SubscriptionEntry(list: pickFolder()),
          SubscriptionEntry(list: foldSub()),
        ]);
        expect(c2.storedGroupMember(groupTagOf(c1, 'Pick')), isNull);
        // До восстановления — как было: группу не узнать.
        expect(
            await c2.rememberGroupMember(
                groupTagOf(c1, 'Pick'), nodeTagOf(c1, 'B'),
                live: live),
            isFalse);
        await c2.restoreLastBuildRecords(json);
        expect(c2.lastEmittedGroupMap.keys.toSet(),
            c1.lastEmittedGroupMap.keys.toSet());

        // Выбор из настроек: у папки — manualDefault (A), у подписки без
        // groupDefaults сборки — s-b из groupDefaults.
        expect(c2.storedGroupMember(groupTagOf(c2, 'Pick')),
            nodeTagOf(c2, 'A'));
        expect(c2.storedGroupMember(groupTagOf(c2, 'sgrp')),
            nodeTagOf(c2, 's-b'));
        expect(c2.storedGroupMember('vpn-1'), isNull);
        // Папка: manualDefault.
        expect(
            await c2.rememberGroupMember(
                groupTagOf(c2, 'Pick'), nodeTagOf(c2, 'B'),
                live: live),
            isTrue);
        final f = c2.entries.first.list as FolderServers;
        expect(
            f.members
                .map((m) => m.node)
                .whereType<AutoSelectSpec>()
                .single
                .manualDefault,
            'B');
        // Подписка: groupDefaults.
        expect(
            await c2.rememberGroupMember(
                groupTagOf(c2, 'sgrp'), nodeTagOf(c2, 's-a'),
                live: live),
            isTrue);
        expect((c2.entries.last.list as SubscriptionServers).groupDefaults,
            {'sgrp': 's-a'});
        expect(c2.groupDefaultsPending, live);
        // Записанный выбор виден сразу, до пересборки.
        expect(c2.storedGroupMember(groupTagOf(c2, 'Pick')),
            nodeTagOf(c2, 'B'));
        expect(c2.storedGroupMember(groupTagOf(c2, 'sgrp')),
            nodeTagOf(c2, 's-a'));

        // Та же пара вызовов после настоящей сборки даёт тот же итог.
        expect(
            await c1.rememberGroupMember(
                groupTagOf(c1, 'Pick'), nodeTagOf(c1, 'B'),
                live: live),
            isTrue);
        expect(
            await c1.rememberGroupMember(
                groupTagOf(c1, 'sgrp'), nodeTagOf(c1, 's-a'),
                live: live),
            isTrue);
        expect((c1.entries.last.list as SubscriptionServers).groupDefaults,
            {'sgrp': 's-a'});
      });
    }
  });
}
