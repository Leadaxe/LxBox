// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/screens/node_settings_screen.dart';
import 'package:lxbox/services/settings_storage.dart';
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

String _link(String name) =>
    'vless://11111111-1111-1111-1111-111111111111@$name.example:443'
    '?type=ws&security=tls#$name';

// Экран сервера открыт, а список под ним меняют (AI-чат, Debug API): запись с
// экрана уходит в свой сервер, а не в тот, что встал на его место.
void main() {
  setUpAll(loadEngineSections);

  late Directory tempDir;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('node_own_');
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

  Future<void> settle(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 300 && !done(); i++) {
      await realIoStep(tester);
    }
    await tester.pumpAndSettle();
  }

  Future<void> show(WidgetTester tester, SubscriptionController c, int index,
      {int? member}) async {
    await tester.pumpWidget(MaterialApp(
      home: NodeSettingsScreen(
        entry: c.entries[index],
        index: index,
        memberIndex: member,
        subController: c,
      ),
    ));
    await settle(tester, () => find.byType(TabBarView).evaluate().isNotEmpty);
  }

  /// Правка поля Tag и Save в шапке.
  Future<void> rename(WidgetTester tester, String to) async {
    await tester.enterText(find.widgetWithText(TextField, 'Tag'), to);
    await tester.pump();
    await tester.tap(find.byIcon(Icons.save).first);
    for (var i = 0; i < 40; i++) {
      await realIoStep(tester);
    }
    await tester.pumpAndSettle();
  }

  /// Правка списка мимо экрана: ждём её шагами настоящего времени.
  Future<void> change(WidgetTester tester, Future<void> Function() edit) async {
    var done = false;
    unawaited(edit().whenComplete(() => done = true));
    await settle(tester, () => done);
    expect(done, isTrue);
  }

  Future<SubscriptionController> singles(WidgetTester tester) async {
    final c = SubscriptionController();
    await tester.runAsync(() async {
      await c.init();
      for (final n in ['alpha', 'beta', 'gamma']) {
        await c.addFromInput(_link(n));
      }
    });
    return c;
  }

  /// «имя@адрес» по порядку.
  List<String> state(SubscriptionController c) => [
        for (final e in c.entries)
          if (e.list case final FolderServers f)
            for (final m in f.members) '${m.node?.tag}@${m.node?.server}'
          else
            for (final n in e.list.nodes) '${n.tag}@${n.server}',
      ];

  SubscriptionController folder() {
    final c = SubscriptionController();
    c.debugSetEntries([
      SubscriptionEntry(
        list: FolderServers(
          id: 'f1',
          name: 'Work',
          enabled: true,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
          members: [
            for (final n in ['alpha', 'beta', 'gamma'])
              FolderMember(raw: _link(n)),
          ],
        ),
      ),
    ]);
    return c;
  }

  testWidgets('одиночный: сервер выше удалили', (tester) async {
    final c = await singles(tester);
    await show(tester, c, 1);
    await change(tester, () => c.removeAt(0));
    await rename(tester, 'mine');
    expect(state(c), ['mine@beta.example', 'gamma@gamma.example']);
  });

  testWidgets('одиночный: серверы переставили', (tester) async {
    final c = await singles(tester);
    await show(tester, c, 1);
    await change(tester, () => c.moveEntry(1, 0));
    await rename(tester, 'mine');
    expect(state(c),
        ['mine@beta.example', 'alpha@alpha.example', 'gamma@gamma.example']);
  });

  testWidgets('в папке: сервер выше удалили', (tester) async {
    final c = folder();
    await show(tester, c, 0, member: 1);
    await change(tester, () => c.removeMemberAt(0, 0));
    await rename(tester, 'mine');
    expect(state(c), ['mine@beta.example', 'gamma@gamma.example']);
  });

  testWidgets('в папке: серверы переставили', (tester) async {
    final c = folder();
    await show(tester, c, 0, member: 1);
    await change(tester, () => c.reorderMember(0, 1, 0));
    await rename(tester, 'mine');
    expect(state(c),
        ['mine@beta.example', 'alpha@alpha.example', 'gamma@gamma.example']);
  });

  testWidgets('сервер перенесли в папку и вынесли обратно', (tester) async {
    final c = await singles(tester);
    await change(tester, () => c.addFolder('Work'));
    await show(tester, c, 1);
    await change(tester, () => c.moveServerToFolder(1, 3));
    await rename(tester, 'mine');
    expect(state(c),
        ['alpha@alpha.example', 'gamma@gamma.example', 'mine@beta.example']);
    await change(tester, () => c.ungroupMemberAt(2, 0));
    await rename(tester, 'again');
    expect(state(c),
        ['alpha@alpha.example', 'gamma@gamma.example', 'again@beta.example']);
  });

  /// Экран поверх страницы с кнопкой: видно, закрылся ли он.
  Future<void> openOver(WidgetTester tester, SubscriptionController c,
      int index, {int? member}) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => NodeSettingsScreen(
                  entry: c.entries[index],
                  index: index,
                  memberIndex: member,
                  subController: c),
            )),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await settle(tester, () => find.byType(TabBarView).evaluate().isNotEmpty);
  }

  const gone = '“beta” was deleted. The change is not saved.';

  testWidgets('свой сервер удалили при правке: экран закрыт и сказано почему',
      (tester) async {
    final c = folder();
    await openOver(tester, c, 0, member: 1);
    await tester.enterText(find.widgetWithText(TextField, 'Tag'), 'mine');
    await tester.pump();
    await change(tester, () => c.removeMemberAt(0, 1));
    expect(find.byType(NodeSettingsScreen), findsNothing);
    expect(find.text('open'), findsOneWidget);
    expect(find.text(gone), findsOneWidget);
    expect(state(c), ['alpha@alpha.example', 'gamma@gamma.example']);
  });

  testWidgets('свой одиночный удалили без правки: экран закрыт молча',
      (tester) async {
    final c = await singles(tester);
    await openOver(tester, c, 1);
    await change(tester, () => c.removeAt(1));
    expect(find.byType(NodeSettingsScreen), findsNothing);
    expect(find.text(gone), findsNothing);
    expect(state(c), ['alpha@alpha.example', 'gamma@gamma.example']);
  });

  testWidgets('имя правит человек, адрес — чат: остаётся и то и другое',
      (tester) async {
    final c = folder();
    await show(tester, c, 0, member: 1);
    await tester.enterText(find.widgetWithText(TextField, 'Tag'), 'mine');
    await tester.pump();
    await change(
        tester,
        () => c.updateMemberAt(0, 1,
            _link('beta').replaceFirst('beta.example', 'moved.example')));
    await tester.tap(find.byIcon(Icons.save).first);
    for (var i = 0; i < 40; i++) {
      await realIoStep(tester);
    }
    await tester.pumpAndSettle();
    expect(state(c)[1], 'mine@moved.example');
  });

  Finder tagText(String t) => find.widgetWithText(TextField, t);

  testWidgets('правка извне видна сразу, при выходе вопроса нет',
      (tester) async {
    final c = folder();
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => NodeSettingsScreen(
                entry: c.entries[0],
                index: 0,
                memberIndex: 1,
                subController: c),
          )),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await settle(tester, () => find.byType(TabBarView).evaluate().isNotEmpty);
    await change(
        tester,
        () => c.updateMemberAt(0, 1,
            _link('beta').replaceFirst('beta.example', 'moved.example'),
            nameHint: 'outside'));
    await settle(tester, () => tagText('outside').evaluate().isNotEmpty);
    expect(tagText('outside'), findsOneWidget);
    expect(find.textContaining('moved.example'), findsWidgets);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(NodeSettingsScreen), findsNothing);
  });

  testWidgets('своя правка при правке извне остаётся на экране',
      (tester) async {
    final c = folder();
    await show(tester, c, 0, member: 1);
    await tester.enterText(find.widgetWithText(TextField, 'Tag'), 'mine');
    await tester.pump();
    await change(
        tester, () => c.updateMemberAt(0, 1, _link('beta'), nameHint: 'outside'));
    await tester.pumpAndSettle();
    expect(tagText('mine'), findsOneWidget);
    expect(state(c)[1], 'outside@beta.example');
  });
}
