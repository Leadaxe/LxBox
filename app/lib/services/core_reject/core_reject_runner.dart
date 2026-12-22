/// Фича 478 — прогон страховки на одно нажатие Start, без экрана.
///
/// Раньше вся связка (состояние прогона, хост, пересборка, отмена) жила в
/// `home_screen.dart` приватным методом, и вызвать её мог только экран. Но
/// проверять фичу надо и снаружи: `POST /action/start-vpn-headless?guard=true`
/// поднимает VPN тем же автоматом на устройстве, где на экран смотреть некому.
/// Поэтому связка переехала сюда, а экран зовёт ровно её же — поведение
/// экрана не меняется, вопрос человеку и плашка по-прежнему его.
///
/// Что осталось у экрана: диалог предела кругов ([askPrompt]) и тихая
/// пересборка со снэкбарами ([rebuildAndSave]). Обе приходят параметром — без
/// них (Debug API, автозапуск, сторож) предел остаётся пределом, а пересборка
/// идёт молча через контроллер подписок.
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../controllers/home_controller.dart';
import '../../controllers/subscription_controller.dart';
import '../../models/stop_reason.dart';
import '../../vpn/box_vpn_client.dart' show CoreCheck;
import '../app_log.dart';
import 'core_reject_guard.dart';
import 'core_reject_host.dart';
import 'core_reject_state.dart';

Completer<CoreRejectRun>? _activeGuardRun;

/// Сброс незавершённого прогона страховки — между тест-файлами в общей сборке.
@visibleForTesting
void resetCoreRejectRunnerForTesting() => _activeGuardRun = null;

/// Тихая пересборка конфига без экрана: то же, что делает `_rebuildConfig`
/// экрана в `silent`-режиме, но без снэкбаров и `mounted`-проверок.
///
/// `null` — пересобрать нечем (lock §037, fatal-валидация) либо конфиг не
/// записался: автомату этого достаточно, чтобы прервать цикл.
Future<String?> rebuildConfigSilently(
  HomeController home,
  SubscriptionController sub,
) async {
  final config = await sub.generateConfig();
  if (config == null) return null;
  final ok = await home.saveParsedConfig(config);
  if (!ok) {
    sub.configDirty = true;
    return null;
  }
  return home.state.configRaw;
}

/// Один прогон страховки. Возвращает итог автомата — его же кладёт в
/// [CoreRejectState] (плашка, фаза для Debug API, ответ на вопрос предела).
///
/// [rebuildAndSave] — пересборка круга; `null` означает «через контроллеры,
/// молча» ([rebuildConfigSilently]). Экран передаёт свою, чтобы `silent`-режим
/// и его `mounted`-проверки остались как были.
///
/// [askPrompt] — вопрос человеку после предела кругов; `null` — пути без UI
/// (Debug API): тогда ждём [CoreRejectState.askPrompt] (в т.ч. заранее
/// поставленный `answer=keep`).
Future<CoreRejectRun?> runCoreRejectGuard({
  required HomeController home,
  required SubscriptionController sub,
  Future<String?> Function()? rebuildAndSave,
  Future<CoreRejectPrompt> Function(int limit)? askPrompt,
  /// §494 — `false` для `POST /action/start-vpn`: прежний путь без страховки.
  bool guard = true,
  /// §494 — реальный старт через `startVpnHeadless` (Debug API headless+guard).
  bool headless = false,
}) async {
  if (!guard) {
    unawaited(home.start());
    return null;
  }
  final active = _activeGuardRun;
  if (active != null && !active.isCompleted) return active.future;

  final runCompleter = Completer<CoreRejectRun>();
  _activeGuardRun = runCompleter;

  CoreRejectState.I.beginRun();
  final host = AppCoreRejectHost(
    home: home,
    sub: sub,
    headless: headless,
    rebuildAndSave:
        rebuildAndSave ?? () => rebuildConfigSilently(home, sub),
    askPrompt: askPrompt,
  );
  final automaton = CoreRejectGuard(host);
  // Отмена доступна всегда (спека раздел 3): кнопка Start в фазе тихого цикла
  // и `POST /core_reject/cancel` дотягиваются до автомата только отсюда — сам
  // он живёт ровно этот прогон.
  CoreRejectState.I.bindCancel(automaton.cancel);
  try {
    final run = await automaton.run();
    CoreRejectState.I.finish(run);
    if (run.outcome == CoreRejectOutcome.failed && run.error.isNotEmpty) {
      // Ошибка показывается обычным путём (экран слушает контроллер): автомат её
      // не перехватывает, а лишь довёл до неё быстрее.
      AppLog.I.warning('core reject guard: ${run.error}');
      // Задача 791 ч. 6 — кроме отказа `checkConfig`: его не принёс ни один
      // старт, и экран показывал бы ошибку первого старта.
      if (run.error != host.lastStartError) {
        home.showGuardError(StopError(run.error));
      }
    } else if (run.outcome == CoreRejectOutcome.failed && run.rebuildFailed) {
      // Ч. 7 — пересобрать нечем: ни старт, ни круг ошибки не принесли.
      // Ошибку сборки `generateConfig` уже записал в лог сам.
      AppLog.I.warning('core reject guard: config rebuild failed');
      home.showGuardError(StopGuardRebuildFailed(host.lastRebuildError));
    } else if (run.outcome == CoreRejectOutcome.stoppedByUser &&
        run.error.isNotEmpty) {
      // Ч. 7 — Stop на пределе кругов: последний отказ ядра. Отмена кнопкой
      // текста не несёт и ничего не показывает.
      if (run.error != host.lastStartError) {
        home.showGuardError(StopError(run.error));
      }
    }
    runCompleter.complete(run);
    return run;
  } catch (e, st) {
    runCompleter.completeError(e, st);
    rethrow;
  } finally {
    if (_activeGuardRun == runCompleter) _activeGuardRun = null;
  }
}

