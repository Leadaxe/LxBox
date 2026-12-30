// ignore_for_file: depend_on_referenced_packages
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/screens/vpn_mode_tab.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/template_loader.dart';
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
  @override
  Future<String?> getTemporaryPath() async => root;
}

/// Прокси открыт в сеть без пароля: экран предупреждает, но не запрещает.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channels = [
    MethodChannel('com.leadaxe.lxbox/methods'),
    MethodChannel('lxbox/cc/status'),
    MethodChannel('lxbox/cc/groups'),
  ];
  const warning = ValueKey('proxy_no_password_warning');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory tmp;
  late WizardTemplate template;

  setUpAll(loadEngineSections);
  tearDownAll(unloadEngineSections);

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('vpn_mode_password_');
    PathProviderPlatform.instance = _FakePathProvider(tmp.path);
    SettingsStorage.resetCacheForTesting();
    for (final ch in channels) {
      messenger.setMockMethodCallHandler(ch, (call) async => null);
    }
    template = await TemplateLoader.load();
  });

  tearDown(() async {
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

  Future<void> steps(WidgetTester tester, [int n = 5]) async {
    for (var i = 0; i < n; i++) {
      await realIoStep(tester, fakeTime: const Duration(milliseconds: 50));
    }
  }

  Finder field(String node) => find.widgetWithText(
      TextField, template.vars.firstWhere((v) => v.name == node).title);

  Future<VpnModeConfig> stored(WidgetTester tester) async =>
      (await tester.runAsync(SettingsStorage.getVpnMode))!;

  Future<void> open(WidgetTester tester, VpnModeConfig cfg) async {
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    final home = HomeController();
    addTearDown(home.dispose);
    await tester.runAsync(() => SettingsStorage.setVpnMode(cfg));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: VpnModeTab(
            homeController: home,
            subController: SubscriptionController(),
            template: template),
      ),
    ));
    await steps(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await steps(tester);
    await tester.pump(const Duration(seconds: 5));
  }

  final lan = const VpnModeConfig.defaults().copyWith(
      mode: 'vpn_proxy', proxyListen: '0.0.0.0', proxyPassword: 'secret');

  testWidgets('стёртый пароль сохраняется, под полем предупреждение',
      (tester) async {
    await open(tester, lan);
    expect(find.byKey(warning), findsNothing);

    await tester.enterText(field('proxy_pass'), '');
    await steps(tester);
    expect(find.byKey(warning), findsOneWidget);
    var now = await stored(tester);
    expect(now.proxyPassword, isEmpty);
    expect(now.proxyListen, '0.0.0.0');

    await tester.enterText(field('proxy_pass'), 'other');
    await steps(tester);
    expect(find.byKey(warning), findsNothing);
    now = await stored(tester);
    expect(now.proxyPassword, 'other');
    await close(tester);
  });

  testWidgets('пароль пуст с прошлого раза — предупреждение видно сразу',
      (tester) async {
    await open(tester, lan.copyWith(proxyPassword: ''));
    expect(find.byKey(warning), findsOneWidget);
    expect(find.text('Has no effect until a password is set.'), findsOneWidget);
    await close(tester);
  });

  testWidgets('прокси только для этого устройства — без предупреждения',
      (tester) async {
    await open(tester,
        lan.copyWith(proxyListen: '127.0.0.1', proxyPassword: ''));
    expect(field('proxy_pass'), findsOneWidget);
    expect(find.byKey(warning), findsNothing);
    await close(tester);
  });
}
