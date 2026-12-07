// ignore_for_file: depend_on_referenced_packages

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/parser_config.dart' show SelectableRule;
import 'package:lxbox/services/rule_set_downloader.dart';
import 'package:lxbox/services/rule_set_files.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

// Задача 792 — файлы наборов удалённого правила: удаляются, когда на них
// больше никто не ссылается.

void main() {
  late Directory tempDir;
  late Directory cache;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('rs_files_');
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    RuleSetDownloader.resetCacheForTesting();
    cache = Directory('${tempDir.path}/rule_sets')..createSync(recursive: true);
  });

  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  File srs(String id) => File('${cache.path}/$id.srs');

  const a = 'https://example.com/rules/a.srs';
  const b = 'https://example.com/rules/b.srs';

  test('own rule: the files of all its sets go', () async {
    final rule = CustomRuleTree.flat(
      id: 'r1',
      name: 'R',
      srsUrls: const [a, b],
      outbound: 'direct-out',
    );
    for (final c in rule.cacheIds) {
      srs(c).writeAsStringSync('x');
    }
    srs('other').writeAsStringSync('keep');

    await deleteRuleSetFilesOfRemovedRule(rule, const [], null);

    for (final c in rule.cacheIds) {
      expect(srs(c).existsSync(), isFalse, reason: c);
    }
    expect(srs('other').existsSync(), isTrue);
  });

  final preset = SelectableRule(label: 'P', presetId: 'p', ruleSets: [
    {'tag': 'geoip-ru', 'type': 'remote', 'url': 'http://a/geoip-ru.srs'},
  ]);
  final presetFile = RuleSetDownloader.presetCacheId('p', 'geoip-ru');

  test('preset: the shared file stays while another copy remains', () async {
    srs(presetFile).writeAsStringSync('x');
    final one = CustomRulePreset(name: '', presetId: 'p', varsValues: const {});
    final two = CustomRulePreset(name: '', presetId: 'p', varsValues: const {});

    final removed = await deleteRuleSetFilesOfRemovedRule(one, [two], preset);

    expect(removed, isEmpty);
    expect(srs(presetFile).existsSync(), isTrue);
  });

  test('preset: the last copy takes the file with it', () async {
    srs(presetFile).writeAsStringSync('x');
    final one = CustomRulePreset(name: '', presetId: 'p', varsValues: const {});

    final removed = await deleteRuleSetFilesOfRemovedRule(one, const [], preset);

    expect(removed, ['geoip-ru']);
    expect(srs(presetFile).existsSync(), isFalse);
  });
}

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.tempRoot);
  final String tempRoot;
  @override
  Future<String?> getApplicationDocumentsPath() async => tempRoot;
}
