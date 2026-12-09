// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/debug_entry.dart';
import 'package:lxbox/services/app_log.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.tempRoot);
  final String tempRoot;
  @override
  Future<String?> getApplicationDocumentsPath() async => tempRoot;
}

/// Задача 798 — `applog.txt` хранит предупреждения через запуски: первое
/// предупреждение нового запуска не стирает строки прошлых, даже когда
/// шум этого запуска вытеснил их из буфера в памяти.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late File applog;

  String line(String msg) => jsonEncode({
        'time': DateTime(2026, 12, 1).toIso8601String(),
        'source': 'app',
        'level': 'warning',
        'message': msg,
      });

  Future<List<String>> messagesWhen(bool Function(List<String>) ready) async {
    for (var i = 0; i < 100; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      if (!applog.existsSync()) continue;
      final msgs = const LineSplitter()
          .convert(applog.readAsStringSync())
          .map((l) => (jsonDecode(l) as Map)['message'] as String)
          .toList();
      if (ready(msgs)) return msgs;
    }
    fail('applog.txt не дописан');
  }

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('applog_runs_test_');
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    AppLog.I.resetForTesting();
    applog = File('${tempDir.path}/applog.txt');
    applog.writeAsStringSync('${line('old run A')}\n${line('old run B')}\n');
    await AppLog.I.initPersistent();
  });

  tearDown(() {
    AppLog.I.resetForTesting();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('предупреждение нового запуска дописывается к строкам прошлого',
      () async {
    AppLog.I.warning('new run');
    final msgs = await messagesWhen((m) => m.contains('new run'));
    expect(msgs, ['old run A', 'old run B', 'new run']);
  });

  test('шум в памяти не вытесняет прошлые строки из файла', () async {
    for (var i = 0; i < 1100; i++) {
      AppLog.I.debug('noise $i');
    }
    expect(
        AppLog.I
            .entriesForSource(DebugSource.app)
            .where((e) => e.fromPreviousSession),
        isEmpty,
        reason: 'буфер в памяти прошлые строки уже вытеснил');
    AppLog.I.warning('new run');
    final msgs = await messagesWhen((m) => m.contains('new run'));
    expect(msgs, ['old run A', 'old run B', 'new run']);
  });

  test('лимит строк: старейшие строки прошлых запусков уходят первыми',
      () async {
    for (var i = 0; i < 205; i++) {
      AppLog.I.warning('w$i');
    }
    final msgs = await messagesWhen((m) => m.contains('w204'));
    expect(msgs, hasLength(200));
    expect(msgs.first, 'w5');
    expect(msgs, isNot(contains('old run A')));
  });

  test('запись, зависшая в fakeAsync чужого теста, не блокирует следующие',
      () async {
    fakeAsync((_) => AppLog.I.warning('stuck in fake zone'));
    AppLog.I.resetForTesting();
    await AppLog.I.initPersistent();
    AppLog.I.warning('new run');
    final msgs = await messagesWhen((m) => m.contains('new run'));
    expect(msgs, ['old run A', 'old run B', 'new run']);
  });

  test('clear стирает и прошлые строки', () async {
    AppLog.I.clear();
    AppLog.I.warning('after clear');
    final msgs = await messagesWhen((m) => m.contains('after clear'));
    expect(msgs, ['after clear']);
  });
}
