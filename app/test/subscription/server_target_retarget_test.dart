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

  test('недопустимая цель — ничего не удалено', () async {
    final c = await seeded();
    await expectLater(c.removeAt(0, to: 'block'), throwsArgumentError);
    expect(c.entries, hasLength(1));
    expect(await ruleTarget(), (await c.serverTargetTagsAt(0)).single);
  });
}
