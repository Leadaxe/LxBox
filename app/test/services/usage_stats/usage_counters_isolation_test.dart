import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/lx_backup.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/usage_stats/usage_counters.dart';
import 'package:lxbox/services/usage_stats/usage_cpu.dart';
import 'package:lxbox/services/usage_stats/usage_events.dart';
import 'package:lxbox/services/usage_stats/usage_formats.dart';

/// Статистика использования — файлы счётчиков не попадают в бэкап, в перенос
/// на другое устройство и в дамп для поддержки.
///
/// Счётчики лежат в `no_backup/usage_stats` (системный бэкап этот каталог не
/// берёт по правилам Android). Бэкап, перенос (тот же файл бэкапа) и дамп
/// приложения собираются из явных списков; сторож — ни один из этих путей
/// не знает о каталоге счётчиков, а собранный бэкап не несёт их содержимого.
void main() {
  const marker = 'zqxcountermarker';

  test('backup, transfer and dump code never reads the counters', () {
    final paths = <String>[
      'lib/services/dump_builder.dart',
      'lib/services/profile_dump_writer.dart',
      'lib/services/backup_service.dart',
      'lib/services/backup_merge.dart',
      'lib/services/lx_backup.dart',
      'lib/services/lx_backup_import.dart',
      'lib/services/lx_backup_slice.dart',
      'lib/screens/backup_screen.dart',
      for (final dir in [
        'lib/services/lx_backup',
        'lib/services/transfer',
        'lib/screens/backup_screen',
      ])
        for (final f in Directory(dir).listSync(recursive: true))
          if (f is File && f.path.endsWith('.dart')) f.path,
    ];
    expect(paths.length, greaterThan(15));
    for (final p in paths) {
      // Счёт события (экспорт бэкапа, перенос) — только запись номера через
      // канал: строка счёта и её импорт ничего не читают.
      final src = File(p)
          .readAsLinesSync()
          .where((l) =>
              !l.contains("usage_stats/usage_events.dart';") &&
              !l.contains('usageEvent('))
          .join('\n');
      for (final needle in [
        'usage_stats',
        'no_backup',
        kUsageJournalFile,
        'UsageCounter',
        kUsageFormatsFile,
        'UsageFormat',
        'usage_formats',
        'usage_events',
        'UsageEvents',
        ...kUsageEventFiles,
        kUsageStateFile,
        kUsageFirstStartFile,
      ]) {
        expect(src.contains(needle), isFalse, reason: '$p mentions $needle');
      }
    }
  });

  test('the service writes the journal into noBackupFilesDir', () {
    final kt = File('android/app/src/main/kotlin/com/leadaxe/lxbox/vpn/'
            'UsageJournal.kt')
        .readAsStringSync();
    expect(kt, contains('File(ctx.noBackupFilesDir, DIR)'));
    expect(kt, contains('const val DIR = "$kUsageStatsDir"'));
    expect(kt, contains('const val LOG = "$kUsageJournalFile"'));
    expect(kt, contains('const val ALIVE = "$kUsageAliveFile"'));
    expect(
        File('android/app/src/main/kotlin/com/leadaxe/lxbox/vpn/UsageCpu.kt')
            .readAsStringSync(),
        contains('const val WINDOW_FILE = "$kUsageWindowCpuFile"'));
    expect(kt, contains('const val NEWBIE = "$kUsageNewbieFile"'));
    expect(kt, contains('const val FIRST_START = "$kUsageFirstStartFile"'));
    // Этап 2: события и последние значения — тот же каталог.
    final ev = File('android/app/src/main/kotlin/com/leadaxe/lxbox/vpn/'
            'UsageEvents.kt')
        .readAsStringSync();
    expect(ev, contains('File(ctx.noBackupFilesDir, UsageJournal.DIR)'));
    expect(ev, contains('File(app.noBackupFilesDir, UsageJournal.DIR)'));
    expect(ev, contains('const val FILE_BG = "${kUsageEventFiles[0]}"'));
    expect(ev, contains('const val FILE_UI = "${kUsageEventFiles[1]}"'));
    expect(ev, contains('const val FILE = "$kUsageStateFile"'));
  });

  group('built backup', () {
    late Directory tmp;
    const channel = MethodChannel('plugins.flutter.io/path_provider');

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      tmp = await Directory.systemTemp.createTemp('lxbox_usage_iso_');
      final docs = Directory('${tmp.path}/app_flutter')..createSync();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => docs.path);
      SettingsStorage.resetCacheForTesting();
      final counters = UsageCounterFiles(
          Directory('${tmp.path}/no_backup/$kUsageStatsDir'));
      await counters.dir.create(recursive: true);
      await counters.journal.writeAsString('s 1 1 $marker\n');
      await counters.alive.writeAsString('a 2 2 $marker\n');
      await counters.since.writeAsString(marker);
      await File('${counters.dir.path}/$kUsageFormatsFile')
          .writeAsString('{"$marker":"uri"}');
      for (final name in [
        ...kUsageEventFiles,
        kUsageStateFile,
        kUsageNewbieFile,
        kUsageFirstStartFile,
      ]) {
        await File('${counters.dir.path}/$name')
            .writeAsString('2026-12-12 1200 1 $marker\n');
      }
    });
    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      try {
        if (tmp.existsSync()) await tmp.delete(recursive: true);
      } catch (_) {}
    });

    test('carries neither the counters nor their file names', () async {
      await SettingsStorage.setVar('log_level', 'debug');
      final built = await buildLxBackup(
        lists: await SettingsStorage.getServerLists(),
        rules: await SettingsStorage.getCustomRules(),
        vars: await SettingsStorage.getAllVars(),
        nativePrefs: await SettingsStorage.exportNativePrefsBackup(),
      );
      expect(jsonDecode(built.json), isA<Map>());
      for (final needle in [
        marker,
        kUsageJournalFile,
        kUsageStatsDir,
        kUsageFormatsFile,
        ...kUsageEventFiles,
        kUsageStateFile,
        kUsageFirstStartFile,
      ]) {
        expect(built.json.contains(needle), isFalse, reason: needle);
      }
      // Документ настроек (из него же берут `vars` дамп и перенос) тоже.
      final doc = jsonEncode(await SettingsStorage.dumpCache());
      expect(doc.contains(marker), isFalse);
      expect(doc.contains(kUsageFormatsFile), isFalse);
    });
  });
}
