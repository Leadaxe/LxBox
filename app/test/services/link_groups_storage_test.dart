import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/direction.dart' show Direction, UrltestMode;
import 'package:lxbox/models/link_group.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/source_chain.dart';
import 'package:lxbox/models/source_entry.dart';
import 'package:lxbox/services/settings_storage.dart';

// Фича 033 (задача 782 W1) — группа из ссылок в хранении: корневая запись
// `kind: auto` в `sources[]` рядом с цепочками, место в списке сохраняется,
// API add/update/rename/remove по образцу цепочек.

void main() {
  late Directory tmp;
  const channel = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = await Directory.systemTemp.createTemp('lxbox_groups_');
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

  Future<List<Map<String, dynamic>>> sourcesInFile() async {
    SettingsStorage.resetCacheForTesting();
    return ((jsonDecode(file().readAsStringSync()) as Map)['sources'] as List)
        .cast<Map<String, dynamic>>();
  }

  const hops = [NodeLink(tag: 'a'), NodeLink(tag: 'b')];

  test('группа читается и пишется на своём месте среди цепочек', () async {
    await SettingsStorage.saveSourceEntries([
      ChainEntry(const SourceChain(tag: 'c1', hops: hops)),
      GroupEntry(LinkGroup(tag: 'g1', members: [
        GroupMember.direction('vpn-1'),
        GroupMember.folder('F1'),
      ])),
      ChainEntry(const SourceChain(tag: 'c2', hops: hops)),
    ]);
    final recs = await sourcesInFile();
    expect([for (final r in recs) r['kind']], ['chain', 'auto', 'chain']);
    expect((recs[1]['group'] as Map)['members'], [
      {'type': 'direction', 'tag': 'vpn-1'},
      {'type': 'folder', 'folder_id': 'F1'},
    ]);
    final entries = await SettingsStorage.getSourceEntries();
    expect(entries.map((e) => e.sourceKey), ['chain:c1', 'group:g1', 'chain:c2']);
    expect((await SettingsStorage.getLinkGroups()).single.members,
        [GroupMember.direction('vpn-1'), GroupMember.folder('F1')]);
  });

  test('член без type в файле читается по Направлениям документа', () async {
    file().writeAsStringSync(jsonEncode({
      'directions': [
        {'tag': 'vpn-main', 'label': 'Main'},
      ],
      'sources': [
        {
          'kind': 'auto',
          'tag': 'Legacy',
          'enabled': true,
          'group': {
            'group_type': 'urltest',
            'members': [
              {'tag': 'relay-root'},
              {'tag': 'vpn-main'},
              {'tag': 'direct-out'},
            ],
          },
        },
      ],
    }));
    SettingsStorage.resetCacheForTesting();
    final g = (await SettingsStorage.getLinkGroups()).single;
    expect(g.members.map((m) => m.type), [
      GroupMemberType.node,
      GroupMemberType.direction,
      GroupMemberType.node,
    ]);
  });

  test('корневой auto без group держится непрозрачной записью', () async {
    final raw = {'kind': 'auto', 'tag': 'broken'};
    file().writeAsStringSync(jsonEncode({
      'sources': [raw],
    }));
    SettingsStorage.resetCacheForTesting();
    final entries = await SettingsStorage.getSourceEntries();
    expect(entries.single, isA<OpaqueEntry>());
    await SettingsStorage.saveSourceEntries(entries);
    expect(await sourcesInFile(), [raw]);
  });

  test('add: group-N в конец, режим failover, тег уникален', () async {
    await SettingsStorage.saveSourceEntries([
      ChainEntry(const SourceChain(tag: 'c1', hops: hops)),
    ]);
    final g = await SettingsStorage.addLinkGroup();
    expect(g.tag, 'group-1');
    expect(g.params.mode, UrltestMode.failover);
    expect((await SettingsStorage.getSourceEntries()).map((e) => e.sourceKey),
        ['chain:c1', 'group:group-1']);
    await expectLater(
        SettingsStorage.addLinkGroup(const LinkGroup(tag: 'c1')),
        throwsStateError);
    await expectLater(
        SettingsStorage.addLinkGroup(const LinkGroup(tag: 'direct-out')),
        throwsStateError);
    await expectLater(SettingsStorage.addChain(tag: 'group-1'),
        throwsStateError);
  });

  test('rename на месте слота, ссылки других групп и цепочек идут за ним',
      () async {
    await SettingsStorage.saveSourceEntries([
      GroupEntry(const LinkGroup(tag: 'g1')),
      ChainEntry(const SourceChain(
          tag: 'c1', hops: [NodeLink(tag: 'g1'), NodeLink(tag: 'b')])),
      GroupEntry(const LinkGroup(tag: 'g2', members: [
        GroupMember.node(NodeLink(tag: 'g1')),
      ])),
    ]);
    await SettingsStorage.renameLinkGroup(
        'g1', const LinkGroup(tag: 'home', enabled: false));
    final entries = await SettingsStorage.getSourceEntries();
    expect(entries.map((e) => e.sourceKey),
        ['group:home', 'chain:c1', 'group:g2']);
    expect((entries[0] as GroupEntry).group.enabled, isFalse);
    expect((entries[1] as ChainEntry).chain.hops.first,
        const NodeLink(tag: 'home'));
    expect((entries[2] as GroupEntry).group.members,
        [const GroupMember.node(NodeLink(tag: 'home'))]);
  });

  test('remove снимает группу и корневые члены на неё', () async {
    await SettingsStorage.saveSourceEntries([
      GroupEntry(const LinkGroup(tag: 'g1')),
      GroupEntry(LinkGroup(tag: 'g2', members: [
        const GroupMember.node(NodeLink(tag: 'g1')),
        GroupMember.direction('vpn-1'),
      ])),
    ]);
    await SettingsStorage.removeLinkGroup('g1');
    final groups = await SettingsStorage.getLinkGroups();
    expect(groups.map((g) => g.tag), ['g2']);
    expect(groups.single.members, [GroupMember.direction('vpn-1')]);
  });

  // Задача 782 W2 — жизнь ссылок в хранении (033 P5).
  test('удаление Направления снимает член и его -auto и называет группу',
      () async {
    await SettingsStorage.setDirections(const [
      Direction(tag: 'vpn-1', label: 'V'),
      Direction(tag: 'vpn-2', label: 'W'),
    ]);
    await SettingsStorage.saveSourceEntries([
      GroupEntry(LinkGroup(tag: 'g1', members: [
        GroupMember.direction('vpn-2'),
        GroupMember.direction('vpn-2-auto'),
        GroupMember.direction('vpn-1'),
      ])),
      GroupEntry(LinkGroup(tag: 'g2', members: [
        GroupMember.direction('vpn-1'),
      ])),
    ]);
    final healed = await SettingsStorage.deleteDirection('vpn-2');
    expect(healed.groups, ['g1']);
    final groups = await SettingsStorage.getLinkGroups();
    // Не перенацелено на vpn-1: член снят.
    expect(groups.first.members, [GroupMember.direction('vpn-1')]);
    expect(groups.last.members, [GroupMember.direction('vpn-1')]);
  });

  test('удаление цепочки снимает член-цепочку', () async {
    await SettingsStorage.saveSourceEntries([
      ChainEntry(const SourceChain(tag: 'c1', hops: hops)),
      GroupEntry(const LinkGroup(tag: 'g1', members: [
        GroupMember.node(NodeLink(tag: 'c1')),
        GroupMember.node(NodeLink(tag: 'a')),
      ])),
    ]);
    await SettingsStorage.deleteChain('c1');
    final groups = await SettingsStorage.getLinkGroups();
    expect(groups.single.members,
        const [GroupMember.node(NodeLink(tag: 'a'))]);
  });

  // Задача 782 W3 — удаление группы лечит хранение, как удаление цепочки:
  // позиции цепочек сняты, detour сброшен. Задача 783 — route_final, правила
  // и DNS переходят на цель замены (без выбора — vpn-1), а не висят.
  test('remove лечит позиции и detour, route_final → vpn-1', () async {
    await SettingsStorage.saveSourceEntries([
      ContainerEntry(UserServer(
        id: 's1',
        name: '',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults
            .copyWith(overrideDetour: const NodeLink(tag: 'g1')),
        rawBody: 'vless://11111111-1111-1111-1111-111111111111'
            '@198.51.100.1:443?type=ws&security=tls#S1',
      )),
      ContainerEntry(FolderServers(
        id: 'F1',
        name: 'Work',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults
            .copyWith(overrideDetour: const NodeLink(tag: 'g1')),
      )),
      ChainEntry(const SourceChain(
          tag: 'c1', hops: [NodeLink(tag: 'g1'), NodeLink(tag: 'a'), NodeLink(tag: 'b')])),
      GroupEntry(const LinkGroup(tag: 'g1')),
    ]);
    await SettingsStorage.saveRouteFinal('g1');
    final impact = await SettingsStorage.linkGroupDeleteImpact('g1');
    expect(impact.routeFinal, isTrue);
    // Носитель-одиночка без разобранных узлов безымянен и не называется.
    expect(impact.detours, ['Work']);
    expect(impact.rules, isEmpty);
    final r = await SettingsStorage.removeLinkGroup('g1');
    expect(r.detours, 2);
    expect(r.positions, 1);
    expect(r.chains, ['c1']);
    expect(r.rules, 1);
    expect(await SettingsStorage.getRouteFinal(), 'vpn-1');
    final entries = await SettingsStorage.getSourceEntries();
    expect(entries.whereType<GroupEntry>(), isEmpty);
    for (final e in entries.whereType<ContainerEntry>()) {
      expect(e.list.detourPolicy.overrideDetour, NodeLink.none);
    }
    expect(entries.whereType<ChainEntry>().single.chain.hops,
        const [NodeLink(tag: 'a'), NodeLink(tag: 'b')]);
  });
}
