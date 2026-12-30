// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/screens/node_settings_screen.dart';
import 'package:lxbox/screens/settings_screen.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../parser/engine_test_setup.dart';
import 'real_io_pump.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
}

/// Строка «SSH server is off» у своего сервера Tailscale.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channels = [
    MethodChannel('com.leadaxe.lxbox/methods'),
    MethodChannel('lxbox/cc/status'),
    MethodChannel('lxbox/cc/groups'),
  ];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory tmp;
  late bool allowed;

  setUpAll(loadEngineSections);
  tearDownAll(unloadEngineSections);

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('node_ssh_');
    PathProviderPlatform.instance = _FakePathProvider(tmp.path);
    SettingsStorage.resetCacheForTesting();
    allowed = false;
    for (final ch in channels) {
      messenger.setMockMethodCallHandler(ch,
          (call) async => call.method == 'getAllowTailscaleSsh' ? allowed : null);
    }
  });

  tearDown(() async {
    DebugRegistry.I.home = null;
    for (final ch in channels) {
      messenger.setMockMethodCallHandler(ch, null);
    }
    SettingsStorage.resetCacheForTesting();
    try {
      if (tmp.existsSync()) await tmp.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  final notice = find.byKey(const ValueKey('tailscale-ssh-off'));

  Future<void> steps(WidgetTester tester, [int n = 20]) async {
    for (var i = 0; i < n; i++) {
      await realIoStep(tester, fakeTime: const Duration(milliseconds: 50));
    }
  }

  Future<void> open(WidgetTester tester, Object? ssh) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final c = SubscriptionController();
    await tester.runAsync(() async {
      await File('${tmp.path}/lxbox_settings.json').writeAsString(jsonEncode({
        'storage_version': 1,
        'sources': [
          {
            'kind': 'server',
            'id': 't',
            'enabled': true,
            'origin': {
              'kind': 'singbox',
              'raw': jsonEncode({
                'type': 'tailscale',
                'tag': 'ts',
                'ssh_server': ?ssh,
              }),
            },
          },
        ],
      }));
      SettingsStorage.resetCacheForTesting();
      await c.init();
    });
    final home = HomeController();
    addTearDown(home.dispose);
    DebugRegistry.I.home = home;
    await tester.pumpWidget(MaterialApp(
        home: NodeSettingsScreen(
            entry: c.entries.first, index: 0, subController: c)));
    await steps(tester);
    expect(find.text('Protocol'), findsOneWidget);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await steps(tester, 5);
    await tester.pump(const Duration(seconds: 5));
  }

  for (final (ssh, on, shown) in <(Object?, bool, bool)>[
    (true, false, true),
    ({'enabled': true}, false, true),
    (true, true, false),
    ({'enabled': false}, false, false),
    (false, false, false),
    (null, false, false),
  ]) {
    testWidgets('ssh_server: $ssh, разрешён: $on → строка: $shown',
        (tester) async {
      allowed = on;
      await open(tester, ssh);
      expect(notice, shown ? findsOneWidget : findsNothing);
      await close(tester);
    });
  }

  testWidgets('тап открывает VPN Settings на Mode; разрешили — строки нет',
      (tester) async {
    await open(tester, true);
    await tester.tap(notice);
    await steps(tester);
    expect(tester.widget<SettingsScreen>(find.byType(SettingsScreen)).initialTab,
        2);
    allowed = true;
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await steps(tester);
    expect(find.byType(SettingsScreen), findsNothing);
    expect(notice, findsNothing);
    await close(tester);
  });
}
