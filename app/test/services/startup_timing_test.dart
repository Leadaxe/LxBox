// Задача 772 — строка времени холодного старта.

import 'package:flutter_test/flutter_test.dart';

import 'package:lxbox/models/debug_entry.dart';
import 'package:lxbox/services/app_log.dart';
import 'package:lxbox/services/startup_timing.dart';

void main() {
  setUp(() {
    AppLog.I.resetForTesting();
    StartupTiming.I.resetForTesting();
  });
  tearDown(StartupTiming.I.resetForTesting);

  List<String> lines() => [
        for (final e in AppLog.I.entriesForSource(DebugSource.app))
          if (e.message.startsWith('Startup timing:')) e.message,
      ];

  Future<void> settle() async {
    for (var i = 0; i < 5 && lines().isEmpty; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  test('возраст процесса от натива — process start→main и итог от него',
      () async {
    final t = StartupTiming.I;
    t.processAgeForTesting = () async => 5000;
    t.start();
    t.mark('runApp');
    t.mark('rehydrated', note: '1 subscriptions, 3 nodes');
    t.readyShown();
    expect(lines(), isEmpty, reason: 'без bootstrap строки нет');
    t.bootstrapDone(note: 'no rebuild');
    await settle();

    expect(lines(), hasLength(1));
    expect(
        lines().single,
        matches(RegExp(r'^Startup timing: process start→main \d+ ms; '
            r'from main, ms: runApp \d+, rehydrated \d+ '
            r'\(1 subscriptions, 3 nodes\), ready \d+, '
            r'bootstrap \d+ \(no rebuild\); '
            r'ready \d+ ms after process start$')));

    // Вторая главная (смена пространства) вторую строку не пишет.
    t.readyShown();
    t.bootstrapDone();
    await settle();
    expect(lines(), hasLength(1));
  });

  test('возраста нет — итог от main', () async {
    final t = StartupTiming.I;
    t.processAgeForTesting = () async => null;
    t.start();
    t.bootstrapDone();
    t.readyShown();
    await settle();
    expect(
        lines().single,
        matches(RegExp(r'^Startup timing: from main, ms: bootstrap \d+, '
            r'ready \d+; ready \d+ ms after main$')));
  });

  test('без start() (тесты, не main) — ничего не пишется', () async {
    StartupTiming.I
      ..readyShown()
      ..bootstrapDone();
    await settle();
    expect(lines(), isEmpty);
  });
}
