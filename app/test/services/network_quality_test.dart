import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/screens/diagnostics/network_quality_tab.dart';
import 'package:lxbox/services/diagnostics/diagnostic_check.dart';
import 'package:lxbox/services/diagnostics/network_quality.dart';

/// §778 — тест качества сети: разбор ответов моста, вид цифр, конфиг из ассета.
void main() {
  test('итог моста: бит/с, RPM, задержка, точность', () {
    final r = NetworkQualityReport.fromMap({
      'download_bps': 84200000,
      'upload_bps': 21700000,
      'download_rpm': 642,
      'upload_rpm': 310,
      'idle_latency_ms': 48,
      'download_bps_accuracy': 2,
      'upload_bps_accuracy': 0,
      'download_rpm_accuracy': 1,
      'upload_rpm_accuracy': 0,
    });
    expect(r.ok, isTrue);
    expect(r.phase, NetworkQualityPhase.done);
    expect(r.downloadBpsAccuracy, NqAccuracy.high);
    expect(r.uploadBpsAccuracy, NqAccuracy.low);
    expect(r.downloadRpmAccuracy, NqAccuracy.medium);
    expect(r.idleLatencyMs, 48);
  });

  test('ход: фаза из события', () {
    expect(NetworkQualityReport.fromMap({'phase': 1}).phase,
        NetworkQualityPhase.download);
    expect(NetworkQualityReport.fromMap({'phase': 2}).phase,
        NetworkQualityPhase.upload);
    expect(NetworkQualityReport.fromMap({'phase': 0}).phase,
        NetworkQualityPhase.idle);
  });

  test('ошибка и отмена', () {
    expect(NetworkQualityReport.fromMap({'error': 'x'}).ok, isFalse);
    expect(
        NetworkQualityReport.fromMap({'error': 'cancelled', 'cancelled': true})
            .cancelled,
        isTrue);
  });

  test('скорость: Мбит/с с одним знаком, от 1000 — Гбит/с', () {
    expect(formatBitrate(84249999), (value: '84.2', giga: false));
    expect(formatBitrate(1250000000), (value: '1.3', giga: true));
    expect(formatBitrate(0), (value: '0.0', giga: false));
  });

  test('конфиг по умолчанию — первая запись network_quality_configs', () {
    final t = DiagnosticTargets.parse(
        File(DiagnosticTargets.assetPath).readAsStringSync());
    expect(t.networkQualityConfigs.first.value, kDefaultNetworkQualityConfig);
  });

  testWidgets('итог: цифры и пометка low accuracy', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: NetworkQualityView(
          report: NetworkQualityReport(
            downloadBps: 84200000,
            uploadBps: 21700000,
            downloadRpm: 642,
            uploadRpm: 310,
            idleLatencyMs: 48,
            downloadBpsAccuracy: NqAccuracy.high,
            uploadBpsAccuracy: NqAccuracy.low,
            downloadRpmAccuracy: NqAccuracy.high,
            uploadRpmAccuracy: NqAccuracy.medium,
          ),
        ),
      ),
    ));
    expect(find.text('84.2 Mbps'), findsOneWidget);
    expect(find.text('21.7 Mbps'), findsOneWidget);
    expect(find.text('642'), findsOneWidget);
    expect(find.text('48 ms'), findsOneWidget);
    expect(find.text('low accuracy'), findsOneWidget);
  });

  // §786 — ядро отдало 0 RPM вниз (за фазу ни одного замера): в итоге строка
  // есть, как у лаунчера; по ходу нулевая цифра не показывается.
  testWidgets('итог: нулевой RPM виден строкой', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: NetworkQualityView(
          report: NetworkQualityReport(
              downloadBps: 1000000, uploadBps: 1000000, uploadRpm: 78),
        ),
      ),
    ));
    expect(find.text('Download RPM'), findsOneWidget);
    expect(find.text('0'), findsOneWidget);
  });

  testWidgets('по ходу пометки точности нет', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: NetworkQualityView(
          report: NetworkQualityReport(
              phase: NetworkQualityPhase.download, downloadBps: 1000000),
          isFinal: false,
        ),
      ),
    ));
    expect(find.text('1.0 Mbps'), findsOneWidget);
    expect(find.text('Download RPM'), findsNothing);
    expect(find.text('low accuracy'), findsNothing);
  });
}
