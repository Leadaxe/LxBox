// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/config_node.dart';
import 'package:lxbox/screens/outbound_view_screen.dart';
import 'package:lxbox/services/masque_tunnel_status.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/vpn/cc_channel.dart';
import 'package:lxbox/widgets/masque_tunnel_section.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.root);
  final String root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
}

/// Секция Tunnel узла WARP по MASQUE.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  var calls = 0;
  late CcMasqueStatus answer;
  setUp(() => calls = 0);

  Widget section({bool tunnelUp = true}) => MasqueTunnelSection(
    tag: 'warp',
    tunnelUp: tunnelUp,
    fetch: (_) async {
      calls++;
      return answer;
    },
  );

  Future<void> show(WidgetTester tester, {bool tunnelUp = true}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: section(tunnelUp: tunnelUp)),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    final seen = calls;
    await tester.pump(kMasqueStatusPollInterval * 3);
    expect(calls, seen, reason: 'секция закрыта — опрос стоит');
  }

  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  final failed = (
    lastError: 'dial tcp 192.0.2.10:443: i/o timeout',
    http3Error: 'HTTP/3 unavailable: no answer in 3s',
  );
  CcMasqueStatus st(String state, {String transport = '', bool errors = false}) =>
      CcMasqueStatus(
        state: state,
        transport: transport,
        connectedSinceUnix: state == 'up' ? now : 0,
        lastError: errors ? failed.lastError : '',
        lastErrorUnix: errors ? now - 100 : 0,
        http3Error: errors ? failed.http3Error : '',
        http3ErrorUnix: errors ? now - 100 : 0,
      );

  for (final (name, status, green, orange, inText, notInText) in [
    ('connecting', st('connecting'), false, false, <String>[], <String>[]),
    ('connecting, ошибка', st('connecting', errors: true), false, false,
        [failed.lastError, failed.http3Error], <String>[]),
    ('up h3', st('up', transport: 'h3', errors: true), true, false,
        [failed.lastError], [failed.http3Error]),
    ('up h2', st('up', transport: 'h2', errors: true), true, false,
        [failed.lastError, failed.http3Error], <String>[]),
    ('down', st('down', errors: true), false, true,
        [failed.lastError, failed.http3Error], <String>[]),
    ('asleep', st('asleep', errors: true), false, false, <String>[],
        [failed.lastError]),
    ('незнакомое', st('odd'), false, false, ['odd'], <String>[]),
  ]) {
    testWidgets('состояние: $name', (tester) async {
      answer = status;
      await show(tester);
      final theme = Theme.of(tester.element(find.byType(ListTile)));
      expect(
        tester.widget<Icon>(find.byIcon(Icons.circle)).color,
        green
            ? Colors.green
            : orange
            ? Colors.orange
            : theme.disabledColor,
      );
      for (final t in inText) {
        expect(find.textContaining(t, findRichText: true), findsOneWidget);
      }
      for (final t in notInText) {
        expect(find.textContaining(t, findRichText: true), findsNothing);
      }
      await close(tester);
    });
  }

  testWidgets('прошлая ошибка приглушена, нынешняя — нет', (tester) async {
    Color? errorColor() {
      final rich = tester.widget<RichText>(
        find.textContaining(failed.lastError, findRichText: true),
      );
      Color? color;
      rich.text.visitChildren((s) {
        if ((s as TextSpan).text?.contains(failed.lastError) ?? false) {
          color = s.style?.color;
        }
        return true;
      });
      return color;
    }

    answer = st('up', transport: 'h3', errors: true);
    await show(tester);
    expect(
      errorColor(),
      Theme.of(tester.element(find.byType(ListTile))).disabledColor,
    );
    answer = st('down', errors: true);
    await tester.pump(kMasqueStatusPollInterval);
    await tester.pump();
    expect(errorColor(), isNull);
    await close(tester);
  });

  testWidgets('без VPN секции и опроса нет', (tester) async {
    answer = st('up');
    await show(tester);
    expect(find.byType(ListTile), findsOneWidget);
    await show(tester, tunnelUp: false);
    expect(find.byType(ListTile), findsNothing);
    final seen = calls;
    await tester.pump(kMasqueStatusPollInterval * 3);
    expect(calls, seen);
    await close(tester);
  });

  testWidgets('под другим экраном и в фоне опрос стоит', (tester) async {
    answer = st('up');
    await show(tester);
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
    await tester.pumpAndSettle();
    var seen = calls;
    await tester.pump(kMasqueStatusPollInterval * 3);
    expect(calls, seen, reason: 'другой экран поверх');
    nav.pop();
    await tester.pumpAndSettle();
    expect(calls, greaterThan(seen), reason: 'вернулись — опрос пошёл');

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    seen = calls;
    await tester.pump(kMasqueStatusPollInterval * 3);
    expect(calls, seen, reason: 'приложение не на переднем плане');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(calls, greaterThan(seen));
    await close(tester);
  });

  testWidgets('Copy row кладёт в буфер всю строку', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (c) async {
        if (c.method == 'Clipboard.setData') {
          copied = (c.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    answer = st('down', errors: true);
    await show(tester);
    await tester.tap(find.byIcon(Icons.more_horiz));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.copy_all));
    await tester.pumpAndSettle();
    expect(copied, contains(failed.lastError));
    expect(copied, contains(failed.http3Error));
    await tester.pump(const Duration(seconds: 5));
    await close(tester);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    );
  });

  testWidgets('экран узла WARP: узкий, крупный шрифт — ошибка целиком',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final dir = Directory.systemTemp.createTempSync('masque_section_');
    addTearDown(() => dir.deleteSync(recursive: true));
    PathProviderPlatform.instance = _FakePathProvider(dir.path);
    SettingsStorage.resetCacheForTesting();

    final long =
        'connect-ip: ${'dial tcp 192.0.2.10:443: connection refused; ' * 6}end';
    const methods = MethodChannel('com.leadaxe.lxbox/methods');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      methods,
      (c) async => c.method == 'ccGetMasqueStatus'
          ? {'state': 'down', 'last_error': long, 'last_error_unix': now}
          : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        methods,
        null,
      ),
    );
    final home = HomeController();
    addTearDown(home.dispose);
    home.debugSeedNodeState(group: 'vpn-1', activeNode: 'warp');
    await tester.pumpWidget(
      MaterialApp(
        home: OutboundViewScreen(
          tag: 'warp',
          kind: 'endpoint',
          json: '{}',
          detourCount: 0,
          onCopy: (_) {},
          config: ParsedConfig.parse(
            jsonEncode({
              'endpoints': [
                {
                  'type': 'masque-client',
                  'tag': 'warp',
                  'server': '192.0.2.10',
                  'server_port': 443,
                },
              ],
            }),
          ),
          subController: SubscriptionController(),
          homeController: home,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    final text = find.textContaining(long, findRichText: true);
    expect(text, findsOneWidget);
    final p = tester.renderObject<RenderParagraph>(text);
    expect(p.didExceedMaxLines, isFalse);
    expect(
      p.size.height,
      greaterThanOrEqualTo(p.getMaxIntrinsicHeight(p.size.width)),
    );
    expect(tester.getRect(text).right, lessThanOrEqualTo(320));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });
}
