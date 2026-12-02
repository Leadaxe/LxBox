import 'package:flutter/services.dart';

/// §263 — итог кнопки «Clear DNS cache».
enum ClearDnsCacheResult {
  /// Ядро сбросило кэш; туннель не перезапускался.
  cleared,

  /// VPN не запущен: чистить нечего, ядро не вызывается.
  notRunning,

  /// Ядро не умеет сбрасывать кэш вызовом (старше lx.45 или без команд).
  unsupported,

  /// Прочий отказ ядра или канала.
  failed,
}

/// §263 (ядро SPEC 172) — логика кнопки без интерфейса, как
/// `clearDNSCacheOutcome` лаунчера: при выключенном VPN ядро не зовётся,
/// при работающем — [clear] (вызов `clearDNSCache` ядра), отказ сводится к
/// [ClearDnsCacheResult]. Текст ядра наружу не идёт.
Future<ClearDnsCacheResult> runClearDnsCache({
  required bool running,
  required Future<void> Function() clear,
}) async {
  if (!running) return ClearDnsCacheResult.notRunning;
  try {
    await clear();
    return ClearDnsCacheResult.cleared;
  } on PlatformException catch (e) {
    switch (e.code) {
      case 'not_running':
      case 'failed_precondition':
        return ClearDnsCacheResult.notRunning;
      case 'unimplemented':
        return ClearDnsCacheResult.unsupported;
      default:
        return ClearDnsCacheResult.failed;
    }
  } on MissingPluginException {
    return ClearDnsCacheResult.failed;
  }
}
