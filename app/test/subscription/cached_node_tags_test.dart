// ignore_for_file: depend_on_referenced_packages

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/subscription/cached_node_tags.dart';
import 'package:lxbox/services/subscription/http_cache.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../parser/engine_test_setup.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
}

/// Задача 790 (контракт 1.1.233) — имена узлов подписки для импорта бэкапа.
void main() {
  setUpAll(loadEngineSections);

  test('теги — из сохранённого ответа; ответа нет — подписки нет', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final dir = await Directory.systemTemp.createTemp('node_tags_');
    addTearDown(() => dir.delete(recursive: true));
    PathProviderPlatform.instance = _FakePathProvider(dir.path);
    SubscriptionServers sub(String url) => SubscriptionServers(
          id: url,
          name: 's',
          enabled: true,
          tagPrefix: 'P',
          detourPolicy: DetourPolicy.defaults,
          url: url,
        );
    const url = 'https://example-1.com/sub';
    await HttpCache.save(
        url,
        'vless://uuid-1@h1.example:443?type=ws&security=tls#DE\n'
        'vless://uuid-2@h2.example:443?type=ws&security=tls#DE\n',
        const {});

    expect(
        await cachedSubscriptionNodeTags(
            [sub(url), sub('https://example-2.com/sub')]),
        {
          url: {'DE', 'DE #2'},
        });
  });
}
