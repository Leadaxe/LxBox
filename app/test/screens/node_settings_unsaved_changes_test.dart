// ignore_for_file: depend_on_referenced_packages

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/screens/node_settings_screen.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/wireguard/masquerade_source.dart';
import 'package:lxbox/vpn/platform_channels.dart';
import 'package:lxbox/widgets/lx_code_editor.dart';
import 'package:lxbox/widgets/masquerade_fields.dart';
import 'package:lxbox/widgets/tailscale_network_tab.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../parser/engine_test_setup.dart';
import 'real_io_pump.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String tempRoot;
  _FakePathProvider(this.tempRoot);
  @override
  Future<String?> getApplicationSupportPath() async => '$tempRoot/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$tempRoot/docs';
}

class _Host {
  bool closed = false;
}

// §626 — настройки узла: Back с несохранённой правкой (поле Tag вкладки
// Settings, текст Source) спрашивает общий диалог Unsaved changes.
void main() {
  setUpAll(loadEngineSections);

  late Directory tempDir;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('node_unsaved_');
    await Directory('${tempDir.path}/docs').create();
    await Directory('${tempDir.path}/support').create();
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
  });

  tearDown(() async {
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  const link = 'vless://u1@h1.example:443?type=ws&security=tls#Alpha';

  /// Ждать условие, давая реальному IO (файлы, изоляты) идти.
  Future<void> settle(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 300 && !done(); i++) {
      await realIoStep(tester);
    }
    await tester.pumpAndSettle();
  }

  Future<(SubscriptionController, _Host)> open(WidgetTester tester,
      {String input = link}) async {
    final c = SubscriptionController();
    await tester.runAsync(() async {
      await c.init();
      await c.addFromInput(input);
    });
    final host = _Host();
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              await Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => NodeSettingsScreen(
                  entry: c.entries.single,
                  index: 0,
                  subController: c,
                ),
              ));
              host.closed = true;
            },
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await settle(
        tester, () => find.byType(TabBarView).evaluate().isNotEmpty);
    expect(find.byType(TabBarView), findsOneWidget);
    return (c, host);
  }

  Finder tagField() => find.widgetWithText(TextField, 'Tag');
  Finder dialog() => find.byType(AlertDialog);

  Future<void> back(WidgetTester tester) async {
    await tester.pageBack();
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, String label) async {
    await tester
        .tap(find.descendant(of: dialog(), matching: find.text(label)));
    await tester.pump();
  }

  testWidgets('без правок — выход без диалога', (tester) async {
    final (_, host) = await open(tester);
    await back(tester);
    expect(dialog(), findsNothing);
    expect(host.closed, isTrue);
  });

  testWidgets('правка Tag → Back → диалог; Discard закрывает без записи',
      (tester) async {
    final (c, host) = await open(tester);
    final original = c.entries.single.list.nodes.single.tag;
    await tester.enterText(tagField(), 'Beta');
    await tester.pump();
    await back(tester);
    expect(dialog(), findsOneWidget);
    await choose(tester, 'Discard');
    await tester.pumpAndSettle();
    expect(host.closed, isTrue);
    expect(c.entries.single.list.nodes.single.tag, original);
  });

  testWidgets('вернул как было — диалога нет', (tester) async {
    final (c, host) = await open(tester);
    await tester.enterText(tagField(), 'Beta');
    await tester.pump();
    await tester.enterText(
        tagField(), c.entries.single.list.nodes.single.tag);
    await tester.pump();
    await back(tester);
    expect(dialog(), findsNothing);
    expect(host.closed, isTrue);
  });

  testWidgets('Keep — экран остаётся, правка на месте', (tester) async {
    final (_, host) = await open(tester);
    await tester.enterText(tagField(), 'Beta');
    await tester.pump();
    await back(tester);
    await choose(tester, 'Keep');
    await tester.pumpAndSettle();
    expect(dialog(), findsNothing);
    expect(host.closed, isFalse);
    expect(find.byType(NodeSettingsScreen), findsOneWidget);
    expect(tester.widget<TextField>(tagField()).controller!.text, 'Beta');
  });

  testWidgets('Save — записано и закрыто', (tester) async {
    final (c, host) = await open(tester);
    await tester.enterText(tagField(), 'Beta');
    await tester.pump();
    await back(tester);
    await choose(tester, 'Save');
    await settle(tester, () => host.closed);
    expect(host.closed, isTrue);
    expect(c.entries.single.list.nodes.single.tag, 'Beta');
  });

  /// Тёзка узла в другой папке, из прежних версий: новая сборка такого не
  /// заводит. Любая запись узла теперь открывает окно имени.
  void addNamesake(SubscriptionController c) => c.debugSetEntries([
        ...c.entries,
        SubscriptionEntry(
          list: FolderServers(
            id: 'f1',
            name: 'Work',
            enabled: true,
            tagPrefix: '',
            detourPolicy: DetourPolicy.defaults,
            members: [
              FolderMember(
                  raw: link, nameHint: c.entries.single.list.nodes.single.tag),
            ],
          ),
        ),
      ]);

  Future<void> cancelName(WidgetTester tester) async {
    await settle(tester, () => dialog().evaluate().isNotEmpty);
    expect(find.text('Name already taken'), findsOneWidget);
    await choose(tester, 'Cancel');
    await tester.pumpAndSettle();
  }

  Future<void> expectUntouched(WidgetTester tester, SubscriptionController c,
      _Host host, String raw) async {
    expect((c.entries.first.list as UserServer).rawBody, raw);
    await back(tester);
    expect(dialog(), findsNothing);
    expect(host.closed, isTrue);
  }

  // Вкладка Network: сами переключатели видны только у узла в работающем ядре —
  // зовём их запись напрямую.
  for (final (name, save, field)
      in <(String, Future<Object?> Function(TailscaleNetworkTab), String)>[
    (
      'Accept routes',
      (t) => t.onSaveFields!({'accept_routes': true}),
      'accept_routes'
    ),
    (
      'Advertise exit node',
      (t) => t.onSaveFields!({'advertise_exit_node': true}),
      'advertise_exit_node'
    ),
    (
      'Allow Taildrop',
      (t) => t.onSaveFields!({'disable_taildrop': false}),
      'disable_taildrop'
    ),
    (
      'Save choice',
      (t) async {
        await t.onSaveExitNode!('exit.example');
        return false;
      },
      'exit_node'
    ),
  ]) {
    testWidgets('Network, $name: отмена в окне имени — правки нет',
        (tester) async {
      for (final name in [
        PlatformChannels.methods,
        PlatformChannels.statusEvents,
        PlatformChannels.ccTailscale,
        PlatformChannels.ccTaildropInbox,
      ]) {
        final channel = MethodChannel(name);
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (_) async => null);
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      }
      final (c, host) = await open(tester,
          input: '{"type":"tailscale","tag":"ts","auth_key":"demo"}');
      final raw = (c.entries.single.list as UserServer).rawBody;
      addNamesake(c);
      await tester.tap(find.text('Network'));
      await tester.pumpAndSettle();
      final tab = find.byType(TailscaleNetworkTab);
      final saved = save(tester.widget<TailscaleNetworkTab>(tab));
      await cancelName(tester);
      expect(await saved, isFalse);
      expect(tester.widget<TailscaleNetworkTab>(tab).body,
          isNot(contains(field)));
      await expectUntouched(tester, c, host, raw);
    });
  }

  const wg = '[Interface]\n'
      'PrivateKey = aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaA=\n'
      'Address = 10.0.0.2/32\n'
      '[Peer]\n'
      'PublicKey = bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbA=\n'
      'Endpoint = h9.example:51820\n'
      'AllowedIPs = 0.0.0.0/0\n';

  testWidgets('Masquerade: отмена в окне имени — правки нет', (tester) async {
    final (c, host) = await open(tester, input: wg);
    final raw = (c.entries.single.list as UserServer).rawBody;
    addNamesake(c);
    final section = find.byType(MasqueradeSection, skipOffstage: false);
    tester
        .widget<MasqueradeSection>(section)
        .onChanged(const Masquerade(ip: 'dns'));
    await cancelName(tester);
    expect(tester.widget<MasqueradeSection>(section).value.ip, isNull);
    await expectUntouched(tester, c, host, raw);
  });

  testWidgets('Edit JSON: отмена в окне имени — остаёмся на JSON, правки нет',
      (tester) async {
    final (c, host) = await open(tester);
    final raw = (c.entries.single.list as UserServer).rawBody;
    await tester.binding.setSurfaceSize(const Size(800, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addNamesake(c);
    await tester.tap(find.text('JSON'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit JSON'));
    await tester.pumpAndSettle();
    await choose(tester, 'Continue');
    await tester.pumpAndSettle();
    await cancelName(tester);
    expect(find.text('Edit JSON'), findsOneWidget);
    await expectUntouched(tester, c, host, raw);
  });

  testWidgets('правка Source → Back → диалог; пустой Source при Save — экран '
      'остаётся', (tester) async {
    final (_, host) = await open(tester);
    await tester.tap(find.text('VLESS'));
    await tester.pumpAndSettle();
    final editor = find.descendant(
        of: find.byKey(const ValueKey('node-source-editor')),
        matching: find.byType(EditableText));
    await tester.enterText(editor, '');
    await tester.pump();
    await back(tester);
    expect(dialog(), findsOneWidget);
    await choose(tester, 'Save');
    await tester.pumpAndSettle();
    expect(host.closed, isFalse);
    expect(find.byType(NodeSettingsScreen), findsOneWidget);
    expect(
        tester
            .widget<LxTextCodeField>(
                find.byKey(const ValueKey('node-source-editor')))
            .controller
            .text,
        '');
  });

  // §788 (issue #229) — выбор в Masquerade пишется сразу через Save
  // источника; при несохранённом поле Tag выбор не открывается, и уход без
  // Save ничего не записывает: ни Tag, ни маскировку.
  testWidgets('WG: правка Tag → Masquerade не пишет; Discard — запись прежняя',
      (tester) async {
    const priv = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaA=';
    const pub = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbA=';
    const ini = '[Interface]\n'
        'PrivateKey = $priv\n'
        'Address = 10.0.0.2/32\n'
        '\n'
        '[Peer]\n'
        'PublicKey = $pub\n'
        'Endpoint = h.example:51820\n';
    final (c, host) = await open(tester, input: ini);
    final node = c.entries.single.list.nodes.single;
    final tag = node.tag;
    final raw = node.rawSource;
    final row = find.byKey(const ValueKey('masquerade-protocol'));

    // Без правок строка открывает выбор — проверка, что тап доходит.
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);

    // Список ленивый: поле Tag после прокрутки вниз не построено.
    await tester.scrollUntilVisible(tagField(), -200,
        scrollable: find
            .descendant(
                of: find.byType(ListView).first,
                matching: find.byType(Scrollable))
            .first);
    await tester.enterText(tagField(), 'Beta');
    await tester.pump();
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(c.entries.single.list.nodes.single.tag, tag);
    expect(c.entries.single.list.nodes.single.rawSource, raw);

    await back(tester);
    await choose(tester, 'Discard');
    await tester.pumpAndSettle();
    expect(host.closed, isTrue);
    expect(c.entries.single.list.nodes.single.tag, tag);
    expect(c.entries.single.list.nodes.single.rawSource, raw);
  });

  // 4PDA #1995 — узел socks/http правится только через Source: тег,
  // исправленный в самом JSON (поле Tag не трогали), становится именем узла
  // (§722 «побеждает тот, кого трогали»; до 2.25.21 поле Tag затирало текст).
  for (final type in ['socks', 'http']) {
    testWidgets('$type: тег исправлен в JSON на Source → узел переименован',
        (tester) async {
      final (c, host) = await open(tester,
          input: '{"type":"$type","tag":"old-name","server":"192.0.2.1",'
              '"server_port":1080}');
      expect(c.entries.single.list.nodes.single.tag, contains('old-name'));
      // Вкладка источника названа протоколом узла.
      await tester.tap(find.text(type == 'socks' ? 'SOCKS5' : 'HTTP'));
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('node-source-editor'));
      final text = tester.widget<LxTextCodeField>(field).controller.text;
      expect(text, contains('old-name'));
      await tester.enterText(
          find.descendant(of: field, matching: find.byType(EditableText)),
          text.replaceFirst('old-name', 'new-name'));
      await tester.pump();
      await back(tester);
      await choose(tester, 'Save');
      await settle(tester, () => host.closed);
      expect(host.closed, isTrue);
      final tag = c.entries.single.list.nodes.single.tag;
      expect(tag, contains('new-name'));
      expect(tag, isNot(contains('old-name')));
      expect(c.entries.single.list.nodes.single.rawSource,
          isNot(contains('old-name')));
    });
  }
}
