// ignore_for_file: depend_on_referenced_packages

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/error_humanize.dart';
import 'package:lxbox/services/limited_get.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/subscription/http_cache.dart';
import 'package:lxbox/services/subscription/sources.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../parser/engine_test_setup.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
}

/// Задача 825 — предел размера ответа: считаются распакованные байты,
/// неудача оставляет прежние серверы.
void main() {
  setUpAll(loadEngineSections);

  test('decompressed bytes are counted, the text stays the same', () async {
    HttpOverrides.global = null; // настоящий клиент и сервер
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.autoCompress = true;
    server.listen((r) async {
      r.response.headers.contentType = ContentType.text;
      r.response.add(Uint8List(100000));
      try {
        await r.response.close();
      } catch (_) {
        // клиент оборвал загрузку
      }
    });
    addTearDown(() => server.close(force: true));
    final url = Uri.parse('http://127.0.0.1:${server.port}/');
    final client = http.Client();
    addTearDown(client.close);
    final ok = await limitedGet(client, url, maxBytes: 100000);
    expect(ok.bodyBytes, hasLength(100000));
    expect(ok.headers['content-type'], startsWith('text/plain'));
    await expectLater(limitedGet(client, url, maxBytes: 99999),
        throwsA(isA<ResponseTooLargeException>()));
  });

  test('a subscription over the limit: one request, old servers stay',
      () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final tmp = await Directory.systemTemp.createTemp('lxbox_limit_');
    addTearDown(() async {
      fetchBackoffsForTesting = null;
      try {
        await tmp.delete(recursive: true);
      } on FileSystemException {
        // AppLog пишет асинхронно
      }
    });
    PathProviderPlatform.instance = _FakePathProvider(tmp.path);
    SettingsStorage.resetCacheForTesting();
    fetchBackoffsForTesting = const [Duration.zero, Duration.zero];
    const url = 'https://example.com/sub';
    const body = 'vless://11111111-1111-1111-1111-111111111111@h.example:443'
        '?type=ws&security=tls#A\n';
    final c = SubscriptionController();
    await c.init();
    c.debugSetEntries([
      SubscriptionEntry(
          list: SubscriptionServers(
        id: 's1',
        name: 'S',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        url: url,
      )),
    ]);
    c.httpClientForTesting = MockClient((_) async => http.Response(body, 200));
    await c.refreshEntry(c.entries.single);
    await c.lastCacheSaveForTesting;
    expect(c.entries.single.list.nodes.single.tag, 'A');

    var requests = 0;
    final chunk = Uint8List(1024 * 1024);
    c.httpClientForTesting = MockClient.streaming((_, _) async {
      requests++;
      return http.StreamedResponse(
          Stream.fromIterable([for (var i = 0; i < 11; i++) chunk]), 200);
    });
    await c.refreshEntry(c.entries.single);
    expect(requests, 1);
    final list = c.entries.single.list as SubscriptionServers;
    expect(list.nodes.single.tag, 'A');
    expect(list.lastUpdateStatus, UpdateStatus.failed);
    expect(await HttpCache.loadBody(url), body);
    expect(humanizeError(const ResponseTooLargeException()).renderEn(),
        "The server's response is too large (over 10 MB)");
  });
}
