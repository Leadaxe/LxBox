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

  // Задача 794 (issue #242) — endpoint Tailscale из одного JSON-документа с
  // HTTP-outbound, у которого `detour` на этот endpoint: узел — звено цепочки,
  // не узел верхнего уровня. Каталог состояния переживает пересборку при
  // остановленном ядре, перезапуск приложения и смену префикса; удаляется
  // вместе с источником. Отдельный endpoint — как раньше.
  test('#242: endpoint-звено detour держит каталог; удаление источника его '
      'снимает', () async {
    const doc = '''
{
  "endpoints": [
    {
      "type": "tailscale",
      "tag": "State-Record-Probe",
      "control_url": "https://headscale.example.com",
      "auth_key": "one-time-key",
      "hostname": "test-phone"
    }
  ],
  "outbounds": [
    {
      "type": "http",
      "tag": "State-Proxy-Probe",
      "server": "100.64.0.10",
      "server_port": 3128,
      "detour": "State-Record-Probe"
    }
  ]
}''';
    Future<Map<String, String>> dirs(SubscriptionController c) async {
      final config = jsonDecode((await c.generateConfig())!) as Map;
      return {
        for (final e in (config['endpoints'] as List? ?? const []))
          if ((e as Map)['type'] == 'tailscale')
            e['tag'] as String: e['state_directory'] as String,
      };
    }

    var c = SubscriptionController();
    await c.init();
    await c.addFromInput(doc);
    expect(c.entries, hasLength(1));
    final dir = '$root/tailscale/State-Record-Probe';
    expect(await dirs(c), {'State-Record-Probe': dir});
    final index = jsonDecode(
        await File('$root/tailscale_state.json').readAsString()) as Map;
    final records = (index['slots'] as Map).values.single as Map;
    expect(records.values, ['State-Record-Probe']);
    await Directory(dir).create(recursive: true);
    final sentinel = File('$dir/tailscaled.state');
    await sentinel.writeAsString('enrolled');

    // Пересборка при остановленном ядре.
    expect(await dirs(c), {'State-Record-Probe': dir});
    expect(sentinel.existsSync(), isTrue);

    // Перезапуск приложения: узлы разобраны заново, объекты новые.
    c = SubscriptionController();
    await c.init();
    expect((await dirs(c)).values, [dir]);
    expect(sentinel.existsSync(), isTrue);

    // Префикс записи меняет финальный тег, каталог — нет.
    await c.replaceList(
        0, (c.entries.single.list as dynamic).copyWith(tagPrefix: 'pr'));
    expect((await dirs(c)).values, [dir]);
    expect(sentinel.existsSync(), isTrue);

    // Отдельный endpoint — свой каталог, как раньше.
    await c.addFromInput(jsonEncode({
      'type': 'tailscale',
      'tag': 'Standalone',
      'auth_key': 'k2',
    }));
    final both = await dirs(c);
    expect(both, hasLength(2));
    expect(both.values, contains(dir));
    final standalone = both.values.singleWhere((d) => d != dir);
    expect(standalone, endsWith('Standalone'));
    expect(sentinel.existsSync(), isTrue);

    // Удаление источника при остановленном ядре — каталог снят; отдельного
    // endpoint это не касается.
    await Directory(standalone).create(recursive: true);
    await c.removeAt(0);
    expect((await dirs(c)).values, [standalone]);
    expect(Directory(dir).existsSync(), isFalse);
    expect(Directory(standalone).existsSync(), isTrue);
  });
}
