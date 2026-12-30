import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';

import '../models/app_info.dart';
import '../models/background_mode.dart';
import '../models/memory_limit_setting.dart';
import '../models/tunnel_status.dart';
import '../services/app_log.dart';
import '../services/l10n/app_language_reconcile.dart'
    show AppLanguageNativeState;
import 'platform_channels.dart';
import 'slow_calls_log.dart';

// Method-name + timeout константы вынесены `part`'ами (та же библиотека, тот же
// приватный доступ к `_Methods` / `_Timeouts` из [BoxVpnClient]).
part 'box_vpn_client/method_names.dart';
part 'box_vpn_client/timeouts.dart';
part 'box_vpn_client/models.dart';

/// Thin Dart wrapper над native MethodChannel/EventChannel для VPN-control.
/// Заменяет внешний `flutter_singbox_vpn` plugin.
///
/// **Контракт типов:** все публичные методы возвращают типизированные
/// модели (`TunnelStatus`, `BackgroundMode`, `AppInfo`) — парсинг строк из
/// native происходит внутри клиента, не пробивает сквозь callsite'ы.
///
/// **Timeout policy:** каждый MethodChannel-вызов обёрнут в `.timeout()` с
/// per-метода-настроенным значением (см. [_Timeouts]). На таймауте — лог
/// в `AppLog` + safe-default fallback (например `tunnel: disconnected` для
/// `getVpnStatus`). Это нужно потому что мы видели реальные deadlock'и где
/// native не отвечал на запрос — без таймаута Flutter UI блокировался.
///
/// **Singleton + DI:** доступ через [BoxVpnClient.I]. Для юнит-тестов —
/// [BoxVpnClient.forTest] с инжектируемыми channel'ами. Default
/// конструктор `BoxVpnClient()` тоже возвращает singleton для совместимости
/// с существующими callsite'ами.
class BoxVpnClient {
  /// Default конструктор — alias для [I]. Сохранён для обратной совместимости
  /// (12+ callsite'ов в коде используют `BoxVpnClient()`). Новый код
  /// предпочтительнее использует `BoxVpnClient.I` явно.
  factory BoxVpnClient() => I;

  BoxVpnClient._({MethodChannel? methods, EventChannel? events})
      : _methods = methods ?? const MethodChannel(_kMethodsChannel),
        _events = events ?? const EventChannel(_kStatusChannel);

  /// Production singleton. По стилю `AppLog.I`, `HapticService.I`.
  static final BoxVpnClient I = BoxVpnClient._();

  /// Тестовая фабрика — позволяет инжектировать mock channel'ы. В production
  /// не использовать.
  @visibleForTesting
  factory BoxVpnClient.forTest({
    MethodChannel? methods,
    EventChannel? events,
  }) =>
      BoxVpnClient._(methods: methods, events: events);

  // §141 P2.4e — алиасы на централизованные имена (`PlatformChannels`).
  static const _kMethodsChannel = PlatformChannels.methods;
  static const _kStatusChannel = PlatformChannels.statusEvents;

  final MethodChannel _methods;
  final EventChannel _events;

  // ---------------------------------------------------------------------------
  // Config
  // ---------------------------------------------------------------------------

