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
}
