// 802 — статистика выключается вместе с AI-чатом и только после вопроса.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lxbox/screens/app_settings_screen/widgets/usage_stats_block.dart';
import 'package:lxbox/services/ai_chat/chat_client.dart';
import 'package:lxbox/services/ai_chat/chat_controller.dart';
import 'package:lxbox/services/ai_chat/chat_store.dart';
import 'package:lxbox/services/usage_stats/usage_identity.dart';
import 'package:lxbox/services/usage_stats/usage_sender.dart';

class _Usage extends UsageStatsStore {
  _Usage() : super(Directory('/nonexistent-usage-stats'));
  UsageStatsState s = const UsageStatsState(share: true);
  @override
  Future<UsageStatsState> read() async => s;
  @override
  Future<void> write(UsageStatsState next) async => s = next;
}

class _Chat extends AiChatStore {
  _Chat() : super(Directory('/nonexistent-ai-chat'));
  AiChatDeviceState s =
      const AiChatDeviceState(token: 'ttttttttttttttttttttttttttttttttttttttt', active: true);
  @override
  Future<AiChatDeviceState> read() async => s;
  @override
  Future<void> write(AiChatDeviceState next) async => s = next;
  @override
  Future<void> adoptOld() async {}
  @override
  Future<void> sweepTemporary() async {}
  @override
  Future<Map<String, AiChatHead>> readHeads() async => {};
  @override
  Future<void> writeChat(String key, String json) async {}
  @override
  Future<void> eraseChat(String key) async {}
  @override
  Future<void> eraseChats() async {}
  Map<String, dynamic>? letters;
  @override
  Future<Map<String, dynamic>?> readLetters() async => letters;
  @override
  Future<void> writeLetters(String json) async =>
      letters = jsonDecode(json) as Map<String, dynamic>;
}

void main() {
  late _Usage usage;
  late _Chat store;
  late bool online;
  late List<String> asked;

  setUp(() {
    usage = _Usage();
    store = _Chat();
    online = true;
    asked = [];
    AiChatStore.debugOverride = store;
  });
  tearDown(() => AiChatStore.debugOverride = null);

  Future<void> open(WidgetTester tester) async {
    final chat = AiChatController(
      store: () async => store,
      client: AiChatClient(
        client: () => MockClient((req) async {
          if (req.method == 'GET') return http.Response('no', 404);
          asked.add(req.url.path);
          if (!online) throw const SocketException('cut');
          return http.Response('{"v":1,"ok":true}', 200);
        }),
      ),
    );
    addTearDown(chat.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: UsageStatsBlock(
            chat: chat,
            sender: UsageSender(store: () async => usage, checkOnChange: false),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share usage statistics'));
    await tester.pumpAndSettle();
  }

  testWidgets('Cancel ничего не меняет, Turn off выключает оба', (tester) async {
    await open(tester);
    expect(find.text('Turn off statistics and the AI chat?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect([store.s.active, usage.s.share, asked.length], [true, true, 0]);

    await tester.tap(find.text('Share usage statistics'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Turn off'));
    await tester.pumpAndSettle();
    expect([store.s.active, usage.s.share], [false, false]);
    expect(asked, ['/v1/deactivate']);
  });

  testWidgets('нет связи: остаются включены оба', (tester) async {
    online = false;
    await open(tester);
    await tester.tap(find.text('Turn off'));
    await tester.pumpAndSettle();
    expect([store.s.active, usage.s.share], [true, true]);
    expect(find.textContaining('No connection to the chat server'),
        findsOneWidget);
  });

  for (final chat in [false, true]) {
    testWidgets('писал в «L×Box»: предупреждение, сервер отвязывает; '
        '${chat ? 'с AI-чатом' : 'без AI-чата'}', (tester) async {
      if (!chat) {
        store.s = const AiChatDeviceState(token: 'ttttttttttttttttttttttttttttttttt');
      }
      store.letters = {'agreed': true, 'wrote': true, 'entries': <Object?>[]};
      online = false;
      await open(tester);
      expect(
          find.text(chat
              ? 'Turn off statistics and the AI chat?'
              : 'Turn off statistics?'),
          findsOneWidget);
      expect(find.textContaining('not be able to write to L×Box'),
          findsOneWidget);
      await tester.tap(find.text('Turn off'));
      await tester.pumpAndSettle();
      expect([usage.s.share, store.letters!['agreed']], [true, true]);
      online = true;
      asked.clear();
      await tester.tap(find.text('Share usage statistics'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Turn off'));
      await tester.pumpAndSettle();
      expect(asked, ['/v1/author', if (chat) '/v1/deactivate']);
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      expect([usage.s.share, store.letters!['agreed'], store.s.token],
          [false, false, null]);
    });
  }

  testWidgets('чат отозван: ключ уходит без вопроса, спрашивать больше нечем',
      (tester) async {
    store.s = const AiChatDeviceState(
        token: 'ttttttttttttttttttttttttttttttttt', used: true);
    await open(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect([usage.s.share, store.s.token, store.s.used], [false, null, false]);
    expect(asked, isEmpty);
  });

  testWidgets('чат не активен: выключается без вопроса', (tester) async {
    store.s = const AiChatDeviceState();
    await open(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(usage.s.share, isFalse);
  });
}
