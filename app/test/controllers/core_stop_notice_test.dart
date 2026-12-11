// ignore_for_file: depend_on_referenced_packages

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/models/home_state.dart';
import 'package:lxbox/services/core_reject/core_reject_guard.dart';
import 'package:lxbox/services/core_reject/core_reject_state.dart';
import 'package:lxbox/services/core_stop_notice.dart';
import 'package:lxbox/services/haptic_service.dart';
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

/// Плашка «Stopped: <причина>» сверху: VPN остановлен, потому что ядро не
/// поднялось (в т.ч. перезапуск после обновления подписки). Статус-события
/// идут через реальный `_handleStatusEvent`; причину, сохранённую службой VPN,
/// окно забирает при открытии.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Основной native-канал: connected-ветка асинхронно дёргает uptime/CC-методы.
  // Default null достаточно (getTunnelUptimeMs → 0, cc* → no-op).
  const methods = MethodChannel('com.leadaxe.lxbox/methods');
  // Control-каналы EventChannel'ов CommandClient: `_startCcStreams` вешает
  // подписки → EventChannel шлёт 'listen'; мокаем, чтобы не сыпать
  // MissingPluginException в консоль.
  const ccStatus = MethodChannel('lxbox/cc/status');
  const ccGroups = MethodChannel('lxbox/cc/groups');

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Directory tempDir;
  late HomeController controller;

  TunnelStatusEvent event(TunnelStatus status, {String? reason}) {
    // §276 — raw обязан совпадать с тем, что реально шлёт native: enum
    // `VpnStatus` = 4 значения, строки 'Revoked' среди них нет. Revoke едет
    // как `Stopped` + флаг `revoked`.
    final raw = switch (status) {
      TunnelStatus.connected => 'Started',
      TunnelStatus.connecting => 'Starting',
      TunnelStatus.disconnected || TunnelStatus.revoked => 'Stopped',
      _ => status.name,
    };
    return TunnelStatusEvent(status: status, raw: raw, errorReason: reason);
  }

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('core_stop_notice_test_');
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    // Haptics дёргают SystemChannels.platform (unmocked) — глушим.
    HapticService.I.enabled = false;
    for (final ch in [methods, ccStatus, ccGroups]) {
      messenger.setMockMethodCallHandler(ch, (call) async => null);
    }
    CoreStopNotice.I.resetForTest();
    CoreRejectState.I.resetForTest();
    controller = HomeController();
  });

  tearDown(() async {
    CoreStopNotice.I.resetForTest();
    CoreRejectState.I.resetForTest();
    // dispose гасит heartbeat/autoPing/transient/groupsPull таймеры,
    // чтобы plain test() не ловил колбэки после завершения.
    controller.dispose();
    // Дать хвостам unawaited-futures connected-ветки дотечь под живыми моками.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    for (final ch in [methods, ccStatus, ccGroups]) {
      messenger.setMockMethodCallHandler(ch, null);
    }
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  // Подъём VPN заводит асинхронные подписки CommandClient: даём им дотечь до
  // dispose, иначе подписка, заведённая после него, переживает файл и глушит
  // status-стрим следующих тестов общей сборки.
  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 50));

  test('остановка с причиной ядра → плашка; подъём VPN гасит', () async {
    controller.debugHandleStatusEvent(event(TunnelStatus.connected));
    await settle();
    controller.debugHandleStatusEvent(event(TunnelStatus.disconnected,
        reason: 'Failed to start service: start or reload service: X'));
    expect(CoreStopNotice.I.message,
        'Stopped: Failed to start service: start or reload service: X');

    controller.debugHandleStatusEvent(event(TunnelStatus.connecting));
    controller.debugHandleStatusEvent(event(TunnelStatus.connected));
    await settle();
    expect(CoreStopNotice.I.active, isFalse);
  });

  test('остановка человеком (без причины) плашки не даёт', () async {
    controller.debugHandleStatusEvent(event(TunnelStatus.connected));
    await settle();
    controller.debugHandleStatusEvent(event(TunnelStatus.disconnected));
    expect(CoreStopNotice.I.active, isFalse);
  });

  test('идёт прогон страховки Start — плашки нет, ошибку ведёт страховка', () {
    CoreRejectState.I.beginRun();
    expect(CoreRejectState.I.phase, CoreRejectPhase.signalStart);
    controller.debugHandleStatusEvent(event(TunnelStatus.connecting));
    controller.debugHandleStatusEvent(event(TunnelStatus.disconnected,
        reason: 'Failed to start service: X'));
    expect(CoreStopNotice.I.active, isFalse);
  });

  test('окно открылось при опущенном VPN: причина от службы → плашка', () async {
    messenger.setMockMethodCallHandler(methods, (call) async {
      if (call.method == 'getLastCoreStop') {
        return {'message': 'Failed to start service: Y', 'core': 'Y', 'at': 1};
      }
      return null;
    });
    await CoreStopNotice.I.pull();
    expect(CoreStopNotice.I.message, 'Stopped: Failed to start service: Y');
  });
}
