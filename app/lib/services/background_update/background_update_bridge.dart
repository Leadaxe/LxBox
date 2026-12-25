import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../controllers/subscription_controller/core_reject_ops.dart'
    show isMasqueTypeReject;
import '../../models/core_reject_verdict.dart';
import '../../models/server_list.dart';
import '../../vpn/box_vpn_client.dart' show CoreCheck;
import '../core_reject/core_reject_guard.dart';
import '../core_reject/core_reject_state.dart';
import '../app_log.dart';
import '../rule_set_auto_updater.dart';
import '../settings_storage.dart';
import '../source_update_notice.dart';
import '../../vpn/platform_channels.dart';
import '../debug/debug_registry.dart';
import '../subscription/auto_updater.dart';
import '../usage_stats/usage_sender.dart';
import 'start_repair.dart';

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
  /// над одними файлами). Починку старта VPN Android не прерывает: окно ждёт
  /// её итога, отсюда большой срок. Без канала (тесты) и при ошибке — сразу.
  static Future<void> awaitIdle() async {
    try {
      await _ch
          .invokeMethod<void>('awaitIdle')
          .timeout(const Duration(seconds: 90));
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
      // Ядро отвергло старт VPN (плитка, автоматизация…): чинит живое окно.
      if (call.method == 'repairStart') {
        final a = call.arguments;
        final r = await WindowStartRepair.I
            .run(a is Map ? a['error']?.toString() ?? '' : '');
        return {'ok': r.ok, 'cancelled': r.cancelled, 'error': r.error};
      }
      if (call.method == 'repairCancel') WindowStartRepair.I.cancel();
      return null;
    });
  }

  /// Проход без окна: ради чего Android его поднял. Ошибка канала — как
  /// раньше, только подписки. [repair] — чинить отвергнутый старт VPN: чем
  /// ядро на него ответило.
  static Future<({bool subs, bool usage, String? repair})>
      passReasons() async {
    try {
      final m = await _ch.invokeMapMethod<String, Object?>('passReasons');
      if (m != null) {
        return (
          subs: m['subs'] == true,
          usage: m['usage'] == true,
          repair: m['repair']?.toString(),
        );
      }
    } catch (_) {}
    return (subs: true, usage: false, repair: null);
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
  ///
  /// Задача 818 — итог пробы ядром: [disabled] — узлы, выключенные перед
  /// перезапуском (плашка «N disabled» при открытии окна), [refusal] — за что
  /// ядро не приняло конфиг (перезапуска не было; окно покажет «Reload
  /// failed: …»). [onStart] — узлы выключила починка старта, а не перезапуск.
  static Future<void> setNotice({
    int? servers,
    bool ruleSets = false,
    List<DisabledNode> disabled = const [],
    String? refusal,
    bool onStart = false,
  }) async {
    final coreReject = disabled.isEmpty && (refusal == null || refusal.isEmpty)
        ? null
        : jsonEncode({
            'disabled': [for (final d in disabled) d.toJson()],
            'refusal': ?refusal,
            if (onStart) 'start': true,
          });
    try {
      await _ch.invokeMethod<void>('setNotice', {
        'servers': servers,
        'ruleSets': ruleSets,
        'coreReject': ?coreReject,
      });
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
      _takeCoreReject(m['coreReject']);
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
  static List<DisabledNode> _pendingDisabled = const [];
  static String? _pendingRefusal;
  static bool _pendingOnStart = false;

  static void _takeCoreReject(Object? raw) {
    _pendingDisabled = const [];
    _pendingRefusal = null;
    _pendingOnStart = false;
    if (raw is! String || raw.isEmpty) return;
    try {
      final m = jsonDecode(raw);
      if (m is! Map) return;
      _pendingOnStart = m['start'] == true;
      final list = m['disabled'];
      if (list is List) {
        _pendingDisabled = [
          for (final d in list)
            if (d is Map && d['tag'] is String)
              DisabledNode(
                tag: d['tag'] as String,
                reason: d['reason']?.toString() ?? '',
                ref: CoreRejectNodeRef.fromParams({
                  for (final e in d.entries)
                    if (e.value is String) e.key.toString(): e.value as String,
                }),
              ),
        ];
      }
      final refusal = m['refusal'];
      if (refusal is String && refusal.isNotEmpty) _pendingRefusal = refusal;
    } catch (_) {}
  }

  /// Главный экран после бутстрапа: отметка, снятая [restoreNotice], —
  /// синяя плашка; узлы, выключенные проходом перед перезапуском, — та же
  /// плашка, что у перезапуска из окна (818); отказ ядра — [onRefusal].
  ///
  /// [restored] — узлы, которые окно уже включило обратно
  /// (`SubscriptionController.restoreMasqueRejects`): в плашке их нет, и отказ
  /// ядра из-за типа `masque` не показывается.
  static void applyPendingNotice({
    void Function(String refusal)? onRefusal,
    Set<CoreRejectNodeRef> restored = const {},
  }) {
    final servers = _pendingServers;
    final ruleSets = _pendingRuleSets;
    final disabled = [
      for (final d in _pendingDisabled)
        if (!restored.contains(d.ref)) d,
    ];
    final pending = _pendingRefusal;
    final refusal = restored.isNotEmpty &&
            pending != null &&
            isMasqueTypeReject(pending)
        ? null
        : pending;
    _pendingServers = null;
    _pendingRuleSets = false;
    _pendingDisabled = const [];
    _pendingRefusal = null;
    if (servers != null) SourceUpdateNotice.I.reportSubscriptions(servers);
    if (ruleSets) SourceUpdateNotice.I.reportRuleSets();
    if (disabled.isNotEmpty) {
      CoreRejectState.I.finish(
        CoreRejectRun(
          outcome: CoreRejectOutcome.startedWithDisabled,
          disabled: disabled,
        ),
        restart: !_pendingOnStart,
      );
    }
    if (refusal != null) onRefusal?.call(refusal);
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

  /// Проход без окна (задача 818): примет ли ядро конфиг — `Libbox.checkConfig`
  /// в `:bg`, как у окна. `null` — ответа нет (канал, `:bg`, 10 с).
  static Future<CoreCheck?> checkConfig(String config) async {
    try {
      final m = await _ch
          .invokeMapMethod<String, Object?>('checkConfig', {'config': config})
          .timeout(const Duration(seconds: 10));
      if (m == null) return null;
      return CoreCheck(
          ok: m['ok'] == true, error: m['error']?.toString() ?? '');
    } catch (e) {
      AppLog.I.warning('background update: core check failed: $e');
      return null;
    }
  }

  /// Починка старта VPN: [config] — тот же текст, что лежит на диске.
  static Future<bool> configMatchesFile(String config) async {
    try {
      return await _ch.invokeMethod<bool>(
              'configMatchesFile', {'config': config}) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Починка старта VPN без окна: итог — службе VPN сразу, движок закроется
  /// следом ([passDone]).
  static Future<void> repairDone(
      {required bool ok, required String error}) async {
    try {
      await _ch.invokeMethod<void>('repairDone', {'ok': ok, 'error': error});
    } catch (_) {}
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
