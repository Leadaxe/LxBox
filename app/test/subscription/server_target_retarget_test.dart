// ignore_for_file: depend_on_referenced_packages

// Задача 790 — правило и DNS-сервер, ведущие на одиночный сервер, идут за
// ним при переименовании (`updateConnectionAt`) и переходят на цель замены
// при удалении (`removeAt(to:)`).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/dns_ref.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/parser/uri_parsers.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/tag_resolver.dart';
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

void main() {
  setUpAll(loadEngineSections);

  late Directory tempDir;
  const uriA = 'vless://u@h.example:443?type=ws&security=tls&sni=x#Alpha';
  const uriB = 'vless://u@h.example:443?type=ws&security=tls&sni=x#Beta';

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('server_target_790_');
    await Directory('${tempDir.path}/docs').create();
    await Directory('${tempDir.path}/support').create();
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
  });

  tearDown(() async {
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  Future<SubscriptionController> seeded() async {
    // ignore: invalid_use_of_visible_for_testing_member
    await SettingsStorage.setDirections([
      const Direction(tag: 'vpn-1', label: 'Main'),
      const Direction(tag: 'vpn-2', label: 'Aux'),
    ]);
    final c = SubscriptionController();
    await c.init();
    final srv = UserServer(
      id: 'u1',
      name: '',
      enabled: true,
      tagPrefix: '',
      detourPolicy: DetourPolicy.defaults,
      rawBody: uriA,
      nodes: [parseUri(uriA)!],
    );
    await c.addUserServer(srv);
    // Финальный тег — с префиксом записи, который проставляет добавление.
    final tag = (await c.serverTargetTagsAt(0)).single;
    await SettingsStorage.saveCustomRules([
      CustomRuleTree.flat(name: 'r1', domains: const ['a.com'], outbound: tag),
    ]);
    await SettingsStorage.saveDnsServers([
      DnsServerInline(
        enabled: true,
        tag: 'doh',
        body: {'type': 'https', 'server': '1.1.1.1', 'detour': tag},
      ),
    ]);
    return c;
  }

  String finalTag(SubscriptionController c) {
    final list = c.entries.single.list;
    return TagResolver.displayTag(list.tagPrefix, list.nodes.single.tag);
  }

  Future<String> ruleTarget() async =>
      (await SettingsStorage.getCustomRules()).single.outbound;
  Future<Object?> dnsDetour() async =>
      ((await SettingsStorage.getDnsServers()).single as DnsServerInline)
          .body['detour'];

  test('цели сервера — его финальный тег (префикс записи + тег)', () async {
    final c = await seeded();
    expect(await c.serverTargetTagsAt(0), [finalTag(c)]);
  });

  test('переименование ведёт правило и DNS за сервером', () async {
    final c = await seeded();
    expect(await c.updateConnectionAt(0, [uriB]), isNull);
    final want = finalTag(c);
    expect(want, contains('Beta'));
    expect(await ruleTarget(), want);
    expect(await dnsDetour(), want);
  });

  test('переименование выключенного ведёт правило и DNS за сервером', () async {
    final c = await seeded();
    await c.toggleAt(0);
    expect(await c.updateConnectionAt(0, [uriB]), isNull);
    expect(c.entries.single.enabled, isFalse);
    await c.toggleAt(0);
    final want = finalTag(c);
    expect(want, contains('Beta'));
    expect(await ruleTarget(), want);
    expect(await dnsDetour(), want);
  });

  test('удаление переводит правило и DNS на выбранную цель', () async {
    final c = await seeded();
    await c.removeAt(0, to: 'vpn-2');
    expect(c.entries, isEmpty);
    expect(await ruleTarget(), 'vpn-2');
    expect(await dnsDetour(), 'vpn-2');
  });

  group('сервер папки', () {
    Future<SubscriptionController> inFolder() async {
      final c = await seeded();
      await c.addFolder('F');
      expect(await c.moveServerToFolder(0, 1), isNull);
      return c;
    }

    test('перенос в папку, переименование, префикс, вынос — правило и DNS '
        'идут за ним', () async {
      final c = await inFolder();
      expect(c.entries.single.list, isA<FolderServers>());
      expect(await ruleTarget(), 'Alpha');
      expect(await c.updateMemberAt(0, 0, uriB), isNull);
      expect(await ruleTarget(), 'Beta');
      final entry = c.entries.single..tagPrefix = 'W';
      await c.relinkServerTagPrefix(entry, '');
      expect(await ruleTarget(), 'W Beta');
      expect(await dnsDetour(), 'W Beta');
      await c.ungroupMemberAt(0, 0);
      expect(await ruleTarget(), 'Beta');
      expect(await dnsDetour(), 'Beta');
    });

    test('удаление сервера, нескольких и папки — на цель замены', () async {
      final removes = <Future<void> Function(SubscriptionController)>[
        (c) => c.removeMemberAt(0, 0, to: 'vpn-2'),
        (c) => c.removeMembersAt(0, {0}, to: 'vpn-2'),
        (c) => c.deleteFolderAt(0, keepServers: false, to: 'vpn-2'),
      ];
      for (final remove in removes) {
        SettingsStorage.resetCacheForTesting();
        await Directory('${tempDir.path}/docs').delete(recursive: true);
        await Directory('${tempDir.path}/docs').create();
        final c = await inFolder();
        expect(await c.serverTargetTagsAt(0), ['Alpha']);
        await remove(c);
        expect(await ruleTarget(), 'vpn-2');
        expect(await dnsDetour(), 'vpn-2');
      }
    });

    test('роспуск папки с сохранением серверов — правило остаётся на сервере',
        () async {
      final c = await inFolder();
      final entry = c.entries.single..tagPrefix = 'W';
      await c.relinkServerTagPrefix(entry, '');
      await c.deleteFolderAt(0, keepServers: true);
      expect(await ruleTarget(), 'Alpha');
    });

    test('недопустимая цель замены — сервер цел', () async {
      final c = await inFolder();
      await expectLater(
          c.removeMemberAt(0, 0, to: 'block'), throwsArgumentError);
      expect((c.entries.single.list as FolderServers).members, hasLength(1));
      expect(await ruleTarget(), 'Alpha');
    });
  });

  test('недопустимая цель — ничего не удалено', () async {
    final c = await seeded();
    await expectLater(c.removeAt(0, to: 'block'), throwsArgumentError);
    expect(c.entries, hasLength(1));
    expect(await ruleTarget(), (await c.serverTargetTagsAt(0)).single);
  });
}
