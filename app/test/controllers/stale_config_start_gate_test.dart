// ignore_for_file: depend_on_referenced_packages

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/models/home_state.dart';
import 'package:lxbox/services/app_log.dart';
import 'package:lxbox/services/haptic_service.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.tempRoot);
  final String tempRoot;
  @override
  Future<String?> getApplicationDocumentsPath() async => tempRoot;
  @override
  Future<String?> getApplicationSupportPath() async => tempRoot;
}

/// Задача 797 — старт из окна с конфигом, собранным прошлой версией
/// приложения. Сервис такой конфиг не запускает («откройте приложение»),
/// поэтому окно решает до `startVPN`: заблокированный конфиг пересохраняет
/// (новая отметка версии) и стартует, незаблокированный не стартует и
/// называет причину.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methods = MethodChannel('com.leadaxe.lxbox/methods');
  const ccStatus = MethodChannel('lxbox/cc/status');
  const ccGroups = MethodChannel('lxbox/cc/groups');
  const pinned = '{"outbounds":[{"type":"direct","tag":"direct-out"}]}';

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Directory tempDir;
  late HomeController controller;
  late bool stale;
  late int startVpnCalls;
  late List<String> saved;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('stale_config_gate_test_');
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
    HapticService.I.enabled = false;
    stale = true;
    startVpnCalls = 0;
    saved = [];
    messenger.setMockMethodCallHandler(methods, (call) async {
      switch (call.method) {
        case 'isConfigFromOtherVersion':
          return stale;
        case 'getConfig':
          return pinned;
        case 'saveConfig':
          saved.add((call.arguments as Map)['config'] as String);
          stale = false;
          return true;
        case 'startVPN':
          startVpnCalls++;
          return true;
        default:
          return null;
      }
    });
    for (final ch in [ccStatus, ccGroups]) {
      messenger.setMockMethodCallHandler(ch, (call) async => null);
    }
    controller = HomeController();
  });

  tearDown(() async {
    controller.dispose();
    await SettingsStorage.settleSavesForTesting();
    // Оба теста пишут в журнал предупреждение или ошибку: файл журнала
    // пишется в фоне в тот же временный каталог.
    await AppLog.I.settlePersistForTesting();
    messenger.setMockMethodCallHandler(methods, null);
    for (final ch in [ccStatus, ccGroups]) {
      messenger.setMockMethodCallHandler(ch, null);
    }
    SettingsStorage.resetCacheForTesting();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('старый конфиг без блокировки: startVPN не зовётся, причина названа',
      () async {
    await SettingsStorage.setConfigLockedForDebug(false);

    await controller.start();

    expect(startVpnCalls, 0);
    expect(saved, isEmpty);
    expect(controller.state.lastError,
        const ErrMsg(ErrKey.configFromOtherVersionNotRebuilt));
    expect(controller.state.busy, isFalse);
  });

  test('старый конфиг под блокировкой: тот же текст пересохранён, старт идёт',
      () async {
    await SettingsStorage.setConfigLockedForDebug(true);

    await controller.start();

    expect(saved, [pinned]);
    expect(startVpnCalls, 1);
    expect(controller.state.lastError, isNull);
  });

  test('конфиг текущей версии: проверка не вмешивается', () async {
    stale = false;
    await SettingsStorage.setConfigLockedForDebug(false);

    await controller.start();

    expect(saved, isEmpty);
    expect(startVpnCalls, 1);
    expect(controller.state.lastError, isNull);
  });

  test('снятие блокировки поднимает configDirty', () async {
    SettingsStorage.configDirty = false;
    await SettingsStorage.setConfigLockedForDebug(true);
    expect(SettingsStorage.configDirty, isFalse);
    await SettingsStorage.setConfigLockedForDebug(false);
    expect(SettingsStorage.configDirty, isTrue);
    SettingsStorage.configDirty = false;
  });
}
