// ignore_for_file: depend_on_referenced_packages
@Timeout(Duration(seconds: 90))
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/auto_select.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/contract/group_genus.dart';
import 'package:lxbox/services/parser/body_decoder.dart';
import 'package:lxbox/services/parser/parse_all.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/template_loader.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../parser/engine_test_setup.dart';

/// Задача 791 ч. 5 — выбор члена группы ручного рода на НАСТОЯЩЕЙ сборке:
/// группа берётся по итоговому тегу из карты групп сборки, а не из карты
/// узлов (группа — не узел). Выбор доходит до хранения и до `default`
/// selector следующей сборки, переживает запись и чтение хранилища.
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

/// Тело sing-box подписки: два узла и selector над ними.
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
    tempDir = await Directory.systemTemp.createTemp('lxbox_791_5_');
    await Directory('${tempDir.path}/docs').create(recursive: true);
    await Directory('${tempDir.path}/support').create(recursive: true);
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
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
    manualDefault: 'A',
  );

  FolderServers folder() => FolderServers(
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
      );

  SubscriptionServers subscription() {
    final nodes = parseAll(decode(_body));
    expect(nodes.whereType<AutoSelectSpec>().single.isManual, isTrue);
    return SubscriptionServers(
      id: 's1',
      name: 'sub',
      enabled: true,
      tagPrefix: 'S:',
      detourPolicy: DetourPolicy.defaults,
      url: 'https://example.com/sub',
      nodes: nodes,
    );
  }

  Map<String, dynamic> outboundOf(String json, String tag) =>
      ((jsonDecode(json) as Map)['outbounds'] as List)
          .cast<Map<String, dynamic>>()
          .singleWhere((o) => o['tag'] == tag);

  /// Итоговый тег группы последней сборки — по карте групп.
  String groupTag(SubscriptionController c, String rawTag) => c
      .lastEmittedGroupMap.entries
      .singleWhere((e) => e.value.tag == rawTag)
      .key;

  /// Итоговый тег узла последней сборки — по карте узлов.
  String nodeTag(SubscriptionController c, String rawTag) => c
      .lastEmittedTagMap.entries
      .singleWhere((e) => e.value.tag == rawTag)
      .key;

  test('папка: выбор хранится у группы и уходит в default сборки', () async {
    final c = SubscriptionController();
    await c.init();
    c.debugSetEntries([SubscriptionEntry(list: folder())]);
    final json = await c.generateConfig();
    expect(json, isNotNull);
    final g = groupTag(c, 'Pick');
    expect(outboundOf(json!, g)['default'], nodeTag(c, 'A'));

    expect(await c.rememberGroupMember(g, nodeTag(c, 'B'), live: false),
        isTrue);
    final f = c.entries.single.list as FolderServers;
    final stored = f.members
        .map((m) => m.node)
        .whereType<AutoSelectSpec>()
        .single;
    expect(stored.manualDefault, 'B');

    final again = await c.generateConfig();
    expect(outboundOf(again!, groupTag(c, 'Pick'))['default'],
        nodeTag(c, 'B'));

    // Второй выбор подряд, без пересборки между ними.
    expect(await c.rememberGroupMember(g, nodeTag(c, 'A'), live: false),
        isTrue);
    expect(
        (c.entries.single.list as FolderServers)
            .members
            .map((m) => m.node)
            .whereType<AutoSelectSpec>()
            .single
            .manualDefault,
        'A');

    // Хранилище: новый контроллер читает тот же выбор.
    SettingsStorage.resetCacheForTesting();
    final back = SubscriptionController();
    await back.init();
    final bf = back.entries
        .map((e) => e.list)
        .whereType<FolderServers>()
        .single;
    expect(
        bf.members
            .map((m) => m.node)
            .whereType<AutoSelectSpec>()
            .single
            .manualDefault,
        'A');
  });

  test('подписка: выбор в groupDefaults и в default сборки', () async {
    final c = SubscriptionController();
    await c.init();
    c.debugSetEntries([SubscriptionEntry(list: subscription(), nodeCount: 3)]);
    final json = await c.generateConfig();
    expect(json, isNotNull);
    final g = groupTag(c, 'sgrp');
    expect(outboundOf(json!, g)['default'], nodeTag(c, 's-a'));

    expect(await c.rememberGroupMember(g, nodeTag(c, 's-b'), live: false),
        isTrue);
    final list = c.entries.single.list as SubscriptionServers;
    expect(list.groupDefaults, {'sgrp': 's-b'});

    final again = await c.generateConfig();
    expect(outboundOf(again!, groupTag(c, 'sgrp'))['default'],
        nodeTag(c, 's-b'));

    // Второй выбор после сборки с наложенным выбором (в карте групп —
    // копия группы с другим `manualDefault`).
    expect(await c.rememberGroupMember(
            groupTag(c, 'sgrp'), nodeTag(c, 's-a'), live: false),
        isTrue);
    expect((c.entries.single.list as SubscriptionServers).groupDefaults,
        {'sgrp': 's-a'});
    expect(await c.rememberGroupMember(
            groupTag(c, 'sgrp'), nodeTag(c, 's-b'), live: false),
        isTrue);

    SettingsStorage.resetCacheForTesting();
    final back = SubscriptionController();
    await back.init();
    final bs = back.entries
        .map((e) => e.list)
        .whereType<SubscriptionServers>()
        .single;
    expect(bs.groupDefaults, {'sgrp': 's-b'});
  });
}
