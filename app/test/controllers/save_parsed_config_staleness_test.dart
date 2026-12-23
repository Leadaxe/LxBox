// ignore_for_file: depend_on_referenced_packages

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/models/tunnel_status.dart';
import 'package:lxbox/services/config_dirty_check.dart';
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

/// §667 Р4 (Д5) — `saveParsedConfig` при живом туннеле со снимком running
/// берёт флаг «устарел» из вердикта §324, а не из текстового диффа с
/// ПРЕДЫДУЩЕЙ записью: вторая запись того же конфига раньше давала
/// `changed=false` и гасила флаг, хотя ядро так и крутит старый конфиг.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methods = MethodChannel('com.leadaxe.lxbox/methods');
  const ccStatus = MethodChannel('lxbox/cc/status');
  const ccGroups = MethodChannel('lxbox/cc/groups');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  const saved = '{"outbounds":[{"type":"direct","tag":"direct"}]}';

  late Directory tempDir;
  late HomeController controller;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('save_staleness_');
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
    ConfigDirtyCheck.resetForTesting();
    HapticService.I.enabled = false;
    messenger.setMockMethodCallHandler(methods, (call) async {
      switch (call.method) {
        case 'saveConfig':
        case 'startVPN':
          return true;
        case 'getAutoRedirect':
          return false;
        case 'formatConfig':
          return (call.arguments as Map)['config'] as String;
      }
      return null;
    });
    for (final ch in [ccStatus, ccGroups]) {
      messenger.setMockMethodCallHandler(ch, (call) async => null);
    }
    controller = HomeController();
    controller.debugSeedNodeState(group: 'vpn-1', activeNode: 'n1');
  });

  tearDown(() async {
    controller.cancelMassPing();
    controller.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    for (final ch in [methods, ccStatus, ccGroups]) {
      messenger.setMockMethodCallHandler(ch, null);
    }
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test('две записи одного конфига при running ≠ saved → флаг после обеих',
      () async {
    controller.debugSetRunningConfigRaw('{"outbounds":[]}');

    expect(await controller.saveParsedConfig(saved), isTrue);
    expect(controller.state.configChangedNeedRestart, isTrue);

    // Reload по первой записи сорвался (cooldown) — пишем тот же конфиг ещё
    // раз (Servers → Update all, повторная пересборка экрана).
    expect(await controller.saveParsedConfig(saved), isTrue);
    expect(controller.state.configChangedNeedRestart, isTrue,
        reason: 'Д5 — идентичная повторная запись не должна гасить «устарел»');
  });

  test('running == saved → fresh гасит флаг даже при прежнем true (§323)',
      () async {
    controller.debugSetRunningConfigRaw(saved);
    controller.markConfigChangedNeedRestart();
    expect(controller.state.configChangedNeedRestart, isTrue);

    expect(await controller.saveParsedConfig(saved), isTrue);
    expect(controller.state.configChangedNeedRestart, isFalse,
        reason: 'ядро уже на этом конфиге — применять нечего');
  });

  test('без снимка running — текстовый дифф со sticky-правилом как раньше',
      () async {
    // Снапшота нет (старое ядро / окно до захвата): вердикт unknown.
    expect(await controller.saveParsedConfig(saved), isTrue);
    expect(controller.state.configChangedNeedRestart, isTrue,
        reason: 'первая запись при живом туннеле — изменилось');
    expect(await controller.saveParsedConfig(saved), isTrue);
    expect(controller.state.configChangedNeedRestart, isFalse,
        reason: '§323 — идентичная запись без снимка гасит флаг');
  });

  // Задача 772 — текст, равный записанному `configRaw`, — «не изменилось»
  // без канонизации. Текст здесь нарочно не JSON: канонизация на нём бросает,
  // и прежний путь ответил бы «изменилось» (флаг поднят). Погашенный флаг
  // показывает, что сравнение решилось по равенству текстов.
  test('тот же текст, что в configRaw, — без канонизации, флаг гасится',
      () async {
    const notJson = 'not json {';
    expect(await controller.saveParsedConfig(notJson), isTrue);
    controller.markConfigChangedNeedRestart();
    expect(await controller.saveParsedConfig(notJson), isTrue);
    expect(controller.state.configChangedNeedRestart, isFalse);
  });

  // §324 (ревизия 30.11.2026) — процесс UI убит при живом туннеле: флаг жил в
  // памяти и пропадал. После захвата снапшота он берётся из вердикта ядра.
  test('после захвата снапшота: running ≠ saved на диске → флаг поднят',
      () async {
    await File('${tempDir.path}/singbox_config.json').writeAsString(saved);
    controller.debugSetRunningConfigRaw('{"outbounds":[]}');
    expect(controller.state.configChangedNeedRestart, isFalse);
    await controller.debugReconcileRestartFlag();
    expect(controller.state.configChangedNeedRestart, isTrue);
  });

  test('после захвата снапшота: running == saved → флаг снят', () async {
    await File('${tempDir.path}/singbox_config.json').writeAsString(saved);
    controller.debugSetRunningConfigRaw(saved);
    controller.markConfigChangedNeedRestart();
    await controller.debugReconcileRestartFlag();
    expect(controller.state.configChangedNeedRestart, isFalse);
  });

  test('после захвата снапшота: файла нет → флаг не трогается', () async {
    controller.debugSetRunningConfigRaw('{"outbounds":[]}');
    controller.markConfigChangedNeedRestart();
    await controller.debugReconcileRestartFlag();
    expect(controller.state.configChangedNeedRestart, isTrue);
  });

  // Служба при поднятом VPN команду старта не исполняет: ядро остаётся на
  // прежнем конфиге, и отметку снимает только настоящий запуск.
  test('Start при поднятом VPN флаг не снимает', () async {
    controller.debugSetRunningConfigRaw('{"outbounds":[]}');
    expect(await controller.saveParsedConfig(saved), isTrue);
    expect(controller.state.tunnelUp, isTrue);

    await controller.start();
    expect(controller.state.configChangedNeedRestart, isTrue);
  });

  test('повторное «подключено» флаг не снимает, новый запуск снимает',
      () async {
    TunnelStatusEvent event(TunnelStatus s) =>
        TunnelStatusEvent(status: s, raw: s.name);
    controller.debugSetRunningConfigRaw('{"outbounds":[]}');
    controller.markConfigChangedNeedRestart();

    controller.debugHandleStatusEvent(event(TunnelStatus.connected));
    expect(controller.state.configChangedNeedRestart, isTrue);

    controller.debugHandleStatusEvent(event(TunnelStatus.connecting));
    controller.debugHandleStatusEvent(event(TunnelStatus.connected));
    expect(controller.state.configChangedNeedRestart, isFalse);
  });
}
