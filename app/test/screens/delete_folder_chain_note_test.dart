import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/source_chain.dart';
import 'package:lxbox/screens/subscriptions_screen/folder_picker.dart';
import 'package:lxbox/services/l10n/locale_controller.dart';
import 'package:lxbox/services/settings_storage.dart';

import 'real_io_pump.dart';

/// Диалог удаления папки называет её цепочки: они удаление переживают и
/// уходят на верхний уровень.
void main() {
  late Directory tmp;
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  const note = 'Hop chains in it move to the top level.';

  setUp(() async {
    LocaleController.I.setting = 'en';
    tmp = await Directory.systemTemp.createTemp('lxbox_del_folder_chain_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => tmp.path);
    SettingsStorage.resetCacheForTesting();
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    LocaleController.I.setting = 'system';
    try {
      if (tmp.existsSync()) await tmp.delete(recursive: true);
    } on FileSystemException {
      /* ignore */
    }
  });

  final folder = FolderServers(
    id: 'F1',
    name: 'Temp',
    enabled: true,
    tagPrefix: '',
    detourPolicy: DetourPolicy.defaults,
  );

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDeleteFolderDialog(context, folder, 'Temp'),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    for (var i = 0; i < 5; i++) {
      await realIoStep(tester);
    }
    await tester.pumpAndSettle();
  }

  testWidgets('в папке есть цепочка — строка о переезде цепочек',
      (tester) async {
    await tester.runAsync(() async {
      await SettingsStorage.saveServerLists([folder]);
      await SettingsStorage.setChains(const [
        SourceChain(
            tag: 'via-test',
            folderId: 'F1',
            hops: [NodeLink(tag: 'direct-out'), NodeLink(tag: 'x')]),
      ]);
    });
    await open(tester);
    expect(find.text('Delete folder?'), findsOneWidget);
    expect(find.textContaining(note), findsOneWidget);
  });

  testWidgets('цепочек в папке нет — строки нет', (tester) async {
    await tester.runAsync(() async {
      await SettingsStorage.saveServerLists([folder]);
      await SettingsStorage.setChains(const [
        SourceChain(
            tag: 'root-chain',
            hops: [NodeLink(tag: 'direct-out'), NodeLink(tag: 'x')]),
      ]);
    });
    await open(tester);
    expect(find.text('Delete folder?'), findsOneWidget);
    expect(find.textContaining(note), findsNothing);
  });
}
