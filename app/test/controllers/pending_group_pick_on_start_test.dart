// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/models/tunnel_status.dart';
import 'package:lxbox/services/build_records_store.dart';
import 'package:lxbox/services/config_dirty_check.dart';
import 'package:lxbox/services/haptic_service.dart';
import 'package:lxbox/services/pending_group_picks.dart';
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

/// Запасной путь окна: на захвате снимка новой сессии ядра (старт,
/// перезагрузка) окно зовёт функцию службы `ccApplyPendingGroupPicks`, если
/// пары ждут; приняло ядро выбор — снимок групп обновляется. Решение и
/// выбор — в службе (`PendingGroupPicksTest.kt`).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methods = MethodChannel('com.leadaxe.lxbox/methods');
  const ccStatus = MethodChannel('lxbox/cc/status');
  const ccGroups = MethodChannel('lxbox/cc/groups');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Directory tempDir;
  late HomeController controller;
  late List<String> calls;
  late int applyResult;
  late int configSeq;
  late bool diskMatchesCore; // конфиг на диске = работающий в ядре
  Completer<void>? holdApply;
  late String coreSelected;
  String? picksAtSave; // файл пар в момент записи конфига

  String running() =>
      '{"outbounds":[{"type":"direct","tag":"direct-$configSeq"}]}';

  // Конфиг на диске: тот, что крутит ядро, или новая сборка без перезапуска.
  Future<void> writeDisk() async {
    final dir = await ConfigDirtyCheck.configDir();
    File('${dir.path}/singbox_config.json').writeAsStringSync(diskMatchesCore
        ? running()
        : '{"outbounds":[{"type":"direct","tag":"rebuilt"}]}');
  }

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('pending_pick_start_');
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    HapticService.I.enabled = false;
    ConfigDirtyCheck.resetForTesting();
    PendingGroupPicks.resetForTesting();
    BuildRecordsStore.resetForTesting();
    picksAtSave = null;
    calls = [];
    applyResult = 1;
    configSeq = 0;
    diskMatchesCore = true;
    holdApply = null;
    coreSelected = 'G1';
    messenger.setMockMethodCallHandler(methods, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'ccGetRunningConfig':
          return running();
        case 'getAutoRedirect':
          return false;
        case 'formatConfig':
          return (call.arguments as Map)['config'] as String;
        case 'saveConfig':
          final dir = await ConfigDirtyCheck.configDir();
          final f = File('${dir.path}/${PendingGroupPicks.fileName}');
          picksAtSave = f.existsSync() ? f.readAsStringSync() : null;
          return true;
        case 'reloadVPN':
          configSeq++;
          await writeDisk();
          return true;
        case 'ccApplyPendingGroupPicks':
          await holdApply?.future;
          if (applyResult > 0) coreSelected = 'G2';
          return applyResult;
        case 'ccGetGroups':
          return <dynamic>[
            {
              'tag': 'GSel',
              'type': 'selector',
              'selectable': true,
              'selected': coreSelected,
              'items': <dynamic>[],
            },
          ];
      }
      return null;
    });
    for (final ch in [ccStatus, ccGroups]) {
      messenger.setMockMethodCallHandler(ch, (call) async => null);
    }
    controller = HomeController();
  });

  tearDown(() async {
    controller.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    for (final ch in [methods, ccStatus, ccGroups]) {
      messenger.setMockMethodCallHandler(ch, null);
    }
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<void> pendingFile() async {
    await writeDisk();
    final dir = await ConfigDirtyCheck.configDir();
    File('${dir.path}/${PendingGroupPicks.fileName}')
        .writeAsStringSync('{"format":1,"config_sha256":"x","picks":{"GSel":"G2"}}');
  }

  // Захват снимка после перезагрузки ждёт паузу контроллера (~1,2 с).
  Future<void> settle([int ms = 400]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  void started() => controller.debugHandleStatusEvent(
        const TunnelStatusEvent(status: TunnelStatus.connected, raw: 'Started'),
      );

  int count(String m) => calls.where((c) => c == m).length;

  // Ждать условия, а не фиксированную паузу: под нагрузкой (параллельный
  // прогон) пауза не успевала.
  Future<void> until(bool Function() done, [int ms = 8000]) async {
    final sw = Stopwatch()..start();
    while (!done() && sw.elapsedMilliseconds < ms) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  test('старт: пары ждут — один вызов службы, снимок групп обновлён',
      () async {
    await pendingFile();
    started();
    await until(() => controller.state.groupOf('GSel')?.selected == 'G2');
    await settle();
    expect(count('ccApplyPendingGroupPicks'), 1);
    final i = calls.indexOf('ccApplyPendingGroupPicks');
    expect(calls.sublist(i + 1), contains('ccGetGroups'));
    expect(controller.state.groupOf('GSel')?.selected, 'G2');
  });

  test('служба уже применила (0) — один вызов, без ошибок', () async {
    await pendingFile();
    applyResult = 0;
    started();
    await until(() => count('ccApplyPendingGroupPicks') > 0);
    await settle();
    expect(count('ccApplyPendingGroupPicks'), 1);
    expect(controller.state.lastError, isNull);
  });

  test('ядро не отвечает (-1) — без ошибок', () async {
    await pendingFile();
    applyResult = -1;
    started();
    await until(() => count('ccApplyPendingGroupPicks') > 0);
    await settle();
    expect(count('ccApplyPendingGroupPicks'), 1);
    expect(controller.state.lastError, isNull);
  });

  test('ядро на прежнем конфиге (сборка без перезапуска) — служба не зовётся',
      () async {
    diskMatchesCore = false;
    await pendingFile();
    started();
    await settle();
    expect(calls, contains('ccGetRunningConfig'));
    expect(count('ccApplyPendingGroupPicks'), 0);
  });

  test('пар нет — служба не зовётся', () async {
    started();
    await settle();
    expect(calls, contains('ccGetRunningConfig'));
    expect(count('ccApplyPendingGroupPicks'), 0);
  });

  test('перезагрузка конфига — снова запасной проход', () async {
    await pendingFile();
    started();
    await settle();
    await controller.reloadVpn();
    await until(() => count('ccApplyPendingGroupPicks') > 1);
    await settle();
    expect(count('ccApplyPendingGroupPicks'), 2);
  });

  test('проходы окна не накладываются', () async {
    await pendingFile();
    holdApply = Completer<void>();
    started();
    await settle();
    // Первый проход висит в службе; перезагрузка даёт новый захват.
    await controller.reloadVpn();
    await settle(2000);
    expect(calls.where((c) => c == 'ccGetRunningConfig').length,
        greaterThan(1));
    expect(count('ccApplyPendingGroupPicks'), 1);
    holdApply!.complete();
    await settle();
    expect(count('ccApplyPendingGroupPicks'), 1);
  });

  group('запись конфига', () {
    const built = '{"outbounds":[{"tag":"GSel","type":"selector",'
        '"outbounds":["G1","G2"],"default":"G2"}]}';

    test('сборка: пары под новый текст — до записи конфига', () async {
      await pendingFile();
      BuildRecordsStore.stage(built, const BuildRecords());
      expect(await controller.saveParsedConfig(built), isTrue);
      final j = jsonDecode(picksAtSave!) as Map;
      expect(j['config_sha256'], sha256.convert(utf8.encode(built)).toString());
      expect(j['picks'], {'GSel': 'G2'});
    });

    test('чужой текст — файл пар удалён до записи конфига', () async {
      await pendingFile();
      expect(await controller.saveParsedConfig(built), isTrue);
      expect(picksAtSave, isNull);
    });
  });

  // Задача 811 — настройки заменены, а конфиг на диске прежних: служба его не
  // запускает. Start окна пересобирает грязный конфиг раньше; сюда доходит
  // только непересобранный — закреплённый стартует, остальной нет.
  group('старт окна после замены настроек', () {
    setUp(() async {
      SettingsStorage.resetCacheForTesting();
      await writeDisk();
    });
    tearDown(() async {
      await PendingGroupPicks.read();
      SettingsStorage.resetCacheForTesting();
    });

    test('отметка поверх конфига на диске — служба не зовётся', () async {
      await PendingGroupPicks.settingsReplaced();
      await controller.start();
      expect(calls, isNot(contains('startVPN')));
      // Причину (ошибку сборки) показали раньше; кнопка не молчит.
      expect(controller.state.lastError?.renderEn(), 'Failed to start VPN');
    });

    test('конфиг закреплён — стартует, отметка его больше не держит',
        () async {
      await SettingsStorage.setConfigLockedForDebug(true);
      await PendingGroupPicks.settingsReplaced();
      await controller.start();
      expect(calls, contains('startVPN'));
      expect(await PendingGroupPicks.configPredatesSettings(), isFalse);
      // Посев ждёт сборки после снятия блокировки.
      final dir = await ConfigDirtyCheck.configDir();
      final j = jsonDecode(File('${dir.path}/${PendingGroupPicks.fileName}')
          .readAsStringSync()) as Map;
      expect(j.containsKey(PendingGroupPicks.replacedKey), isTrue);
    });

    test('закрепление снято — конфиг прежних настроек снова устаревший',
        () async {
      await SettingsStorage.setConfigLockedForDebug(true);
      await PendingGroupPicks.settingsReplaced();
      await controller.start();
      expect(await PendingGroupPicks.configPredatesSettings(), isFalse);
      await SettingsStorage.setConfigLockedForDebug(false);
      expect(await PendingGroupPicks.configPredatesSettings(), isTrue,
          reason: 'служба без окна его не запустит, окно пересоберёт');
    });

    test('снятие закрепления без отметки ничего не пишет', () async {
      await SettingsStorage.setConfigLockedForDebug(true);
      await SettingsStorage.setConfigLockedForDebug(false);
      final dir = await ConfigDirtyCheck.configDir();
      expect(File('${dir.path}/${PendingGroupPicks.fileName}').existsSync(),
          isFalse);
      expect(File('${dir.path}/${PendingGroupPicks.lockFileName}').existsSync(),
          isFalse);
    });

    test('конфиг с тех пор переписан — стартует', () async {
      await PendingGroupPicks.settingsReplaced();
      diskMatchesCore = false;
      await writeDisk();
      await controller.start();
      expect(calls, contains('startVPN'));
    });

    test('без отметки — стартует', () async {
      await controller.start();
      expect(calls, contains('startVPN'));
    });
  });
}
