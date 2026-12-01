/// §778 — тест качества сети ядром через исходящий (метод ядра
/// `StartNetworkQualityTest`, libbox `CommandClient.startNetworkQualityTest`):
/// задержка в покое, скорость вниз и вверх, RPM под нагрузкой.
///
/// Скорость ядро отдаёт в бит/с; точность цифры — 0 low, 1 medium, 2 high.
library;

import 'diagnostics_history.dart';

/// Фазы теста ядра (`common/networkquality.Phase`).
enum NetworkQualityPhase { idle, download, upload, done }

/// Точность цифры (`common/networkquality.Accuracy`).
enum NqAccuracy { low, medium, high }

NqAccuracy _accuracy(Object? v) => switch ((v as num?)?.toInt() ?? 0) {
      2 => NqAccuracy.high,
      1 => NqAccuracy.medium,
      _ => NqAccuracy.low,
    };

/// Ход или итог теста. Для итога [error] пуст; для хода — [phase].
class NetworkQualityReport {
  const NetworkQualityReport({
    this.phase = NetworkQualityPhase.done,
    this.downloadBps = 0,
    this.uploadBps = 0,
    this.downloadRpm = 0,
    this.uploadRpm = 0,
    this.idleLatencyMs = 0,
    this.downloadBpsAccuracy = NqAccuracy.low,
    this.uploadBpsAccuracy = NqAccuracy.low,
    this.downloadRpmAccuracy = NqAccuracy.low,
    this.uploadRpmAccuracy = NqAccuracy.low,
    this.error = '',
    this.cancelled = false,
  });

  factory NetworkQualityReport.fromMap(Map<String, dynamic> m) {
    int i(String k) => (m[k] as num?)?.toInt() ?? 0;
    final p = i('phase');
    return NetworkQualityReport(
      phase: m.containsKey('phase') && p >= 0 && p < NetworkQualityPhase.values.length
          ? NetworkQualityPhase.values[p]
          : NetworkQualityPhase.done,
      downloadBps: i('download_bps'),
      uploadBps: i('upload_bps'),
      downloadRpm: i('download_rpm'),
      uploadRpm: i('upload_rpm'),
      idleLatencyMs: i('idle_latency_ms'),
      downloadBpsAccuracy: _accuracy(m['download_bps_accuracy']),
      uploadBpsAccuracy: _accuracy(m['upload_bps_accuracy']),
      downloadRpmAccuracy: _accuracy(m['download_rpm_accuracy']),
      uploadRpmAccuracy: _accuracy(m['upload_rpm_accuracy']),
      error: (m['error'] as String?) ?? '',
      cancelled: m['cancelled'] == true,
    );
  }

  final NetworkQualityPhase phase;
  final int downloadBps;
  final int uploadBps;
  final int downloadRpm;
  final int uploadRpm;
  final int idleLatencyMs;
  final NqAccuracy downloadBpsAccuracy;
  final NqAccuracy uploadBpsAccuracy;
  final NqAccuracy downloadRpmAccuracy;
  final NqAccuracy uploadRpmAccuracy;
  final String error;

  /// Тест остановили (Stop, уход с вкладки, выключение VPN) — не ошибка.
  final bool cancelled;

  bool get ok => error.isEmpty;
}

/// Скорость для показа: `84.2 Mbps`, от 1000 Мбит/с — `1.2 Gbps`
/// (как `FormatBitrate` ядра, без Kbps: ниже 0.1 Mbps — `0.0 Mbps`).
({String value, bool giga}) formatBitrate(int bps) {
  if (bps >= 1000000000) {
    return (value: (bps / 1e9).toStringAsFixed(1), giga: true);
  }
  return (value: (bps / 1e6).toStringAsFixed(1), giga: false);
}

/// Время теста по умолчанию, с (как `NetworkQualityDefaultMaxRuntimeSeconds`).
const kNetworkQualityMaxRuntimeSeconds = 20;

/// Конфиг теста по умолчанию, пока файл целей не прочитан
/// (первая запись `network_quality_configs`; сверяет тест ассета).
const kDefaultNetworkQualityConfig =
    'https://mensura.cdn-apple.com/api/v1/gm/config';

/// §778 — запись истории вкладки Network Quality: параметры прогона и итог.
class NetworkQualityRecord {
  const NetworkQualityRecord({
    required this.configUrl,
    required this.through,
    required this.at,
    this.report,
    this.error = '',
    this.stopped = false,
  });

  final String configUrl;
  final String through;
  final DateTime at;

  /// Итог; `null` — ошибка ([error]) или остановка ([stopped]).
  final NetworkQualityReport? report;
  final String error;
  final bool stopped;

  /// Есть цифра с точностью low.
  bool get lowAccuracy {
    final r = report;
    if (r == null) return false;
    return [
      if (r.downloadBps > 0) r.downloadBpsAccuracy,
      if (r.uploadBps > 0) r.uploadBpsAccuracy,
      if (r.downloadRpm > 0) r.downloadRpmAccuracy,
      if (r.uploadRpm > 0) r.uploadRpmAccuracy,
    ].contains(NqAccuracy.low);
  }
}

/// §778 — история вкладки Network Quality (только память процесса).
final networkQualityHistory = DiagnosticsHistory<NetworkQualityRecord>();
