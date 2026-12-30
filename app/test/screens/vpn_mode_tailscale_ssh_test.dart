// ignore_for_file: depend_on_referenced_packages
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/screens/vpn_mode_tab.dart';
import 'package:lxbox/services/l10n/locale_controller.dart';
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

class _Home extends HomeController {
  int restarts = 0;
  @override
  void markConfigChangedNeedRestart() => restarts++;
}

/// Строка «Allow Tailscale SSH server» на вкладке Mode.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channels = [
    MethodChannel('com.leadaxe.lxbox/methods'),
    MethodChannel('lxbox/cc/status'),
    MethodChannel('lxbox/cc/groups'),
  ];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final boundary = GlobalKey();
  late Directory tmp;
  late bool allowed;
  late bool saves;

  setUpAll(loadEngineSections);
  tearDownAll(unloadEngineSections);

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('vpn_mode_ssh_');
    PathProviderPlatform.instance = _FakePathProvider(tmp.path);
    SettingsStorage.resetCacheForTesting();
    allowed = false;
    saves = true;
    for (final ch in channels) {
      messenger.setMockMethodCallHandler(ch, (call) async {
        if (call.method == 'getAllowTailscaleSsh') return allowed;
        if (call.method == 'setAllowTailscaleSsh') {
          if (saves) allowed = (call.arguments as Map)['enabled'] as bool;
          return saves;
        }
        return null;
      });
    }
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

  Future<void> steps(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await realIoStep(tester, fakeTime: const Duration(milliseconds: 50));
    }
  }

  Future<_Home> open(WidgetTester tester,
      {String mode = 'vpn', Size size = const Size(360, 3000)}) async {
    addTearDown(tester.view.reset);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    final home = _Home();
    addTearDown(home.dispose);
    final template = (await tester.runAsync(TemplateLoader.load))!;
    await tester.runAsync(() => SettingsStorage.setVpnMode(
        const VpnModeConfig.defaults().copyWith(mode: mode)));
    await tester.pumpWidget(RepaintBoundary(
      key: boundary,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          body: VpnModeTab(
              homeController: home,
              subController: SubscriptionController(),
              template: template),
        ),
      ),
    ));
    await steps(tester);
    return home;
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await steps(tester);
    await tester.pump(const Duration(seconds: 5));
  }

  final row =
      find.widgetWithText(SwitchListTile, 'Allow Tailscale SSH server');
  bool shown(WidgetTester tester) => tester.widget<SwitchListTile>(row).value;

  for (final mode in ['vpn', 'proxy', 'vpn_proxy']) {
    testWidgets('$mode: выключена, включается и просит перезапуск',
        (tester) async {
      final home = await open(tester, mode: mode);
      expect(shown(tester), isFalse);
      await tester.tap(row);
      await steps(tester);
      expect(shown(tester), isTrue);
      expect(allowed, isTrue);
      expect(home.restarts, 1);
      await tester.tap(row);
      await steps(tester);
      expect(allowed, isFalse);
      expect(home.restarts, 2);
      await close(tester);
    });
  }

  testWidgets('не сохранилось — переключатель возвращается', (tester) async {
    saves = false;
    final home = await open(tester);
    await tester.tap(row);
    await steps(tester);
    expect(shown(tester), isFalse);
    expect(home.restarts, 0);
    await close(tester);
  });

  // Снимки: SSH_SHOTS=<папка> ROBOTO=<папка со шрифтами>.
  final shots = Platform.environment['SSH_SHOTS'];
  for (final lang in ['en', 'ru', 'zh']) {
    testWidgets('снимок $lang', (tester) async {
      await tester.runAsync(() async {
        for (final (family, files) in [
          ('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf']),
          ('MaterialIcons', ['MaterialIcons-Regular.otf']),
        ]) {
          final loader = FontLoader(family);
          for (final f in files) {
            final b = File('${Platform.environment['ROBOTO']}/$f').readAsBytesSync();
            loader.addFont(Future.value(ByteData.sublistView(b)));
          }
          await loader.load();
        }
        await LocaleController.I.bootstrap(lang);
      });
      addTearDown(LocaleController.I.resetForTesting);
      await open(tester, size: const Size(360, 800));
      await tester.runAsync(() async {
        final r = boundary.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
        final img = await r.toImage(pixelRatio: 3);
        final png = await img.toByteData(format: ui.ImageByteFormat.png);
        File('$shots/tailscale-ssh-$lang.png')
            .writeAsBytesSync(png!.buffer.asUint8List());
      });
      await close(tester);
    }, skip: shots == null);
  }
}
