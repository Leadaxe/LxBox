import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/ui_msg.dart';
import 'package:lxbox/screens/backup_screen/restore_summary.dart';
import 'package:lxbox/services/backup_service.dart';
import 'package:lxbox/services/l10n/locale_controller.dart';
import 'package:lxbox/services/settings_storage.dart';

/// §607 — итог восстановления бэкапа, общий для экрана Backup и главного
/// экрана. Раньше путь с главного экрана не сообщал о числе ошибок.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('ошибки восстановления попадают в итог с их числом', () {
    final text = restoreSummaryText(
      const BackupApplyResult(
        serverListsApplied: 2,
        errors: ['Storage: a', 'Chains: b'],
      ),
      fetchingSubscriptions: true,
    );
    expect(text, contains('2 errors'));
  });

  test('без ошибок число ошибок не выводится', () {
    final text = restoreSummaryText(
      const BackupApplyResult(appSettingsApplied: 3),
    );
    expect(text, isNot(contains('error')));
  });

  // При одной штуке английский итог — в единственном числе, а не
  // «1 settings not applied».
  test('единица — единственное число в английском итоге', () {
    LocaleController.I.setting = 'en';
    addTearDown(() => LocaleController.I.setting = 'system');
    final text = restoreSummaryText(const BackupApplyResult(
      serverListsApplied: 1,
      routingApplied: 1,
      appSettingsApplied: 1,
      vpnSettingsApplied: 1,
      errors: ['Storage: a'],
      droppedKeys: ['vars.x'],
    ));
    expect(text, contains('1 server list,'));
    expect(text, contains('routing (1 rule)'));
    expect(text, contains('1 app setting,'));
    expect(text, contains('1 VPN setting'));
    expect(text, isNot(contains('1 VPN settings')));
    expect(text, contains('1 error '));
    expect(text, contains('1 setting not applied'));
  });

  test('снятые приложением ключи не считаются, незнакомые — считаются', () {
    final retired = [
      for (final k in SettingsStorage.retiredVarKeys) 'vars.$k',
    ];
    String text(List<String> dropped) => restoreSummaryText(
        BackupApplyResult(appSettingsApplied: 1, droppedKeys: dropped));
    expect(text(['vars.hijack_dns_enabled']), 'Imported: 1 app setting');
    expect(text(retired), 'Imported: 1 app setting');
    // Тот же ключ не в `vars` — незнакомый.
    expect(
        text([...retired, 'vars.zzz', 'hijack_dns_enabled', 'vars.sniff_enabled']),
        endsWith(' · 3 settings not applied'));
  });

  test('неприменённые настройки — на трёх языках', () async {
    addTearDown(LocaleController.I.resetForTesting);
    for (final (tag, n, want) in [
      ('en', 1, '1 setting not applied'),
      ('en', 3, '3 settings not applied'),
      ('ru', 1, 'Не применено настроек: 1'),
      ('ru', 3, 'Не применено настроек: 3'),
      ('ru', 5, 'Не применено настроек: 5'),
      ('zh', 1, '未应用 1 项设置'),
      ('zh', 3, '未应用 3 项设置'),
    ]) {
      await LocaleController.I.bootstrap(tag);
      expect(
        restoreSummaryText(BackupApplyResult(
            appSettingsApplied: 1, droppedKeys: List.filled(n, 'vars.x'))),
        endsWith(' · $want'),
      );
    }
  });

  test('подписка с одним узлом — «1 node», не «1 nodes»', () {
    LocaleController.I.setting = 'en';
    addTearDown(() => LocaleController.I.setting = 'system');
    expect(const SubStatusNodes(1).render(), '1 node');
    expect(const SubStatusNodes(2).render(), '2 nodes');
    expect(const SubStatusUpdateFailed(1).render(), '1 node (update failed)');
    expect(const SubStatusUpdateFailed(2).render(), '2 nodes (update failed)');

  });

  test('ничего не применено — рестарт не предлагается', () {
    expect(restoreAppliedAnything(const BackupApplyResult()), isFalse);
    expect(
      restoreAppliedAnything(const BackupApplyResult(debugConfigApplied: 1)),
      isTrue,
    );
  });
}
