// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/screens/node_settings_screen.dart';
import 'package:lxbox/services/builder/direction_pool_preview.dart';
import 'package:lxbox/services/l10n/locale_controller.dart';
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

// Переключатель «Direct connections via detour» экрана узла Tailscale.

const _jump = {'tag': 'jump'};

Map<String, dynamic> _ts(
        {Map<String, dynamic> body = const {}, Object? detour, bool on = false}) =>
    {
      'kind': 'server',
      'id': 's-ts',
      'tag': 'home',
      'enabled': true,
      'origin': {
        'kind': 'singbox',
        'raw': jsonEncode({'type': 'tailscale', 'tag': 'home', ...body}),
      },
      'detour': ?detour,
      if (on) kDirectViaDetourKey: true,
    };

const _vless = {
  'kind': 'server',
  'id': 's-jump',
  'enabled': true,
  'origin': {
    'kind': 'uri',
    'raw': 'vless://11111111-1111-1111-1111-111111111111@198.51.100.7:443'
        '?type=ws&security=tls#jump',
  },
};

Map<String, dynamic> _folder(Map<String, dynamic> node, {Object? detour}) => {
      'kind': 'folder',
      'id': 'f1',
      'name': 'F',
      'enabled': true,
      'detour': ?detour,
      'nodes': [node],
    };

