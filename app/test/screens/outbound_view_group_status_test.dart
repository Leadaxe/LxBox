// ignore_for_file: depend_on_referenced_packages
@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/config_node.dart';
import 'package:lxbox/screens/outbound_view_screen.dart';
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

/// Задача 795 — экран авто-узла: строки «Last check» / «Next check», пинг и
/// штрафы участников из `getGroup`, плохой узел цветом ошибки.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const methods = MethodChannel('com.leadaxe.lxbox/methods');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('lxbox_795_');
    await Directory('${tempDir.path}/docs').create(recursive: true);
    await Directory('${tempDir.path}/support').create(recursive: true);
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(methods, null);
    SettingsStorage.resetCacheForTesting();
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  testWidgets('строки проверки, пинг, штрафы, выбранный и плохой узел',
      (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    messenger.setMockMethodCallHandler(methods, (call) async {
      if (call.method != 'ccGetGroup') return null;
      return {
        'tag': 'auto',
        'type': 'urltest',
        'selected': 'a',
        'items': [
          {'tag': 'a', 'urlTestDelay': 167, 'urlTestTime': now, 'penalties': 0},
          {'tag': 'b', 'urlTestDelay': 210, 'urlTestTime': now, 'penalties': 3},
          {'tag': 'c', 'urlTestDelay': 0, 'urlTestTime': now, 'penalties': 1},
        ],
        'itemsTotal': 3,
        'intervalSeconds': 180,
        'lastCheckTime': now - 100,
      };
    });
    final home = HomeController();
    addTearDown(home.dispose);
    home.debugSeedNodeState(group: 'vpn-1', activeNode: 'auto');
    final config = ParsedConfig.parse(jsonEncode({
      'outbounds': [
        {
          'type': 'urltest',
          'tag': 'auto',
          'outbounds': ['a', 'b', 'c'],
          'interval': '3m',
        },
        for (final t in ['a', 'b', 'c'])
          {'type': 'vless', 'tag': t, 'server': '$t.example', 'server_port': 443},
      ],
    }));
    await tester.pumpWidget(MaterialApp(
      home: OutboundViewScreen(
        tag: 'auto',
        kind: 'urltest',
        json: '{}',
        detourCount: 0,
        onCopy: (_) {},
        config: config,
        subController: SubscriptionController(),
        homeController: home,
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Last check'), findsOneWidget);
    expect(find.text('1 min ago'), findsOneWidget);
    expect(find.text('Next check'), findsOneWidget);
    expect(find.text('in 2 min'), findsOneWidget);

    // Members свёрнут (решение владельца) — раскрыть.
    await tester.tap(find.text('Members'));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('167 ms'), findsOneWidget);
    expect(find.text('⚠ 3 penalties'), findsOneWidget);
    expect(find.text('1 penalty'), findsOneWidget);
    expect(find.text('ERR'), findsOneWidget);
    final cs = Theme.of(tester.element(find.text('b'))).colorScheme;
    expect(tester.widget<Text>(find.text('b')).style?.color, cs.error);
    expect(tester.widget<Text>(find.text('a')).style?.fontWeight,
        FontWeight.w600);

    // экран закрыт — опрос остановлен, таймеров не остаётся
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });
}
