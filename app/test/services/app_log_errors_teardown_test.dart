// §614 — ошибки ядра при остановке туннеля не идут в «Errors (N)».

import 'package:flutter_test/flutter_test.dart';

import 'package:lxbox/models/debug_entry.dart';
import 'package:lxbox/services/app_log.dart';

void main() {
  setUp(() {
    AppLog.I.resetForTesting();
    AppLog.I.markErrorsSeen();
  });

  const abort = 'connection: connection upload closed: raw read: '
      'software caused connection abort';

  test('при остановке ошибки ядра не считаются, но лежат в журнале', () {
    AppLog.I.coreTeardown = true;
    for (var i = 0; i < 5; i++) {
      AppLog.I.log(DebugLevel.error, abort, source: DebugSource.core);
    }
    expect(AppLog.I.errorsSinceSeen, 0);
    expect(AppLog.I.entriesForSource(DebugSource.core), hasLength(5));
  });

  test('при остановке ошибки приложения считаются', () {
    AppLog.I.coreTeardown = true;
    AppLog.I.log(DebugLevel.error, 'app failure', source: DebugSource.app);
    expect(AppLog.I.errorsSinceSeen, 1);
  });

  test('после запуска ошибки ядра снова считаются', () {
    AppLog.I.coreTeardown = true;
    AppLog.I.log(DebugLevel.error, abort, source: DebugSource.core);
    AppLog.I.coreTeardown = false;
    AppLog.I.log(DebugLevel.error, 'dial failed', source: DebugSource.core);
    expect(AppLog.I.errorsSinceSeen, 1);
  });

  test('посчитанная ошибка не вытесняется потоком info', () {
    AppLog.I.log(DebugLevel.error, 'dial failed', source: DebugSource.core);
    for (var i = 0; i < 700; i++) {
      AppLog.I.log(DebugLevel.info, 'line $i', source: DebugSource.core);
    }
    expect(AppLog.I.errorsSinceSeen, 1);
    final errors =
        AppLog.I.entries.where((e) => e.level == DebugLevel.error).toList();
    expect(errors.single.message, 'dial failed');
    expect(AppLog.I.entries.last.message, 'dial failed', reason: 'старейшая');
  });

  test('после очистки журнала счётчика нет', () {
    AppLog.I.log(DebugLevel.error, 'app failure');
    AppLog.I.log(DebugLevel.error, 'dial failed', source: DebugSource.core);
    AppLog.I.clearSource(DebugSource.core);
    expect(AppLog.I.errorsSinceSeen, 1, reason: 'ошибка приложения осталась');
    AppLog.I.clear();
    expect(AppLog.I.errorsSinceSeen, 0);
  });
}