  /// Save sing-box JSON config to native storage.
  Future<bool> saveConfig(String config) async {
    final ok = await _invoke<bool>(
      _Methods.saveConfig,
      args: {'config': config},
      timeout: _Timeouts.config,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  /// §316 — реальный native `Context.filesDir` (там ядро держит
  /// `CrashReport-*.log` и `stderr.log`). `null` = канал недоступен.
  ///
  /// ВАЖНО: это НЕ `getApplicationDocumentsDirectory()` — у Flutter тот
  /// указывает на `app_flutter`, а native/ядро пишут в `files`. Пока
  /// диагностика ходила по Dart-пути, файлы ядра не находились никогда.
  Future<String?> getFilesDir() async {
    try {
      return await _invoke<String>(
        _Methods.getFilesDir,
        timeout: _Timeouts.config,
        onTimeoutValue: null,
      );
    } catch (_) {
      return null;
    }
  }

  /// §768 — конфиг на диске собран другой версией приложения (метки версии
  /// нет или она чужая). Канал недоступен или ошибка — `false`: поведение
  /// как до §768.
  Future<bool> isConfigFromOtherVersion() async {
    try {
      final v = await _invoke<bool>(
        _Methods.isConfigFromOtherVersion,
        timeout: _Timeouts.config,
        onTimeoutValue: false,
      );
      return v ?? false;
    } catch (_) {
      return false;
    }
  }

  /// §768 — забрать пометку «фоновый старт отказал из-за конфига прошлой
  /// версии и ждёт пересборки». Пометка снимается этим вызовом.
  Future<bool> takeStartAfterRebuild() async {
    try {
      final v = await _invoke<bool>(
        _Methods.takeStartAfterRebuild,
        timeout: _Timeouts.config,
        onTimeoutValue: false,
      );
      return v ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Read current config from native storage. Empty fallback `{}` чтобы
  /// caller (Builder) мог parse'ить без null-проверок.
  Future<String> getConfig() async {
    final cfg = await _invoke<String>(
      _Methods.getConfig,
      timeout: _Timeouts.config,
      onTimeoutValue: '{}',
    );
    return cfg ?? '{}';
  }

  // ---------------------------------------------------------------------------
  // VPN lifecycle
  // ---------------------------------------------------------------------------

  /// Request VPN start (may trigger system permission dialog). [guarded] —
  /// отказ ядра разберёт страховка окна (фича 478), службе чинить не нужно.
  Future<bool> startVPN({bool guarded = false}) async {
    final reply = _methods
        .invokeMethod<bool>(_Methods.startVPN, {'guarded': guarded});
    // Задача 372 — пока человек читает системный запрос разрешения, старт не
    // завис: срок считается заново, после ответа — ещё один целиком.
    var consentWasOpen = false;
    while (true) {
      try {
        return await reply.timeout(_Timeouts.startVpn) ?? false;
      } on TimeoutException {
        final open = await _consentOpen();
        if (open || consentWasOpen) {
          consentWasOpen = open;
          continue;
        }
        AppLog.I.error('BoxVpnClient: ${_Methods.startVPN} timed out after '
            '${_Timeouts.startVpn.inSeconds}s');
        return false;
      }
    }
  }

  Future<bool> _consentOpen() async {
    try {
      return await _invoke<bool>(
            _Methods.isVpnConsentOpen,
            timeout: _Timeouts.status,
            onTimeoutValue: false,
          ) ??
          false;
    } on MissingPluginException {
      return false;
    }
  }

  /// §165 — headless-старт без Activity/consent (Debug API / automation).
  /// Работает ТОЛЬКО если VPN-разрешение уже выдано. Возвращает
  /// `(started, needsConsent)`: started=false+needsConsent=true → разрешения
  /// нет, нужен ручной старт из UI.
  Future<({bool started, bool needsConsent})> startVpnHeadless(
      {bool guarded = false}) async {
    final r = await _invoke<Map<dynamic, dynamic>>(
      _Methods.startVpnHeadless,
      args: {'guarded': guarded},
      timeout: _Timeouts.startVpn,
      onTimeoutValue: const {'started': false, 'needs_consent': false},
    );
    return (
      started: r?['started'] == true,
      needsConsent: r?['needs_consent'] == true,
    );
  }

  /// Request VPN stop. **Блокирующий** на native до `setStatus(Stopped)` —
  /// cleanup libbox + broadcast Stopped. Возвращает true on success, false
  /// on таймаут. Позволяет caller'у безопасно делать `await stopVPN()` →
  /// `await startVPN()` без race в `onStartCommand` (guard там
  /// `if (status != Stopped) silent return`).
  Future<bool> stopVPN() async {
    final ok = await _invoke<bool>(
      _Methods.stopVPN,
      timeout: _Timeouts.stopVpn,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  /// §129 — **жёсткая** остановка для случая, когда ядро зависло вхолостую
  /// (detour AWG→WG, #2): dial наружу заклинило, `setStatus(Stopped)` не
  /// приходит, обычный [stopVPN] виснет на teardown и не убивает VpnService.
  /// Fire-and-forget: native шлёт broadcast и сразу отвечает — `doForceStop`
  /// делает `stopSelf()` не дожидаясь ядра, teardown идёт фоном best-effort.
  /// Звать в точке таймаута `_armTransientTimeout`, НЕ вместо обычного stop.
  Future<bool> forceStopVPN() async {
    final ok = await _invoke<bool>(
      _Methods.forceStopVPN,
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  /// Debug API: точный срок, за который ядро должно подняться на старте и на
  /// перезапуске ([ms] > 0), или формула ([ms] = 0). Лежит файлом в процессе
  /// VPN до `ms = 0`. Возвращает применённое значение (0 — формула), `null` — мост не
  /// ответил.
  Future<int?> setCoreHangLimit(int ms) async {
    final r = await _invoke<Object?>(
      _Methods.setCoreHangLimit,
      args: {'ms': ms},
      timeout: _Timeouts.settings,
      onTimeoutValue: null,
    );
    return r is num ? r.toInt() : null;
  }

  /// Pull-запрос текущего статуса. Нужен на init — `onStatusChanged` шлёт
  /// только переходы; если Flutter-процесс перезапустился, а сервис всё ещё
  /// `Started` — без явного pull'а UI останется в `Disconnected`.
  ///
  /// Парсинг ответа в `TunnelStatus` — здесь, downstream работает с typed enum.
  /// На неизвестный raw → `unknown`, на null/timeout → `disconnected`
  /// (defensive, чтобы UI не залип).
  ///
  /// §276 — native отдаёт `{"status": ..., "revoked": bool}`: голого статуса
  /// мало, `Stopped` после перехвата слота чужим VPN надо отличать от штатного
  /// стопа. String-ветка — совместимость со старым native (например, engine
  /// пере-attach'ился к сервису, поднятому до обновления).
  Future<TunnelStatus> getVpnStatus() async {
    final res = await _invoke<Object>(
      _Methods.getVpnStatus,
      timeout: _Timeouts.status,
      onTimeoutValue: null,
    );
    if (res is Map) {
      final s = res['status']?.toString() ?? '';
      if (s.isEmpty) return TunnelStatus.disconnected;
      return TunnelStatus.fromNative(s, revoked: res['revoked'] == true);
    }
    final s = res?.toString() ?? '';
    if (s.isEmpty) return TunnelStatus.disconnected;
    return TunnelStatus.fromNative(s);
  }

  /// true, если прямо сейчас активен VPN другого приложения. UI спрашивает
  /// перед ручным стартом, чтобы предложить «переключиться?» вместо молчаливого
  /// отзыва чужого туннеля. При недоступности/таймауте → false (не блокируем старт).
  Future<bool> isForeignVpnActive() async {
    final r = await _invoke<bool>(
      _Methods.isForeignVpnActive,
      timeout: _Timeouts.status,
      onTimeoutValue: false,
    );
    return r ?? false;
  }

  /// true, если наш туннель остановлен, а сеть приложения всё равно идёт
  /// через VPN — другого приложения или наш оставшийся. Таймаут → false.
  Future<bool> isVpnHoldingNetwork() async {
    final r = await _invoke<bool>(
      _Methods.isVpnHoldingNetwork,
      timeout: _Timeouts.status,
      onTimeoutValue: false,
    );
    return r ?? false;
  }

  /// §187 — прошедшие мс с реального старта туннеля (native companion,
  /// переживает swipe). 0 = не запущен / только что стартовал. Dart на
  /// cold-start вычисляет честный `connectedSince = now - uptime`, не обнуляя
  /// таймер на «сейчас». Монотонные часы (elapsedRealtime).
  Future<int> getTunnelUptimeMs() async {
    final ms = await _invoke<int>(
      _Methods.getTunnelUptimeMs,
      timeout: _Timeouts.status,
      onTimeoutValue: null,
    );
    return ms ?? 0;
  }

  /// Сколько перезапусков ядра на живом VPN удалось: статус при них не
  /// меняется, конец перезапуска видно только по этому счёту. `null` — служба
  /// не ответила.
  Future<int?> getReloadsDone() => _invoke<int>(
        _Methods.getReloadsDone,
        timeout: _Timeouts.status,
        onTimeoutValue: null,
      );

  // ---------------------------------------------------------------------------
  // Notification + auto-start
  // ---------------------------------------------------------------------------

  /// Set foreground-service notification title.
  Future<bool> setNotificationTitle(String title) async {
    final ok = await _invoke<bool>(
      _Methods.setNotificationTitle,
      args: {'title': title},
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  /// §123 — set foreground-service notification text (подтекст: тег активной
  /// ноды / route.final). Пустая строка → native fallback на статус.
  Future<bool> setNotificationText(String text) async {
    final ok = await _invoke<bool>(
      _Methods.setNotificationText,
      args: {'text': text},
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  Future<bool> setAutoStart(bool enabled) async {
    final ok = await _invoke<bool>(
      _Methods.setAutoStart,
      args: {'enabled': enabled},
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  Future<bool> getAutoStart() async {
    final ok = await _invoke<bool>(
      _Methods.getAutoStart,
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  Future<bool> setKeepOnExit(bool enabled) async {
    final ok = await _invoke<bool>(
      _Methods.setKeepOnExit,
      args: {'enabled': enabled},
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  /// VPN остановлен, потому что ядро не поднялось: текст причины, который
  /// процесс VPN сохранил до следующего удачного старта. `null` — записи нет
  /// (или мост не ответил).
  Future<String?> getLastCoreStop() async {
    try {
      final r = await _invoke<Map<Object?, Object?>>(
        _Methods.getLastCoreStop,
        timeout: _Timeouts.settings,
        onTimeoutValue: null,
      );
      final message = r?['message']?.toString() ?? '';
      return message.isEmpty ? null : message;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Человек закрыл плашку — запись причины больше не нужна.
  Future<void> clearLastCoreStop() async {
    try {
      await _invoke<bool>(
        _Methods.clearLastCoreStop,
        timeout: _Timeouts.settings,
        onTimeoutValue: false,
      );
    } on PlatformException {
      // плашка уже скрыта; запись снимет следующий удачный старт
    } on MissingPluginException {
      // юнит-тесты без моста
    }
  }

  Future<bool> getKeepOnExit() async {
    final ok = await _invoke<bool>(
      _Methods.getKeepOnExit,
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  /// §707 итер. 9 — кнопки уведомления VPN: зеркало ключей `native_prefs`
  /// `notification_stop` / `notification_restart` / `notification_send` в
  /// `boxvpn_boot` (как core_logs_verbose). Писатели — только через
  /// `SettingsStorage.setNativeBool`.
  Future<bool> setNotificationStop(bool enabled) async {
    final ok = await _invoke<bool>(
      _Methods.setNotificationStop,
      args: {'enabled': enabled},
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  /// Канал не ответил — кнопка считается включённой (дефолт).
  Future<bool> getNotificationStop() async {
    final ok = await _invoke<bool>(
      _Methods.getNotificationStop,
      timeout: _Timeouts.settings,
      onTimeoutValue: true,
    );
    return ok ?? true;
  }

  Future<bool> setNotificationRestart(bool enabled) async {
    final ok = await _invoke<bool>(
      _Methods.setNotificationRestart,
      args: {'enabled': enabled},
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  /// Канал не ответил — кнопка считается включённой (дефолт).
  Future<bool> getNotificationRestart() async {
    final ok = await _invoke<bool>(
      _Methods.getNotificationRestart,
      timeout: _Timeouts.settings,
      onTimeoutValue: true,
    );
    return ok ?? true;
  }

  Future<bool> setNotificationSend(bool enabled) async {
    final ok = await _invoke<bool>(
      _Methods.setNotificationSend,
      args: {'enabled': enabled},
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  /// Канал не ответил — кнопка считается включённой (дефолт).
  Future<bool> getNotificationSend() async {
    final ok = await _invoke<bool>(
      _Methods.getNotificationSend,
      timeout: _Timeouts.settings,
      onTimeoutValue: true,
    );
    return ok ?? true;
  }

  /// §707 итер. 9 (контракт 1.1.159) — итоговые теги узлов, у которых в
  /// записи стоит `disable_taildrop_commands` / `disable_taildrop_autosave`:
  /// оба множества выключенных в зеркале `boxvpn_boot` заменяются целиком.
  /// `true` — записано.
  Future<bool> setTaildropTags({
    required List<String> commandsOff,
    required List<String> autosaveOff,
  }) async {
    final ok = await _invoke<bool>(
      _Methods.setTaildropTags,
      args: {'commands_off': commandsOff, 'autosave_off': autosaveOff},
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  /// §707 итер. 9 — удалить старые файлы `lxbox_taildrop` и
  /// `lxbox_notification_buttons`. `true` — удалено (или их не было).
  Future<bool> deleteLegacyPrefs() async {
    final ok = await _invoke<bool>(
      _Methods.deleteLegacyPrefs,
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  /// §043: forward sing-box логов в наш AppLog как `DebugSource.core`.
  /// Default false. Изменение применяется только после restart Service'а
  /// (Libbox.setup читает значение один раз при инициализации).
  Future<bool> setCoreLogsEnabled(bool enabled) async {
    final ok = await _invoke<bool>(
      _Methods.setCoreLogsEnabled,
      args: {'enabled': enabled},
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  Future<bool> getCoreLogsEnabled() async {
    final ok = await _invoke<bool>(
      _Methods.getCoreLogsEnabled,
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  /// §345: verbose core-логи — снятие TRACE/DEBUG-фильтра на лету
  /// (volatile в BoxService, перезапуск VPN не нужен). Default false.
  Future<bool> setCoreLogsVerbose(bool enabled) async {
    final ok = await _invoke<bool>(
      _Methods.setCoreLogsVerbose,
      args: {'enabled': enabled},
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  Future<bool> getCoreLogsVerbose() async {
    final ok = await _invoke<bool>(
      _Methods.getCoreLogsVerbose,
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  /// §049 F15: разрешать app'ам обходить tun (`Builder.allowBypass()`).
  /// Default false (strict tunnel). Применяется при следующем старте VPN —
  /// после toggle нужен reload.
  Future<bool> setAllowBypass(bool enabled) async {
    final ok = await _invoke<bool>(
      _Methods.setAllowBypass,
      args: {'enabled': enabled},
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  Future<bool> getAllowBypass() async {
    final ok = await _invoke<bool>(
      _Methods.getAllowBypass,
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  /// Разрешён ли ядру SSH-сервер Tailscale. Решение человека на этом
  /// устройстве: хранит Kotlin (`SecurityFeatures`), в настройки, копию и
  /// снимки не входит. Действует со следующего старта VPN. `false` — не
  /// сохранилось.
  Future<bool> setAllowTailscaleSsh(bool enabled) async {
    final ok = await _invoke<bool>(
      _Methods.setAllowTailscaleSsh,
      args: {'enabled': enabled},
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  Future<bool> getAllowTailscaleSsh() async {
    final ok = await _invoke<bool>(
      _Methods.getAllowTailscaleSsh,
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  /// §189/§124 — auto_redirect: root-only tproxy (nftables/iptables в sing-tun).
  /// Default false. UI-тоггла нет (root-only), но участвует в зеркале
  /// native_prefs и бэкапе. На не-root устройстве ядро вернёт ошибку при старте.
  Future<bool> setAutoRedirect(bool enabled) async {
    final ok = await _invoke<bool>(
      _Methods.setAutoRedirect,
      args: {'enabled': enabled},
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  Future<bool> getAutoRedirect() async {
    final ok = await _invoke<bool>(
      _Methods.getAutoRedirect,
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  /// §192 — зеркало has_tun (производное от §119 vpn_mode) в native. Гейтит
  /// `VpnService.prepare()`: proxy-режим (false) → prepare не зовётся → чужой
  /// активный VPN не отзывается. Зовётся при смене режима + на старте (sync).
  Future<bool> setHasTun(bool hasTun) async {
    final ok = await _invoke<bool>(
      _Methods.setHasTun,
      args: {'enabled': hasTun},
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  /// §069: runtime applied значение `allow_bypass` от последнего
  /// `VpnService.Builder.allowBypass()` вызова в `establish()`. Отличается
  /// от persisted [getAllowBypass] когда юзер поменял toggle но ещё не
  /// reload'нул VPN. Reset в `false` когда VpnService умирает.
  Future<bool> getCurrentSessionAllowBypass() async {
    final ok = await _invoke<bool>(
      _Methods.getCurrentSessionAllowBypass,
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  /// §043 follow-up: завершает Android-процесс целиком (`finishAffinity` +
  /// `killProcess`). Используется кнопкой «Quit & reopen app» рядом с toggle
  /// «Forward sing-box logs» — там флаг `debug` в `Libbox.setup` читается
  /// ровно один раз за жизнь процесса, и единственный способ применить
  /// изменение — рестарт процесса. Возврат сразу true (process die через
  /// ~250ms), Future в общем случае не ресолвится — Android уже не отвечает.
  Future<void> quitApp() async {
    await _invoke<bool>(
      _Methods.quitApp,
      timeout: const Duration(milliseconds: 500),
      onTimeoutValue: true,
    );
  }

  // ---------------------------------------------------------------------------
  // App enumeration (для per-app routing)
  // ---------------------------------------------------------------------------

  /// Список установленных приложений — lightweight metadata, **без** иконок
  /// (они тяжёлые; для tile'а грузятся lazy через [getAppIcon] / [getAppInfo]).
  Future<List<AppInfo>> getInstalledApps() async {
    final result = await _invoke<List<dynamic>>(
      _Methods.getInstalledApps,
      timeout: _Timeouts.apps,
      onTimeoutValue: const <dynamic>[],
    );
    if (result == null) return const [];
    return result
        .map((e) => AppInfo.fromMap(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  /// Fetch a single app icon as base64-encoded PNG. Empty string on failure
  /// (package not found, cannot render icon).
  Future<String> getAppIcon(String packageName) async {
    final s = await _invoke<String>(
      _Methods.getAppIcon,
      args: {'packageName': packageName},
      timeout: _Timeouts.app,
      onTimeoutValue: '',
    );
    return s ?? '';
  }

  /// §109: маркер «таймаут» для [getAppInfo]. Const-канонизированная map —
  /// `identical` отличает её от любого decoded-ответа native (codec всегда
  /// создаёт новые инстансы). Наружу не отдаётся.
  static const Map<dynamic, dynamic> _appInfoTimeoutMarker = <dynamic, dynamic>{
    '__timeout__': true,
  };

  /// Метаданные одного app'а одним native-call'ом — **без иконки** (она
  /// тяжёлая, грузится отдельно через [getAppIcon]).
  ///
  /// Контракт (§109, см. tasks/109):
  ///   - `AppInfo` — пакет установлен;
  ///   - `null`    — native ПОДТВЕРДИЛ «не установлен»
  ///                 (NameNotFoundException → `{"notFound": true}`);
  ///   - throw     — проверить не удалось (TimeoutException /
  ///                 PlatformException) — caller обязан трактовать как
  ///                 retryable, НЕ как «не установлен».
  ///
  /// [timeout] переопределяется только в тестах.
  Future<AppInfo?> getAppInfo(String packageName, {Duration? timeout}) async {
    final r = await _invoke<Map<dynamic, dynamic>>(
      _Methods.getAppInfo,
      args: {'packageName': packageName},
      timeout: timeout ?? _Timeouts.app,
      onTimeoutValue: _appInfoTimeoutMarker,
    );
    if (identical(r, _appInfoTimeoutMarker)) {
      throw TimeoutException('getAppInfo($packageName)');
    }
    if (r == null) {
      // Native по контракту null не шлёт — считаем сбоем канала (retryable).
      throw StateError('getAppInfo($packageName): null reply');
    }
    if (r['notFound'] == true) return null;
    return AppInfo.fromMap(Map<String, dynamic>.from(r));
  }

  // ---------------------------------------------------------------------------
  // System settings (battery / notifications / app details)
  // ---------------------------------------------------------------------------

  /// Whether app is whitelisted from battery optimization (Doze/App Standby).
  Future<bool> isIgnoringBatteryOptimizations() async {
    final ok = await _invoke<bool>(
      _Methods.isIgnoringBatteryOptimizations,
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  /// Статистика использования — факты об устройстве (ключ есть, только
  /// если система его отдала); `null` — канал не ответил.
  Future<Map<String, Object?>?> getUsageDeviceFacts() async {
    final r = await _invoke<Map<dynamic, dynamic>>(
      _Methods.getUsageDeviceFacts,
      timeout: _Timeouts.settings,
      onTimeoutValue: null,
    );
    return r?.map((k, v) => MapEntry('$k', v));
  }

  /// Языки из настроек телефона по порядку (`en`, `ru`), без языка, который
  /// выбран в самом приложении. Пусто — канал не ответил.
  Future<List<String>> getPhoneLanguages() async {
    final r = await _invoke<List<dynamic>>(
      _Methods.getPhoneLanguages,
      timeout: _Timeouts.settings,
      onTimeoutValue: null,
    );
    return [for (final x in r ?? const []) '$x'];
  }

  /// Сети телефона: адреса, маршруты по умолчанию, DNS. Пусто — канал не
  /// ответил.
  /// Разрешения Android, данные приложению (`PermissionFacts.kt`).
  Future<Map<String, bool>> getPermissionFacts() async {
    final r = await _invoke<Map<dynamic, dynamic>>(
      _Methods.getPermissionFacts,
      timeout: _Timeouts.settings,
      onTimeoutValue: null,
    );
    return {
      for (final e in (r ?? const {}).entries) '${e.key}': e.value == true,
    };
  }

  /// Есть ли у телефона сеть под туннелем; `null` — не узнали.
  Future<bool?> hasNetwork() async {
    final r = await _invoke<List<dynamic>>(
      _Methods.getNetworkFacts,
      timeout: _Timeouts.settings,
      onTimeoutValue: null,
    );
    return r?.any(
        (n) => n is Map && n['type'] != 'vpn' && n['internet'] == true);
  }

  Future<List<Map<String, Object?>>> getNetworkFacts() async {
    final r = await _invoke<List<dynamic>>(
      _Methods.getNetworkFacts,
      timeout: _Timeouts.settings,
      onTimeoutValue: null,
    );
    return [
      for (final n in r ?? const [])
        if (n is Map) n.map((k, v) => MapEntry('$k', v)),
    ];
  }

  /// Open system dialog / settings page для whitelist'а от battery opt'а.
  Future<bool> openBatteryOptimizationSettings() async {
    final ok = await _invoke<bool>(
      _Methods.openBatteryOptimizationSettings,
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  /// Open per-app Settings page (OEM Autostart/Background activity/Battery).
  Future<bool> openAppDetailsSettings() async {
    final ok = await _invoke<bool>(
      _Methods.openAppDetailsSettings,
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  /// Whether notifications are allowed for this app. На Android 13+ требует
  /// runtime-permission POST_NOTIFICATIONS; без неё foreground service
  /// работает, но нотификация не рендерится — OS охотнее throttle'ит FGS,
  /// юзер не видит статус.
  Future<bool> areNotificationsEnabled() async {
    final ok = await _invoke<bool>(
      _Methods.areNotificationsEnabled,
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  /// Open per-app notification settings (API 26+).
  Future<bool> openNotificationSettings() async {
    final ok = await _invoke<bool>(
      _Methods.openNotificationSettings,
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  /// Open system VPN settings (Settings → VPN). §241 — активный VPN там
  /// помечен «Connected»: единственный zero-permission способ показать,
  /// какое приложение держит VPN-слот (ownerUid чужой сети скрыт системой).
  Future<bool> openVpnSettings() async {
    final ok = await _invoke<bool>(
      _Methods.openVpnSettings,
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  // ---------------------------------------------------------------------------
  // Background mode (pause/wake)
  // ---------------------------------------------------------------------------

  /// Background mode — описание режимов в [BackgroundMode]. Смена вступает в
  /// силу при следующем подключении VPN.
  Future<BackgroundMode> getBackgroundMode() async {
    final m = await _invoke<String>(
      _Methods.getBackgroundMode,
      timeout: _Timeouts.settings,
      onTimeoutValue: null,
    );
    return BackgroundMode.fromNative(m);
  }

  Future<void> setBackgroundMode(BackgroundMode mode) async {
    await _invoke<void>(
      _Methods.setBackgroundMode,
      args: {'mode': mode.wireValue},
      timeout: _Timeouts.settings,
      onTimeoutValue: null,
    );
  }

  // ---------------------------------------------------------------------------
  // Memory limit (§271)
  // ---------------------------------------------------------------------------

  /// Memory limit ядра — wire-значения в [MemoryLimitSetting]. Native применяет
  /// новое значение к работающему ядру немедленно (reloadSetupOptions).
  Future<String> getMemoryLimit() async {
    final v = await _invoke<String>(
      _Methods.getMemoryLimit,
      timeout: _Timeouts.settings,
      onTimeoutValue: null,
    );
    return MemoryLimitSetting.normalize(v);
  }

  Future<void> setMemoryLimit(String value) async {
    await _invoke<void>(
      _Methods.setMemoryLimit,
      args: {'value': MemoryLimitSetting.normalize(value)},
      timeout: _Timeouts.settings,
      onTimeoutValue: null,
    );
  }

  /// §279 — зеркалит выбранный язык приложения (`system|en|ru`) в
  /// `boxvpn_boot`: native-поверхности (шторка, тайл, shortcuts) читают его
  /// без Flutter. Phase 6: native-handler дополнительно пушит LocaleManager
  /// (33+, `system` → пустой список), обновляет `last_pushed_locale` и
  /// перештамповывает все нативные поверхности (канал/шторка/shortcuts/тайл/
  /// локаль ядра). На старом native — notImplemented; caller глотает.
  Future<void> setAppLanguage(String tag) async {
    await _invoke<void>(
      _Methods.setAppLanguage,
      args: {'tag': tag},
      timeout: _Timeouts.settings,
      onTimeoutValue: null,
    );
  }

  /// §279 Phase 6 (спека §6.4) — состояние per-app-локалей для трёхстороннего
  /// reconciliation на старте. null → фича недоступна (API < 33, старый
  /// native, timeout, тест без mock'а) — reconciliation делает no-op.
  Future<AppLanguageNativeState?> getAppLanguageState() async {
    try {
      final r = await _invoke<Object>(
        _Methods.getAppLanguageState,
        timeout: _Timeouts.settings,
        onTimeoutValue: null,
      );
      if (r is! Map || r['supported'] != true) return null;
      return AppLanguageNativeState(
        applicationLocales: r['applicationLocales']?.toString() ?? '',
        lastPushedLocale: r['lastPushedLocale']?.toString(),
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // Quick Connect (spec 032)
  // ---------------------------------------------------------------------------

  /// Попросить систему добавить QS tile в шторку (API 33+). Возвращает короткий
  /// статус-стринг от native:
  ///   - `added` / `already` / `dismissed` — нормальный исход prompt'а
  ///   - `unsupported` — устройство ниже API 33, юзеру показываем текстовую
  ///     инструкцию вместо кнопки
  ///   - `no_activity` / `error: ...` — внутренние сбои
  Future<String> requestAddTile() async {
    final s = await _invoke<String>(
      _Methods.requestAddTile,
      timeout: _Timeouts.requestTile,
      onTimeoutValue: 'error: timeout',
    );
    return s ?? 'error: null';
  }

  // ---------------------------------------------------------------------------
  // Diagnostics / introspection
  // ---------------------------------------------------------------------------

  /// Версия sing-box core (libbox) — статический Go-side метод
  /// `Libbox.version()`. Возвращает строку вида `"1.13.11"`. Используется в
  /// About screen чтобы юзер видел какое именно core встроено.
  /// Empty string на ошибку/timeout — caller рендерит fallback.
  Future<String> getCoreVersion() async {
    final v = await _invoke<String>(
      _Methods.getCoreVersion,
      timeout: _Timeouts.settings,
      onTimeoutValue: '',
    );
    return v ?? '';
  }

  /// Разбивка памяти процесса приложения (native `ActivityManager`
  /// `getProcessMemoryInfo`, §507; `Debug.getMemoryInfo` — запас). Ядро
  /// sing-box живёт в этом же процессе, поэтому native heap включает его
  /// Go-буферы. Даёт категории, которых нет в CommandClient-статусе (там —
  /// только суммарный RSS). Все значения в байтах. `null` на ошибку/timeout —
  /// caller рендерит fallback.
  Future<MemoryInfo?> getMemoryInfo() async {
    final r = await _invoke<Map<dynamic, dynamic>>(
      _Methods.getMemoryInfo,
      timeout: _Timeouts.settings,
      onTimeoutValue: null,
    );
    if (r == null) return null;
    return MemoryInfo.fromMap(r);
  }

  /// §207 — обобщённый pprof-снимок через встроенный libbox `PProfServer`
  /// (Способ 1): native поднимает pprof-http на loopback по требованию, GET
  /// `/debug/pprof/<pathAndQuery>`, гасит. Один сервер бесплатно отдаёт весь
  /// набор `/debug/pprof/*` → один метод; профиль+query задаёт caller
  /// (напр. `heap?gc=1`, `goroutine?debug=1`, `profile?seconds=10`).
  ///
  /// Возвращает сырые байты (текст-профили = UTF-8, бинарные = pprof `.pb`).
  /// Бросает [PlatformException] (`PPROF_FAILED`) на сетевой/серверной ошибке
  /// (порт занят / pprof уже активен / нет ядра) — caller решает смягчить или
  /// показать. `[blockingSeconds]` >0 для CPU `profile` (держит соединение N
  /// сек) → Dart-таймаут масштабируется. Пустой [Uint8List] на timeout.
  Future<Uint8List> pprofRaw(
    String pathAndQuery, {
    int blockingSeconds = 0,
  }) async {
    // CPU-профиль держит соединение `blockingSeconds`, поэтому Dart-таймаут
    // ДОЛЖЕН масштабироваться и быть БОЛЬШЕ native read-timeout
    // (`seconds*1000 + 5000`, см. VpnPlugin), иначе Dart оборвёт сбор первым
    // и вернёт пустой .pb на длинных профилях. Запас поверх native = ещё 5s.
    // Мгновенные снимки → короткий фиксированный таймаут.
    final timeout = blockingSeconds > 0
        ? Duration(seconds: blockingSeconds + _Timeouts.cpuHeadroomSeconds)
        : _Timeouts.goroutineDump;
    final bytes = await _invoke<Uint8List>(
      _Methods.pprofProfile,
      args: {'pathAndQuery': pathAndQuery},
      timeout: timeout,
      onTimeoutValue: Uint8List(0),
    );
    return bytes ?? Uint8List(0);
  }

  /// §207 — goroutine stack-дамп (полные стеки, `debug=2`). Тонкая обёртка
  /// над [pprofRaw] для DumpBuilder/Debug API: в отличие от счётчика
  /// `CcStatus.goroutines` даёт стеки. **Никогда не бросает** — на ошибке
  /// возвращает фолбэк-текст (`goroutine dump unavailable: ...`).
  Future<String> dumpGoroutines() async {
    try {
      final bytes = await pprofRaw('goroutine?debug=2');
      return bytes.isEmpty
          ? '<goroutine dump unavailable: empty response (timeout?)>'
          // pprof отдаёт UTF-8; allowMalformed чтобы не падать на обрезанном
          // буфере (стек с не-ASCII символами в аргументах фреймов).
          : utf8.decode(bytes, allowMalformed: true);
    } on PlatformException catch (e) {
      return '<goroutine dump unavailable: ${e.message ?? e.code}>';
    }
  }

  /// §207 — CPU-профиль за `durationMs` (default 10s) → pprof `.pb`. Ловит
  /// busy-spin в tight-loop, который один goroutine-снимок может упустить.
  /// Бросает [PlatformException] (`PPROF_FAILED`). Пустой [Uint8List] на timeout.
  Future<Uint8List> captureCpuProfile({int durationMs = 10000}) async {
    final seconds = (durationMs ~/ 1000).clamp(1, 60);
    return pprofRaw('profile?seconds=$seconds', blockingSeconds: seconds);
  }

  /// Recovery action: in-place reload box runtime через
  /// `CommandServer.startOrReloadService`. **Не убивает** Android Service —
  /// быстрее чем full disconnect/connect, tunnel дропается на ~3 сек. См.
  /// [§030](../docs/spec/tasks/030-vpn-reload-button.md).
  Future<bool> reloadVPN() async {
    final ok = await _invoke<bool>(
      _Methods.reloadVPN,
      timeout: _Timeouts.reload,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  /// Recovery action (experimental): `commandServer.resetNetwork()` →
  /// `box.Router().ResetNetwork()` — переустанавливает network sub-state
  /// (outbound bindings, DNS upstream tracking) **без recreate'а runtime**.
  /// Должно быть truly gentle (in-flight TCP не дропаются), но семантика
  /// требует экспериментальной верификации. См.
  /// [§031](../docs/spec/tasks/031-reset-network-api.md).
  Future<bool> resetNetwork() async {
    final ok = await _invoke<bool>(
      _Methods.resetNetwork,
      timeout: _Timeouts.resetNet,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  /// §341 — диагностическая env-ручка quic-go: `knob` = `gso` | `ecn`,
  /// `disabled=true` — принудительно выключить offload/маркировку,
  /// `false` — вернуть авто-детект библиотеки. Static Libbox-вызов
  /// (Go-side os.Setenv), применяется к НОВЫМ QUIC-сокетам — после
  /// переключения нужен reconnect QUIC-аутбаундов (reload/reset-network
  /// или повторный dial после фейла). `false` = старый AAR без экспорта.
  Future<bool> setQuicKnob(String knob, {required bool disabled}) async {
    final ok = await _invoke<bool>(
      _Methods.setQuicKnob,
      args: {'knob': knob, 'disabled': disabled},
      timeout: _Timeouts.settings,
      onTimeoutValue: false,
    );
    return ok ?? false;
  }

  /// §324 — каноническая форма [config] через `Libbox.formatConfig()`: ядро
  /// парсит текст в свои `option.Options` и сериализует обратно ТЕМ ЖЕ
  /// энкодером, которым делает снапшот работающего конфига (kernel SPEC 037
  /// §3). Две канонические формы сравнимы побайтово — вся нормализация
  /// (порядок полей, `omitempty`, `[] → null`) уже сделана ядром, клиентский
  /// список «различий, которые игнорируем» не нужен.
  ///
  /// Статический Go-метод: живой сервис и `libbox.setup` НЕ требуются.
  ///
  /// `null` = ответить нельзя: невалидный конфиг, метод отсутствует в старом
  /// .aar, timeout, native не готов. Вызывающий обязан деградировать
  /// консервативно («изменилось»), а не считать конфиги равными.
  /// §455 — проверка конфига ядром (`Libbox.checkConfig()`): ворота Save у
  /// узла с JSON-источником, который уходит в конфиг дословно (гейты модели
  /// на нём выключены). `null` — мост недоступен (юнит-тест, старый native,
  /// таймаут): вызывающий не блокирует сохранение, проверять нечем.
  Future<CoreCheck?> checkConfig(String config) async {
    if (config.trim().isEmpty) return null;
    try {
      final r = await _invoke<Map<Object?, Object?>>(
        _Methods.checkConfig,
        args: {'config': config},
        timeout: _Timeouts.checkConfig,
        onTimeoutValue: null,
      );
      if (r == null) return null;
      return CoreCheck(
        ok: r['ok'] == true,
        error: r['error']?.toString() ?? '',
      );
    } on PlatformException catch (e) {
      AppLog.I.debug('checkConfig failed: ${e.message}');
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Задача 792 — сводка файла набора правил ядром (`Libbox.inspectRuleSet`,
  /// ядро SPEC 174): `.srs` или исходный `.json`, каждый список обрезан до
  /// [limit]. Статический метод, туннель не нужен. Ошибка — текстом ядра
  /// или моста, не исключением.
  Future<RuleSetInspectResult> inspectRuleSet(String path,
      {int limit = 100}) async {
    try {
      final r = await _invoke<Map<Object?, Object?>>(
        _Methods.inspectRuleSet,
        args: {'path': path, 'limit': limit},
        timeout: _Timeouts.inspectRuleSet,
        onTimeoutValue: null,
      );
      if (r == null) return const RuleSetInspectResult.failed('timeout');
      final json = r['json'];
      if (r['ok'] == true && json is String) {
        return RuleSetInspectResult.ok(json);
      }
      return RuleSetInspectResult.failed(r['error']?.toString() ?? 'error');
    } on PlatformException catch (e) {
      return RuleSetInspectResult.failed(e.message ?? e.code);
    } on MissingPluginException {
      return const RuleSetInspectResult.failed('not available');
    }
  }

  /// Задача 822 — запрос [query] (пакет DNS) серверу сети телефона мимо
  /// туннеля; [name] и [type] — для Android 9 и старше, где пакет не послать.
  /// Поля ответа — `SystemDnsQuery` в `system_dns.dart`.
  Future<Map<String, Object?>> systemDnsQuery(
      String name, int type, Uint8List query) async {
    try {
      final r = await _invoke<Map<Object?, Object?>>(
        _Methods.systemDnsQuery,
        args: {'name': name, 'type': type, 'query': query},
        timeout: _Timeouts.systemDnsQuery,
        onTimeoutValue: null,
      );
      if (r == null) return const {'timeout': true};
      return {for (final e in r.entries) '${e.key}': e.value};
    } on PlatformException catch (e) {
      return {'error': e.message ?? e.code};
    } on MissingPluginException {
      return const {'error': 'not available'};
    }
  }

  Future<String?> formatConfig(String config) async {
    if (config.trim().isEmpty) return null;
    try {
      return await _invoke<String>(
        _Methods.formatConfig,
        args: {'config': config},
        timeout: _Timeouts.formatConfig,
        onTimeoutValue: null,
      );
    } on PlatformException catch (e) {
      AppLog.I.debug('formatConfig failed: ${e.message}');
      return null;
    } on MissingPluginException {
      return null; // юнит-тест / старый native без handler'а
    }
  }

  // ---------------------------------------------------------------------------
  // Status stream
  // ---------------------------------------------------------------------------

  /// Stream of typed status events. Native шлёт Map с обязательным `status`
  /// и опциональными reason-полями; парсим в `TunnelStatusEvent` тут — UI
  /// работает с typed-объектом.
  ///
  /// **Важно:** shared broadcast stream, один `receiveBroadcastStream()` на
  /// весь lifecycle клиента. Раньше getter возвращал свежий stream на каждый
  /// вызов — каждое обращение создавало новый Dart `StreamController`, что
  /// дёргало `EventChannel.onListen` на native-стороне. В `VpnPlugin`
  /// `statusSink` — одно mutable поле, и последний `onListen` перезаписывал
  /// его, а следующий `onCancel` (при завершении короткоживущей подписки,
  /// напр. `firstWhere` в `reconnect`) обнулял — после этого **основной**
  /// listener в `HomeController._statusSub` становился зомби: Dart-сторона
  /// считает что подписан, native-сторона давно выбросила sink и никуда
  /// больше не шлёт. Все последующие broadcast'ы в сессии терялись —
  /// отсюда reconnect без сброса `configChangedNeedRestart`, сломанные
  /// heartbeat-обновления и т.д.
  ///
  /// `asBroadcastStream()` даёт один underlying controller с несколькими
  /// Dart-listener'ами; `late final` кэширует его. `onListen` на native
  /// вызывается ровно один раз, `statusSink` стабилен.
  late final Stream<TunnelStatusEvent> _statusStream =
      _events.receiveBroadcastStream().map((event) {
    if (event is Map) return TunnelStatusEvent.fromNative(event);
    return TunnelStatusEvent.unknownEmpty;
  }).handleError((Object e) {
    // §141 P1.9d — EventChannel может прислать error (PlatformException и т.п.).
    // Без обработчика он распространился бы на ВСЕХ listener'ов как unhandled
    // async error; `HomeController._statusSub` подписан без onError → зомби.
    // Гасим (broadcast-подписка остаётся живой для следующих data-событий),
    // логируем для диагностики. Не маппим в data-событие: ложный «disconnected»
    // от транзиентной ошибки канала хуже, чем пропуск одного тика.
    AppLog.I.error('[vpn] status stream error: $e');
  }).asBroadcastStream();

  Stream<TunnelStatusEvent> get onStatusChanged => _statusStream;

  // ---------------------------------------------------------------------------
  // Automation API (§047) — public broadcast intents (Tasker / Macrodroid)
  // ---------------------------------------------------------------------------

  /// Incoming-dispatcher: native (`LxBoxIntentReceiver` → `VpnPlugin.
  /// handleAutomationAction`) зовёт нас через `automationAction` method-call на
  /// `_methods`. Устанавливается лениво один раз. Set извне в bootstrap (после
  /// того как `DebugRegistry` забиндил контроллеры) — см. `main()`.
  void Function(String name, Map<String, dynamic> args)? _onAutomationAction;

  /// Регистрирует обработчик incoming automation-интентов. [handler] получает
  /// (`name`, `args`) и роутит на shared action-handlers. Идемпотентно —
  /// повторный вызов перезаписывает handler.
  void registerAutomationActionHandler(
      void Function(String name, Map<String, dynamic> args) handler) {
    _onAutomationAction = handler;
    _methods.setMethodCallHandler(_handleNativeCall);
  }

  /// §750 — шлюз ассистента к Debug API: натив (`AssistantBridge`) зовёт
  /// `assistantCall` с `{method, path, body?}` и ждёт `{status, body}`.
  /// Ставится в `main()` вместе с мостом автоматизации.
  Future<Map<String, Object?>> Function(
      String method, String path, String? body)? _onAssistantCall;

  /// §750 — регистрирует обработчик входящего `assistantCall`. Идемпотентно.
  void registerAssistantCallHandler(
      Future<Map<String, Object?>> Function(
              String method, String path, String? body)
          handler) {
    _onAssistantCall = handler;
    _methods.setMethodCallHandler(_handleNativeCall);
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (call.method == _Methods.assistantCall) {
      final handler = _onAssistantCall;
      if (handler == null) {
        return const {'status': 503, 'body': '{"error":"not_ready"}'};
      }
      try {
        final raw = (call.arguments as Map?) ?? const {};
        return await handler(
          '${raw['method'] ?? ''}',
          '${raw['path'] ?? ''}',
          raw['body'] as String?,
        );
      } catch (e) {
        // Наружу исключения не выпускаем: натив ждёт ответ по контракту.
        AppLog.I.error('[assistant] gateway call failed: $e');
        return {
          'status': 500,
          'body': jsonEncode({'error': 'internal error: $e'}),
        };
      }
    }
    if (call.method == _Methods.automationAction) {
      final handler = _onAutomationAction;
      if (handler == null) return null;
      try {
        final raw = (call.arguments as Map?) ?? const {};
        final name = raw['name'] as String? ?? '';
        final args = raw['args'] is Map
            ? Map<String, dynamic>.from(raw['args'] as Map)
            : <String, dynamic>{};
        if (name.isNotEmpty) handler(name, args);
      } catch (e) {
        AppLog.I.error('[automation] native call dispatch failed: $e');
      }
      return null;
    }
    return null;
  }

  /// Включить/выключить receiver автоматизации (мастер-toggle). Native дёргает
  /// `PackageManager.setComponentEnabledSetting`.
  Future<void> setAutomationEnabled(bool enabled) async {
    await _invoke<void>(
      _Methods.setAutomationEnabled,
      args: {'enabled': enabled},
      timeout: _Timeouts.settings,
      onTimeoutValue: null,
    );
  }

  /// Зеркало гейта событий State (`automation_emit_state`) для службы:
  /// `ACTIVE_NODE_CHANGED` с `reason=urltest` шлёт `:bg` (`AutoSwitch.kt`).
  Future<void> setAutomationEmitState(bool enabled) async {
    await _invoke<void>(
      _Methods.setAutomationEmitState,
      args: {'enabled': enabled},
      timeout: _Timeouts.settings,
      onTimeoutValue: null,
    );
  }

  /// Теги автогрупп Направлений (`<тег>-auto`) для службы: она ловит их
  /// автосмену узла (`AutoSwitch.kt`). Заменяются целиком.
  Future<void> setDirectionAutoTags(List<String> tags) async {
    await _invoke<void>(
      _Methods.setDirectionAutoTags,
      args: {'tags': tags},
      timeout: _Timeouts.settings,
      onTimeoutValue: null,
    );
  }

  /// §750 — `{vpn_status, default_route, directions, connections}`.
  /// [indexJson] — индекс ассистента, собранный в момент запроса
  /// (`collectAssistantIndex`): натив ничего не хранит.
  Future<Object?> assistantOverview(String indexJson) =>
      _assistantCall(_Methods.assistantOverview, args: {'index': indexJson});

  /// §750 — `{direction, exits, total, truncated}`.
  Future<Object?> assistantListExits(String direction, {String? query}) =>
      _assistantCall(_Methods.assistantListExits,
          args: {'direction': direction, 'query': query});

  /// §750 — проверка адреса (URL Check §687 на глубину http), до 20 с.
  Future<Object?> assistantCheckUrl(String url, {String? app}) =>
      _assistantCall(_Methods.assistantCheckUrl,
          args: {'url': url, 'app': app},
          timeout: _Timeouts.assistantCheckUrl);

  /// §750 — фактический выход Направления (`cdn-cgi/trace`).
  Future<Object?> assistantCheckExit(String direction) =>
      _assistantCall(_Methods.assistantCheckExit,
          args: {'direction': direction});

  /// §750 — `[{package, label}]`.
  Future<Object?> assistantFindApps(String query) =>
      _assistantCall(_Methods.assistantFindApps, args: {'query': query});

  /// §750 — `{app, target, target_name, rule_name, conditional}`.
  /// [indexJson] — индекс, собранный в момент запроса.
  Future<Object?> assistantAppRoute(String indexJson, String app) =>
      _assistantCall(_Methods.assistantAppRoute,
          args: {'index': indexJson, 'app': app});

  /// §750 — `{direction, exit, changed}`.
  Future<Object?> assistantSelectExit(String direction, String exit) =>
      _assistantCall(_Methods.assistantSelectExit,
          args: {'direction': direction, 'exit': exit});

  /// §750 — общий вызов операций ассистента. Ответ натива приводится к
  /// JSON-виду (`Map<String, dynamic>` / `List`). Ошибка операции приходит
  /// от натива данными `{"error":{code,message}}`; сбои канала (таймаут,
  /// старый натив без метода, исключение) сворачиваются в ту же форму, чтобы
  /// вызывающий разбирал один путь.
  Future<Object?> _assistantCall(
    String method, {
    Map<String, dynamic>? args,
    Duration timeout = _Timeouts.assistant,
  }) async {
    Map<String, dynamic> err(String code, String message) => {
          'error': {'code': code, 'message': message},
        };
    try {
      final raw = await _methods
          .invokeMethod<Object?>(method, args)
          .timeout(timeout);
      return _jsonify(raw);
    } on TimeoutException {
      AppLog.I.warning('BoxVpnClient: $method timed out');
      return err('busy', 'The app did not answer in time. Try again.');
    } on MissingPluginException {
      return err('core_error', 'This build does not support $method.');
    } on PlatformException catch (e) {
      return err('core_error', e.message ?? e.code);
    }
  }

  /// MethodChannel отдаёт `Map<Object?, Object?>` — приводим к ключам-строкам
  /// рекурсивно.
  static Object? _jsonify(Object? v) {
    if (v is Map) {
      return <String, dynamic>{
        for (final e in v.entries) '${e.key}': _jsonify(e.value),
      };
    }
    if (v is List) return [for (final x in v) _jsonify(x)];
    return v;
  }

  /// §721 — тумблер «AI assistant control»: native пишет зеркало
  /// `boxvpn_boot.appfunctions_enabled` и на Android 16+ включает/выключает
  /// функции в `AppFunctionManager`.
  Future<void> setAppFunctionsEnabled(bool enabled) async {
    await _invoke<void>(
      _Methods.setAppFunctionsEnabled,
      args: {'enabled': enabled},
      timeout: _Timeouts.settings,
      onTimeoutValue: null,
    );
  }

  /// §047 Шаг 2 — зеркалит в native-кеш активную ноду/группу (для
  /// `LocaleConditionReceiver` — синхронный ответ на `QUERY_CONDITION`) и
  /// списки нод/групп (для Spinner'а выбора в edit-Activity плагина вместо
  /// ручного ввода). [nodes]/[groups] = null → не обновлять список (когда
  /// меняется только активное состояние). Fire-and-forget.
  void setAutomationActiveState({
    String? node,
    String? group,
    List<String>? nodes,
    List<String>? groups,
  }) {
    unawaited(_invoke<void>(
      _Methods.setAutomationActiveState,
      args: <String, dynamic>{
        'node': node,
        'group': group,
        // null-aware element: ключ пропускается когда список null (native по
        // отсутствию ключа не трогает кеш — обновляем только активное состояние).
        'nodes': ?nodes,
        'groups': ?groups,
      },
      timeout: _Timeouts.settings,
      onTimeoutValue: null,
    ).catchError((Object e) {
      AppLog.I.error('[automation] setAutomationActiveState failed: $e');
    }));
  }

  /// Outgoing emit: отправить automation-broadcast наружу. Открыт всем
  /// подписчикам (события без секретов; per-app фильтр удалён, см. §157).
  /// Fire-and-forget — не ждём подтверждения (broadcast асинхронен).
  void sendAutomationBroadcast(String action, Map<String, Object?> extras) {
    // Не await'им: emit вызывается из синхронных state-mutation точек
    // (контроллеры), блокировать их нельзя. Ошибки гасим в логах.
    unawaited(_invoke<void>(
      _Methods.sendAutomationBroadcast,
      args: {'action': action, 'extras': extras},
      timeout: _Timeouts.settings,
      onTimeoutValue: null,
    ).catchError((Object e) {
      AppLog.I.error('[automation] sendAutomationBroadcast($action) failed: $e');
    }));
  }

  // ---------------------------------------------------------------------------
  // Internal — invoke helper (timeout + error logging)
  // ---------------------------------------------------------------------------

  /// Действия человека: он сам видит, что VPN не включился или не остановился.
  static const _userActions = {
    _Methods.startVpnHeadless,
    _Methods.stopVPN,
    _Methods.forceStopVPN,
    _Methods.reloadVPN,
  };

  /// Обёртка для `MethodChannel.invokeMethod` с явным timeout'ом и логированием.
  /// На таймауте → возвращает [onTimeoutValue]; ошибкой в журнал идут только
  /// [_userActions], прочее — [SlowCallsLog]. На любое другое исключение → пробрасывает (caller
  /// решает что делать; `Future.error` нормально доходит до `try/catch`).
  Future<T?> _invoke<T>(
    String method, {
    Map<String, dynamic>? args,
    required Duration timeout,
    required T? onTimeoutValue,
  }) async {
    try {
      return await _methods
          .invokeMethod<T>(method, args)
          .timeout(timeout);
    } on TimeoutException {
      if (_userActions.contains(method)) {
        AppLog.I.error(
          'BoxVpnClient: $method timed out after ${timeout.inSeconds}s',
        );
      } else {
        SlowCallsLog.I.add(method, timeout);
      }
      return onTimeoutValue;
    }
  }
}
