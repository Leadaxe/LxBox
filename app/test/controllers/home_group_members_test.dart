// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/services/haptic_service.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/vpn/cc_channel.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.tempRoot);
  final String tempRoot;
  @override
  Future<String?> getApplicationDocumentsPath() async => tempRoot;
  @override
  Future<String?> getApplicationSupportPath() async => tempRoot;
}

/// Задача 795 (ядро lx.51) — список групп несёт не больше 10 узлов на группу;
/// состав Направления на главном экране берётся из `getGroup` и не режется.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methods = MethodChannel('com.leadaxe.lxbox/methods');
  const ccStatus = MethodChannel('lxbox/cc/status');
  const ccGroups = MethodChannel('lxbox/cc/groups');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Directory tempDir;
  late List<String> getGroupCalls;
  late Map<String, Object?>? fullAnswer;

  final all = [for (var i = 1; i <= 12; i++) 'node-$i'];
  Map<String, Object?> item(String t) =>
      {'tag': t, 'type': 'vless', 'urlTestDelay': 0, 'urlTestTime': 0};

  CcGroup lean({int total = 12, String selected = 'node-1'}) =>
      CcGroup.fromMap({
        'tag': 'vpn-1',
        'type': 'selector',
        'selectable': true,
        'selected': selected,
        'items': [for (final t in all.take(10)) item(t)],
        'itemsTotal': total,
      });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('home_members_test_');
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
    HapticService.I.enabled = false;
    getGroupCalls = [];
    fullAnswer = {
      'tag': 'vpn-1',
      'type': 'selector',
      'selectable': true,
      'selected': 'node-1',
      'items': [for (final t in all) item(t)],
      'itemsTotal': 12,
    };
    messenger.setMockMethodCallHandler(methods, (call) async {
      if (call.method == 'ccGetGroup') {
        getGroupCalls.add((call.arguments as Map)['tag'] as String);
        return fullAnswer;
      }
      return null;
    });
    for (final ch in [ccStatus, ccGroups]) {
      messenger.setMockMethodCallHandler(ch, (call) async => null);
    }
  });

  tearDown(() async {
    for (final ch in [methods, ccStatus, ccGroups]) {
      messenger.setMockMethodCallHandler(ch, null);
    }
    await SettingsStorage.settleSavesForTesting();
    SettingsStorage.resetCacheForTesting();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

  test('обрезанный список — состав из getGroup, все 12 узлов', () async {
    final c = HomeController();
    addTearDown(c.dispose);
    c.debugSeedNodeState(group: 'vpn-1', activeNode: 'node-1');
    c.debugApplyGroups([lean()]);
    await settle();
    expect(c.state.selectedGroup, 'vpn-1');
    expect(c.state.nodes, all);
    expect(c.state.activeInGroup, 'node-1');
    expect(getGroupCalls, ['vpn-1']);
  });

  test('следующий кадр с тем же числом узлов getGroup не повторяет',
      () async {
    final c = HomeController();
    addTearDown(c.dispose);
    c.debugSeedNodeState(group: 'vpn-1', activeNode: 'node-1');
    c.debugApplyGroups([lean()]);
    await settle();
    c.debugApplyGroups([lean(selected: 'node-2')]);
    await settle();
    expect(c.state.nodes, all);
    expect(c.state.activeInGroup, 'node-2');
    expect(getGroupCalls, hasLength(1));
  });

  test('число узлов изменилось — состав перечитывается', () async {
    final c = HomeController();
    addTearDown(c.dispose);
    c.debugSeedNodeState(group: 'vpn-1', activeNode: 'node-1');
    c.debugApplyGroups([lean()]);
    await settle();
    fullAnswer = {
      ...fullAnswer!,
      'items': [for (final t in [...all, 'node-13']) item(t)],
      'itemsTotal': 13,
    };
    c.debugApplyGroups([lean(total: 13)]);
    await settle();
    expect(c.state.nodes, hasLength(13));
    expect(getGroupCalls, hasLength(2));
  });

  test('полная группа (не длиннее лимита) — без getGroup', () async {
    final c = HomeController();
    addTearDown(c.dispose);
    c.debugSeedNodeState(group: 'vpn-1', activeNode: 'node-1');
    c.debugApplyGroups([lean(total: 10)]);
    await settle();
    expect(c.state.nodes, all.take(10).toList());
    expect(getGroupCalls, isEmpty);
  });

  test('туннель опустили, пока шёл getGroup, — state не трогается', () async {
    final c = HomeController();
    addTearDown(c.dispose);
    c.debugSeedNodeState(group: 'vpn-1', activeNode: 'node-1');
    final gate = Completer<void>();
    messenger.setMockMethodCallHandler(methods, (call) async {
      if (call.method == 'ccGetGroup') {
        await gate.future;
        return fullAnswer;
      }
      return null;
    });
    c.debugApplyGroups([lean()]);
    await settle();
    c.debugSeedNodeState(
        group: 'vpn-1', activeNode: 'node-1', tunnelUp: false);
    gate.complete();
    await settle();
    expect(c.state.nodes, isNot(hasLength(12)));
  });
}
