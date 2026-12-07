import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lxbox/models/direction.dart';
import 'package:lxbox/services/backup_service.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/template_loader.dart';

import '../parser/engine_test_setup.dart';

/// Задача 083, «Изменение 03.12.2026» — фильтры главной в
/// `lxbox_settings.json`: переживают перезапуск, уходят с удалённым
/// Направлением, в бэкап не попадают, замену из бэкапа переживают.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  const channel = MethodChannel('plugins.flutter.io/path_provider');

  String mainPath() => '${tmp.path}/lxbox_settings.json';

  setUpAll(loadEngineSections);
  setUpAll(() async => TemplateLoader.load());
  tearDownAll(TemplateLoader.invalidate);

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = await Directory.systemTemp.createTemp('lxbox_home_filters_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getApplicationDocumentsDirectory' ||
          call.method == 'getApplicationDocumentsPath') {
        return tmp.path;
      }
      return null;
    });
    SettingsStorage.resetCacheForTesting();
  });

  tearDown(() async {
    await SettingsStorage.settleSavesForTesting();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    try {
      if (tmp.existsSync()) await tmp.delete(recursive: true);
    } on FileSystemException {
      /* ignore */
    }
  });

  final filters = <String, dynamic>{
    'directions': {
      'vpn-1': {'regex': 'de', 'protocols': ['vless']},
      'vpn-3': {'ping': '300', 'ping_enabled': true},
    },
    'detour_enabled': true,
    'detour_hide': false,
    'show_non_matching': false,
  };

  test('пусто по умолчанию; запись переживает перечитывание с диска', () async {
    expect(await SettingsStorage.getHomeFilters(), isEmpty);
    await SettingsStorage.setHomeFilters(filters);
    SettingsStorage.resetCacheForTesting();
    expect(await SettingsStorage.getHomeFilters(), filters);
    expect(SettingsStorage.configDirty, isFalse);
  });

  test('удаление Направления снимает его набор и сообщает тег', () async {
    await File(mainPath()).writeAsString(jsonEncode({
      'storage_version': 2,
      'directions_migrated': true,
      'directions': [
        Direction(tag: 'vpn-1', label: 'Main', enabled: true).toJson(),
        Direction(tag: 'vpn-3', label: 'Aux', enabled: true).toJson(),
      ],
      SettingsStorage.homeFiltersKey: filters,
    }));
    SettingsStorage.resetCacheForTesting();
    final deleted = <String>[];
    final sub = SettingsStorage.directionDeleted.listen(deleted.add);

    await SettingsStorage.deleteDirection('vpn-3');
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();

    expect(deleted, ['vpn-3']);
    SettingsStorage.resetCacheForTesting();
    final dirs = (await SettingsStorage.getHomeFilters())['directions'] as Map;
    expect(dirs.keys, ['vpn-1']);
  });

  test('в экспорт бэкапа не идёт ни в одной категории', () async {
    final out = BackupService.filterStorageForExport(
      {SettingsStorage.homeFiltersKey: filters, 'node_sort_mode': 'manual'},
      include: BackupCategory.values.toSet(),
    );
    expect(out.containsKey(SettingsStorage.homeFiltersKey), isFalse);
    expect(out['node_sort_mode'], 'manual');
    expect(
        BackupService.categoryOfTopLevelKey(SettingsStorage.homeFiltersKey),
        isNull);
    expect(SettingsStorage.allowedTopLevelKeys,
        isNot(contains(SettingsStorage.homeFiltersKey)));
  });

  test('замена из снимка: свои фильтры остаются, чужие не берутся и не '
      'считаются неизвестными', () async {
    await SettingsStorage.setHomeFilters(filters);
    final dropped = await SettingsStorage.replaceRaw({
      SettingsStorage.homeFiltersKey: {
        'directions': {
          'other': {'regex': 'x'},
        },
      },
    });
    expect(dropped, isNot(contains(SettingsStorage.homeFiltersKey)));
    SettingsStorage.resetCacheForTesting();
    expect(await SettingsStorage.getHomeFilters(), filters);
  });
}
