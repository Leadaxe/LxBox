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
import 'package:lxbox/services/selector_info.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/vpn/cc_channel.dart';
import 'package:lxbox/vpn/platform_channels.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

/// §258 — Route на экране узла: выбор селектора на пути сменился не с этого
/// экрана (Debug API, главная, reselect urltest) — Route перерисовывается.
class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String tempRoot;
  _FakePathProvider(this.tempRoot);
  @override
  Future<String?> getApplicationSupportPath() async => '$tempRoot/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$tempRoot/docs';
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('lxbox_258_route_');
    await Directory('${tempDir.path}/docs').create(recursive: true);
    await Directory('${tempDir.path}/support').create(recursive: true);
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
    SelectorInfo.I.resetForTesting();
  });

  tearDown(() async {
    SettingsStorage.resetCacheForTesting();
    SelectorInfo.I.resetForTesting();
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  CcGroup group(String selected) => CcGroup(
        tag: 'L',
        type: 'selector',
        selectable: true,
        selected: selected,
        isExpand: false,
        items: const [],
      );

  testWidgets('открытый экран берёт новый конфиг: версия HTTP и адрес WARP',
      (tester) async {
    final home = HomeController();
    addTearDown(home.dispose);
    String config(String tag, Map<String, Object?> version, String server) =>
        jsonEncode({
          'endpoints': [
            {
              'type': 'masque-client',
              'tag': tag,
              'server': server,
              'server_port': 443,
              ...version,
            },
          ],
        });
    final h3 = config('W', {'version': 3}, '162.159.198.1');
    home.debugSetConfigRaw(h3);
    await tester.pumpWidget(MaterialApp(
      home: OutboundViewScreen(
        tag: 'W',
        kind: 'masque-client',
        json: '{}',
        detourCount: 0,
        onCopy: (_) {},
        config: ParsedConfig.parse(h3),
        subController: SubscriptionController(),
        homeController: home,
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('masque-client · endpoint · h3'), findsOneWidget);

    home.debugSetConfigRaw(config('W', {'version': 2}, '162.159.198.2'));
    await tester.pumpAndSettle();
    expect(find.text('masque-client · endpoint · h2'), findsOneWidget);
    expect(find.text('162.159.198.2:443'), findsOneWidget);

    // Узла в новом конфиге нет — экран остаётся с прежними данными.
    home.debugSetConfigRaw(config('other', {}, '192.0.2.1'));
    await tester.pumpAndSettle();
    expect(find.text('masque-client · endpoint · h2'), findsOneWidget);
  });

  testWidgets('смена выбора в detour-селекторе перерисовывает Route',
      (tester) async {
    final home = HomeController();
    addTearDown(home.dispose);
    final config = ParsedConfig.parse(jsonEncode({
      'outbounds': [
        {'type': 'vless', 'tag': 'X', 'server': 'x.example',
          'server_port': 443, 'detour': 'L'},
        {'type': 'selector', 'tag': 'L', 'outbounds': ['nl', 'de']},
        {'type': 'vless', 'tag': 'nl', 'server': 'nl.example',
          'server_port': 443},
        {'type': 'vless', 'tag': 'de', 'server': 'de.example',
          'server_port': 443},
      ],
    }));
    SelectorInfo.I.setGroups({'L': 'nl'});
    home.debugSetCcGroups([group('nl')]);

    await tester.pumpWidget(MaterialApp(
      home: OutboundViewScreen(
        tag: 'X',
        kind: 'vless',
        json: '{}',
        detourCount: 1,
        onCopy: (_) {},
        config: config,
        subController: SubscriptionController(),
        homeController: home,
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('nl'), findsOneWidget);
    expect(find.text('de'), findsNothing);

    // Переключение не с экрана: пуш групп от ядра с новым выбором.
    SelectorInfo.I.setGroups({'L': 'de'});
    home.debugSetCcGroups([group('de')]);
    await tester.pumpAndSettle();
    expect(find.text('de'), findsOneWidget);
    expect(find.text('nl'), findsNothing);
  });

  testWidgets('OpenVPN с несколькими серверами: Server — первый с портом',
      (tester) async {
    final home = HomeController();
    addTearDown(home.dispose);
    final config = ParsedConfig.parse(jsonEncode({
      'endpoints': [
        {
          'type': 'openvpn-client',
          'tag': 'office',
          'servers': [
            {'server': 'de.example.com', 'server_port': 1194},
            {'server': 'nl.example.com', 'server_port': 443},
          ],
        },
      ],
    }));
    await tester.pumpWidget(MaterialApp(
      home: OutboundViewScreen(
        tag: 'office',
        kind: 'openvpn-client',
        json: '{}',
        detourCount: 0,
        onCopy: (_) {},
        config: config,
        subController: SubscriptionController(),
        homeController: home,
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('de.example.com:1194'), findsOneWidget);
  });

  // §761 (доработка 29.11, LxBox#233) — узел C со своим detour A стоит
  // позицией 2 цепочки [B, C]. Ядро ставит C `detour = ch#0`: Route идёт по
  // конфигу ядра через B, хоп цепочки своей строкой не показан, строка B
  // помечена цепочкой; над Route — предупреждение.
  // `group` здесь занят хелпером групп выше — тесты без обёртки.
  {
    const channel = MethodChannel(PlatformChannels.methods);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Map<String, dynamic> node(String tag, {String? detour}) => {
          'type': 'socks',
          'tag': tag,
          'server': '$tag.example',
          'server_port': 1080,
          'detour': ?detour,
        };
    final appConfig = ParsedConfig.parse(jsonEncode({
      'outbounds': [
        node('A'),
        node('B'),
        node('C', detour: 'A'),
        {'type': 'chain', 'tag': 'ch', 'outbounds': ['B', 'C']},
      ],
    }));
    final effective = jsonEncode({
      'outbounds': [
        node('A'),
        node('B'),
        node('C', detour: 'ch#0'),
        {'type': 'chain-hop', 'tag': 'ch#0', 'chain': 'ch', 'position': 0,
          'outbound': 'B'},
        {'type': 'chain-hop', 'tag': 'ch#1', 'chain': 'ch', 'position': 1,
          'outbound': 'C', 'below': 'ch#0'},
        {'type': 'chain', 'tag': 'ch', 'outbounds': ['B', 'C']},
      ],
    });

    Future<void> open(WidgetTester tester,
        {String tag = 'C', ParsedConfig? config}) async {
      final home = HomeController();
      addTearDown(home.dispose);
      await tester.pumpWidget(MaterialApp(
        home: OutboundViewScreen(
          tag: tag,
          kind: 'socks',
          json: '{}',
          detourCount: 1,
          onCopy: (_) {},
          config: config ?? appConfig,
          subController: SubscriptionController(),
          homeController: home,
        ),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('ядро ответило: путь через B, метка цепочки, предупреждение',
        (tester) async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'ccGetEffectiveConfig') return effective;
        return null;
      });
      await open(tester);
      expect(find.byKey(const ValueKey('chain-detour-override-ch')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('chain-detour-set-ch')), findsNothing);
      expect(find.text('B'), findsOneWidget);
      expect(find.text('A'), findsNothing);
      expect(find.text('ch#0'), findsNothing);
      expect(find.textContaining('chain ch, position 1'), findsOneWidget);
    });

    testWidgets('ядро молчит: путь по конфигу приложения, без метки',
        (tester) async {
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      await open(tester);
      expect(find.byKey(const ValueKey('chain-detour-override-ch')),
          findsOneWidget,
          reason: 'предупреждение от туннеля не зависит');
      expect(find.text('A'), findsOneWidget);
      expect(find.text('B'), findsNothing);
      expect(find.textContaining('chain ch, position'), findsNothing);
    });

    // Решения 30.11 — у узла D своего detour нет, цепочка [B, D] его
    // прописывает: над Route справка (info), не предупреждение.
    testWidgets('узел без своего detour — справка о прописанном detour',
        (tester) async {
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      await open(tester,
          tag: 'D',
          config: ParsedConfig.parse(jsonEncode({
            'outbounds': [
              node('B'),
              node('D'),
              {'type': 'chain', 'tag': 'ch', 'outbounds': ['B', 'D']},
            ],
          })));
      expect(find.byKey(const ValueKey('chain-detour-set-ch')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('chain-detour-override-ch')),
          findsNothing);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('chain-detour-set-ch')),
              matching: find.byIcon(Icons.info_outline)),
          findsOneWidget);
    });

    testWidgets('узел позиции 1 — справки нет', (tester) async {
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      await open(tester, tag: 'B');
      expect(find.byKey(const ValueKey('chain-detour-set-ch')), findsNothing);
      expect(find.byKey(const ValueKey('chain-detour-override-ch')),
          findsNothing);
    });
  }
}
