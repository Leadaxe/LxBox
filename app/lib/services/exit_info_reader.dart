import 'dart:convert';

import 'package:flutter/services.dart';

import '../vpn/platform_channels.dart';

/// §038 — `ActivityManager.getHistoricalProcessExitReasons`-обёртка.
///
/// Lazy, зовётся только из `DumpBuilder.build()` — `traceInputStream`
/// (mini-tombstone) может быть до сотен KB; не нужно тянуть на cold-start.
///
/// API 30+ only; на младших и на любую ошибку — пустой список.
class ExitInfoReader {
  static const _channel = MethodChannel(PlatformChannels.methods);

  /// Последние exit'ы нашего пакета (до 16 — больше система не хранит),
  /// оба процесса (`:ui` и `:bg`) в одном списке. Поля каждой записи:
  ///   - `timestamp`: Long, ms since epoch
  ///   - `process`: String? — имя процесса (`com.leadaxe.lxbox:bg` / `:ui`)
  ///   - `pid`: Int
  ///   - `reason`: String — `CRASH | CRASH_NATIVE | ANR | LOW_MEMORY |
  ///     SIGNALED | EXIT_SELF | USER_REQUESTED | …`
  ///   - `status`: Int (signal-coded для SIGNALED, exit-coded для EXIT_SELF)
  ///   - `summary`: String? — метка штатного самозавершения (`self:…`).
  ///     Штатный выход — это `killProcess`, то есть SIGNALED/9, как убийство;
  ///     без метки SIGNALED/9 — убийство извне.
  ///   - `description`: String? (от системы, может быть null)
  ///   - `importance`: Int (foreground/perceptible/etc.)
  ///   - `pss`, `rss`: Long (byte)
  ///   - `trace`: String? — только для CRASH / CRASH_NATIVE / ANR.
  static Future<List<Map<String, Object?>>> read() async {
    try {
      final raw = await _channel.invokeMethod<List<Object?>>(
        'getApplicationExitInfo',
      );
      if (raw == null) return const [];
      return raw
          .cast<Map<Object?, Object?>>()
          .map((m) => m.map((k, v) => MapEntry(k as String, v)))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// Своё кольцо смертей процесса `:bg` без метки штатного выхода (до 20,
  /// старые впереди): системный журнал вытесняют закрытия окна.
  static Future<List<Map<String, Object?>>> readBgJournal() async {
    try {
      final raw = await _channel.invokeMethod<List<Object?>>(
        'getBgExitJournal',
      );
      if (raw == null) return const [];
      return raw
          .cast<Map<Object?, Object?>>()
          .map((m) => m.map((k, v) => MapEntry(k as String, v)))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// Уведомление VPN: снимок на момент дампа (есть ли среди активных,
  /// разрешены ли уведомления, importance канала) и следы повторных показов
  /// (`trace`: последний показ, повод, было ли на месте, счётчики).
  static Future<Map<String, Object?>?> readNotificationState() async {
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        'getNotificationState',
      );
      if (raw == null) return null;
      final out = raw.map((k, v) => MapEntry(k as String, v));
      final trace = out['trace'];
      if (trace is String) {
        try {
          out['trace'] = jsonDecode(trace);
        } catch (_) {}
      }
      return out;
    } catch (_) {
      return null;
    }
  }
}