/// Задача 818, решение владельца 21.12.2026 — перезапуск живого VPN, конфиг
/// которого ядро не приняло. Узлы, названные ядром, выключаются тем же тихим
/// циклом, что при Start ([CoreRejectGuard.runAfterRefusal]), а работающий VPN
/// всё это время не тронут. `clean: true` — конфиг чист и сохранён, перезапуск
/// можно продолжать; иначе `error` — что показать человеку (пусто — отмена).
///
/// Параметры — как у [runCoreRejectGuard]: экран передаёт свою тихую
/// пересборку и диалог предела кругов. Проход обновления без окна передаёт
/// `home: null`, свою пересборку (без записи), свою пробу ядром
/// ([checkConfig]) и ответ Stop на месте вопроса.
Future<({bool clean, String error})> healReloadRefusal({
  required HomeController? home,
  required SubscriptionController sub,
  required String error,
  Future<String?> Function()? rebuildAndSave,
  Future<CoreRejectPrompt> Function(int limit)? askPrompt,
  Future<CoreCheck?> Function(String configJson)? checkConfig,

  /// `false` — чинится старт, а не перезапуск ([CoreRejectState.bannerOnRestart]).
  bool restart = true,
}) async {
  final rebuild = rebuildAndSave ??
      (home != null ? () => rebuildConfigSilently(home, sub) : null);
  if (rebuild == null) {
    throw ArgumentError('healReloadRefusal: no home and no rebuildAndSave');
  }
  CoreRejectState.I.beginRun();
  final host = AppCoreRejectHost(
    home: home,
    sub: sub,
    rebuildAndSave: rebuild,
    askPrompt: askPrompt,
    checkConfig: checkConfig,
  );
  final automaton = CoreRejectGuard(host);
  CoreRejectState.I.bindCancel(automaton.cancel);
  final run = await automaton.runAfterRefusal(error);
  CoreRejectState.I.finish(run, restart: restart);
  final clean = run.outcome == CoreRejectOutcome.startedWithDisabled;
  if (clean) {
    AppLog.I.info(
        'core reject on ${restart ? 'restart' : 'start'}: ${run.disabled.length} node(s) disabled');
    return (clean: true, error: '');
  }
  AppLog.I.warning(
      'core reject on ${restart ? 'restart' : 'start'}: ${run.outcome.name} ${run.error}');
  if (run.outcome == CoreRejectOutcome.stoppedByUser && run.error.isEmpty) {
    return (clean: false, error: '');
  }
  return (clean: false, error: run.error.isNotEmpty ? run.error : error);
}
