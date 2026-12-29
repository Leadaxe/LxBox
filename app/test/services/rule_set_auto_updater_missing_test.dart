import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/services/rule_set_auto_updater.dart';
import 'package:lxbox/services/settings_storage.dart';

import '../storage_migration/golden_harness.dart';

/// Проход за сеанс уже был, а правило со списком добавили после него: файла
/// нет, и подъём туннеля его докачивает; скачанное второй раз не трогается.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late StorageSandbox box;
  setUp(() async => box = await StorageSandbox.create());
  tearDown(() => box.dispose());

  test('правило без файла после прохода докачивается, готовое — нет',
      () async {
    var asked = 0;
    await http.runWithClient(() async {
      final u = RuleSetAutoUpdater(
          networks: () => const Stream.empty(),
          networkNow: () async => [ConnectivityResult.wifi]);
      await u.runForTesting();
      expect(u.sessionDone, isTrue);
      expect(asked, 0);

      await SettingsStorage.saveCustomRules([
        CustomRuleTree.flat(name: 'R', srsUrls: const ['https://x.test/a.srs']),
      ]);
      await u.runForTesting();
      expect(asked, 1);
      await u.runForTesting();
      expect(asked, 1);
      u.dispose();
    }, () => MockClient((_) async {
          asked++;
          return http.Response('srs', 200);
        }));
  });
}
