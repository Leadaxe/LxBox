// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/source_dialect.dart';
import 'package:lxbox/screens/add_server_wizard_screen.dart';
import 'package:lxbox/screens/folder_detail_screen.dart';
import 'package:lxbox/screens/home/node_list_presenter.dart' show protoLabel;
import 'package:lxbox/screens/node_settings_screen.dart';
import 'package:lxbox/screens/subscriptions_screen/widgets/subscription_entry_subtitle.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/url_launcher.dart';
import 'package:lxbox/vpn/platform_channels.dart';
import 'package:lxbox/widgets/openvpn_form.dart';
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

String _profile(String name) =>
    File('contract/corpus/body/ovpn/$name.body').readAsStringSync();

/// Форма OpenVPN на обоих местах: Add server (вкладка OpenVPN) и вкладка
/// Source правки узла.
void main() {
  setUpAll(loadEngineSections);

  const channel = MethodChannel(PlatformChannels.utils);
  late Directory tempDir;
  // Файл, который «выберет» пользователь.
  late (String, String) picked;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('ovpn_form_');
    await Directory('${tempDir.path}/docs').create();
    await Directory('${tempDir.path}/support').create();
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          return switch (call.method) {
            'filePickerAction' => UrlLauncher.actionGetContent,
            'pickFileViaGetContent' => [
              {'name': picked.$1, 'bytes': utf8.encode(picked.$2)},
            ],
            _ => null,
          };
        });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  Future<void> settle(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 300 && !done(); i++) {
      await realIoStep(tester);
    }
    await tester.pumpAndSettle();
  }

  Finder field(String path) => find.byKey(ValueKey('ovpn-$path'));
  String textOf(WidgetTester tester, String path) =>
      tester.widget<TextFormField>(field(path)).controller!.text;

  Future<void> type(WidgetTester tester, String path, String text) async {
    await tester.ensureVisible(field(path));
    await tester.enterText(field(path), text);
    await tester.pumpAndSettle();
  }

  void bigScreen(WidgetTester tester) {
    tester.view.physicalSize = const Size(1000, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Future<SubscriptionController> openPage(
    WidgetTester tester,
    Widget Function(SubscriptionController) page, {
    String? input,
  }) async {
    bigScreen(tester);
    final c = SubscriptionController();
    await tester.runAsync(() async {
      await c.init();
      if (input != null) await c.addFromInput(input, nameHint: 'office');
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(
                context,
              ).push(MaterialPageRoute<void>(builder: (_) => page(c))),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await settle(tester, () => find.byType(TabBarView).evaluate().isNotEmpty);
    return c;
  }

  Future<SubscriptionController> openWizard(WidgetTester tester) async {
    final c = await openPage(
      tester,
      (c) => AddServerWizardScreen(subController: c, onAdded: () async {}),
    );
    await tester.ensureVisible(find.text('OpenVPN'));
    await tester.tap(find.text('OpenVPN'));
    await tester.pumpAndSettle();
    return c;
  }

  Future<void> add(WidgetTester tester, SubscriptionController c) async {
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    for (var i = 0; i < 40 && c.entries.isEmpty; i++) {
      await realIoStep(tester);
    }
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  }

  Future<void> load(WidgetTester tester, String name, String text) async {
    picked = (name, text);
    await tester.tap(find.text('Load .ovpn file…'));
    await tester.pumpAndSettle();
  }

  UserServer serverOf(SubscriptionController c) =>
      c.entries.single.list as UserServer;
  Map<String, dynamic> rawOf(SubscriptionController c) =>
      jsonDecode(serverOf(c).rawBody) as Map<String, dynamic>;

  group('Add server', () {
    testWidgets('профиль без логина заполняет поля, логин дописан руками', (
      tester,
    ) async {
      final c = await openWizard(tester);
      await load(tester, 'office.ovpn', _profile('userpass_missing'));
      expect(textOf(tester, 'server'), 'vpn.example.com');
      expect(textOf(tester, 'server_port'), '1194');
      expect(
        find.text(
          'The profile asks for a username and password. '
          'Enter them below.',
        ),
        findsOneWidget,
      );
      await type(tester, 'username', 'alice');
      await type(tester, 'password', 'secret');
      await add(tester, c);
      expect(c.lastError, isNull);
      final raw = rawOf(c);
      expect(raw['type'], 'openvpn-client');
      expect(raw['tag'], 'office');
      expect(raw['username'], 'alice');
      expect(raw['password'], 'secret');
      expect(serverOf(c).nodes.single.protocol, 'openvpn-client');
    });

    testWidgets('негодный профиль: причина, поля прежние', (tester) async {
      await openWizard(tester);
      await type(tester, 'server', 'mine.example.com');
      await load(tester, 'tap.ovpn', _profile('tap'));
      expect(find.text('The profile was not loaded'), findsOneWidget);
      expect(find.textContaining('TAP profiles are not supported'), findsOne);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(textOf(tester, 'server'), 'mine.example.com');
      await load(tester, 'notes.txt', 'shopping list');
      expect(find.text('This file is not an OpenVPN profile.'), findsOneWidget);
    });

    testWidgets('пустая форма не сохраняется', (tester) async {
      final c = await openWizard(tester);
      await add(tester, c);
      expect(c.entries, isEmpty);
      expect(find.text('Required'), findsWidgets);
    });

    testWidgets('нечитаемая строка запасного сервера не даёт сохранить', (
      tester,
    ) async {
      final c = await openWizard(tester);
      await load(tester, 'office.ovpn', _profile('multi_remote'));
      await tester.tap(find.byKey(const ValueKey('ovpn-block-advanced')));
      await tester.pumpAndSettle();
      expect(textOf(tester, 'servers').split('\n'), hasLength(2));
      final good = textOf(tester, 'servers');
      await type(tester, 'servers', '$good\nhost port oops extra');
      await add(tester, c);
      expect(c.entries, isEmpty);
      expect(find.text('Backup servers: line 3 is not readable'), findsWidgets);
      await type(tester, 'servers', '$good\nus.example.com 1194 udp');
      await add(tester, c);
      expect(rawOf(c)['servers'], hasLength(4));
    });
  });

  testWidgets('тип в списках — OPENVPN, а не код типа', (tester) async {
    bigScreen(tester);
    expect(protoLabel('openvpn-client'), 'OpenVPN');
    final c = SubscriptionController();
    await tester.runAsync(() async {
      await c.init();
      await c.addFromInput(_profile('multi_remote'), nameHint: 'office');
      await c.addFolder('F');
      await c.addMembersToFolder(1, _profile('multi_remote'));
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) =>
                buildSubscriptionEntrySubtitle(context, c.entries.first, c)!,
          ),
        ),
      ),
    );
    expect(find.text('OPENVPN server'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        home: FolderDetailScreen(entry: c.entries[1], controller: c),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('OPENVPN · de.example.com:1194'), findsOneWidget);
  });

  group('Source у узла', () {
    Future<SubscriptionController> openSource(
      WidgetTester tester,
      String input,
    ) async {
      final c = await openPage(
        tester,
        (c) => NodeSettingsScreen(
          entry: c.entries.single,
          index: 0,
          subController: c,
        ),
        input: input,
      );
      final tab = find.descendant(
        of: find.byType(TabBar),
        matching: find.text('OpenVPN'),
      );
      await settle(tester, () => tab.evaluate().isNotEmpty);
      await tester.tap(tab);
      await settle(
        tester,
        () => find.byType(OpenVpnForm).evaluate().isNotEmpty,
      );
      return c;
    }

    testWidgets('логин дописан в узел из профиля и сохранён', (tester) async {
      final c = await openSource(tester, _profile('userpass_missing'));
      expect(serverOf(c).dialect, SourceDialect.ovpn);
      expect(textOf(tester, 'server'), 'vpn.example.com');
      await type(tester, 'username', 'alice');
      await type(tester, 'password', 'secret');
      await tester.tap(find.byTooltip('Save'));
      await settle(
        tester,
        () => serverOf(c).dialect == SourceDialect.singbox,
      );
      final raw = rawOf(c);
      expect(raw['type'], 'openvpn-client');
      expect(raw['username'], 'alice');
      expect(raw['password'], 'secret');
      expect((raw['tls'] as Map)['certificate'], isNotEmpty);
      expect(serverOf(c).nodes.single.tag, 'office');
      expect(serverOf(c).nodes.single.warnings, isEmpty);
    });

    testWidgets('несколько серверов: в строке Server первый с портом, как в форме',
        (tester) async {
      await openSource(tester, _profile('multi_remote'));
      expect(textOf(tester, 'server'), 'de.example.com');
      expect(textOf(tester, 'server_port'), '1194');
      await tester.tap(
        find.descendant(of: find.byType(TabBar), matching: find.text('Node')),
      );
      await tester.pumpAndSettle();
      expect(find.text('de.example.com:1194'), findsOneWidget);
      expect(find.text('No address'), findsNothing);
    });

    testWidgets('нечитаемая строка не даёт сохранить', (tester) async {
      final c = await openSource(tester, _profile('tls_crypt'));
      final before = serverOf(c).rawBody;
      await tester.tap(find.byKey(const ValueKey('ovpn-block-advanced')));
      await tester.pumpAndSettle();
      await type(tester, 'servers', 'a b c d e');
      await tester.tap(find.byTooltip('Save'));
      await tester.pumpAndSettle();
      expect(serverOf(c).rawBody, before);
      expect(find.byType(SnackBar), findsOneWidget);
    });

    testWidgets('битый текст: форма не правится, данные видны', (tester) async {
      await openSource(tester, _profile('tls_crypt'));
      final form = tester.widget<OpenVpnForm>(find.byType(OpenVpnForm));
      expect(form.enabled, isTrue);
      final editor = find
          .byWidgetPredicate(
            (w) => w is TextField && w.controller!.text.contains('<tls-crypt>'),
          )
          .first;
      await tester.enterText(editor, '{broken');
      await tester.pumpAndSettle();
      expect(
        tester.widget<OpenVpnForm>(find.byType(OpenVpnForm)).enabled,
        isFalse,
      );
      expect(textOf(tester, 'server'), 'vpn.example.com');
      expect(find.textContaining('The form is off'), findsOneWidget);
    });
  });
}
