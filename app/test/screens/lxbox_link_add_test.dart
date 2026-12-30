// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/screens/subscriptions_screen.dart';
import 'package:lxbox/screens/subscriptions_screen/widgets/add_icon_button.dart';
import 'package:lxbox/services/l10n/locale_controller.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/subscription/auto_updater.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../parser/engine_test_setup.dart';

/// Задача 819 — ссылка `lxbox://sub/` и `lxbox://node/`: подтверждение с
/// полным адресом; без «Add» ничего не добавлено и не скачано.
class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.root);
  final String root;
  @override
  Future<String?> getApplicationDocumentsPath() async => '$root/docs';
  @override
  Future<String?> getApplicationSupportPath() async => '$root/support';
  @override
  Future<String?> getTemporaryPath() async => root;
}

/// Записывает, что ушло в общий путь добавления, — единственный, который
/// добавляет и скачивает.
class _RecordingController extends SubscriptionController {
  final added = <({String input, String name, UserSource origin})>[];

  @override
  Future<String?> generateConfig() async => '{"outbounds":[]}';

  @override
  Future<void> addFromInput(String input,
      {String? nameHint,
      UserSource origin = UserSource.paste,
      String subscriptionName = ''}) async {
    added.add((input: input, name: subscriptionName, origin: origin));
  }
}

const _url =
    'https://sub.example.com/api/v1/client/subscribe?token=0123456789abcdef0123456789abcdef&flag=sing-box';
const _nodes =
    'vless://11111111-2222-3333-4444-555555555555@nl.example.com:443?type=ws&security=tls#Netherlands\n'
    'hy2://secret@de.example.com:8443?sni=de.example.com#Germany';

String _b64(String s) => base64Url.encode(utf8.encode(s)).replaceAll('=', '');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const methods = MethodChannel('com.leadaxe.lxbox/methods');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final boundary = GlobalKey();

  setUpAll(loadEngineSections);
  tearDownAll(unloadEngineSections);

  late Directory tempDir;
  late _RecordingController controller;
  late HomeController home;
  var clipboard = '';

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('lxbox_link_');
    await Directory('${tempDir.path}/docs').create();
    await Directory('${tempDir.path}/support').create();
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
    messenger.setMockMethodCallHandler(methods, (call) async {
      if (call.method == 'saveConfig') return true;
      if (call.method == 'hasCamera') return false;
      return null;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') return {'text': clipboard};
      return null;
    });
    controller = _RecordingController();
    await controller.init();
    await SettingsStorage.getSourceKeys();
    await SettingsStorage.getChains();
    await SettingsStorage.getAutoUpdateSubs();
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(methods, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    SettingsStorage.resetCacheForTesting();
    if (tempDir.existsSync()) await tempDir.delete(recursive: true);
  });

  Future<void> open(WidgetTester tester, {String? link}) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    home = HomeController();
    addTearDown(home.dispose);
    addTearDown(() async {
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpWidget(const SizedBox());
    });
    await tester.pumpWidget(RepaintBoundary(
      key: boundary,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(colorSchemeSeed: Colors.blue, fontFamily: 'Roboto'),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: LocaleController.supportedLocales,
        home: SubscriptionsScreen(
          subController: controller,
          homeController: home,
          autoUpdater: AutoUpdater(controller),
          link: link,
        ),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  const ssh =
      '{"type":"tailscale","tag":"net","ssh_server":{"enabled":true}}';
  const warning =
      'This server lets others log in to this device remotely, over SSH.';

  testWidgets('сервер с удалённым входом: ссылка называет это в своём окне',
      (tester) async {
    await open(tester, link: 'lxbox://node/${_b64(ssh)}');
    expect(find.textContaining(warning), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(controller.added, isEmpty);
  });

  testWidgets('сервер с удалённым входом: текст в поле — вопрос до добавления',
      (tester) async {
    await open(tester);
    Future<void> add() async {
      await tester.enterText(find.byType(TextField).first, ssh);
      await tester.pump();
      await tester.tap(find.byType(AddIconButton));
      await tester.pumpAndSettle();
    }

    await add();
    expect(find.text('Add this server?'), findsOneWidget);
    expect(find.textContaining(warning), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(controller.added, isEmpty);
    await add();
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(controller.added.single.input, ssh);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('подписка снаружи: адрес целиком; Cancel — ничего не добавлено',
      (tester) async {
    await open(tester, link: 'lxbox://sub/${_b64('$_url#My VPN')}');
    expect(find.text('Add servers'), findsOneWidget);
    expect(find.text('My VPN\n$_url'), findsOneWidget);
    expect(controller.added, isEmpty);
    await tester.tap(find.text('Cancel'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(controller.added, isEmpty);
    expect(controller.entries, isEmpty);
  });

  testWidgets('Add: адрес без имени и имя подписки', (tester) async {
    await open(tester, link: 'lxbox://sub/${_b64('$_url#My VPN')}');
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(controller.added,
        [(input: _url, name: 'My VPN', origin: UserSource.paste)]);
  });

  testWidgets('буфер: несколько серверов — строка на каждый', (tester) async {
    clipboard = 'lxbox://node/${_b64(_nodes)}';
    await open(tester);
    await tester.tap(find.byType(AddIconButton));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('nl.example.com:443\nGermany'), findsOneWidget);
    expect(controller.added, isEmpty);
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(controller.added.single.input, _nodes);
  });

  testWidgets('поле ввода: ссылка тоже спрашивает подтверждение',
      (tester) async {
    await open(tester);
    await tester.enterText(find.byType(TextField), 'lxbox://sub/$_url');
    await tester.tap(find.byType(AddIconButton));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.widgetWithText(FilledButton, 'Add'), findsOneWidget);
    expect(controller.added, isEmpty);
  });

  testWidgets('битая ссылка — причина, без окна', (tester) async {
    await open(tester, link: 'lxbox://sub/!!!');
    expect(find.text('This link is empty or damaged'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    await tester.pump(const Duration(seconds: 5));
  });

  // Снимки 360×800: LINK_SHOTS=<папка> ROBOTO=<папка со шрифтами>.
  final shots = Platform.environment['LINK_SHOTS'];
  for (final lang in ['en', 'ru', 'zh']) {
    testWidgets('снимки $lang', (tester) async {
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
      for (final (name, link) in [
        ('subscription', 'lxbox://sub/${_b64('$_url#My VPN')}'),
        ('servers', 'lxbox://node/${_b64(_nodes)}'),
        ('damaged', 'lxbox://sub/!!!'),
      ]) {
        await tester.pumpWidget(const SizedBox());
        await open(tester, link: link);
        await tester.pump(const Duration(milliseconds: 400));
        await tester.runAsync(() async {
          final r = boundary.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
          final img = await r.toImage(pixelRatio: 2);
          final png = await img.toByteData(format: ui.ImageByteFormat.png);
          File('$shots/lxbox-$name-$lang.png')
              .writeAsBytesSync(png!.buffer.asUint8List());
        });
      }
      await tester.pump(const Duration(seconds: 5));
    }, skip: shots == null);
  }
}
