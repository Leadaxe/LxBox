// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/debug/context.dart';
import 'package:lxbox/services/debug/contract/errors.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/handlers/backup.dart';
import 'package:lxbox/services/debug/transport/request.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../../parser/engine_test_setup.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => '$root/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$root/docs';
}

/// Восстановление из копии, в которой ничего нет: отказ, настройки прежние.
/// Модель AI-чата присылала `{}` на просьбу «откати всё» и, получив 200,
/// отвечала, что вернула (27.12.2026).
void main() {
  // §480 — разбор исполняет секции реестра; без них конвейера нет вовсе
  // (критерий 7 спеки 480).
  setUpAll(loadEngineSections);

  late Directory tmp;

  DebugContext ctx() => DebugContext(
        registry: DebugRegistry.I,
        appStartedAt: DateTime.utc(2026, 9, 15),
      );

  Map<String, dynamic> body(DebugResponse r) =>
      (r as JsonResponse).body as Map<String, dynamic>;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = await Directory.systemTemp.createTemp('backup_import_legacy_');
    await Directory('${tmp.path}/docs').create();
    await Directory('${tmp.path}/support').create();
    PathProviderPlatform.instance = _FakePathProvider(tmp.path);
    SettingsStorage.resetCacheForTesting();
  });

  tearDown(() async {
    SettingsStorage.resetCacheForTesting();
    try {
      if (tmp.existsSync()) await tmp.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  Future<DebugResponse> post(Object sent, {String merge = 'false'}) =>
      backupHandler(
        DebugRequest.forTest(
            method: 'POST',
            path: '/backup/import',
            query: {'merge': merge},
            body: utf8.encode(jsonEncode(sent))),
        ctx(),
      );

  Future<void> fill() async {
    await SettingsStorage.setVar('log_level', 'info');
    await SettingsStorage.setTunApps(
        const TunAppsConfig(mode: 'deny', packages: ['org.example.app']));
  }

  for (final (name, sent) in [
    ('пустое тело', <String, Object?>{}),
    ('пустой storage', <String, Object?>{'storage': <String, Object?>{}}),
    ('пустые оба', <String, Object?>{'storage': <String, Object?>{}, 'vpn_settings': <String, Object?>{}}),
    ('одна версия', <String, Object?>{'storage': <String, Object?>{'storage_version': 3}}),
    ('пустой storage при vpn_settings', <String, Object?>{'storage': <String, Object?>{}, 'vpn_settings': <String, Object?>{'auto_start': true}}),
    ('одна обёртка', <String, Object?>{'app': 'lxbox', 'kind': 'backup'}),
  ]) {
    for (final merge in ['false', 'true']) {
      test('$name, merge=$merge: 400, настройки прежние', () async {
        await fill();
        final before = jsonEncode(await SettingsStorage.exportRaw());
        Object? error;
        try {
          await post(sent, merge: merge);
        } catch (e) {
          error = e;
        }
        expect(jsonEncode(await SettingsStorage.exportRaw()), before);
        expect(error, isA<BadRequest>());
      });
    }
  }

  test('копия с одними vpn_settings восстанавливается, storage прежний',
      () async {
    await fill();
    final r = body(await post({
      'vpn_settings': {'auto_start': true},
    }));
    expect((r['applied'] as Map)['vpn_settings'], isNotNull);
    expect((await SettingsStorage.getTunApps()).mode, 'deny');
  });
}
