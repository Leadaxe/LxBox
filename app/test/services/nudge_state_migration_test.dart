// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/nudges/nudge_state.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String tempRoot;
  _FakePathProvider(this.tempRoot);
  @override
  Future<String?> getApplicationDocumentsPath() async => tempRoot;
}

/// §776 — состояние ленты переезжает из `support_state.json` в
/// `nudges_state.json` при первом чтении после обновления.
void main() {
  late Directory tempDir;
  File legacy() => File('${tempDir.path}/${NudgeState.legacyFileName}');
  File current() => File('${tempDir.path}/${NudgeState.fileName}');

  const oldState = {
    'active_seconds': 123456,
    'read': {'welcome': '2.25.0', 'telegram': '2.25.3'},
    'baseline_seconds': 100000,
    'baseline_version': '2.26.0',
    'snooze_after_seconds': 0,
    'cache_json': '{"messages":[]}',
  };

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('nudge_migration_');
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    NudgeState.I.resetCacheForTesting();
  });

  tearDown(() async {
    NudgeState.I.resetCacheForTesting();
    if (tempDir.existsSync()) await tempDir.delete(recursive: true);
  });

  test('только старый файл → переименован, состояние на месте', () async {
    legacy().writeAsStringSync(jsonEncode(oldState));

    expect(await NudgeState.I.getInt('active_seconds'), 123456);
    expect(await NudgeState.I.getStringMap('read'),
        {'welcome': '2.25.0', 'telegram': '2.25.3'});
    expect(await NudgeState.I.getString('cache_json'), '{"messages":[]}');
    expect(legacy().existsSync(), isFalse);
    expect(jsonDecode(current().readAsStringSync()), oldState);

    await NudgeState.I.set('active_seconds', 123516);
    expect(jsonDecode(current().readAsStringSync())['active_seconds'], 123516);
    expect(legacy().existsSync(), isFalse);
  });

  test('оба файла → главный новый, старый удалён', () async {
    legacy().writeAsStringSync(jsonEncode(oldState));
    current().writeAsStringSync(jsonEncode({'active_seconds': 7}));

    expect(await NudgeState.I.getInt('active_seconds'), 7);
    expect(await NudgeState.I.getStringMap('read'), isEmpty);
    expect(legacy().existsSync(), isFalse);
  });

  test('битый старый файл → переименован, состояние пустое', () async {
    legacy().writeAsStringSync('{not json');

    expect(await NudgeState.I.getInt('active_seconds'), 0);
    expect(legacy().existsSync(), isFalse);
    await NudgeState.I.set('active_seconds', 60);
    expect(jsonDecode(current().readAsStringSync()), {'active_seconds': 60});
  });

  test('повторный запуск → переноса нет, новый файл читается', () async {
    legacy().writeAsStringSync(jsonEncode(oldState));
    expect(await NudgeState.I.getInt('active_seconds'), 123456);

    NudgeState.I.resetCacheForTesting(); // новый процесс
    expect(await NudgeState.I.getInt('active_seconds'), 123456);
    expect(await NudgeState.I.getString('baseline_version'), '2.26.0');
    expect(legacy().existsSync(), isFalse);
    expect(current().existsSync(), isTrue);
  });

  test('ни одного файла → пустое состояние, файлов не появляется', () async {
    expect(await NudgeState.I.getInt('active_seconds'), 0);
    expect(legacy().existsSync(), isFalse);
    expect(current().existsSync(), isFalse);
  });
}
