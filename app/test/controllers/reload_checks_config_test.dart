// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/models/home_state.dart';
import 'package:lxbox/services/core_reject/core_reject_guard.dart';
import 'package:lxbox/services/core_reject/core_reject_state.dart';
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

/// Задача 818 — конфиг, который ядро не примет, не выключает работающий VPN.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methods = MethodChannel('com.leadaxe.lxbox/methods');
  const others = [
    MethodChannel('lxbox/cc/status'),
    MethodChannel('lxbox/cc/groups'),
  ];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Directory tempDir;
  late HomeController controller;
  late List<String> checked;
  late int reloads;
  late int stops;
  late FutureOr<Object?> Function(String config) answer;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('reload_check_');
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
    await SettingsStorage.setVar('auto_ping_on_start', 'false');
    HapticService.I.enabled = false;
    checked = [];
    reloads = 0;
    stops = 0;
    answer = (_) => {'ok': true};
    messenger.setMockMethodCallHandler(methods, (call) async {
      if (call.method == 'checkConfig') {
        final config = (call.arguments as Map)['config'] as String;
        checked.add(config);
        return await answer(config);
      }
      if (call.method == 'reloadVPN') {
        reloads++;
        return true;
      }
      if (call.method == 'stopVPN') {
        stops++;
        return false;
      }
      return null;
    });
    for (final ch in others) {
      messenger.setMockMethodCallHandler(ch, (_) async => null);
    }
    controller = HomeController()
      ..debugSeedNodeState(group: 'vpn-1', activeNode: 'n1')
      ..debugSetConfigRaw('{"new":1}')
      ..debugSetRunningConfigRaw('{"old":1}')
      ..markConfigChangedNeedRestart();
  });

  tearDown(() async {
    controller.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    for (final ch in [methods, ...others]) {
      messenger.setMockMethodCallHandler(ch, null);
    }
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test('отказ ядра: reload не идёт, VPN и плашка на месте, причина видна',
      () async {
    answer = (_) => {'ok': false, 'error': 'bad key length'};

    expect(await controller.reloadVpn(), isFalse);

    expect(reloads, 0);
    expect(controller.state.tunnel, TunnelStatus.connected);
    expect(controller.state.runningConfigRaw, '{"old":1}');
    expect(controller.state.configChangedNeedRestart, isTrue);
    expect(controller.state.lastError?.renderEn(),
        'Reload failed: bad key length');
    expect(controller.reloadRefusal, 'bad key length');
    expect(controller.canReload, isTrue, reason: 'повтор доступен сразу');
  });

  test('отказ, затем исправленный конфиг: reload идёт, отказ забыт', () async {
    answer = (_) => {'ok': false, 'error': 'bad'};
    await controller.reloadVpn();
    answer = (_) => {'ok': true};
    controller.debugSetConfigRaw('{"fixed":1}');

    expect(await controller.reloadVpn(), isTrue);

    expect(checked, ['{"new":1}', '{"fixed":1}']);
    expect(reloads, 1);
    expect(controller.reloadRefusal, isNull);
  });

  test('ядро не ответило — reload идёт как прежде', () async {
    answer = (_) => null;
    expect(await controller.reloadVpn(), isTrue);
    expect(reloads, 1);
  });

  test('auto-restart: отказ не выключает VPN и не считается применением',
      () async {
    await SettingsStorage.setAutoReloadOnChange(true);
    answer = (_) => {'ok': false, 'error': 'bad'};

    expect(await controller.applyIfAutoReload(), isFalse);

    expect(reloads, 0);
    expect(controller.state.autoApplying, isFalse);
  });

  test('конфиг сменился за время проверки — проверяется новый', () async {
    answer = (config) {
      if (config == '{"new":1}') controller.debugSetConfigRaw('{"newer":1}');
      return {'ok': config == '{"new":1}', 'error': 'bad'};
    };

    expect(await controller.reloadVpn(), isFalse);

    expect(checked, ['{"new":1}', '{"newer":1}']);
    expect(reloads, 0);
  });

  test('VPN выключили за время проверки — reload не идёт', () async {
    answer = (_) {
      controller.debugSeedNodeState(
          group: 'vpn-1', activeNode: 'n1', tunnelUp: false);
      return {'ok': true};
    };
    expect(await controller.reloadVpn(), isFalse);
    expect(reloads, 0);
  });

  test('пока идёт проверка, второй reload недоступен', () async {
    final gate = Completer<Object?>();
    answer = (_) => gate.future;
    final first = controller.reloadVpn();

    expect(controller.canReload, isFalse);
    expect(await controller.reloadVpn(), isFalse);

    gate.complete({'ok': true});
    expect(await first, isTrue);
    expect(checked, hasLength(1));
    expect(reloads, 1);
  });

  // Короткое нажатие кнопки при изменённом конфиге идёт через reconnect.
  test('reconnect: отказ ядра не останавливает VPN, причина видна', () async {
    answer = (_) => {'ok': false, 'error': 'bad key length'};

    await controller.reconnect();

    expect(stops, 0);
    expect(controller.state.tunnel, TunnelStatus.connected);
    expect(controller.state.configChangedNeedRestart, isTrue);
    expect(controller.state.busy, isFalse);
    expect(controller.state.lastError?.renderEn(),
        'Reload failed: bad key length');
  });

  test('reconnect: принятый конфиг — обычные остановка и старт', () async {
    await controller.reconnect();
    expect(checked, ['{"new":1}']);
    expect(stops, 1);
  });

  test('работающий конфиг ядру не показывают', () async {
    final same = HomeController()
      ..debugSeedNodeState(group: 'vpn-1', activeNode: 'n1')
      ..debugSetConfigRaw('{"old":1}')
      ..debugSetRunningConfigRaw('{"old":1}');
    addTearDown(same.dispose);

    expect(await same.reloadVpn(), isTrue);

    expect(checked, isEmpty);
    expect(reloads, 1);
  });

  // Эмулятор 21.12: снимок после прошлого перезапуска ещё не пришёл, повторная
  // запись того же конфига погасила флаг — Reload шёл без проверки, и узел,
  // который ядро не принимает, гасил VPN.
  test('флаг погашен, а снимка работающего нет — конфиг проверяется',
      () async {
    final pending = HomeController()
      ..debugSeedNodeState(group: 'vpn-1', activeNode: 'n1')
      ..debugSetConfigRaw('{"new":1}');
    addTearDown(pending.dispose);
    answer = (_) => {'ok': false, 'error': 'bad key length'};

    expect(await pending.reloadVpn(), isFalse);

    expect(checked, ['{"new":1}']);
    expect(reloads, 0);
    expect(pending.state.tunnel, TunnelStatus.connected);
  });

  // Решение владельца 21.12.2026: мешающие узлы выключаются, как при Start.
  group('выключение мешающих узлов перед перезапуском', () {
    late List<String> healed;
    setUp(() => healed = []);

    test('отказ → узлы выключены, конфиг чист → перезапуск идёт', () async {
      answer = (config) => config == '{"new":1}'
          ? {'ok': false, 'error': 'bad key length'}
          : {'ok': true};
      controller.bindReloadRefusalHealer((error) async {
        healed.add(error);
        controller.debugSetConfigRaw('{"healed":1}');
        return (clean: true, error: '');
      });

      expect(await controller.reloadVpn(), isTrue);

      expect(healed, ['bad key length']);
      expect(checked, ['{"new":1}', '{"healed":1}']);
      expect(reloads, 1);
      expect(controller.reloadRefusal, isNull);
    });

    test('туннель моргнул в ходе перезапуска — плашка выключенных узлов на месте',
        () async {
      CoreRejectState.I.resetForTest();
      addTearDown(CoreRejectState.I.resetForTest);
      answer = (config) => config == '{"new":1}'
          ? {'ok': false, 'error': 'bad key length'}
          : {'ok': true};
      controller.bindReloadRefusalHealer((error) async {
        CoreRejectState.I.finish(
            const CoreRejectRun(
                outcome: CoreRejectOutcome.startedWithDisabled,
                disabled: [DisabledNode(tag: 'QA-BAD', reason: 'bad key')]),
            restart: true);
        controller.debugSetConfigRaw('{"healed":1}');
        return (clean: true, error: '');
      });

      expect(await controller.reloadVpn(), isTrue);
      controller.debugHandleStatusEvent(const TunnelStatusEvent(
          status: TunnelStatus.disconnected, raw: 'Stopped'));

      expect(CoreRejectState.I.bannerVisible, isTrue);
      expect(CoreRejectState.I.bannerOnRestart, isTrue);

      // Следующее падение туннеля — уже обычное: плашка уходит.
      controller.debugHandleStatusEvent(const TunnelStatusEvent(
          status: TunnelStatus.connected, raw: 'Started'));
      controller.debugHandleStatusEvent(const TunnelStatusEvent(
          status: TunnelStatus.disconnected, raw: 'Stopped'));
      expect(CoreRejectState.I.bannerVisible, isFalse);
    });

    test('вылечить не вышло — как раньше, причина последнего отказа',
        () async {
      answer = (_) => {'ok': false, 'error': 'bad key length'};
      controller.bindReloadRefusalHealer((error) async {
        healed.add(error);
        return (clean: false, error: 'port in use');
      });

      expect(await controller.reloadVpn(), isFalse);

      expect(healed, hasLength(1), reason: 'один раз на перезапуск');
      expect(reloads, 0);
      expect(controller.state.tunnel, TunnelStatus.connected);
      expect(controller.reloadRefusal, 'port in use');
      expect(controller.state.lastError?.renderEn(),
          'Reload failed: port in use');
    });

    test('отменили — перезапуска нет, ошибки нет', () async {
      answer = (_) => {'ok': false, 'error': 'bad'};
      controller.bindReloadRefusalHealer(
          (_) async => (clean: false, error: ''));

      expect(await controller.reloadVpn(), isFalse);

      expect(reloads, 0);
      expect(controller.state.lastError, isNull);
    });

    test('reconnect: вылечено → обычные остановка и старт', () async {
      answer = (config) => config == '{"new":1}'
          ? {'ok': false, 'error': 'bad'}
          : {'ok': true};
      controller.bindReloadRefusalHealer((error) async {
        controller.debugSetConfigRaw('{"healed":1}');
        return (clean: true, error: '');
      });

      await controller.reconnect();

      expect(stops, 1);
    });

    test('VPN выключили, пока шло выключение узлов — перезапуска нет',
        () async {
      answer = (_) => {'ok': false, 'error': 'bad'};
      controller.bindReloadRefusalHealer((_) async {
        controller.debugSeedNodeState(
            group: 'vpn-1', activeNode: 'n1', tunnelUp: false);
        return (clean: true, error: '');
      });

      expect(await controller.reloadVpn(), isFalse);
      expect(reloads, 0);
    });
  });
}
