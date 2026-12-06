// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String tempRoot;
  _FakePathProvider(this.tempRoot);
  @override
  Future<String?> getApplicationSupportPath() async => '$tempRoot/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$tempRoot/docs';
}

/// §445 — контроллер: `state_directory` узла Tailscale из индекса переживает
/// правку тега члена и смену префикса папки; удаление члена удаляет каталог
/// при остановленном ядре и оставляет его при поднятом.
void main() {
  late Directory tempDir;
  late String root;
  var coreStopped = true;

  String tsRaw(String tag) =>
      jsonEncode({'type': 'tailscale', 'tag': tag, 'auth_key': 'k'});

  Future<String> stateDirOf(SubscriptionController c) async {
    final json = await c.generateConfig();
    final config = jsonDecode(json!) as Map<String, dynamic>;
    final eps = (config['endpoints'] as List)
        .cast<Map<String, dynamic>>()
        .where((e) => e['type'] == 'tailscale');
    return eps.single['state_directory'] as String;
  }

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('ts_state_ctrl_');
    await Directory('${tempDir.path}/docs').create();
    await Directory('${tempDir.path}/support').create();
    root = '${tempDir.path}/support';
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
    coreStopped = true;
    SubscriptionController.debugTailscaleStateRoot = root;
    SubscriptionController.debugCoreStopped = () async => coreStopped;
  });

  tearDown(() async {
    SubscriptionController.debugTailscaleStateRoot = null;
    SubscriptionController.debugCoreStopped = null;
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  test('правка тега и префикс папки — каталог тот же; удаление — каталог '
      'удалён только при остановленном ядре', () async {
    final c = SubscriptionController();
    await c.init();
    await c.addFolder('F');
    expect(await c.addMembersToFolder(0, tsRaw('a')), isNull);
    await c.addMembersToFolder(0, tsRaw('b'));

    final dirA = '$root/tailscale/a';
    expect(await c.generateConfig(), isNotNull);
    final config = jsonDecode((await c.generateConfig())!) as Map;
    final paths = [
      for (final e in config['endpoints'] as List)
        if ((e as Map)['type'] == 'tailscale') e['state_directory'],
    ];
    expect(paths, [dirA, '$root/tailscale/b']);
    await Directory(dirA).create(recursive: true);
    await File('$dirA/tailscaled.state').writeAsString('key');

    // Правка тела члена: тег a → renamed.
    expect(await c.updateMemberAt(0, 0, tsRaw('renamed')), isNull);
    await c.removeMemberAt(0, 1); // b — без каталога на диске
    expect(await stateDirOf(c), dirA);

    // Префикс папки.
    final entry = c.entries.single;
    await c.replaceList(0, (entry.list as dynamic).copyWith(tagPrefix: 'pr'));
    expect(await stateDirOf(c), dirA);
    expect(File('$dirA/tailscaled.state').existsSync(), isTrue);

    // Удаление под поднятым ядром: каталог остаётся до сборки при остановленном.
    coreStopped = false;
    await c.removeMemberAt(0, 0);
    expect(Directory(dirA).existsSync(), isTrue);
    await c.generateConfig();
    expect(Directory(dirA).existsSync(), isTrue);
    coreStopped = true;
    await c.generateConfig();
    expect(Directory(dirA).existsSync(), isFalse);
  });

  test(
    'issue #242: native Tailscale detour keeps its state across rebuilds',
    () async {
      final c = SubscriptionController();
      await c.init();
      addTearDown(c.dispose);
      await c.addFromInput(tsRaw('standalone'));
      await c.addFromInput(
        jsonEncode({
          'endpoints': [
            {
              'type': 'tailscale',
              'tag': 'nested-tailnet',
              'auth_key': 'dummy-key',
              'hostname': 'nested',
            },
          ],
          'outbounds': [
            {
              'type': 'http',
              'tag': 'proxy',
              'server': '100.64.0.10',
              'server_port': 3128,
              'detour': 'nested-tailnet',
            },
          ],
        }),
      );

      Future<({String control, String nested})> dirs() async {
        final config = jsonDecode((await c.generateConfig())!) as Map;
        final endpoints = (config['endpoints'] as List)
            .cast<Map<String, dynamic>>()
            .where((e) => e['type'] == 'tailscale');
        final nested = endpoints.singleWhere((e) => e['hostname'] == 'nested');
        final control = endpoints.singleWhere((e) => e['hostname'] != 'nested');
        final proxy = (config['outbounds'] as List)
            .cast<Map<String, dynamic>>()
            .singleWhere(
              (e) => e['type'] == 'http' && e['server'] == '100.64.0.10',
            );
        expect(proxy['detour'], nested['tag']);
        return (
          control: control['state_directory'] as String,
          nested: nested['state_directory'] as String,
        );
      }

      final original = await dirs();
      expect(original.nested, isNot(original.control));
      final standalone = File('${original.control}/tailscaled.state');
      final nested = File('${original.nested}/tailscaled.state');
      for (final f in [standalone, nested]) {
        await f.parent.create(recursive: true);
        await f.writeAsString('synthetic state');
      }
      final index = File('$root/tailscale_state.json');
      expect(await index.exists(), isTrue);
      final records = (jsonDecode(await index.readAsString()) as Map)['slots'];
      expect(jsonEncode(records), contains(original.nested.split('/').last));

      coreStopped = false;
      expect(await dirs(), original);
      expect(await nested.readAsString(), 'synthetic state');

      // The nested endpoint is still in the config after a stopped-core build.
      // The old implementation deleted it here as an unreferenced directory.
      coreStopped = true;
      expect(await dirs(), original);
      expect(await nested.readAsString(), 'synthetic state');
      expect(await standalone.readAsString(), 'synthetic state');

      // Tag prefixes change the emitted tag, not the enrollment directory.
      final entry = c.entries.last;
      await c.replaceList(
        c.entries.length - 1,
        (entry.list as dynamic).copyWith(tagPrefix: 'renamed'),
      );
      expect(await dirs(), original);
      expect(await nested.readAsString(), 'synthetic state');

      // Real removal retains the old stopped/running cleanup semantics.
      coreStopped = false;
      await c.removeAt(c.entries.length - 1);
      expect(await nested.exists(), isTrue);
      coreStopped = true;
      await c.generateConfig();
      expect(await nested.exists(), isFalse);
      expect(await standalone.readAsString(), 'synthetic state');
    },
  );
}
