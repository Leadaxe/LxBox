import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/codec/source_record.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/dns_ref.dart';
import 'package:lxbox/models/import_rule.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/ui_msg.dart';
import 'package:lxbox/services/folder_find_replace.dart';
import 'package:lxbox/services/node_link_address.dart';
import 'package:lxbox/services/server_names.dart';
import 'package:lxbox/services/settings_storage.dart';

import '../parser/engine_test_setup.dart';
import '../services/folder_rule_helper.dart';

/// NODE_LINK §3 (контракт 1.1.234) — финальное имя своего сервера одно на всех:
/// занятое при сохранении не пишется, добавленный сразу получает свободное.
void main() {
  setUpAll(loadEngineSections);

  late Directory tmp;
  const channel = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = await Directory.systemTemp.createTemp('lxbox_names_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => tmp.path);
    SettingsStorage.resetCacheForTesting();
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    try {
      if (tmp.existsSync()) await tmp.delete(recursive: true);
    } catch (_) {}
  });

  String raw(String name, {String host = 'h.example'}) =>
      'vless://11111111-1111-4111-8111-111111111111@$host:443?type=ws&security=tls#$name';

  List<NodeSpec> nodesOf(String text) =>
      containerNodes(FolderServers(
        id: 'x',
        name: '',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        members: [FolderMember(raw: text)],
      ));

  UserServer server(String id, String name) => UserServer(
        id: id,
        name: '',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        origin: UserSource.paste,
        rawBody: raw(name),
        nodes: nodesOf(raw(name)),
      );

  FolderServers folder(String id, String name, List<FolderMember> members,
          {String prefix = ''}) =>
      FolderServers(
        id: id,
        name: name,
        enabled: true,
        tagPrefix: prefix,
        detourPolicy: DetourPolicy.defaults,
        members: members,
      );

  FolderMember member(String name, {bool enabled = true, NodeLink? detour}) =>
      FolderMember(
          raw: raw(name),
          nameHint: name,
          enabled: enabled,
          detour: detour ?? NodeLink.none);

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

  List<String> names(SubscriptionController c) => [
        for (final e in c.entries)
          for (final n in containerNodes(e.list)) containerFinalForm(e.list, n.tag),
      ];

  /// То же после перезапуска: имена лежат в хранении, а не только в памяти.
  Future<List<String>> stored() async {
    SettingsStorage.resetCacheForTesting();
    final c = SubscriptionController();
    await c.init();
    await c.rehydrationDone;
    return names(c);
  }

  group('сохранение', () {
    test('имя сервера папки, выключенного тоже, занято для корневого',
        () async {
      final c = await boot([
        folder('f1', 'Work', [member('NL', enabled: false)]),
        server('s1', 'DE'),
      ]);
      final err = await c.updateConnectionAt(1, [raw('NL')]);
      expect(
          (err! as ServerNameTaken).holder,
          const ServerNameHolder('NL', ServerNameHolderKind.folder,
              folder: 'Work'));
      expect((err as ServerNameTaken).suggested, 'NL #2');
      expect(err.holderOf(' NL '), isNotNull);
      expect(err.holderOf('NL #2'), isNull);
      expect(names(c), ['NL', 'DE'], reason: 'запись не сохранилась');

      expect(await c.updateConnectionAt(1, [raw('NL')], nameHint: 'NL #2'),
          isNull);
      expect(await stored(), ['NL', 'NL #2']);
    });

    test('сверяется имя с префиксом папки', () async {
      final c = await boot([
        folder('f1', 'Work', [member('DE')], prefix: 'W'),
        server('s1', 'W NL'),
      ]);
      final err = await c.updateMemberAt(0, 0, raw('NL'));
      expect((err! as ServerNameTaken).holder,
          const ServerNameHolder('W NL', ServerNameHolderKind.server));
      expect((err as ServerNameTaken).suggested, 'NL #2');
      // Без префикса то же имя свободно.
      expect(await c.updateMemberAt(0, 0, raw('W NL')), isNull);
      expect(names(c), ['W W NL', 'W NL']);
    });

    test('Направление и служебный тег заняты; своё имя — нет', () async {
      final c = await boot([server('s1', 'DE')]);
      for (final name in ['vpn-1', 'direct-out']) {
        final err = await c.updateConnectionAt(0, [raw(name)]);
        expect((err! as ServerNameTaken).holder.kind, ServerNameHolderKind.root);
      }
      expect(await c.updateConnectionAt(0, [raw('DE', host: 'n.example')]),
          isNull);
    });

    test('имя, занятое и до правки, сверяется так же', () async {
      final c = await boot([server('s1', 'NL'), server('s2', 'NL')]);
      final err = await c.updateConnectionAt(1, [raw('NL', host: 'n.example')]);
      expect(err, isA<ServerNameTaken>());
    });
  });

  group('добавление', () {
    test('вставка ссылки, списка ссылок и JSON получает свободные имена',
        () async {
      final c = await boot([
        folder('f1', 'Work', [member('🇳🇱 NL')]),
      ]);
      await c.addFromInput(raw('🇳🇱 NL'));
      await c.addFromInput([
        raw('🇳🇱 NL', host: 'a.example'),
        raw('🇩🇪 DE'),
        raw('🇩🇪 DE', host: 'b.example'),
      ].join('\n'));
      await c.addFromInput(jsonEncode({
        'outbounds': [
          for (final (i, t) in ['🇫🇷 FR', '🇩🇪 DE'].indexed)
            {
              'type': 'trojan',
              'tag': t,
              'server': 'c$i.example',
              'server_port': 443,
              'password': 'demo',
            },
        ],
      }));
      const want = [
        '🇳🇱 NL', '🇳🇱 NL #2', '🇳🇱 NL #3', '🇩🇪 DE', '🇩🇪 DE #2', '🇫🇷 FR', '🇩🇪 DE #3', //
      ];
      expect(names(c), want);
      expect(await stored(), want);
    });

    test('в папку: суффикс не отбирает имя у соседа по вставке', () async {
      final c = await boot([server('s1', 'NL'), folder('f1', 'Work', [])]);
      expect(
          await c.addMembersToFolder(
              1, '${raw('NL')}\n${raw('NL #2', host: 'b.example')}'),
          isNull);
      expect(names(c), ['NL', 'NL #3', 'NL #2']);
    });

    test('копия папки: свои имена, ссылки внутри неё идут за ними', () async {
      final c = await boot([
        folder('f1', 'Work', [
          member('A'),
          member('B', detour: const NodeLink(folderId: 'f1', tag: 'A')),
        ]),
      ]);
      await c.duplicateFolderAt(0, 'Copy');
      expect(names(c), ['A', 'B', 'A #2', 'B #2']);
      final copy = c.entries[1].list as FolderServers;
      expect(copy.members[1].detour, NodeLink(folderId: copy.id, tag: 'A #2'));
      expect((c.entries[0].list as FolderServers).members[1].detour,
          const NodeLink(folderId: 'f1', tag: 'A'));
    });
  });

  group('перенос и замена', () {
    test('вынос из папки на занятое имя: правило идёт за сервером', () async {
      final c = await boot([
        folder('f1', 'Work', [member('NL')], prefix: 'W'),
        server('s1', 'NL'),
      ]);
      await SettingsStorage.saveCustomRules([
        CustomRuleTree.flat(name: 'r', domains: const ['x.example'], outbound: 'W NL'),
      ]);
      await c.ungroupMemberAt(0, 0);
      expect(names(c), ['NL #2', 'NL']);
      final rule = (await SettingsStorage.getCustomRules()).single;
      expect(rule.outbound, 'NL #2');
    });

    test('сервер в папку и роспуск папки', () async {
      final c = await boot([
        folder('f1', 'Work', [member('NL')], prefix: 'W'),
        server('s1', 'W NL'),
        server('s2', 'NL'),
      ]);
      expect(await c.moveServerToFolder(2, 0), isNull);
      expect(names(c), ['W NL', 'W NL #2', 'W NL']);
      await c.deleteFolderAt(0, keepServers: true);
      expect(names(c), ['NL', 'NL #2', 'W NL']);
    });

    test('Find & replace даёт свободные имена без окна', () async {
      final c = await boot([
        folder('f1', 'Work', [
          for (final n in ['old-NL', 'NLold-'])
            FolderMember(raw: 'vless://11111111-2222-3333-4444-555555555555@n.example:443?security=tls&sni=n.example#$n', nameHint: n),
        ]),
      ]);
      final plan = await c.applyFolderEdit(
          0,
          oneRule(
              action: ImportRuleAction.replace,
              targetField: 'tag',
              find: 'old-'));
      expect(plan!.changes, 2,
          reason: [for (final i in plan.items) '${i.status} ${i.reason}'].join('\n'));
      expect(names(c), ['NL', 'NL #2']);
    });

    // Ссылка, которую замена умеет переписать.
    String plain(String n) =>
        'vless://11111111-2222-3333-4444-555555555555@n.example:443?security=tls&sni=n.example#$n';

    test('Find & replace: план называет итоговые имена, записаны они же',
        () async {
      FolderMember m(String n) =>
          FolderMember(raw: plain(n), nameHint: n);
      final c = await boot([
        server('s1', 'ROOT2'),
        folder('f1', 'Work', [
          m('N3'),
          m('N4'),
          // Прежний ROOT2 #2 не правится и держит своё имя и свои ссылки.
          m('ROOT2 #2'),
          m('Entry')
              .copyWith(detour: const NodeLink(folderId: 'f1', tag: 'ROOT2 #2')),
          m('N5').copyWith(detour: const NodeLink(folderId: 'f1', tag: 'N4')),
        ]),
      ]);
      final at = c.entries.indexWhere((e) => e.list is FolderServers);
      final rules = oneRule(
          field: 'tag',
          op: ImportRuleOperator.matches,
          value: r'^N\d$',
          action: ImportRuleAction.replace,
          targetField: 'tag',
          replaceWith: 'ROOT2');
      final shown = planFolderEdit(
          c.entries[at].list as FolderServers, rules,
          names: await c.folderEditNames());
      expect([for (final i in shown.items) i.lines.single], [
        'tag: N3 → ROOT2 #3',
        'tag: N4 → ROOT2 #4',
        'tag: N5 → ROOT2 #5',
      ]);
      await c.applyFolderEdit(at, rules);
      final f = c.entries[at].list as FolderServers;
      expect([for (final m in f.members) m.node!.tag],
          ['ROOT2 #3', 'ROOT2 #4', 'ROOT2 #2', 'Entry', 'ROOT2 #5']);
      expect(f.members[3].detour, const NodeLink(folderId: 'f1', tag: 'ROOT2 #2'));
      expect(f.members[4].detour, const NodeLink(folderId: 'f1', tag: 'ROOT2 #4'));
    });

    test('Find & replace: старый тёзка при правке порта — имя видно в плане',
        () async {
      final c = await boot([
        server('s1', 'NL'),
        folder('f1', 'Work', [FolderMember(raw: plain('NL'), nameHint: 'NL')]),
      ]);
      final at = c.entries.indexWhere((e) => e.list is FolderServers);
      final rules = oneRule(
          action: ImportRuleAction.replace,
          targetField: 'server_port',
          replaceWith: '8443');
      final plan = planFolderEdit(c.entries[at].list as FolderServers, rules,
          names: await c.folderEditNames());
      expect(plan.items.single.lines,
          ['server_port: 443 → 8443', 'tag: NL → NL #2']);
      await c.applyFolderEdit(at, rules);
      expect((c.entries[at].list as FolderServers).members.single.node!.tag,
          'NL #2');
    });
  });

  group('смена префикса папки', () {
    Future<void> setPrefix(SubscriptionController c, int at, String to) async {
      final entry = c.entries[at];
      final was = entry.tagPrefix;
      entry.tagPrefix = to;
      await c.persistSources();
      await c.relinkServerTagPrefix(entry, was);
    }

    test('занятое вне папки имя, выключенным тоже, сменяется свободным; '
        'ссылки, правило и DNS идут следом, соседи прежние', () async {
      final c = await boot([
        folder('f0', 'Off', [member('X DE', enabled: false)]),
        folder('f1', 'Work', [
          member('DE'),
          member('DE #2'),
          member('NL'),
          member('Dep', detour: const NodeLink(folderId: 'f1', tag: 'DE')),
        ], prefix: 'W'),
        server('s1', 'Root').copyWith(
            detourPolicy: DetourPolicy.defaults.copyWith(
                useDetourServers: true,
                overrideDetour: const NodeLink(folderId: 'f1', tag: 'DE'))),
      ]);
      await SettingsStorage.saveCustomRules([
        for (final t in ['W DE', 'W NL'])
          CustomRuleTree.flat(name: t, domains: const ['x.example'], outbound: t),
      ]);
      await SettingsStorage.saveDnsServers([
        DnsServerInline(enabled: true, tag: 'doh', body: const {
          'type': 'https', 'server': '1.1.1.1', 'detour': 'W DE', //
        }),
      ]);

      await setPrefix(c, 1, 'X');

      const want = ['X DE', 'X DE #3', 'X DE #2', 'X NL', 'X Dep', 'Root'];
      expect(names(c), want);
      const link = NodeLink(folderId: 'f1', tag: 'DE #3');
      expect((c.entries[1].list as FolderServers).members[3].detour, link);
      expect(c.entries[2].list.detourPolicy.overrideDetour, link);
      expect([
        for (final r in await SettingsStorage.getCustomRules()) r.outbound,
      ], ['X DE #3', 'X NL']);
      final dns = (await SettingsStorage.getDnsServers()).single;
      expect((dns as DnsServerInline).body['detour'], 'X DE #3');
      expect(await stored(), want);
    });

    test('выключенный сервер папки тоже уступает имя, правило идёт за ним',
        () async {
      final c = await boot([
        server('s1', 'DE'),
        folder('f1', 'Work', [member('DE', enabled: false)], prefix: 'W'),
      ]);
      await SettingsStorage.saveCustomRules([
        CustomRuleTree.flat(
            name: 'r', domains: const ['x.example'], outbound: 'W DE'),
      ]);
      await setPrefix(c, 1, '');
      expect(await stored(), ['DE', 'DE #2']);
      expect((await SettingsStorage.getCustomRules()).single.outbound, 'DE #2');
    });

    test('тёзки внутри папки, чьё имя вне её свободно, остаются; '
        'без смены префикса имена не трогаются', () async {
      final c = await boot([
        server('s1', 'W NL'),
        folder('f1', 'Work', [member('DE'), member('DE'), member('NL')],
            prefix: 'W'),
      ]);
      await setPrefix(c, 1, 'W');
      expect(names(c), ['W NL', 'W DE', 'W DE', 'W NL']);
      await setPrefix(c, 1, 'X');
      expect(names(c), ['W NL', 'X DE', 'X DE', 'X NL']);
    });
  });
}
