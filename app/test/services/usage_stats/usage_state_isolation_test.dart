import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/lx_backup.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/usage_stats/usage_counters.dart';
import 'package:lxbox/services/usage_stats/usage_identity.dart';

/// Статистика, этап 3: файл состояния (ID, галочки, сроки) не попадает ни в
/// бэкап, ни в перенос, ни в дамп, и ни смена рабочего пространства, ни
/// восстановление настроек его не трогают: всё это работает с документом
/// настроек и своими списками файлов, а состояние живёт отдельно, в
/// `no_backup/usage_stats/`.
void main() {
  const marker = '7e57e57e-aaaa-4bbb-8ccc-zqxstatemarker';

  test('backup, transfer, dump, workspaces and settings storage never touch '
      'the statistics state', () {
    final paths = <String>[
      'lib/services/dump_builder.dart',
      'lib/services/profile_dump_writer.dart',
      'lib/services/backup_service.dart',
      'lib/services/backup_merge.dart',
      'lib/services/lx_backup.dart',
      'lib/services/lx_backup_import.dart',
      'lib/services/lx_backup_slice.dart',
      'lib/services/settings_storage.dart',
      'lib/screens/backup_screen.dart',
      for (final dir in [
        'lib/services/lx_backup',
        'lib/services/transfer',
        'lib/services/workspaces',
        'lib/services/settings_storage',
        'lib/screens/backup_screen',
      ])
        for (final f in Directory(dir).listSync(recursive: true))
          if (f is File && f.path.endsWith('.dart')) f.path,
    ];
    expect(paths.length, greaterThan(20));
    for (final p in paths) {
      final src = File(p).readAsStringSync();
      // Счётчики событий этапа 2 (`usage_events.dart`) там считать можно;
      // файл согласия и ID — нет.
      for (final needle in [
        kUsageShareFile,
        'usage_identity',
        'usage_sender',
        'UsageStats',
        'UsageSender',
        'no_backup',
      ]) {
        expect(src.contains(needle), isFalse, reason: '$p mentions $needle');
      }
    }
  });

  test('the service reads the window marker from the same directory', () {
    final kt = File('android/app/src/main/kotlin/com/leadaxe/lxbox/vpn/'
            'UsageJournal.kt')
        .readAsStringSync();
    expect(kt, contains('const val WINDOW = "$kUsageWindowFile"'));
    expect(kt, contains('File(d, WINDOW)'));
    expect(kt, contains('coerceIn(2, $kUsageWindowDaysOn)'));
  });

  group('with a stored ID', () {
    late Directory tmp;
    late UsageStatsStore store;
    const channel = MethodChannel('plugins.flutter.io/path_provider');

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      tmp = await Directory.systemTemp.createTemp('lxbox_usage_state_iso_');
      final docs = Directory('${tmp.path}/app_flutter')..createSync();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => docs.path);
      SettingsStorage.resetCacheForTesting();
      store = UsageStatsStore(Directory('${tmp.path}/no_backup/$kUsageStatsDir'));
      await store.write(UsageStatsState(
          share: true, id: marker, idCreated: DateTime(2026, 12, 1)));
    });
    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      try {
        if (tmp.existsSync()) await tmp.delete(recursive: true);
      } catch (_) {}
    });

    test('a built backup and the settings document do not carry it', () async {
      await SettingsStorage.setVar('log_level', 'debug');
      final built = await buildLxBackup(
        lists: await SettingsStorage.getServerLists(),
        rules: await SettingsStorage.getCustomRules(),
        vars: await SettingsStorage.getAllVars(),
        nativePrefs: await SettingsStorage.exportNativePrefsBackup(),
      );
      for (final needle in [marker, kUsageShareFile, kUsageStatsDir]) {
        expect(built.json.contains(needle), isFalse, reason: needle);
      }
      final doc = jsonEncode(await SettingsStorage.dumpCache());
      expect(doc.contains(marker), isFalse);
    });

    test('the ID survives the settings being replaced (restore, workspace '
        'switch)', () async {
      await SettingsStorage.setVar('log_level', 'debug');
      SettingsStorage.resetCacheForTesting();
      final settings = Directory('${tmp.path}/app_flutter');
      for (final f in settings.listSync(recursive: true)) {
        if (f is File) f.deleteSync();
      }
      expect((await store.read()).id, marker);
      expect((await store.read()).share, isTrue);
    });
  });
}
