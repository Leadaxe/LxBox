import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/diagnostics/diagnostics_history.dart';
import 'package:lxbox/services/diagnostics/network_quality.dart';
import 'package:lxbox/services/diagnostics/stun_test.dart';
import 'package:lxbox/widgets/diagnostics_history_view.dart';
import 'package:lxbox/widgets/stun_check_view.dart';

/// §778 — общая история вкладок Diagnostics: хранилище, строки STUN и
/// Network Quality, общий блок.
void main() {
  final at = DateTime(2026, 12, 1, 9, 5);

  test('общее хранилище: новые первыми, не больше 20', () {
    final h = DiagnosticsHistory<int>();
    for (var i = 0; i < 21; i++) {
      h.add(i);
    }
    expect(h.items, hasLength(20));
    expect(h.items.first, 20);
    expect(h.items.last, 1);
  });

  StunCheckRecord stun(StunResult? r, {String error = '', String through = 'DE'}) =>
      StunCheckRecord(
          server: 's:1', through: through, result: r, error: error, at: at);

  test('STUN: адрес и тип NAT; Symmetric — предупреждение; ошибка — ошибка', () {
    final ok = StunResultView.historyRow(stun(const StunResult(
      externalAddr: '203.0.113.7:1',
      mapping: NatKind.endpointIndependent,
      filtering: NatKind.addressAndPortDependent,
      natTypeSupported: true,
    )));
    expect(ok.title, 's:1 · DE');
    expect(ok.summary, '203.0.113.7:1 · Restricted NAT');
    expect(ok.outcome, CheckOutcome.success);

    final sym = StunResultView.historyRow(stun(const StunResult(
      externalAddr: 'a:1',
      mapping: NatKind.addressDependent,
      natTypeSupported: true,
    )));
    expect(sym.summary, 'a:1 · Symmetric NAT');
    expect(sym.outcome, CheckOutcome.warning);

    final noType = StunResultView.historyRow(
        stun(const StunResult(externalAddr: 'a:1'), through: ''));
    expect(noType.title, 's:1 · Core: routing rules');
    expect(noType.summary, 'a:1');
    expect(noType.outcome, CheckOutcome.warning);

    final err = StunResultView.historyRow(stun(null, error: 'boom'));
    expect(err.summary, 'boom');
    expect(err.outcome, CheckOutcome.error);
  });

  test('Network Quality: пометка low accuracy в записи', () {
    const hi = NetworkQualityReport(
      downloadBps: 1,
      uploadBps: 1,
      downloadBpsAccuracy: NqAccuracy.high,
      uploadBpsAccuracy: NqAccuracy.medium,
      downloadRpmAccuracy: NqAccuracy.high,
      uploadRpmAccuracy: NqAccuracy.high,
    );
    expect(
        NetworkQualityRecord(configUrl: 'u', through: 'DE', at: at, report: hi)
            .lowAccuracy,
        isFalse);
    const lo = NetworkQualityReport(downloadBps: 1, downloadBpsAccuracy: NqAccuracy.low);
    // §786 — нулевой RPM итога тоже в счёте (как у лаунчера).
    const zeroRpmLow = NetworkQualityReport(
      downloadBps: 1,
      uploadBps: 1,
      downloadBpsAccuracy: NqAccuracy.high,
      uploadBpsAccuracy: NqAccuracy.high,
      downloadRpmAccuracy: NqAccuracy.low,
      uploadRpmAccuracy: NqAccuracy.high,
    );
    expect(
        NetworkQualityRecord(configUrl: 'u', through: 'DE', at: at, report: zeroRpmLow)
            .lowAccuracy,
        isTrue);
    expect(
        NetworkQualityRecord(configUrl: 'u', through: 'DE', at: at, report: lo)
            .lowAccuracy,
        isTrue);
  });

  testWidgets('блок History: строки и нажатие', (tester) async {
    int? tapped;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: DiagnosticsHistoryBlock(
          rows: [
            HistoryRowData(
                title: 'DE', summary: 'x', at: at, outcome: CheckOutcome.success),
            HistoryRowData(
                title: 'FR', summary: 'y', at: at, outcome: CheckOutcome.stopped),
          ],
          onTap: (i) => tapped = i,
        ),
      ),
    ));
    expect(find.text('History'), findsOneWidget);
    expect(find.text('09:05 · y'), findsOneWidget);
    await tester.tap(find.text('FR'));
    expect(tapped, 1);
  });

  testWidgets('пустая история — блока нет', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: DiagnosticsHistoryBlock(rows: [])),
    ));
    expect(find.text('History'), findsNothing);
  });
}
