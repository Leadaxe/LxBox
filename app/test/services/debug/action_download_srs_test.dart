import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/services/debug/context.dart';
import 'package:lxbox/services/debug/contract/errors.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/handlers/action.dart';
import 'package:lxbox/services/debug/transport/request.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/rule_set_downloader.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/template_loader.dart';

import '../../storage_migration/golden_harness.dart';

/// `/action/download-srs` для пресета из библиотеки: качает его наборы, как ☁
/// на экране Routing.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(TemplateLoader.load);

  late StorageSandbox box;
  setUp(() async => box = await StorageSandbox.create());
  tearDown(() => box.dispose());

  Future<Map> download(String presetId, {String? missing}) async {
    final rule =
        CustomRulePreset(name: presetId, presetId: presetId, enabled: false);
    await SettingsStorage.saveCustomRules([rule]);
    final r = await http.runWithClient(
      () => actionHandler(
        DebugRequest.forTest(
            method: 'POST',
            path: '/action/download-srs',
            query: {'ruleId': rule.id}),
        DebugContext(
            registry: DebugRegistry.I, appStartedAt: DateTime.utc(2026)),
      ),
      () => MockClient((req) async =>
          missing != null && req.url.path.contains(missing)
              ? http.Response('', 404)
              : http.Response('srs', 200)),
    );
    return (r as JsonResponse).body as Map;
  }

  test('все наборы пресета лежат в кэше', () async {
    final body = await download('cn-direct');
    expect(body['paths'], hasLength(6));
    for (final tag in ['cn-domains', 'not-cn', 'geoip-cn']) {
      expect(await RuleSetDownloader.cachedPathForPreset('cn-direct', tag),
          isNotNull);
    }
  });

  test('clear-srs убирает файлы пресета', () async {
    final id = (await download('cn-direct'))['rule_id'];
    await actionHandler(
      DebugRequest.forTest(
          method: 'POST', path: '/action/clear-srs', query: {'ruleId': '$id'}),
      DebugContext(registry: DebugRegistry.I, appStartedAt: DateTime.utc(2026)),
    );
    expect(await RuleSetDownloader.cachedPathForPreset('cn-direct', 'geoip-cn'),
        isNull);
  });

  test('один не скачался — 502 называет его', () async {
    await expectLater(
        download('cn-direct', missing: 'geoip-cn'),
        throwsA(isA<UpstreamError>()
            .having((e) => e.message, 'message', contains('geoip-cn'))));
  });

  test('у пресета нет скачиваемых наборов — 409', () async {
    await expectLater(download('private-ip'), throwsA(isA<Conflict>()));
  });
}
