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
  const wgBody = '[Interface]\nPrivateKey = '
      'yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk=\n'
      'Address = 10.0.0.2/32\n[Peer]\n'
      'PublicKey = xTIBA5rboUvnH4htodjb6e697QjLERt1NAB4mZqp8Dg=\n'
      'Endpoint = h.example:51820\nAllowedIPs = 0.0.0.0/0\n';
  final ovpnBody =
      File('contract/corpus/body/ovpn/routes_ipv6.body').readAsStringSync();
  const clashYaml = 'port: 7890\nproxies:\n  - name: a\n    type: ss\n'
      '    server: h.example\n    port: 443\nproxy-groups: []\n';
  const linksBody =
      'vless://uuid-1@h1.example:443?type=ws&security=tls#$nameMarker\n'
      'vless://uuid-2@h2.example:443?type=ws&security=tls#A2\n';

  group('format of the answer', () {
    test('links, sing-box JSON, Xray JSON, WireGuard file, OpenVPN profile, '
        'Clash JSON',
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
      expect(usageFormatOf(decode('{"proxies":[]}')), UsageSubFormat.clash);
      expect(usageFormatOf(decode(wgBody)), UsageSubFormat.wireGuard);
      expect(usageFormatOf(decode(ovpnBody)), UsageSubFormat.openVpn);
      expect(usageLooksLikeClash(decode(clashYaml), clashYaml), isTrue);
      expect(usageLooksLikeClash(decode('<html>stub</html>'), '<html>stub</html>'),
          isFalse);
      expect(usageLooksLikeClash(decode(linksBody), linksBody), isFalse);
    });

    test('only subscriptions of the current list count', () {
      final f = subscriptionFormatFeatures(
          {'a': 'uri', 'gone': 'xray', 'b': 'singbox'}, ['a', 'b', 'c']);
      expect(f, {701: 1, 702: 1, 703: 0, 704: 0, 706: 0, 707: 0});
      expect(subscriptionFormatFeatures(
              {'a': 'clash', 'b': 'wg', 'c': 'ovpn'}, ['a', 'b', 'c']),
          {701: 0, 702: 0, 703: 0, 704: 1, 706: 1, 707: 1});
    });

    test('public list: address equal to a list of a loaded manifest', () {
      expect(usagePublicListInUse(['https://x/a'], const []), 0);
      expect(usagePublicListInUse(['https://x/a'], ['https://x/b']), 0);
      expect(usagePublicListInUse(['https://x/a '], ['https://x/a']), 1);
    });

    test('705 knows the public lists without the screen: the copy equals the '
        'manifest in the repository', () {
      final m = jsonDecode(File('../public-servers-manifest.json')
          .readAsStringSync()) as Map<String, dynamic>;
      final sources = [
        for (final l in m['lists'] as List) (l['source'] as String).trim()
      ];
      expect(kUsagePublicListSources, sources);
      expect(
          usagePublicListInUse([sources.first], kUsagePublicListSources), 1);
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

    // Только виды ответа: записи типа панели (`p:<ID>`) проверяет
    // usage_panels_test.dart.
    Future<Map<String, String>> stored() async {
      await UsageFormatStore.lastWriteForTesting;
      return (await UsageFormatStore(statsDir).read())
        ..removeWhere((k, _) => k.startsWith('p:'));
    }

    test('an update remembers the format, a deletion forgets it; '
        'a subscription never updated has none', () async {
      await SettingsStorage.saveServerLists([
        sub('s1', 'https://$urlMarker.example/a'),
        sub('s2', 'https://$urlMarker.example/b'),
        sub('s3', 'https://$urlMarker.example/c'),
        sub('s4', 'https://$urlMarker.example/d'),
      ]);
      final c = SubscriptionController();
      await c.init();
      await c.rehydrationDone;
      c.httpClientForTesting = MockClient((req) async => switch (req.url.path) {
            '/a' => http.Response(linksBody, 200),
            '/c' => http.Response(clashYaml, 200),
            '/d' => http.Response(wgBody, 200),
            _ => http.Response('<html>stub</html>', 200),
          });

      expect(await c.refreshEntry(c.entries[0]), isTrue);
      expect(await c.refreshEntry(c.entries[1]), isFalse);
      expect(await c.refreshEntry(c.entries[2]), isFalse);
      expect(await c.refreshEntry(c.entries[3]), isTrue);

      expect(await stored(), {'s1': 'uri', 's3': 'clash', 's4': 'wg'},
          reason: 'failed update of s2 gives it no format; Clash is kept '
              'though its update fails');
      expect((c.entries[2].list as SubscriptionServers).lastUpdateStatus,
          UpdateStatus.failed,
          reason: 'a Clash answer still fails the update');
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
      expect((report['f'] as Map)['704'], 1);
      expect((report['f'] as Map)['706'], 1);
      expect((report['f'] as Map).containsKey('702'), isFalse);
      final json = jsonEncode(report);
      expect(json, isNot(contains(urlMarker)));
      expect(json, isNot(contains(nameMarker)));

      await c.removeAt(0);
      expect(await stored(), {'s3': 'clash', 's4': 'wg'});
    });

    test('records of subscriptions gone with a workspace or a backup restore '
        'are cleaned', () async {
      final docs = '${tempDir.path}/docs';
      // Сохранённое пространство W2 с подпиской w2.
      await SettingsStorage.saveServerLists([sub('w2', 'https://x/w2')]);
      final slotDoc = jsonEncode(await SettingsStorage.dumpCache());
      final slot = Directory('$docs/workspaces/W2')..createSync(recursive: true);
      File('${slot.path}/lxbox_settings.json').writeAsStringSync(slotDoc);
      File('$docs/workspaces.json').writeAsStringSync(jsonEncode({
        'version': 1,
        'current': 'Default',
        'slots': [
          {'name': 'W2', 'saved_at': '2026-12-13T00:00:00.000'},
        ],
      }));
      // Текущий список — s1.
      await SettingsStorage.saveServerLists([sub('s1', 'https://x/s1')]);
      statsDir.createSync(recursive: true);
      File('${statsDir.path}/$kUsageFormatsFile').writeAsStringSync(
          jsonEncode({'s1': 'uri', 'w2': 'xray', 'gone': 'singbox'}));

      await pruneSubscriptionFormats();
      expect(await stored(), {'s1': 'uri', 'w2': 'xray'});

      // Пространство W2 удалено.
      File('$docs/workspaces.json').writeAsStringSync(jsonEncode(
          {'version': 1, 'current': 'Default', 'slots': <Object>[]}));
      slot.deleteSync(recursive: true);
      await pruneSubscriptionFormats();
      expect(await stored(), {'s1': 'uri'});

      // Бэкап восстановлен поверх списков: s1 больше нет.
      await SettingsStorage.saveServerLists([sub('s9', 'https://x/s9')]);
      await pruneSubscriptionFormats();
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
      expect(f.containsKey(957), isFalse,
          reason: 'not read with the tunnel up');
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
      expect(
          (buildUsageReport(
                  dictionary: dict,
                  context: ctx,
                  days: const [],
                  features: usageDeviceFeatures({'alwaysOn': false}))['f']
              as Map)['957'],
          0,
          reason: 'no default: a value read with the tunnel up is sent as is');
    });

    group('phone language and region', () {
      Map<String, Object?> header(Map<String, Object?>? facts,
          {String lang = 'en'}) {
        final p = usageSystemLocale(facts);
        return buildUsageReport(
          dictionary: dict,
          context: UsageReportContext(
            version: '2.28.0',
            channel: 'github',
            sdk: 35,
            lang: lang,
            sysLang: p.lang,
            region: p.region,
          ),
          days: const [],
          features: const {},
        );
      }

      test('both go into the header next to the interface language', () {
        final r = header({'sysLang': 'fa', 'sysRegion': 'IR'});
        expect(r.keys,
            ['p', 'v', 'ch', 'sdk', 'lang', 'sys_lang', 'region', 'f']);
        expect(r['sys_lang'], 'fa');
        expect(r['region'], 'IR');
        expect(header({'sysLang': 'fil', 'sysRegion': '419'})['region'], '419');
      });

      test('app region: its own field, two capital letters or absent', () {
        expect(usageAppRegion('ru'), 'RU');
        for (final bad in ['', 'none', 'auto', 'r1', 'rus']) {
          expect(usageAppRegion(bad), isNull, reason: bad);
        }
        Map<String, Object?> r(String? app) => buildUsageReport(
              dictionary: dict,
              context: UsageReportContext(
                version: '2.28.0',
                channel: 'github',
                sdk: 35,
                lang: 'en',
                region: 'US',
                appRegion: app,
              ),
              days: const [],
              features: const {},
            );
        expect(r('CN')['region'], 'US');
        expect(r('CN')['app_region'], 'CN');
        expect(r(null).containsKey('app_region'), isFalse);
      });

      test('interface language and phone language are separate fields', () {
        final r = header({'sysLang': 'de', 'sysRegion': 'DE'}, lang: 'ru');
        expect(r['lang'], 'ru');
        expect(r['sys_lang'], 'de');
      });

      test('no region: the key is absent, not null or empty', () {
        final r = header({'sysLang': 'ru'});
        expect(r['sys_lang'], 'ru');
        expect(r.containsKey('region'), isFalse);
        final none = header(null);
        expect(none.containsKey('sys_lang'), isFalse);
        expect(none.containsKey('region'), isFalse);
      });

      test('a value of the wrong format is not sent', () {
        for (final bad in <Object?>[
          'RU', 'Ru', 'ru_RU', 'ru-RU', 'russian', 'r', 'und', '', 42, null,
        ]) {
          expect(usageSystemLocale({'sysLang': bad}).lang, isNull,
              reason: '$bad');
        }
        for (final bad in <Object?>[
          'ru', 'Ru', 'RUS', 'R', '41', '4190', 'R1', '', 7, null,
        ]) {
          expect(usageSystemLocale({'sysRegion': bad}).region, isNull,
              reason: '$bad');
        }
        final r = header({'sysLang': 'ru-Latn', 'sysRegion': 'RUS'});
        expect(r.containsKey('sys_lang'), isFalse);
        expect(r.containsKey('region'), isFalse);
      });
    });
  });
}
