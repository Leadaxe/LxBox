// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/debug/context.dart';
import 'package:lxbox/services/debug/contract/errors.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/handlers/backup.dart';
import 'package:lxbox/services/debug/handlers/settings.dart';
import 'package:lxbox/services/debug/transport/request.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/lx_backup.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/vpn/box_vpn_client.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../parser/engine_test_setup.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
  @override
  Future<String?> getTemporaryPath() async => root;
}

/// Разрешение SSH-сервера Tailscale: ставят его только экран и Debug API;
/// копия его не несёт и не применяет.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.leadaxe.lxbox/methods');
  const path = '/settings/vpn/allow_tailscale_ssh';
  const key = 'allow_tailscale_ssh';
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory tmp;
  late bool allowed;
  late bool saves;
  late List<bool> writes;

  setUpAll(loadEngineSections);
  tearDownAll(unloadEngineSections);

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('allow_ssh_');
    PathProviderPlatform.instance = _FakePathProvider(tmp.path);
    SettingsStorage.resetCacheForTesting();
    allowed = false;
    saves = true;
    writes = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'getAllowTailscaleSsh':
          return allowed;
        case 'setAllowTailscaleSsh':
          writes.add((call.arguments as Map)['enabled'] as bool);
          if (saves) allowed = writes.last;
          return saves;
        case 'getMemoryLimit':
          return 'auto';
        case 'getBackgroundMode':
          return 'never';
      }
      return call.method.startsWith('get') ? false : null;
    });
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    SettingsStorage.resetCacheForTesting();
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  Future<Object?> api(
      Future<DebugResponse> Function(DebugRequest, DebugContext) handler,
      String method,
      String uri,
      [Object? body]) async {
    final r = await handler(
      DebugRequest(
        method: method,
        uri: Uri.parse(uri),
        headers: const {},
        body: Uint8List.fromList(
            body == null ? const [] : utf8.encode(jsonEncode(body))),
        receivedAt: DateTime.utc(2026),
      ),
      DebugContext(registry: DebugRegistry.I, appStartedAt: DateTime.utc(2026)),
    );
    return (r as JsonResponse).body;
  }

  test('Debug API: прочитать, поставить, снять', () async {
    expect(await api(settingsHandler, 'GET', path), {'enabled': false});
    await api(settingsHandler, 'PUT', path, {'enabled': true});
    expect(await api(settingsHandler, 'GET', path), {'enabled': true});
    await api(settingsHandler, 'PUT', path, {'enabled': false});
    expect(await api(settingsHandler, 'GET', path), {'enabled': false});
    expect(writes, [true, false]);
  });

  test('Debug API: не bool — 400, не сохранилось — ошибка', () async {
    await expectLater(api(settingsHandler, 'PUT', path, {'enabled': 'on'}),
        throwsA(isA<BadRequest>()));
    expect(writes, isEmpty);
    saves = false;
    await expectLater(api(settingsHandler, 'PUT', path, {'enabled': true}),
        throwsA(isA<Conflict>()));
  });

  test('разрешения нет в настройках и в копии', () async {
    await BoxVpnClient().setAllowTailscaleSsh(true);
    await SettingsStorage.bootstrapAndSyncNativePrefs();
    expect(jsonEncode(await SettingsStorage.exportRaw()), isNot(contains(key)));
    expect(await SettingsStorage.exportNativePrefsBackup(),
        isNot(contains(key)));
    expect(jsonEncode(await api(backupHandler, 'GET', '/backup/export')),
        isNot(contains(key)));
  });

  test('значение из копии не применяется', () async {
    await api(backupHandler, 'POST', '/backup/import', {
      'storage': {
        'vars': {key: 'true'},
        'native_prefs': {key: true},
        key: true,
      },
      'vpn_settings': {key: true, 'allow_bypass': true},
    });
    await SettingsStorage.applyNativePrefsBackup({key: true});
    await SettingsStorage.bootstrapAndSyncNativePrefs();
    expect(writes, isEmpty);
    expect(allowed, isFalse);
    expect(jsonEncode(await SettingsStorage.exportRaw()), isNot(contains(key)));
  });

  test('копия на другом устройстве не снимает разрешение', () async {
    allowed = true;
    await SettingsStorage.applyNativePrefsBackup({key: false});
    expect(writes, isEmpty);
    expect(allowed, isTrue);
  });

  test('обмен настройками: ключ не читается', () {
    final file = parseLxBackup(jsonEncode({
      'lx_backup': 2,
      'exported_by': {'app': 'launcher', 'version': 'test'},
      'exported_at': '2026-12-30T00:00:00Z',
      'sources': <Object>[],
      'native_prefs': {key: true, 'auto_start': true},
    }));
    expect(file.nativePrefs, {'auto_start': true});
  });
}
