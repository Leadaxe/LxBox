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
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/build_records_store.dart';
import 'package:lxbox/services/config_dirty_check.dart';
import 'package:lxbox/services/contract/group_genus.dart';
import 'package:lxbox/services/parser/body_decoder.dart';
import 'package:lxbox/services/parser/parse_all.dart';
import 'package:lxbox/services/pending_group_picks.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/template_loader.dart';
import 'package:lxbox/services/workspaces/workspace_controller.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../parser/engine_test_setup.dart';

/// Задача 811 — настройки заменены целиком (смена слота, восстановление
/// бэкапа): выбор ручных групп в новых настройках ядро не видит (`cache.db`
/// вне слота). Ближайшая сборка ставит пары ручным группам с выбором в
/// настройках — на НАСТОЯЩЕЙ сборке: карта групп, `default`, Направление.
class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String tempRoot;
  _FakePathProvider(this.tempRoot);
  @override
  Future<String?> getApplicationSupportPath() async => '$tempRoot/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$tempRoot/docs';
}

String _vless(String uuid, String host, String name) =>
    'vless://$uuid@$host:443?type=tcp&security=none#$name';

/// Подписка с группой-селектором без выбора в настройках.
const _body = '{"outbounds":['
    '{"type":"vless","tag":"s-a","server":"sa.example","server_port":443,'
    '"uuid":"11111111-1111-1111-1111-111111111111"},'
    '{"type":"vless","tag":"s-b","server":"sb.example","server_port":443,'
    '"uuid":"22222222-2222-2222-2222-222222222222"},'
    '{"type":"selector","tag":"sgrp","outbounds":["s-a","s-b"],'
    '"default":"s-a"}]}';

void main() {
  late Directory tempDir;

  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadEngineSections();
    await TemplateLoader.load();
  });
  tearDownAll(unloadEngineSections);

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('lxbox_811_seed_');
    await Directory('${tempDir.path}/docs').create(recursive: true);
    await Directory('${tempDir.path}/support').create(recursive: true);
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
    ConfigDirtyCheck.resetForTesting();
    PendingGroupPicks.resetForTesting();
    BuildRecordsStore.resetForTesting();
    await WorkspaceController.I.refresh();
  });

  tearDown(() async {
    SettingsStorage.resetCacheForTesting();
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  final manual = AutoSelectSpec(
    id: 'pick',
    tag: 'Pick',
    label: 'Pick',
    genus: GroupGenus.manual,
    membership: const ExplicitMembers([
      NodeLink(folderId: 'f1', tag: 'A'),
      NodeLink(folderId: 'f1', tag: 'B'),
    ]),
    manualDefault: 'B',
  );

  List<SubscriptionEntry> entries() => [
        SubscriptionEntry(
          list: FolderServers(
            id: 'f1',
            name: 'F',
            enabled: true,
            tagPrefix: 'F:',
            detourPolicy: const DetourPolicy(),
            members: [
              FolderMember(raw: _vless('u1', '1.1.1.1', 'A')),
              FolderMember(raw: _vless('u2', '2.2.2.2', 'B')),
              FolderMember.auto(manual),
            ],
          ),
        ),
        SubscriptionEntry(
          list: SubscriptionServers(
            id: 's1',
            name: 'sub',
            enabled: true,
            tagPrefix: 'S:',
            detourPolicy: DetourPolicy.defaults,
            url: 'https://example.com/sub',
            nodes: parseAll(decode(_body)),
          ),
          nodeCount: 3,
        ),
      ];

  /// Контроллер нового `HomeScreen` и его сборка.
  Future<(SubscriptionController, String)> build() async {
    final c = SubscriptionController();
    await c.init();
    c.debugSetEntries(entries());
    final json = await c.generateConfig();
    expect(json, isNotNull);
    return (c, json!);
  }

  /// Сохранение конфига, как его делают окно и проход без окна.
  Future<void> save(String json) => PendingGroupPicks.configSaving(json,
      fromBuild: BuildRecordsStore.isStaged(json));

  String groupTag(SubscriptionController c, String rawTag) => c
      .lastEmittedGroupMap.entries
      .singleWhere((e) => e.value.tag == rawTag)
      .key;

  String nodeTag(SubscriptionController c, String rawTag) => c
      .lastEmittedTagMap.entries
      .singleWhere((e) => e.value.tag == rawTag)
      .key;

  Future<File> picksFile() async => File(
      '${(await ConfigDirtyCheck.configDir()).path}/${PendingGroupPicks.fileName}');

  Future<bool> marked() async {
    final f = await picksFile();
    if (!f.existsSync()) return false;
    return (jsonDecode(f.readAsStringSync()) as Map)[
            PendingGroupPicks.replacedKey] ==
        true;
  }

  /// Пара только у ручной группы с выбором; Направление с сервером по
  /// умолчанию и группа подписки без выбора — без пар; отметка снята;
  /// следующая сборка ничего не сеет.
  Future<void> expectSeededOnce() async {
    final (c, json) = await build();
    final sel = jsonDecode(json) as Map;
    final vpn1 = (sel['outbounds'] as List)
        .cast<Map>()
        .singleWhere((o) => o['tag'] == 'vpn-1');
    expect(vpn1['default'], isNot(anyOf(isNull, '', 'block', 'vpn-1-auto')),
        reason: 'у Направления есть сервер по умолчанию');
    await save(json);
    expect(await PendingGroupPicks.read(),
        {groupTag(c, 'Pick'): nodeTag(c, 'B')});
    expect(await marked(), isFalse);

    // Служба применила пару.
    await PendingGroupPicks.forget(groupTag(c, 'Pick'));
    final (_, again) = await build();
    await save(again);
    expect((await picksFile()).existsSync(), isFalse);
  }

  Future<void> directions() => SettingsStorage.setDirections([
        const Direction(tag: 'vpn-1', label: 'Main', defaultFilter: 'B'),
      ]);

  test('смена слота: прежние пары забыты, сборка сеет ручную группу',
      () async {
    final ws = WorkspaceController.I;
    await directions();
    await ws.saveAs('Beta');
    await ws.saveAs('Alpha');
    await PendingGroupPicks.awaitBuild('Old');

    expect(await ws.load('Beta', stopVpn: () async => true),
        WorkspaceLoadOutcome.loaded);
    expect(await PendingGroupPicks.read(), isEmpty);
    expect(await marked(), isTrue);

    await expectSeededOnce();
  });

  test('восстановление бэкапа (внешняя запись настроек) — то же', () async {
    await directions();
    await WorkspaceController.I.runExternalWrite(() async {});
    expect(await marked(), isTrue);
    await expectSeededOnce();
  });

  test('отметка переживает перезапуск процесса до сборки', () async {
    await directions();
    await PendingGroupPicks.settingsReplaced();
    PendingGroupPicks.resetForTesting();
    BuildRecordsStore.resetForTesting();
    expect(await marked(), isTrue);
    await expectSeededOnce();
  });

  test('без отметки сборка не сеет', () async {
    await directions();
    final (_, json) = await build();
    await save(json);
    expect((await picksFile()).existsSync(), isFalse);
  });
}
