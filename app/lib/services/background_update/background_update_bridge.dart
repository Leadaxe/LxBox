import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../models/server_list.dart';
import '../app_log.dart';
import '../rule_set_auto_updater.dart';
import '../settings_storage.dart';
import '../source_update_notice.dart';
import '../../vpn/platform_channels.dart';
import '../debug/debug_registry.dart';
import '../subscription/auto_updater.dart';
import '../usage_stats/usage_sender.dart';

/// 027F — обновление подписок и наборов правил при закрытом окне. Выключатель
/// на случай отката: `false` — [reschedule] снимает будильник, фоновой работы
/// нет.
const bool kBackgroundUpdateEnabled = true;

/// Мост к будильнику на стороне Android (`BackgroundUpdate.kt`). Правило
/// «пора ли» — только здесь, в Dart; Android получает одно число —
/// ближайший срок — и без него движок не поднимает.
class BackgroundUpdateBridge {
  BackgroundUpdateBridge._();

  static const _ch = MethodChannel(PlatformChannels.bgUpdate);

  /// Наборы правил, не скачавшиеся в фоне, пробуем снова не раньше чем через
  /// сутки: у наборов нет min-retry подписок, а фоновый запуск — каждый час.
  static const ruleSetsRetryAfterFailure = Duration(hours: 24);

  /// «Никогда» для Android (`Long.MAX_VALUE` не проходит канал как int64
  /// без потерь у всех версий — берём заведомо далёкий срок).
  static const _never = 1 << 62;

  /// Окно, до первого чтения хранилища: идущий фоновый проход
  /// останавливается, окно ждёт его конца (два движка — два кэша настроек
  /// над одними файлами). Без канала (тесты) и при ошибке — сразу.
  static Future<void> awaitIdle() async {
    try {
      await _ch
          .invokeMethod<void>('awaitIdle')
          .timeout(const Duration(seconds: 25));
    } catch (_) {}
  }

