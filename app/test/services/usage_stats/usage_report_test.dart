import 'dart:convert';
import 'dart:math';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/usage_stats/usage_sender.dart';
import 'package:lxbox/services/usage_stats/usage_identity.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/dns_ref.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/usage_region.dart';
import 'package:lxbox/services/usage_stats/usage_counters.dart';
import 'package:lxbox/services/usage_stats/usage_dictionary.dart';
import 'package:lxbox/services/usage_stats/usage_features.dart';
import 'package:lxbox/services/usage_stats/usage_report.dart';
import 'package:lxbox/services/usage_stats/usage_stats_service.dart';

import '../../contract_paths.dart';

/// Статистика использования — отчёт: округления и границы, отчёт из
/// настроек по умолчанию, то, что человек ввёл сам, в отчёт не попадает.
void main() {
  final dict =
      UsageDictionary.parse(File(kUsageDictionaryAsset).readAsStringSync());
  final templateRaw = jsonDecode(
      File('assets/wizard_template.json').readAsStringSync()) as Map<String, dynamic>;
  const ctx = UsageReportContext(
    version: '2.28.0',
    channel: 'github',
    sdk: 35,
    lang: 'ru',
  );

  group('values', () {
    test('share step 0.05, whole values as integers', () {
      expect(roundToStep(0.6123, 20), 0.6);
      expect(roundToStep(0.98, 20), 1);
      expect(roundToStep(0.98, 20), isA<int>());
      expect(roundToStep(0.024, 20), 0);
      expect(oneDecimal(2.34), 2.3);
    });

    test('rate: one decimal, at most 1000, never below zero', () {
      final rate = dict[1000]!;
      expect(encodeValue(rate, 3.14159), 3.1);
      expect(encodeValue(rate, 1234.5), 1000);
      expect(encodeValue(rate, -2), 0);
    });

    test('servers in total: own buckets, steps of 1000, at most 50001', () {
      final e = dict[600]!;
      final cases = {
        0: 0, 5: 1, 10: 1, 11: 11, 100: 11, 500: 101, 1000: 101, 1001: 1001,
        2000: 1001, 2001: 2001, 49999: 49001, 50001: 50001, 60000: 50001,
      };
      cases.forEach((count, bucket) =>
          expect(bucketOf(e, count), bucket, reason: '$count'));
      expect(usageValueLabel(e, 2001), '2001–3000');
      expect(usageValueLabel(e, 50001), 'more than 50000');
    });

    test('buckets send the lower bound', () {
      final std = dict[1]!;
      expect([0, 1, 3, 5, 6, 20, 21, 500].map((c) => bucketOf(std, c)),
          [0, 1, 2, 2, 6, 6, 21, 21]);
      final apps = dict[301]!;
      expect([0, 3, 6, 25, 60].map((c) => bucketOf(apps, c)),
          [0, 1, 6, 21, 51]);
    });

    test('level: share of changed settings rounded up to a level', () {
      final e = dict[900]!;
      expect([0.0, 0.1, 0.2, 0.3, 0.5, 0.6, 0.71, 1.0].map((s) => encodeValue(e, s)),
          [0, 20, 20, 50, 50, 70, 100, 100]);
    });

    test('only values that differ from the default; flag on by default '
        'goes as 0 when off', () {
      final r = buildUsageReport(
        dictionary: dict,
        context: ctx,
        days: const [],
        features: {801: 0, 700: 1, 1: 0, 2: 3},
      );
      expect(r['f'], {'801': 0, '2': 2});
    });

    test('entries with no default are always sent', () {
      final r = buildUsageReport(
        dictionary: dict,
        context: ctx,
        days: const [],
        features: {954: 0},
      );
      expect(r['f'], {'954': 0});
    });
  });

  group('period', () {
    test('whole days only, figures rounded, no vpn / proxy words', () {
      final days = reduceUsageJournal(
        journal: [
          's ${DateTime(2026, 12, 11, 8).millisecondsSinceEpoch} 0',
          'e ${DateTime(2026, 12, 11, 14).millisecondsSinceEpoch} ${6 * 3600000}',
          's ${DateTime(2026, 12, 11, 20).millisecondsSinceEpoch} ${7 * 3600000}',
          'e ${DateTime(2026, 12, 11, 21).millisecondsSinceEpoch} ${8 * 3600000}',
          's ${DateTime(2026, 12, 13, 9).millisecondsSinceEpoch} ${9 * 3600000}',
        ].join('\n'),
        now: DateTime(2026, 12, 13, 12),
      );
      final r = buildUsageReport(
        dictionary: dict,
        context: UsageReportContext(
          version: '2.28.0',
          channel: 'play',
          sdk: 35,
          lang: 'en',
          installed: DateTime(2026, 9, 4),
        ),
        days: days,
        features: const {},
      );
      expect(r, {
        'p': 'm',
        'v': '2.28.0',
        'ch': 'play',
        'sdk': 35,
        'lang': 'en',
        'inst': '2026-09',
        'from': '2026-12-11',
        'to': '2026-12-12',
        'days': 2,
        'active_days': 1,
        'act': '10',
        // 7 ч из 48 ч → 0,1458 → 0,15.
        'on_share': 0.15,
        'starts_per_day': 1,
        'f': <String, num>{},
      });
      expect(r.containsKey('id'), isFalse);
      final text = jsonEncode(r).toLowerCase();
      expect(text, isNot(contains('vpn')));
      expect(text, isNot(contains('proxy')));
    });

    test('registration body: none of the seven period keys, not even as null; '
        'inst to the day as in a report', () {
      final r = buildUsageReport(
          dictionary: dict,
          context: UsageReportContext(
              version: '2.27.0',
              channel: 'github',
              sdk: 35,
              lang: 'en',
              installed: DateTime(2026, 12, 13, 9),
              asOf: DateTime(2026, 12, 13, 19)),
          days: const [],
          features: const {959: 0});
      final sent = jsonDecode(jsonEncode(r)) as Map<String, dynamic>;
      for (final k in [
        'from', 'to', 'days', 'active_days', 'act', 'on_share', 'starts_per_day'
      ]) {
        expect(sent.containsKey(k), isFalse, reason: k);
      }
      expect(sent['inst'], '2026-12-13');
      expect(sent['f'], isA<Map>());
    });

    test('no full day: period fields are left out', () {
      final r = buildUsageReport(
          dictionary: dict, context: ctx, days: const [], features: const {});
      expect(r.keys, ['p', 'v', 'ch', 'sdk', 'lang', 'f']);
    });
  });

  group('settings snapshot', () {
    late Directory tmp;
    const channel = MethodChannel('plugins.flutter.io/path_provider');

    setUpAll(loadTestRegistry);
    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      tmp = await Directory.systemTemp.createTemp('lxbox_usage_stats_');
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

    Future<Map<String, Object?>> reportOfStorage() async {
      final doc = await SettingsStorage.dumpCache();
      final features = collectSettingsFeatures(
          doc: doc, dictionary: dict, template: templateRaw);
      // Каждая запись «из настроек» посчитана.
      for (final e in dict.entries) {
        if (e.source != UsageEntrySource.settings) continue;
        if (const {701, 702, 703, 704, 705, 707}.contains(e.number)) continue;
        expect(features.containsKey(e.number), isTrue,
            reason: 'entry ${e.number} not collected');
      }
      return buildUsageReport(
          dictionary: dict, context: ctx, days: const [], features: features);
    }

    test('the sent body equals the "See what is sent" screen — the real '
        'builders on the same inputs', () async {
      final store = UsageStatsStore(Directory('${tmp.path}/no_backup/usage_stats'));
      UsageStatsStore.debugOverride = store;
      addTearDown(() => UsageStatsStore.debugOverride = null);
      final now = DateTime(2026, 12, 13, 15);
      await store.write(const UsageStatsState().turnedOn(now, Random(1)));
      Map<String, dynamic>? sent;
      final sender = UsageSender(
        resolvePath: (_) async => const UsagePath.plain(),
        post: (p, api, body) async {
          sent = jsonDecode(body) as Map<String, dynamic>;
          return const UsageAnswer(200, '{"ok":true}');
        },
        clock: () => now,
        claim: (_) async => true,
        release: (_) async {},
        schedule: (_, _, _) async {},
        roaming: () async => false,
        markOnceSent: () async {},
        modeHasPath: (_) async => true,
        checkOnChange: false,
      );
      final shown = await buildCurrentUsageStatsView(now: now);
      expect(shown.hasFullDays, isFalse);
      expect(await sender.check(), UsageCheck.registration);
      expect(sent, jsonDecode(jsonEncode(shown.report)));
      expect(sent!['id'], (await store.read()).id);
    });

    test('install date: a day within the first 30 days, then a month', () {
      final i = DateTime(2026, 11, 20, 15);
      // 29 дней до последнего дня отчёта — день; 30 — месяц.
      expect(usageInstallMark(i, DateTime(2026, 12, 19)), '2026-11-20');
      expect(usageInstallMark(i, DateTime(2026, 12, 20)), '2026-11');
      expect(usageInstallMark(i, DateTime(2026, 11, 20)), '2026-11-20');
      // Часы переведены назад: установка «позже» последнего дня — день.
      expect(usageInstallMark(i, DateTime(2026, 11, 10)), '2026-11-20');
      expect(usageInstallMark(i, null), '2026-11');
    });

    test('a fresh install in RU after first-run seeding sends only IPv6 off',
        () async {
      UsageRegion.resetForTest();
      UsageRegion.detectorOverride = () async => 'ru';
      addTearDown(() {
        UsageRegion.resetForTest();
        UsageRegion.detectorOverride = null;
      });
      expect(
          await SettingsStorage.seedDefaultPresets(
              WizardTemplate.fromJson(templateRaw)),
          isTrue);
      final r = await reportOfStorage();
      // Enable IPv6 по умолчанию выключен (решение владельца 21.12), а в
      // словаре статистики умолчание 801 — «вкл.»: словарь общий с сервером
      // и прошлыми версиями, поэтому выключенный IPv6 уходит как 801: 0.
      expect(r['f'], {'801': 0});
    });

    test('WARP servers are WireGuard servers with the Cloudflare peer key',
        () async {
      UserServer wg(String id, String peer) => UserServer(
            id: id,
            name: '',
            enabled: true,
            tagPrefix: '',
            detourPolicy: DetourPolicy.defaults,
            origin: UserSource.manual,
            rawBody: '[Interface]\nPrivateKey = '
                'yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk=\n'
                'Address = 172.16.0.2/32\n[Peer]\nPublicKey = $peer\n'
                'Endpoint = 162.159.192.1:2408\nAllowedIPs = 0.0.0.0/0\n',
          );
      await SettingsStorage.saveServerLists([
        wg('w1', kWarpPeerPublicKey),
        wg('w2', kWarpPeerPublicKey),
        wg('w3', 'xTIBA5rboUvnH4htodjb6e697QjLERt1NAB4mZqp8Dg='),
      ]);
      final f = (await reportOfStorage())['f'] as Map;
      expect(f['110'], 2);
      expect(f['250'], 2);
    });

    test('nothing the person typed reaches the report', () async {
      const m = 'zqxmarker';
      await SettingsStorage.seedDefaultPresets(
          WizardTemplate.fromJson(templateRaw));
      await SettingsStorage.saveServerLists([
        UserServer(
          id: 'u1',
          name: '$m-server',
          enabled: true,
          tagPrefix: '$m-prefix',
          detourPolicy: DetourPolicy.defaults,
          origin: UserSource.manual,
          rawBody: 'vless://8b8f6a3e-1f2d-4c5b-9a7e-0c1d2e3f4a5b@$m.example.com:443'
              '?security=tls&sni=$m-sni.example.com#$m-tag',
        ),
        UserServer(
          id: 'u2',
          name: '',
          enabled: true,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
          origin: UserSource.manual,
          rawBody: '{"type":"tailscale","tag":"$m-ts","auth_key":"$m-key",'
              '"exit_node":"$m-exit","accept_routes":true}',
        ),
        SubscriptionServers(
          id: 's1',
          name: '$m-subscription',
          enabled: true,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
          url: 'https://$m.example.com/sub?token=$m',
          lastNodeCount: 7,
        ),
        FolderServers(
          id: 'f1',
          name: '$m-folder',
          enabled: true,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
        ),
      ]);
      await SettingsStorage.saveCustomRules([
        ...await SettingsStorage.getCustomRules(),
        CustomRuleTree(
          name: '$m-rule',
          outbound: '$m-out',
          root: RuleLeaf(conditions: {
            'domain_suffix': ['$m.example.org'],
            'wifi_ssid': ['$m-wifi'],
            'package_name': ['org.$m.app'],
          }),
        ),
        CustomRuleJson(
          name: '$m-json',
          json: '{"domain":["$m.example.net"],"package_name":"net.$m.app",'
              '"process_name":["$m.exe"]}',
        ),
      ]);
      await SettingsStorage.saveDnsServers([
        ...await SettingsStorage.getDnsServers(),
        DnsServerInline(
          enabled: true,
          tag: '$m-dns',
          body: {'type': 'https', 'server': '$m.example.com'},
        ),
      ]);
      await SettingsStorage.setTunApps(
          TunAppsConfig(mode: 'allow', packages: ['com.$m.one', 'com.$m.two']));
      await SettingsStorage.setVpnMode(const VpnModeConfig(
        mode: 'vpn_proxy',
        proxyProtocol: 'mixed',
        proxyPort: 3456,
        proxyListen: '127.0.0.1',
        proxyAuthEnabled: true,
        proxyUsername: '${m}user',
        proxyPassword: '${m}pass',
        systemProxyEnabled: false,
      ));
      for (final (k, v) in [
        ('dns_final', '$m-ts-dns'),
        ('urltest_url', 'https://$m.example.com/204'),
        ('subscription_user_agent', '$m-agent'),
        ('tun_address', '10.$m.0.1/30'),
        ('tls_fragment', 'true'),
      ]) {
        await SettingsStorage.setVar(k, v);
      }

      final r = await reportOfStorage();
      final text = jsonEncode(r).toLowerCase();
      expect(text, isNot(contains(m)));
      final lines = describeUsageFeatures(dict, (r['f'] as Map).cast());
      expect(lines.join('\n').toLowerCase(), isNot(contains(m)));
      final f = r['f'] as Map;
      // Что человек ввёл — только счёт, «есть / нет» или «своё».
      // DNS узла Tailscale — по совпадению тега, сам тег не уходит.
      expect(f['500'], 30);
      expect(f['300'], 1);
      expect(f['301'], 1);
      expect(f['302'], 2);
      expect(f['303'], 1);
      expect(f['450'], 1);
      expect(f['451'], 1);
      expect(f['461'], 1);
      expect(f['475'], 1);
      expect(f['481'], 1);
      expect(f['501'], 1);
      expect(f['601'], 1);
      expect(f['604'], 1);
      expect(f['635'], 1);
      expect(f['631'], 1);
      expect(f['200'], 1);
      expect(f['201'], 1);
      expect(f['202'], 1);
      expect(f['602'], 2);
      expect(f['750'], 1);
      expect(f['800'], 2);
    });
  });
}
