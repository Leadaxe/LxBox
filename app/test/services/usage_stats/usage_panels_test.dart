import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/parser/body_decoder.dart';
import 'package:lxbox/services/usage_stats/usage_formats.dart';

import '../../parser/engine_test_setup.dart';

/// Статистика использования, этап 2 — тип панели подписки (720–723) по
/// заголовкам ответа: хранится только код панели рядом с видом ответа.
void main() {
  setUpAll(loadEngineSections);

  const valueMarker = 'zqxheadervaluemarker';
  const body = 'vless://uuid-1@h1.example:443?type=ws&security=tls#A1\n';

  group('panel by headers', () {
    test('3x-ui, Remnawave, Marzban family, unknown', () {
      expect(usagePanelOf({'hide-settings': '1'}), UsagePanel.threeXui);
      expect(usagePanelOf({'Routing-Enable': 'true'}), UsagePanel.threeXui);
      expect(usagePanelOf({'subscription-refill-date': '1700000000'}),
          UsagePanel.remnawave);
      expect(
          usagePanelOf({
            'content-disposition': 'attachment; filename="user"',
            'support-url': 'https://t.me/x',
            'profile-web-page-url': 'https://p.example/sub/x',
          }),
          UsagePanel.marzban);
      // Без имени файла в кавычках — не Marzban.
      expect(
          usagePanelOf({
            'content-disposition': 'attachment; filename=user',
            'support-url': 'https://t.me/x',
            'profile-web-page-url': 'https://p.example/sub/x',
          }),
          UsagePanel.unknown);
      expect(usagePanelOf({'subscription-userinfo': 'upload=0'}),
          UsagePanel.unknown);
      expect(usagePanelOf(const {}), UsagePanel.unknown);
    });

    test('features: one flag per panel present among the subscriptions', () {
      final f = subscriptionPanelFeatures({
        's1': 'uri',
        'p:s1': '3x-ui',
        'p:s2': 'unknown',
        'p:gone': 'remnawave',
      }, ['s1', 's2', 's3']);
      expect(f, {720: 1, 721: 0, 722: 0, 723: 1});
    });
  });

  group('stored next to the format', () {
    late Directory dir;

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      dir = await Directory.systemTemp.createTemp('usage_panels_');
      UsageFormatStore.dirOverrideForTesting = dir;
      UsageFormatStore.existingIdsForTesting = () async => {'s1', 's2'};
    });

    tearDown(() async {
      UsageFormatStore.dirOverrideForTesting = null;
      UsageFormatStore.existingIdsForTesting = null;
      if (dir.existsSync()) await dir.delete(recursive: true);
    });

    Future<Map<String, String>> stored() async {
      await UsageFormatStore.lastWriteForTesting;
      return UsageFormatStore(dir).read();
    }

    test('a network update keeps only the panel code; no header values',
        () async {
      rememberSubscriptionFormat('s1', decode(body), headers: {
        'hide-settings': valueMarker,
        'profile-title': valueMarker,
      });
      expect(await stored(), {'s1': 'uri', 'p:s1': '3x-ui'});
      final raw = File('${dir.path}/$kUsageFormatsFile').readAsStringSync();
      expect(raw.contains(valueMarker), isFalse);
      expect(raw.contains('hide-settings'), isFalse);
    });

    test('a file or cached answer leaves no panel record', () async {
      rememberSubscriptionFormat('s2', decode(body));
      expect(await stored(), {'s2': 'uri'});
    });

    test('deleting a subscription removes its panel; a gone one is pruned',
        () async {
      rememberSubscriptionFormat('s1', decode(body),
          headers: {'subscription-refill-date': '1'});
      expect((await stored())['p:s1'], 'remnawave');
      forgetSubscriptionFormat('s1');
      expect(await stored(), isEmpty);
      UsageFormatStore.existingIdsForTesting = () async => {'s2'};
      rememberSubscriptionFormat('s2', decode(body), headers: const {});
      await stored();
      UsageFormatStore.existingIdsForTesting = () async => <String>{};
      await pruneSubscriptionFormats();
      expect(await stored(), isEmpty);
    });
  });
}