  /// Окно: будильник просит сделать проход окна (окно живо, движок без окна
  /// не поднимается). [subs] — пора подпискам, [usage] — статистике; без
  /// аргументов (старый Kotlin) — только подписки.
  static void attachWindow(
      Future<void> Function({required bool subs, required bool usage}) onTick) {
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'tick') {
        final a = call.arguments;
        final subs = a is Map ? a['subs'] != false : true;
        final usage = a is Map && a['usage'] == true;
        unawaited(onTick(subs: subs, usage: usage));
      }
      return null;
    });
  }

  /// Проход без окна: ради чего Android его поднял. Ошибка канала — как
  /// раньше, только подписки.
  static Future<({bool subs, bool usage})> passReasons() async {
    try {
      final m = await _ch.invokeMapMethod<String, Object?>('passReasons');
      if (m != null) return (subs: m['subs'] == true, usage: m['usage'] == true);
    } catch (_) {}
    return (subs: true, usage: false);
  }

  /// Ближайший срок среди подписок [lists] и наборов правил; `null` —
  /// автоматически не обновится ничего.
  static Future<DateTime?> computeNextDue(List<ServerList> lists) async {
    final updateDisabled = await SettingsStorage.getAutoUpdateDisabledSubs();
    DateTime? best;
    void take(DateTime? d) {
      if (d != null && (best == null || d.isBefore(best!))) best = d;
    }

    for (final l in lists) {
      if (l is SubscriptionServers) {
        take(nextAutoUpdateAt(l, updateDisabled: updateDisabled));
      }
    }
    var rs = await RuleSetAutoUpdater.nextDueAt(
        await SettingsStorage.getCustomRules());
    if (rs != null) {
      final failedAt = await _ruleSetsFailedAt();
      if (failedAt != null) {
        final retry = failedAt.add(ruleSetsRetryAfterFailure);
        if (retry.isAfter(rs)) rs = retry;
      }
      take(rs);
    }
    return best;
  }

  /// Поставить (или снять) будильник по текущему хранилищу. Окно зовёт при
  /// уходе в фон, проход — в конце. No-throw.
  static Future<void> reschedule() async {
    try {
      var enabled =
          kBackgroundUpdateEnabled && await SettingsStorage.getAutoUpdateSubs();
      DateTime? due;
      if (enabled) {
        due = await computeNextDue(await SettingsStorage.getServerLists());
        enabled = due != null;
      }
      await _ch.invokeMethod<void>('schedule', {
        'enabled': enabled,
        'nextDueAtMs': due?.millisecondsSinceEpoch ?? _never,
      });
    } on MissingPluginException {
      // Тесты, платформа без будильника.
    } catch (e) {
      AppLog.I.warning('background update: reschedule failed: $e');
    }
  }

  /// Проход без окна сменил подписки ([servers] — серверов в включённых
  /// подписках) и/или наборы правил: отметка для плашки при открытии окна.
  static Future<void> setNotice({int? servers, bool ruleSets = false}) async {
    try {
      await _ch.invokeMethod<void>(
          'setNotice', {'servers': servers, 'ruleSets': ruleSets});
    } catch (e) {
      AppLog.I.warning('background update: notice not saved: $e');
    }
  }

  /// Окно при открытии, до первого чтения хранилища: отметка фонового
  /// прохода → синяя плашка; сменились наборы правил → конфиг грязный (их
  /// файлы mtime настроек не трогают, и сверка mtime этого не увидит).
  static Future<void> restoreNotice() async {
    try {
      final m = await _ch.invokeMapMethod<String, Object?>('takeNotice');
      if (m == null) return;
      final servers = m['servers'];
      final ruleSets = m['ruleSets'] == true;
      _pendingServers = servers is int ? servers : null;
      _pendingRuleSets = ruleSets;
      if (ruleSets) {
        // Тихо, как у загрузки набора в окне (801): без плашки «Settings
        // changed», пересборка на старте окна.
        await SettingsStorage.asSourceContentUpdate(
            () async => SettingsStorage.markConfigDirty());
      }
    } catch (_) {}
  }

  static int? _pendingServers;
  static bool _pendingRuleSets = false;

  /// Главный экран после бутстрапа: отметка, снятая [restoreNotice], —
  /// синяя плашка.
  static void applyPendingNotice() {
    final servers = _pendingServers;
    final ruleSets = _pendingRuleSets;
    _pendingServers = null;
    _pendingRuleSets = false;
    if (servers != null) SourceUpdateNotice.I.reportSubscriptions(servers);
    if (ruleSets) SourceUpdateNotice.I.reportRuleSets();
  }

  /// Наборы правил: фоновый проход (окна по просьбе будильника или без
  /// окна), если после прошлой неудачи прошли сутки. `null` — пропущен.
  static Future<({bool changed, bool failed})?> runRuleSetsIfAllowed(
      {required bool Function() halted}) async {
    final failedAt = await _ruleSetsFailedAt();
    if (failedAt != null &&
        DateTime.now().difference(failedAt) < ruleSetsRetryAfterFailure) {
      return null;
    }
    final r = await RuleSetAutoUpdater.runBackgroundPass(halted: halted);
    if (r.failed) await markRuleSetsFailed();
    return r;
  }

  static Future<DateTime?> _ruleSetsFailedAt() async {
    try {
      final ms = await _ch.invokeMethod<int>('ruleSetsAttemptMs') ?? 0;
      return ms > 0 ? DateTime.fromMillisecondsSinceEpoch(ms) : null;
    } catch (_) {
      return null;
    }
  }

  /// Фоновый проход наборов правил с неудачей: следующий — через сутки.
  static Future<void> markRuleSetsFailed() async {
    try {
      await _ch.invokeMethod<void>('markRuleSetsAttempt');
    } catch (_) {}
  }

  /// Проход без окна: записать конфиг (тем же путём, что окно). `changed` —
  /// текст файла стал другим.
  static Future<({bool ok, bool changed})> saveConfig(String config) async {
    try {
      final m = await _ch.invokeMapMethod<String, Object?>(
          'saveConfig', {'config': config});
      return (ok: m?['ok'] == true, changed: m?['changed'] == true);
    } catch (e) {
      AppLog.I.warning('background update: config not saved: $e');
      return (ok: false, changed: false);
    }
  }

  /// Проход без окна: туннель поднят.
  static Future<bool> tunnelUp() async {
    try {
      return await _ch.invokeMethod<bool>('tunnelUp') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Проход без окна: перезапустить ядро на записанном конфиге. Итог —
  /// событием статуса в `:bg`; отказ ядра закрывает туннель с причиной.
  static Future<bool> reloadVpn() async {
    try {
      return await _ch.invokeMethod<bool>('reloadVpn') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Проход без окна закончен — Android закрывает движок.
  /// [summary] — итог прохода: движок без окна держит журнал только в
  /// памяти, строка уходит в logcat (тег BgUpdate).
  static Future<void> passDone([String? summary]) async {
    try {
      await _ch.invokeMethod<void>('passDone', {'summary': summary});
    } catch (_) {}
  }

  /// Проход без окна: просьба остановиться ([onHalt]).
  static void attachPass(void Function() onHalt) {
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'halt') onHalt();
      return null;
    });
  }
}

/// 027F — окно: при уходе в фон ставит будильник по свежему хранилищу (окно
/// закрывают только через фон), по просьбе будильника делает свой проход
/// подписок. Регистрируется в `main()`.
class BackgroundUpdateWindowObserver with WidgetsBindingObserver {
  BackgroundUpdateWindowObserver._();
  static final BackgroundUpdateWindowObserver I =
      BackgroundUpdateWindowObserver._();

  void attach() {
    WidgetsBinding.instance.addObserver(this);
    BackgroundUpdateBridge.attachWindow(
        ({required bool subs, required bool usage}) async {
      // Статистика: свёрнутое окно могло проспать свой таймер.
      if (usage) unawaited(UsageSender.I.check());
      if (!subs) return;
      await DebugRegistry.I.autoUpdater?.maybeUpdateAll(UpdateTrigger.periodic);
      // Наборы правил окно само проверяет только на экране; будильник при
      // свёрнутом окне догоняет их тем же фоновым входом.
      final rs = DebugRegistry.I.ruleSetAutoUpdater;
      if (rs == null) return;
      final r =
          await BackgroundUpdateBridge.runRuleSetsIfAllowed(halted: () => false);
      if (r != null && r.changed) await rs.reactToBackgroundChange();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      unawaited(BackgroundUpdateBridge.reschedule());
    }
  }
}
