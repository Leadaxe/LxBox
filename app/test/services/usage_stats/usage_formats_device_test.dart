// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/parser/body_decoder.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/subscription/sources.dart';
import 'package:lxbox/services/usage_stats/usage_device.dart';
import 'package:lxbox/services/usage_stats/usage_dictionary.dart';
import 'package:lxbox/services/usage_stats/usage_formats.dart';
import 'package:lxbox/services/usage_stats/usage_report.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../../parser/engine_test_setup.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.tempRoot);
  final String tempRoot;
  @override
  Future<String?> getApplicationSupportPath() async => '$tempRoot/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$tempRoot/docs';
}

/// Статистика использования — вид ответа подписки (701–705) и устройство
/// (954–957).
void main() {
  setUpAll(loadEngineSections);

  final dict =
      UsageDictionary.parse(File(kUsageDictionaryAsset).readAsStringSync());
  const ctx = UsageReportContext(
      version: '2.28.0', channel: 'github', sdk: 35, lang: 'en');

  const urlMarker = 'zqxsuburlmarker';
  const nameMarker = 'zqxsubnamemarker';
  const linksBody =
      'vless://uuid-1@h1.example:443?type=ws&security=tls#$nameMarker\n'
      'vless://uuid-2@h2.example:443?type=ws&security=tls#A2\n';

  group('format of the answer', () {
    test('links, sing-box JSON and Xray JSON; anything else has no format',
        () {
      expect(usageFormatOf(decode(linksBody)), UsageSubFormat.links);
      expect(
          usageFormatOf(decode(
              '{"outbounds":[{"type":"vless","tag":"a","server":"h.example",'
              '"server_port":443,"uuid":"u"}]}')),
          UsageSubFormat.singbox);
      expect(
          usageFormatOf(decode(
              '{"outbounds":[{"protocol":"vless","settings":{}}]}')),
          UsageSubFormat.xray);
      expect(usageFormatOf(decode('{"proxies":[]}')), isNull);
      expect(
          usageFormatOf(decode('[Interface]\nPrivateKey = x\n'
              'Address = 10.0.0.2/32\n[Peer]\nPublicKey = y\n'
              'Endpoint = h.example:51820\nAllowedIPs = 0.0.0.0/0\n')),
          isNull);
    });

    test('only subscriptions of the current list count', () {
      final f = subscriptionFormatFeatures(
          {'a': 'uri', 'gone': 'xray', 'b': 'singbox'}, ['a', 'b', 'c']);
      expect(f, {701: 1, 702: 1, 703: 0});
      expect(subscriptionFormatFeatures({}, ['a']), {701: 0, 702: 0, 703: 0});
    });

    test('public list: address equal to a list of a loaded manifest', () {
      expect(usagePublicListInUse(['https://x/a'], const []), 0);
      expect(usagePublicListInUse(['https://x/a'], ['https://x/b']), 0);
      expect(usagePublicListInUse(['https://x/a '], ['https://x/a']), 1);
    });
  });

  group('the subscription controller', () {
    late Directory tempDir;
    late Directory statsDir;

    SubscriptionServers sub(String id, String url) => SubscriptionServers(
          id: id,
          name: '$nameMarker-$id',
          enabled: true,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
          url: url,
        );

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      tempDir = await Directory.systemTemp.createTemp('usage_formats_');
      await Directory('${tempDir.path}/docs').create();
      await Directory('${tempDir.path}/support').create();
      statsDir = Directory('${tempDir.path}/no_backup/usage_stats');
      UsageFormatStore.dirOverrideForTesting = statsDir;
      PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
      SettingsStorage.resetCacheForTesting();
      fetchBackoffsForTesting = const [Duration.zero, Duration.zero];
    });

    tearDown(() async {
      fetchBackoffsForTesting = null;
      UsageFormatStore.dirOverrideForTesting = null;
      try {
        if (tempDir.existsSync()) await tempDir.delete(recursive: true);
      } on FileSystemException {
        // ignore
      }
    });

    Future<Map<String, String>> stored() async {
      await UsageFormatStore.lastWriteForTesting;
      return UsageFormatStore(statsDir).read();
    }

    test('an update remembers the format, a deletion forgets it; '
        'a subscription never updated has none', () async {
      await SettingsStorage.saveServerLists([
        sub('s1', 'https://$urlMarker.example/a'),
        sub('s2', 'https://$urlMarker.example/b'),
      ]);
      final c = SubscriptionController();
      await c.init();
      await c.rehydrationDone;
      c.httpClientForTesting = MockClient((req) async =>
          req.url.path == '/a'
              ? http.Response(linksBody, 200)
              : http.Response('<html>stub</html>', 200));

      expect(await c.refreshEntry(c.entries[0]), isTrue);
      expect(await c.refreshEntry(c.entries[1]), isFalse);

      expect(await stored(), {'s1': 'uri'},
          reason: 'failed update of s2 gives it no format');
      final text = File('${statsDir.path}/$kUsageFormatsFile').readAsStringSync();
      expect(text, isNot(contains(urlMarker)));
      expect(text, isNot(contains(nameMarker)));
      expect(text, isNot(contains('example')));

      final ids = c.entries.map((e) => e.list.id).toList();
      final report = buildUsageReport(
        dictionary: dict,
        context: ctx,
        days: const [],
        features: subscriptionFormatFeatures(await stored(), ids),
      );
      expect((report['f'] as Map)['701'], 1);
      expect((report['f'] as Map).containsKey('702'), isFalse);
      final json = jsonEncode(report);
      expect(json, isNot(contains(urlMarker)));
      expect(json, isNot(contains(nameMarker)));

      await c.removeAt(0);
      expect(await stored(), isEmpty);
    });

    test('without the stats directory an update still succeeds and '
        'writes nothing', () async {
      UsageFormatStore.dirOverrideForTesting = null;
      await SettingsStorage.saveServerLists(
          [sub('s1', 'https://$urlMarker.example/a')]);
      final c = SubscriptionController();
      await c.init();
      await c.rehydrationDone;
      c.httpClientForTesting =
          MockClient((req) async => http.Response(linksBody, 200));

      expect(await c.refreshEntry(c.entries.single), isTrue);
      await UsageFormatStore.lastWriteForTesting;
      expect(File('${statsDir.path}/$kUsageFormatsFile').existsSync(), isFalse);
      expect(
          (c.entries.single.list as SubscriptionServers).lastUpdateStatus,
          UpdateStatus.ok);
    });
  });

  group('device', () {
    const gib = 1024 * 1024 * 1024;

    test('memory: whole GB rounded up, buckets on their borders', () {
      final e = dict[955]!;
      int bucket(int bytes) =>
          encodeValue(e, usageMemoryGb(total: bytes)!).toInt();
      expect(bucket((1.8 * gib).round()), 1);
      expect(bucket(2 * gib), 1);
      expect(bucket(2 * gib + 1), 3);
      expect(bucket((3.6 * gib).round()), 3);
      expect(bucket(4 * gib), 3);
      expect(bucket(4 * gib + 1), 5);
      expect(bucket((7.4 * gib).round()), 5);
      expect(bucket(8 * gib), 5);
      expect(bucket(8 * gib + 1), 9);
      expect(usageMemoryGb(total: (7.4 * gib).round(), advertised: 12000000000),
          12);
      expect(usageMemoryGb(), isNull);
      expect(usageMemoryGb(total: 0), isNull);
    });

    test('kind: TV, tablet from 600 dp, otherwise phone', () {
      expect(usageDeviceFeatures({'tv': true, 'smallestWidthDp': 960})[954], 2);
      expect(usageDeviceFeatures({'tv': false, 'smallestWidthDp': 600})[954], 1);
      expect(usageDeviceFeatures({'tv': false, 'smallestWidthDp': 599})[954], 0);
    });

    test('a value the system did not give is not sent at all', () {
      expect(usageDeviceFeatures(null), isEmpty);
      final f = usageDeviceFeatures({
        'tv': false,
        'smallestWidthDp': 411,
        'memTotal': 6 * gib,
        'batteryUnrestricted': true,
      });
      expect(f.containsKey(957), isFalse);
      final report = buildUsageReport(
          dictionary: dict, context: ctx, days: const [], features: f);
      final sent = report['f'] as Map;
      expect(sent['954'], 0);
      expect(sent['955'], 5);
      expect(sent['956'], 1);
      expect(sent.containsKey('957'), isFalse);

      final none = buildUsageReport(
          dictionary: dict,
          context: ctx,
          days: const [],
          features: usageDeviceFeatures(const {}));
      for (final n in ['954', '955', '956', '957']) {
        expect((none['f'] as Map).containsKey(n), isFalse, reason: n);
      }
      expect(
          (buildUsageReport(
                  dictionary: dict,
                  context: ctx,
                  days: const [],
                  features: usageDeviceFeatures({'alwaysOn': true}))['f']
              as Map)['957'],
          1);
    });
  });
}
