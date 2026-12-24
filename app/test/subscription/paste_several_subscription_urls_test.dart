// ignore_for_file: depend_on_referenced_packages

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/subscription/sources.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../parser/engine_test_setup.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String tempRoot;
  _FakePathProvider(this.tempRoot);
  @override
  Future<String?> getApplicationSupportPath() async => '$tempRoot/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$tempRoot/docs';
}

/// Несколько адресов подписок одной вставкой в Add server: каждый — своя
/// подписка. Прежде весь текст уходил одним адресом
/// (`…/s1.txt%0Ahttp://…/s2.txt`), сервер отвечал 404. Ссылки узлов в той
/// же вставке — одна запись общим разбором списка, к подпискам не липнут.
void main() {
  setUpAll(loadEngineSections);

  late Directory tempDir;
  final requested = <String>[];

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('paste_subs_');
    await Directory('${tempDir.path}/docs').create();
    await Directory('${tempDir.path}/support').create();
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
    fetchBackoffsForTesting = const [Duration.zero, Duration.zero];
    requested.clear();
  });

  tearDown(() async {
    fetchBackoffsForTesting = null;
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  Future<SubscriptionController> boot() async {
    final c = SubscriptionController();
    await c.init();
    await c.rehydrationDone;
    c.httpClientForTesting = MockClient((req) async {
      requested.add(req.url.toString());
      final n = req.url.pathSegments.last;
      return http.Response(
          'vless://u-$n@$n.example:443?type=ws&security=tls#$n-node\n', 200);
    });
    return c;
  }

  test('две ссылки подписок — две подписки', () async {
    final c = await boot();
    await c.addFromInput('http://h.example/s1\nhttps://h.example/s2\n');
    final subs = c.entries.map((e) => e.list).whereType<SubscriptionServers>();
    expect([for (final s in subs) s.url],
        ['http://h.example/s1', 'https://h.example/s2']);
    expect(requested, ['http://h.example/s1', 'https://h.example/s2']);
    expect(c.entries.length, 2);
  });

  test('подписка и ссылки узлов — подписка отдельно, узлы одной записью',
      () async {
    final c = await boot();
    await c.addFromInput('vless://u1@a.example:443?type=ws&security=tls#A\n'
        'http://h.example/s1\n'
        'vless://u2@b.example:443?type=ws&security=tls#B');
    final subs =
        c.entries.map((e) => e.list).whereType<SubscriptionServers>().toList();
    final servers = c.entries.map((e) => e.list).whereType<UserServer>().toList();
    expect([for (final s in subs) s.url], ['http://h.example/s1']);
    expect(servers.length, 1);
    expect(servers.single.nodes.length, 2);
  });

  test('одна ссылка подписки — как раньше', () async {
    final c = await boot();
    await c.addFromInput('http://h.example/s1');
    expect(c.entries.length, 1);
    expect((c.entries.single.list as SubscriptionServers).url,
        'http://h.example/s1');
  });

  test('ссылка lxbox://sub/ (задача 819): имя остаётся после скачивания',
      () async {
    final c = await boot();
    await c.addFromInput('http://h.example/s1', subscriptionName: 'My VPN');
    expect((c.entries.single.list as SubscriptionServers).name, 'My VPN');
    expect(requested, ['http://h.example/s1']);
  });
}
