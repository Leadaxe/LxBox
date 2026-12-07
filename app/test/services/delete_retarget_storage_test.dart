import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/dns_ref.dart';
import 'package:lxbox/models/link_group.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/source_chain.dart';
import 'package:lxbox/models/source_entry.dart';
import 'package:lxbox/services/settings_storage.dart';

// Задача 783 — удаление Направления или группы из ссылок переводит правила,
// route_final и DNS-серверы на одну выбранную цель (по умолчанию vpn-1);
// ссылки на `<tag>-auto` — туда же. Detour, позиции цепочек, члены групп и
// опции других Направлений снимаются, как раньше.

void main() {
  late Directory tmp;
  const channel = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = await Directory.systemTemp.createTemp('lxbox_783_');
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

  DnsServerInline dns(String tag, String detour) => DnsServerInline(
        enabled: true,
        tag: tag,
        body: {'type': 'https', 'server': '1.1.1.1', 'detour': detour},
      );

  /// Направления vpn-1/vpn-2/vpn-3 (vpn-3 берёт vpn-2 опцией); правило на
  /// vpn-2 и правило на vpn-2-auto, route_final на vpn-2-auto, DNS на vpn-2,
  /// detour источника, позиция цепочки и член группы — на vpn-2.
  Future<void> seedOn(String target) async {
    // ignore: invalid_use_of_visible_for_testing_member
    await SettingsStorage.setDirections([
      const Direction(tag: 'vpn-1', label: 'Main'),
      const Direction(tag: 'vpn-2', label: 'Aux'),
      const Direction(tag: 'vpn-3', label: 'Third', include: ['vpn-2']),
    ]);
    await SettingsStorage.saveSourceEntries([
      ContainerEntry(FolderServers(
        id: 'F1',
        name: 'Work',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults
            .copyWith(overrideDetour: NodeLink(tag: target)),
      )),
      ChainEntry(SourceChain(
          tag: 'c1', hops: [NodeLink(tag: target), const NodeLink(tag: 'a')])),
      GroupEntry(LinkGroup(tag: 'g1', members: [
        GroupMember.direction(target),
        GroupMember.direction('vpn-1'),
      ])),
    ]);
    await SettingsStorage.saveCustomRules([
      CustomRuleTree.flat(name: 'r1', domains: const ['a.com'], outbound: target),
      CustomRuleTree.flat(
          name: 'r2', domains: const ['b.com'], outbound: '$target-auto'),
      CustomRuleTree.flat(name: 'r3', domains: const ['c.com'], outbound: 'vpn-1'),
    ]);
    await SettingsStorage.saveRouteFinal('$target-auto');
    await SettingsStorage.saveDnsServers([dns('doh', target), dns('keep', 'vpn-1')]);
  }

  Future<List<String>> outbounds() async =>
      [for (final r in await SettingsStorage.getCustomRules()) r.outbound];

  Future<List<Object?>> dnsDetours() async => [
        for (final s in await SettingsStorage.getDnsServers())
          (s as DnsServerInline).body['detour'],
      ];

  group('Направление', () {
    test('impact: что перейдёт на цель и что потеряет ссылку', () async {
      await seedOn('vpn-2');
      final i = await SettingsStorage.directionDeleteImpact('vpn-2');
      expect(i.rules, ['r1', 'r2']);
      expect(i.routeFinal, isTrue);
      expect(i.dnsServers, ['doh']);
      expect(i.detours, ['Work']);
      expect(i.chains, ['c1']);
      expect(i.groups, ['g1']);
      expect(i.includes, ['Third']);
    });

    test('без выбора — vpn-1, ссылки на -auto туда же', () async {
      await seedOn('vpn-2');
      // ignore: invalid_use_of_visible_for_testing_member
      final h = await SettingsStorage.deleteDirection('vpn-2');
      expect(h.rules, 3); // два правила + route_final
      expect(h.dnsServers, 1);
      expect(await outbounds(), ['vpn-1', 'vpn-1', 'vpn-1']);
      expect(await SettingsStorage.getRouteFinal(), 'vpn-1');
      expect(await dnsDetours(), ['vpn-1', 'vpn-1']);
    });

    test('выбранная цель: правила, route_final и DNS на неё; прочее снято',
        () async {
      await seedOn('vpn-2');
      // ignore: invalid_use_of_visible_for_testing_member
      final h = await SettingsStorage.deleteDirection('vpn-2', to: 'vpn-3');
      expect(h.rules, 3);
      expect(h.detours, 1);
      expect(h.includes, 1);
      expect(h.groups, ['g1']);
      expect(await outbounds(), ['vpn-3', 'vpn-3', 'vpn-1']);
      expect(await SettingsStorage.getRouteFinal(), 'vpn-3');
      expect(await dnsDetours(), ['vpn-3', 'vpn-1']);
      final lists = await SettingsStorage.getServerLists();
      expect(lists.single.detourPolicy.overrideDetour, NodeLink.none);
      final third = (await SettingsStorage.getDirections())
          .firstWhere((d) => d.tag == 'vpn-3');
      expect(third.include, isEmpty);
      expect((await SettingsStorage.getLinkGroups()).single.members,
          [GroupMember.direction('vpn-1')]);
    });

    test('цель вне пикера правила — ArgumentError, ничего не записано',
        () async {
      await seedOn('vpn-2');
      for (final bad in ['vpn-2', 'vpn-2-auto', 'ghost', '']) {
        await expectLater(
          // ignore: invalid_use_of_visible_for_testing_member
          SettingsStorage.deleteDirection('vpn-2', to: bad),
          throwsArgumentError,
        );
      }
      expect((await SettingsStorage.getDirections()).map((d) => d.tag),
          ['vpn-1', 'vpn-2', 'vpn-3']);
      expect(await SettingsStorage.getRouteFinal(), 'vpn-2-auto');
    });

    test('deleteReplacementTags: правило-цели без самого и его -auto', () {
      final tags = deleteReplacementTags(const [
        Direction(tag: 'vpn-1', label: 'Main'),
        Direction(tag: 'vpn-2', label: 'Aux'),
        Direction(tag: 'off', label: 'Off', enabled: false),
      ], 'vpn-2');
      expect(tags, ['direct-out', 'vpn-1']);
    });
  });

  group('группа из ссылок', () {
    Future<void> seedGroup() async {
      // ignore: invalid_use_of_visible_for_testing_member
      await SettingsStorage.setDirections([
        const Direction(tag: 'vpn-1', label: 'Main'),
        const Direction(tag: 'vpn-2', label: 'Aux'),
      ]);
      await SettingsStorage.saveSourceEntries([
        GroupEntry(const LinkGroup(tag: 'g1')),
      ]);
      // Цели, которые UI не предлагает, но приносит импорт бэкапа.
      await SettingsStorage.saveCustomRules([
        CustomRuleTree.flat(name: 'r1', domains: const ['a.com'], outbound: 'g1'),
      ]);
      await SettingsStorage.saveRouteFinal('g1');
      await SettingsStorage.saveDnsServers([dns('doh', 'g1')]);
    }

    test('impact называет правила, route_final и DNS', () async {
      await seedGroup();
      final i = await SettingsStorage.linkGroupDeleteImpact('g1');
      expect(i.rules, ['r1']);
      expect(i.routeFinal, isTrue);
      expect(i.dnsServers, ['doh']);
    });

    test('без выбора — vpn-1, висячих целей нет', () async {
      await seedGroup();
      final r = await SettingsStorage.removeLinkGroup('g1');
      expect(r.rules, 2);
      expect(r.dnsServers, 1);
      expect(await outbounds(), ['vpn-1']);
      expect(await SettingsStorage.getRouteFinal(), 'vpn-1');
      expect(await dnsDetours(), ['vpn-1']);
    });

    test('выбранная цель', () async {
      await seedGroup();
      await SettingsStorage.removeLinkGroup('g1', to: 'direct-out');
      expect(await outbounds(), ['direct-out']);
      expect(await SettingsStorage.getRouteFinal(), 'direct-out');
      expect(await dnsDetours(), ['direct-out']);
      expect(await SettingsStorage.getLinkGroups(), isEmpty);
    });

    test('цель вне пикера правила — ArgumentError, группа на месте', () async {
      await seedGroup();
      await expectLater(
          SettingsStorage.removeLinkGroup('g1', to: 'g1'), throwsArgumentError);
      expect((await SettingsStorage.getLinkGroups()).single.tag, 'g1');
    });
  });

  // Задача 790 — цепочка и одиночный сервер как цель правила и DNS.
  group('цепочка (задача 790)', () {
    Future<void> seedChain() async {
      // ignore: invalid_use_of_visible_for_testing_member
      await SettingsStorage.setDirections([
        const Direction(tag: 'vpn-1', label: 'Main'),
        const Direction(tag: 'vpn-2', label: 'Aux'),
      ]);
      await SettingsStorage.saveSourceEntries([
        ChainEntry(SourceChain(
            tag: 'c1',
            hops: const [NodeLink(tag: 'a'), NodeLink(tag: 'b')])),
      ]);
      await SettingsStorage.saveCustomRules([
        CustomRuleTree.flat(name: 'r1', domains: const ['a.com'], outbound: 'c1'),
        CustomRuleTree.flat(
            name: 'r2', domains: const ['b.com'], outbound: 'vpn-1'),
      ]);
      await SettingsStorage.saveDnsServers([dns('doh', 'c1')]);
    }

    test('impact называет правила и DNS на цепочке', () async {
      await seedChain();
      final i = await SettingsStorage.outboundRefImpact(['c1']);
      expect(i.rules, ['r1']);
      expect(i.routeFinal, isFalse);
      expect(i.dnsServers, ['doh']);
    });

    test('удаление переводит правила и DNS на выбранную цель', () async {
      await seedChain();
      await SettingsStorage.deleteChain('c1', to: 'vpn-2');
      expect(await SettingsStorage.getChains(), isEmpty);
      expect(await outbounds(), ['vpn-2', 'vpn-1']);
      expect(await dnsDetours(), ['vpn-2']);
    });

    test('без выбора — vpn-1; недопустимая цель — ничего не записано',
        () async {
      await seedChain();
      await expectLater(SettingsStorage.deleteChain('c1', to: 'block'),
          throwsArgumentError);
      expect((await SettingsStorage.getChains()).single.tag, 'c1');
      await SettingsStorage.deleteChain('c1');
      expect(await outbounds(), ['vpn-1', 'vpn-1']);
    });

    test('retargetOutboundRefs — переименование сервера', () async {
      await seedChain();
      await SettingsStorage.retargetOutboundRefs({'c1': 'NL'});
      expect(await outbounds(), ['NL', 'vpn-1']);
      expect(await dnsDetours(), ['NL']);
    });
  });
}