void main() {
  late Directory tmp;
  final boundary = GlobalKey();
  const tile = ValueKey('node-direct-via-detour');

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    directionPoolWorkerForTesting = (input) => input.run();
    await loadEngineSections();
    tmp = await Directory.systemTemp.createTemp('node_direct_detour_');
    PathProviderPlatform.instance = _FakePathProvider(tmp.path);
    SettingsStorage.resetCacheForTesting();
  });

  tearDown(() async {
    directionPoolWorkerForTesting = null;
    try {
      if (tmp.existsSync()) await tmp.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  Future<void> settle(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 300 && !done(); i++) {
      await realIoStep(tester);
    }
    expect(done(), isTrue);
    await tester.pumpAndSettle();
  }

  Future<SubscriptionController> open(
      WidgetTester tester, List<Map<String, dynamic>> sources) async {
    await tester.pumpWidget(const SizedBox());
    SettingsStorage.resetCacheForTesting();
    tester.view.physicalSize = const Size(1080, 2470);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final c = SubscriptionController();
    await tester.runAsync(() async {
      await File('${tmp.path}/lxbox_settings.json').writeAsString(jsonEncode({
        'storage_version': 4,
        'directions_migrated': true,
        'directions': [const Direction(tag: 'vpn-1', label: 'Main').toJson()],
        'sources': sources,
      }));
      await c.init();
    });
    await tester.pumpWidget(RepaintBoundary(
      key: boundary,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(fontFamilyFallback: const ['Arrows']),
        home: NodeSettingsScreen(
          entry: c.entries.first,
          index: 0,
          subController: c,
          memberIndex: c.entries.first.list is FolderServers ? 0 : null,
        ),
      ),
    ));
    await settle(
        tester, () => find.byIcon(Icons.security).evaluate().isNotEmpty);
    for (var i = 0; i < 10; i++) {
      await realIoStep(tester);
    }
    await tester.pumpAndSettle();
    return c;
  }

  SwitchListTile row(WidgetTester tester) =>
      tester.widget<SwitchListTile>(find.byKey(tile));
  Finder inRow(String text) =>
      find.descendant(of: find.byKey(tile), matching: find.textContaining(text));

  testWidgets('без detour и у другого протокола строки нет', (tester) async {
    await open(tester, [_ts(), _vless]);
    expect(find.byKey(tile), findsNothing);
    await open(tester, [
      {..._vless, 'detour': {'tag': 'home'}},
      _ts(),
    ]);
    expect(find.byKey(tile), findsNothing);
  });

  testWidgets('выбрали detour — строка появилась выключенной, включение и '
      'выключение пишутся сразу', (tester) async {
    final c = await open(tester, [_ts(), _vless]);
    bool stored() => (c.entries.first.list as UserServer).directViaDetour;
    await tester.tap(find.byIcon(Icons.alt_route).first);
    await settle(tester, () => find.text('jump').evaluate().isNotEmpty);
    await tester.tap(find.text('jump'));
    await settle(tester, () => find.byKey(tile).evaluate().isNotEmpty);
    expect(row(tester).value, isFalse);
    for (final on in [true, false]) {
      await tester.tap(find.byKey(tile));
      await settle(tester, () => row(tester).value == on);
      expect(stored(), on);
    }
  });

  testWidgets('член папки: строку даёт и detour папки', (tester) async {
    final c = await open(tester, [_folder(_ts(), detour: _jump), _vless]);
    expect(row(tester).value, isFalse);
    await tester.tap(find.byKey(tile));
    await settle(tester, () => row(tester).value);
    expect(
        (c.entries.first.list as FolderServers).members.single.directViaDetour,
        isTrue);
    await open(tester, [_folder(_ts()), _vless]);
    expect(find.byKey(tile), findsNothing);
  });

  testWidgets('порт и ключ в JSON: строка приглушена с причиной',
      (tester) async {
    for (final body in [
      {'listen_port': 41641},
      {'relay_server_port': 40000},
      {'relay_server_port': 0},
    ]) {
      await open(tester, [_ts(body: body, detour: _jump, on: true), _vless]);
      expect(row(tester).onChanged, isNull);
      expect(row(tester).value, isFalse);
      expect(inRow('Not available with a listening port'), findsOneWidget);
    }
    await open(
        tester, [_ts(body: {'listen_port': 0}, detour: _jump, on: true), _vless]);
    expect(row(tester).onChanged, isNotNull);
    expect(row(tester).value, isTrue);
    await open(tester, [
      _ts(body: {
        'wireguard_dialer': {'detour': 'jump'},
      }, detour: _jump),
      _vless,
    ]);
    expect(row(tester).onChanged, isNull);
    expect(inRow('Set in JSON'), findsOneWidget);
  });

  // Картинки: LXBOX_SHOTS=<папка> ROBOTO=<папка шрифтов>.
  final shots = Platform.environment['LXBOX_SHOTS'];
  for (final lang in ['en', 'ru']) {
    testWidgets('картинки: $lang', skip: shots == null, (tester) async {
      await tester.runAsync(() async {
        await LocaleController.I.bootstrap(lang);
        for (final (family, file) in [
          ('Roboto', 'Roboto-Regular.ttf'),
          ('MaterialIcons', 'MaterialIcons-Regular.otf'),
          // Стрелок «→» в Roboto нет.
          ('Arrows', '/System/Library/Fonts/Supplemental/Arial.ttf'),
        ]) {
          final b = File(file.startsWith('/')
                  ? file
                  : '${Platform.environment['ROBOTO']}/$file')
              .readAsBytesSync();
          await (FontLoader(family)
                ..addFont(Future.value(ByteData.sublistView(b))))
              .load();
        }
      });
      addTearDown(LocaleController.I.resetForTesting);
      for (final (name, body, on) in [
        ('1-off', const <String, dynamic>{}, false),
        ('2-on', const <String, dynamic>{}, true),
        ('3-listening-port', {'listen_port': 41641}, false),
        (
          '4-set-in-json',
          {
            'wireguard_dialer': {'detour': 'jump'},
          },
          false
        ),
      ]) {
        await open(tester, [_ts(body: body, detour: _jump, on: on), _vless]);
        expect(find.byKey(tile), findsOneWidget);
        await tester.runAsync(() async {
          final img = await (boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage(pixelRatio: 3);
          final png = await img.toByteData(format: ui.ImageByteFormat.png);
          File('$shots/$name-$lang.png')
              .writeAsBytesSync(png!.buffer.asUint8List());
        });
      }
    });
  }
}
