/// Фича 478 / задача 818 — починка старта VPN, который запустила не страховка
/// окна: плитка, загрузка телефона, автоматизация, сторож, Always-on. Ядро
/// отвергло конфиг, служба VPN осталась в «Starting…» и ждёт исправленного
/// конфига (`StartRepair.kt`); старт она повторит сама, ровно один раз.
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../controllers/subscription_controller.dart';
import '../../vpn/box_vpn_client.dart' show CoreCheck;
import '../app_log.dart';
import '../core_reject/core_reject_guard.dart';
import '../core_reject/core_reject_state.dart';
import '../debug/debug_registry.dart';
import 'background_pass.dart' show checkBeforeBackgroundReload;
import 'background_update_bridge.dart';

/// [ok] — конфиг, который ядро приняло, записан: старт можно повторить.
/// [cancelled] — отменил человек. [error] — последний отказ ядра (пусто —
/// нового отказа нет, причина прежняя). [disabled] — узлы для плашки.
typedef StartRepairResult = ({
  bool ok,
  bool cancelled,
  String error,
  List<DisabledNode> disabled,
});

const StartRepairResult _notRepaired =
    (ok: false, cancelled: false, error: '', disabled: <DisabledNode>[]);

/// Пересобрать конфиг по текущим настройкам и выключить узлы, которые
/// отвергает ядро. [save] зовётся только с конфигом, который ядро приняло;
/// иначе на диске остаётся прежний.
///
/// [error] — чем ядро ответило на старт. Собрался тот же текст, что на диске
/// ([matchesFile]), — его вердикт уже известен, и это [error]: старт
/// отвергает и то, что `checkConfig` пропускает (занятый порт), и такой
/// конфиг второй раз «принятым» не считается.
Future<StartRepairResult> repairRefusedStart({
  required SubscriptionController sub,
  required String error,
  required Future<CoreCheck?> Function(String config) check,
  required Future<bool> Function(String config) matchesFile,
  required Future<bool> Function(String config) save,
  required bool Function() halted,
  @visibleForTesting
  Future<({bool clean, String error})> Function(
    String error,
    Future<String?> Function() rebuild,
  )? heal,
}) async {
  AppLog.I.warning('start repair: the core refused the start: $error');
  final built = await sub.generateConfig();
  if (built == null) {
    AppLog.I.warning('start repair: config not built');
    return _notRepaired;
  }
  var known = await matchesFile(built);
  if (halted()) return _notRepaired;
  final verdict = await checkBeforeBackgroundReload(
    sub: sub,
    config: built,
    check: (config) async {
      if (known) {
        known = false;
        return CoreCheck(ok: false, error: error);
      }
      return check(config);
    },
    heal: heal,
    restart: false,
  );
  final config = verdict.config;
  if (halted()) return _notRepaired;
  if (config == null) {
    final refusal = verdict.refusal;
    AppLog.I.warning('start repair: failed, '
        '${refusal != null ? 'the core refused the config: $refusal' : 'no answer from the core'}');
    return (
      ok: false,
      cancelled: false,
      error: refusal ?? '',
      disabled: const <DisabledNode>[],
    );
  }
  if (!await save(config)) {
    AppLog.I.warning('start repair: config not saved');
    return _notRepaired;
  }
  AppLog.I.info(
      'start repair: ${verdict.disabled.length} node(s) disabled, starting again');
  return (ok: true, cancelled: false, error: '', disabled: verdict.disabled);
}

/// Починка в живом окне (в том числе свёрнутом): тот же ход на его
/// контроллерах. Плашку «N disabled» окно ставит сразу.
class WindowStartRepair {
  WindowStartRepair._();
  static final WindowStartRepair I = WindowStartRepair._();

  /// Окно ещё загружается: ждём его контроллеры не дольше.
  static const _readyTimeout = Duration(seconds: 30);

  Object? _active;
  bool _healing = false;

  Future<StartRepairResult> run(String error) async {
    final token = _active = Object();
    bool halted() => _active != token;
    try {
      final deadline = DateTime.now().add(_readyTimeout);
      while (!DebugRegistry.I.ready) {
        if (halted() || DateTime.now().isAfter(deadline)) return _notRepaired;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      final home = DebugRegistry.I.home!;
      final sub = DebugRegistry.I.sub!;
      home.holdStartTimeout();
      try {
        await sub.rehydrationDone;
        // Свой прогон страховки уже идёт (кнопка Start): второй рядом с ним
        // делил бы одно состояние.
        if (halted() || CoreRejectState.I.guardActive) return _notRepaired;
        _healing = true;
        final r = await repairRefusedStart(
          sub: sub,
          error: error,
          check: BackgroundUpdateBridge.checkConfig,
          matchesFile: BackgroundUpdateBridge.configMatchesFile,
          save: (config) async {
            final ok = await home.saveParsedConfig(config);
            if (!ok) sub.configDirty = true;
            return ok;
          },
          halted: halted,
        );
        if (r.ok) return r;
        // Собранное не записано — настройки новее конфига на диске.
        sub.configDirty = true;
        final s = CoreRejectState.I;
        return (
          ok: false,
          cancelled: s.lastOutcome == CoreRejectOutcome.stoppedByUser &&
              s.lastError.isEmpty,
          error: r.error,
          disabled: r.disabled,
        );
      } finally {
        _healing = false;
        home.releaseStartTimeout();
      }
    } catch (e) {
      AppLog.I.warning('start repair: $e');
      return _notRepaired;
    } finally {
      if (!halted()) _active = null;
    }
  }

  /// Служба VPN больше не ждёт (Stop, срок вышел).
  void cancel() {
    if (_active == null) return;
    _active = null;
    if (_healing) CoreRejectState.I.cancelRun();
  }
}
