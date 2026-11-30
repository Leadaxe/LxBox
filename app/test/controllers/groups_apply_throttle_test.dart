// ignore_for_file: depend_on_referenced_packages

import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/services/haptic_service.dart';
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

CcGroup _group(String selected) => CcGroup(
      tag: 'vpn-1',
      type: 'selector',
      selectable: true,
      selected: selected,
      isExpand: true,
      items: const [],
    );

/// Задача 772 — снимки групп из стрима ядра применяются не чаще раза в 500 мс:
/// первый сразу, следующие в окне склеиваются в последний.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methods = MethodChannel('com.leadaxe.lxbox/methods');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('groups_throttle_test_');
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    HapticService.I.enabled = false;
    messenger.setMockMethodCallHandler(methods, (call) async => null);
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(methods, null);
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test('первый снимок сразу, серия в окне — одним последним', () {
    fakeAsync((async) {
      final c = HomeController();
      c.debugSeedNodeState(group: 'vpn-1', activeNode: 'a');
      var notifies = 0;
      c.addListener(() => notifies++);

      c.debugOnCcGroups([_group('a')]);
      expect(c.state.ccGroups.single.selected, 'a');

      notifies = 0;
      c.debugOnCcGroups([_group('b')]);
      c.debugOnCcGroups([_group('c')]);
      async.elapse(const Duration(milliseconds: 100));
      expect(c.state.ccGroups.single.selected, 'a',
          reason: 'внутри окна снимки копятся');
      expect(notifies, 0);

      async.elapse(const Duration(milliseconds: 450));
      expect(c.state.ccGroups.single.selected, 'c',
          reason: 'по концу окна применяется последний');

      // Тишина дольше окна — следующий снимок снова сразу.
      async.elapse(const Duration(seconds: 1));
      c.debugOnCcGroups([_group('d')]);
      expect(c.state.ccGroups.single.selected, 'd');

      c.dispose();
      async.flushTimers();
    });
  });

  test('туннель опущен к концу окна — отложенный снимок не применяется', () {
    fakeAsync((async) {
      final c = HomeController();
      c.debugSeedNodeState(group: 'vpn-1', activeNode: 'a');
      c.debugOnCcGroups([_group('a')]);
      c.debugOnCcGroups([_group('b')]);
      c.debugSeedNodeState(group: 'vpn-1', activeNode: 'a', tunnelUp: false);
      async.elapse(const Duration(milliseconds: 600));
      expect(c.state.ccGroups.single.selected, 'a');
      c.dispose();
      async.flushTimers();
    });
  });
}
