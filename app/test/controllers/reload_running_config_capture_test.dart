// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/services/config_dirty_check.dart';
import 'package:lxbox/services/haptic_service.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.root);
  final String root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
}

/// Снимок работающего конфига после Reload. Ядро перезапускается дольше
/// обычного окна захвата (~6 с): всё это время оно отдаёт прежний документ.
/// Раньше захват по истечении окна принимал его как «тот же конфиг», и снимок
/// оставался старым, хотя ядро затем подняло новый.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methods = MethodChannel('com.leadaxe.lxbox/methods');
  const others = [
    MethodChannel('lxbox/cc/status'),
    MethodChannel('lxbox/cc/groups'),
  ];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  const oldCfg = '{"outbounds":[{"type":"direct","tag":"old"}]}';
  const newCfg = '{"outbounds":[{"type":"direct","tag":"new"}]}';

  late Directory tempDir;
  late HomeController controller;
  late Stopwatch sinceReload;
  late Duration coreSwapAfter;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('reload_capture_');
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
    ConfigDirtyCheck.resetForTesting();
    await SettingsStorage.setVar('auto_ping_on_start', 'false');
    HapticService.I.enabled = false;
    sinceReload = Stopwatch();
    messenger.setMockMethodCallHandler(methods, (call) async {
      switch (call.method) {
        case 'checkConfig':
          return {'ok': true};
        case 'reloadVPN':
          sinceReload.start();
          return true;
        case 'getAutoRedirect':
          return false;
        case 'formatConfig':
          return (call.arguments as Map)['config'] as String;
        case 'ccGetRunningConfig':
          return sinceReload.elapsed >= coreSwapAfter ? newCfg : oldCfg;
      }
      return null;
    });
    for (final ch in others) {
      messenger.setMockMethodCallHandler(ch, (_) async => null);
    }
    controller = HomeController()
      ..debugSeedNodeState(group: 'vpn-1', activeNode: 'n1')
      ..debugSetRunningConfigRaw(oldCfg);
  });

  tearDown(() async {
    controller.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    for (final ch in [methods, ...others]) {
      messenger.setMockMethodCallHandler(ch, null);
    }
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<void> waitUntil(bool Function() cond, Duration timeout) async {
    final sw = Stopwatch()..start();
    while (!cond() && sw.elapsed < timeout) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  test('ядро подняло новый конфиг через 9 с — снимок новый, не старый',
      () async {
    await File('${tempDir.path}/singbox_config.json').writeAsString(newCfg);
    controller.debugSetConfigRaw(newCfg);
    coreSwapAfter = const Duration(seconds: 9);

    expect(await controller.reloadVpn(), isTrue);
    await waitUntil(() => controller.state.runningConfigRaw != null,
        const Duration(seconds: 20));

    expect(controller.state.runningConfigRaw, newCfg);
  }, timeout: const Timeout(Duration(seconds: 40)));

  test('reload на тот же конфиг — снимок принимается после обычного окна',
      () async {
    await File('${tempDir.path}/singbox_config.json').writeAsString(oldCfg);
    controller.debugSetConfigRaw(oldCfg);
    coreSwapAfter = const Duration(days: 1);

    expect(await controller.reloadVpn(), isTrue);
    final sw = Stopwatch()..start();
    await waitUntil(() => controller.state.runningConfigRaw != null,
        const Duration(seconds: 20));

    expect(controller.state.runningConfigRaw, oldCfg);
    expect(sw.elapsed, lessThan(const Duration(seconds: 10)));
  }, timeout: const Timeout(Duration(seconds: 40)));

  test('ядро перезапущено, пока снимок ещё читался (возврат снапшота) — '
      'снимок нового ядра, а не пусто', () async {
    coreSwapAfter = Duration.zero;
    final first = Completer<void>();
    var asked = 0;
    messenger.setMockMethodCallHandler(methods, (call) async {
      if (call.method != 'ccGetRunningConfig') return null;
      if (++asked == 1) {
        await first.future;
        return oldCfg;
      }
      return newCfg;
    });
    // Главный экран пересоздан: VPN включён, снимок ещё не пришёл.
    controller
      ..debugSetRunningConfigRaw('')
      ..coreRestartedOutside();
    await waitUntil(() => asked == 1, const Duration(seconds: 5));
    controller.coreRestartedOutside();
    first.complete();
    await waitUntil(() => controller.state.runningConfigRaw != null,
        const Duration(seconds: 10));
    expect(controller.state.runningConfigRaw, newCfg);
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('два Reload подряд: второй пришёлся на чтение снимка после первого',
      () async {
    await File('${tempDir.path}/singbox_config.json').writeAsString(oldCfg);
    controller.debugSetConfigRaw(oldCfg);
    coreSwapAfter = const Duration(days: 1); // конфиг тот же: чтение ~6 с
    HomeController.recoveryCooldownForTesting = Duration.zero;
    addTearDown(() => HomeController.recoveryCooldownForTesting = null);

    expect(await controller.reloadVpn(), isTrue);
    await Future<void>.delayed(const Duration(seconds: 3));
    expect(controller.state.runningConfigRaw, isNull);
    expect(await controller.reloadVpn(), isTrue);
    await waitUntil(() => controller.state.runningConfigRaw != null,
        const Duration(seconds: 15));
    expect(controller.state.runningConfigRaw, oldCfg);
  }, timeout: const Timeout(Duration(seconds: 40)));
}
