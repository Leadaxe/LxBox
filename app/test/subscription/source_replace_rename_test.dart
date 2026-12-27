import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/codec/source_record.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/dns_ref.dart';
import 'package:lxbox/models/link_group.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/source_chain.dart';
import 'package:lxbox/models/source_replace.dart';
import 'package:lxbox/services/settings_storage.dart';

import '../parser/engine_test_setup.dart';

/// Задача 820 — переименование группы подписки или папки (`replace.tag`)
/// переписывает все виды ссылок на неё (NODE_LINK §6).
void main() {
  setUpAll(loadEngineSections);

  late Directory tmp;
  const channel = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = await Directory.systemTemp.createTemp('lxbox_820_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => tmp.path);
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

  const old = NodeLink(tag: 'Old');
  String raw(String name) =>
      'vless://u-$name@h.com:443?type=ws&security=tls#$name';

  ServerList source(String kind, String id, SourceReplace? r) =>
      kind == 'folder'
          ? FolderServers(
              id: id,
              name: id,
              enabled: true,
              tagPrefix: '',
              detourPolicy: DetourPolicy.defaults,
              replace: r)
          : SubscriptionServers(
              id: id,
              name: id,
              enabled: true,
              tagPrefix: '',
              detourPolicy: DetourPolicy.defaults,
              url: 'https://example.com/$id',
              replace: r);

  /// Источник `S` со свёрткой [replace] и по ссылке каждого вида на `Old`;
  /// второе правило — на `Old-auto`.
  Future<SubscriptionController> boot(String kind, SourceReplace replace,
      {List<ServerList> extra = const [],
      List<Direction> directions = const []}) async {
    final carrier = FolderServers(
      id: 'C',
      name: 'C',
      enabled: true,
      tagPrefix: '',
      detourPolicy: DetourPolicy.defaults.copyWith(overrideDetour: old),
      members: [
        FolderMember(raw: raw('m'), detour: old, handshakeDetour: old),
      ],
    );
    await File('${tmp.path}/lxbox_settings.json').writeAsString(jsonEncode({
      'storage_version': 1,
      'directions_migrated': true,
      'directions': [
        const Direction(tag: 'vpn-1', label: 'Main').toJson(),
        const Direction(
                tag: 'vpn-2',
                label: 'Aux',
                include: ['vpn-1', 'Old'],
                defaultFilter: r'^Old$')
            .toJson(),
        for (final d in directions) d.toJson(),
      ],
      'sources': [
        for (final l in [source(kind, 'S', replace), carrier, ...extra])
          sourceToRecord(l),
      ],
    }));
    SettingsStorage.resetCacheForTesting();
    await SettingsStorage.addChain(tag: 'c1');
    await SettingsStorage.updateChain(
        const SourceChain(tag: 'c1', hops: [old, NodeLink(tag: 'a')]));
    await SettingsStorage.addLinkGroup(
        const LinkGroup(tag: 'g1', members: [GroupMember.node(old)]));
    await SettingsStorage.saveCustomRules([
      CustomRuleTree.flat(name: 'r1', domains: const ['a.com'], outbound: 'Old'),
      CustomRuleTree.flat(
          name: 'r2', domains: const ['b.com'], outbound: 'Old-auto'),
      CustomRulePreset(
          name: 'p', presetId: 'ads', varsValues: const {'outbound': 'Old'}),
    ]);
    await SettingsStorage.saveRouteFinal('Old');
    await SettingsStorage.saveDnsServers(const [
      DnsServerInline(enabled: true, tag: 'doh', body: {
        'type': 'https',
        'server': '1.1.1.1',
        'detour': 'Old',
      }),
      DnsServerTemplate(
          enabled: true, tag: 'tpl', varValues: {'outbound': 'Old'}),
    ]);
    final ctrl = SubscriptionController();
    addTearDown(ctrl.dispose);
    await ctrl.init();
    await ctrl.rehydrationDone;
    return ctrl;
  }

  SubscriptionEntry entryOf(SubscriptionController c, String id) =>
      c.entries.firstWhere((e) => e.list.id == id);

  /// Все ссылки, как они лежат на диске.
  Future<Map<String, String>> refs() async {
    SettingsStorage.resetCacheForTesting();
    final d = (await SettingsStorage.getDirections())
        .firstWhere((d) => d.tag == 'vpn-2');
    final rules = await SettingsStorage.getCustomRules();
    final lists = await SettingsStorage.getServerLists();
    final c = lists.firstWhere((l) => l.id == 'C') as FolderServers;
    final dns = (await SettingsStorage.getDnsServers())
        .whereType<DnsServerInline>()
        .firstWhere((s) => s.tag == 'doh');
    return {
      'include': d.include.join(','),
      'default': d.defaultFilter,
      'rule': rules[0].outbound,
      'rule-auto': rules[1].outbound,
      'preset': rules[2].varsValues['outbound'] ?? '',
      'dns template': (await SettingsStorage.getDnsServers())
              .whereType<DnsServerTemplate>()
              .firstWhere((s) => s.tag == 'tpl')
              .varValues['outbound'] ??
          '',
      'final': await SettingsStorage.getRouteFinal(),
      'dns': '${dns.body['detour']}',
      'source detour': c.detourPolicy.overrideDetour.tag,
      'node detour': c.members.single.detour.tag,
      'handshake': c.members.single.handshakeDetour.tag,
      'hop': (await SettingsStorage.getChains()).single.hops.first.tag,
      'group':
          (await SettingsStorage.getLinkGroups()).single.members.single.link.tag,
    };
  }

  Map<String, String> all(String name, {required String auto}) => {
        'include': 'vpn-1,$name',
        'default': '^$name\$',
        'rule': name,
        'rule-auto': auto,
        'preset': name,
        'dns template': name,
        'final': name,
        'dns': name,
        'source detour': name,
        'node detour': name,
        'handshake': name,
        'hop': name,
        'group': name,
      };

  SourceReplace r(String tag, [ReplaceMode mode = ReplaceMode.both]) =>
      SourceReplace(mode: mode, tag: tag);

  for (final kind in ['subscription', 'folder']) {
    test('$kind: каждый вид ссылки идёт за новым именем', () async {
      final c = await boot(kind, r('Old'));
      await c.setSourceReplace(entryOf(c, 'S'), r('New'));
      expect(await refs(), all('New', auto: 'New-auto'));
      // Зеркало контроллера: следующая запись не возвращает старое имя.
      await c.persistSources();
      expect(await refs(), all('New', auto: 'New-auto'));
    });
  }

  test('-auto переписывается, только если Both и до, и после', () async {
    for (final (before, after) in [
      (ReplaceMode.both, ReplaceMode.manual),
      (ReplaceMode.auto, ReplaceMode.both),
      (ReplaceMode.manual, ReplaceMode.manual),
    ]) {
      final c = await boot('folder', r('Old', before));
      await c.setSourceReplace(entryOf(c, 'S'), r('New', after));
      expect(await refs(), all('New', auto: 'Old-auto'),
          reason: '$before → $after');
    }
  });

  // 790 (27.12.2026): правила идут на цель замены, а не в никуда.
  test('снятие свёртки: правила — на цель замены, галка снята', () async {
    final c = await boot('folder', r('Old'));
    await c.setSourceReplace(entryOf(c, 'S'), null, to: 'vpn-2');
    expect({for (final x in await SettingsStorage.getCustomRules()) x.outbound},
        isNot(anyElement(startsWith('Old'))));
    final dirs = await SettingsStorage.getDirections();
    expect(dirs.firstWhere((d) => d.tag == 'vpn-2').include, ['vpn-1']);
    expect(entryOf(c, 'S').replace, isNull);
  });

  test('смена режима и пустое имя ссылок не меняют', () async {
    for (final next in [r('Old', ReplaceMode.manual), r('  ')]) {
      final c = await boot('folder', r('Old'));
      await c.setSourceReplace(entryOf(c, 'S'), next);
      expect(await refs(), all('Old', auto: 'Old-auto'), reason: '$next');
      expect(entryOf(c, 'S').replace, next);
    }
  });

  test('прежнее имя носит группа другого источника — ссылки остаются ей',
      () async {
    final c = await boot('folder', r('Old'),
        extra: [source('subscription', 'T', r('Old'))]);
    await c.setSourceReplace(entryOf(c, 'S'), r('New'));
    expect(await refs(), all('Old', auto: 'Old-auto'));
    expect(entryOf(c, 'T').replace, r('Old'));
  });

  test('новое имя занято — ссылки на чужую цель не уходят', () async {
    for (final taken in ['vpn-2', 'c1', 'g1', 'Busy', 'direct-out']) {
      final c = await boot('folder', r('Old'),
          extra: [source('subscription', 'T', r('Busy'))]);
      await c.setSourceReplace(entryOf(c, 'S'), r(taken));
      expect(await refs(), all('Old', auto: 'Old-auto'), reason: taken);
    }
  });
}
