// 802 — «Чаты»: список, экран разговора из него, точки непрочитанного,
// удаление, только чтение; английский и русский, узкий экран, крупный шрифт.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lxbox/screens/ai_chat/ai_chat_screen.dart';
import 'package:lxbox/screens/ai_chat/ai_chats_screen.dart';
import 'package:lxbox/screens/home/widgets/home_menu_button.dart';
import 'package:lxbox/services/ai_chat/chat_store.dart';
import 'package:lxbox/services/l10n/locale_controller.dart';

import '../contract_paths.dart';
import '../services/ai_chat/chats_bench.dart';
import 'sees.dart';

void main() {
  setUpAll(loadTestRegistry);
  late Bench b;

  Future<void> act(WidgetTester tester, Future<void> Function() f) async {
    await tester.runAsync(f);
    // Чтение и запись файлов, начатые нажатием: звенья очереди идут то в
    // настоящем времени, то во времени теста.
    await settled(tester, b);
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
  }

  /// Главный экран с ≡ и списком чатов поверх него.
  Future<void> start(WidgetTester tester,
      {String? lang, double font = 1, bool on = true,
      Future<void> Function()? before}) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = font;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.runAsync(() async {
      b = await bench();
      await initializeDateFormatting();
      if (lang != null) await LocaleController.I.bootstrap(lang);
      if (on) await b.on();
      await before?.call();
      await b.chat.load();
    });
    if (lang != null) addTearDown(LocaleController.I.resetForTesting);
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          appBar: AppBar(leading: HomeMenuButton(chat: b.chat)),
          drawer: const Drawer(),
          body: TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) =>
                    AiChatsScreen(chat: b.chat, buildScreen: (_) => null))),
            child: const Text('CHATS'),
          ),
        ),
      ),
    ));
    await act(tester, () async => tester.tap(find.text('CHATS')));
    await tester.pumpAndSettle();
  }

  Finder dots() => find.byWidgetPredicate((w) =>
      w is Icon && w.icon == Icons.circle && w.color == Colors.orange ||
      w is Badge && w.isLabelVisible);

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pump();
  }

  String field(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).controller!.text;

  Future<void> back(WidgetTester tester) async {
    await tester.tap(find.byType(BackButtonIcon));
    await tester.pumpAndSettle();
  }

  testWidgets('строки: начало вопроса, день, состояние; новые сверху',
      (tester) async {
    await start(tester, before: () async {
      b.clock = DateTime(2025, 12, 30, 9);
      await b.talk('last year');
      b.clock = DateTime(2026, 11, 20, 9);
      await b.talk('too old');
      b.clock = DateTime(2026, 12, 21, 9);
      await b.talk('older');
      b.clock = DateTime(2026, 12, 24, 23, 50);
      await b.talk('card', [Bench.runs('r', [Bench.del])]);
      b.clock = DateTime(2026, 12, 25, 8, 5);
      await b.talk('seen');
      b.chat.markSeen();
      await b.talk('fresh');
      b.clock = DateTime(2026, 12, 25, 12);
      // Просмотренные раньше.
      for (final t in ['older', 'too old', 'last year']) {
        await b.chat.openChat(b.line(t).id);
        b.chat.markSeen();
      }
    });
    expect([
      for (final t in tester.widgetList<ListTile>(find.byType(ListTile)))
        ((t.title! as Text).data, (t.subtitle! as Text).data),
    ], [
      ('L×Box', 'No messages yet'),
      ('fresh', 'today · there is an answer'),
      ('seen', 'today, 08:05'),
      ('card', 'yesterday · waiting for you'),
      ('older', 'December 21'),
      ('too old', 'November 20 · read only'),
      ('last year', 'December 30, 2025 · read only'),
    ]);
    await sees(tester, dots(), findsNWidgets(2));
    expect(tester.widget<Text>(find.text('fresh')).style!.fontWeight,
        FontWeight.w600);
    expect(tester.widget<Text>(find.text('seen')).style, isNull);
  });

  testWidgets('открыли — точка погасла; ответ в другом — точка у «назад»',
      (tester) async {
    await start(tester, before: () async {
      await b.talk('one');
      await b.talk('two');
    });
    await sees(tester, dots(), findsNWidgets(2));
    await act(tester, () async => tester.tap(find.text('two')));
    await tester.pumpAndSettle();
    await sees(tester, find.text('ok two'), findsOneWidget);
    // Второй прочитан, первый ещё нет.
    await sees(tester, dots(), findsOneWidget);
    await back(tester);
    await sees(tester, find.text('Chats'), findsOneWidget);
    await sees(tester, dots(), findsOneWidget);
    await act(tester, () async => tester.tap(find.text('one')));
    await tester.pumpAndSettle();
    await sees(tester, dots(), findsNothing);
    await back(tester);
    await back(tester);
    await sees(tester, find.byType(HomeMenuButton), findsOneWidget);
    await sees(tester, dots(), findsNothing);
    // Ответ пришёл, пока чат закрыт: точка на ≡.
    b.replies['one'] = [Bench.says('later')];
    await act(tester, () => b.chat.send('more'));
    await sees(tester, dots(), findsOneWidget);
  });

  testWidgets('«Спросить AI»: пустой разговор, прежний цел; черновики свои',
      (tester) async {
    await start(tester, before: () => b.talk('one'));
    await act(tester, () async => tester.tap(find.text('one')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'half');
    await back(tester);
    await act(tester, () async => tester.tap(find.text('Ask AI')));
    await tester.pumpAndSettle();
    await sees(tester, find.text('What do you need help with?'), findsOneWidget);
    await sees(tester, find.text('half'), findsNothing);
    // Удалять нечего.
    expect(
        tester
            .widget<IconButton>(find.widgetWithIcon(
                IconButton, Icons.delete_outline))
            .onPressed,
        isNull);
    await back(tester);
    await sees(tester, find.byType(ListTile), findsNWidgets(2), reason: '«L×Box» и one');
    await act(tester, () async => tester.tap(find.text('one')));
    await tester.pumpAndSettle();
    await sees(tester, find.text('half'), findsOneWidget);
  });

  testWidgets('удаление: долгим нажатием и корзиной в шапке', (tester) async {
    await start(tester, before: () async {
      await b.talk('one');
      await b.talk('two');
    });
    await tester.longPress(find.text('one'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete conversation'));
    await tester.pumpAndSettle();
    await sees(tester, find.text('Delete the conversation?'), findsOneWidget);
    await sees(tester, find.textContaining('It will disappear from this phone.'),
        findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await sees(tester, find.text('one'), findsOneWidget);
    await tester.longPress(find.text('one'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete conversation'));
    await tester.pumpAndSettle();
    await act(tester, () => tester.tap(find.text('Delete')));
    await tester.pumpAndSettle();
    await sees(tester, find.text('one'), findsNothing);

    await act(tester, () async => tester.tap(find.text('two')));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();
    await act(tester, () => tester.tap(find.text('Delete')));
    await tester.pumpAndSettle();
    await sees(tester, find.byType(AiChatScreen), findsNothing);
    await sees(tester, find.text('Your conversations with the assistant will be here.'),
        findsOneWidget);
  });

  testWidgets('только чтение: причина и «Начать новый»; испорченный — пуст',
      (tester) async {
    await start(tester, before: () async {
      b.clock = DateTime(2026, 11, 1);
      await b.talk('old');
      b.clock = DateTime(2026, 12, 25);
      await b.store.writeChat('c_broken', '{"head":');
      await b.restart();
    });
    await act(tester, () async => tester.tap(find.text('old')));
    await tester.pumpAndSettle();
    await sees(tester, find.text('ok old'), findsOneWidget);
    await sees(tester, find.textContaining('more than 30 days old'), findsOneWidget);
    await sees(tester, find.byType(TextField), findsNothing);
    await tester.tap(find.text('Start a new one'));
    await tester.pumpAndSettle();
    await sees(tester, find.byType(TextField), findsOneWidget);
    await sees(tester, find.text('What do you need help with?'), findsOneWidget);
    await back(tester);
    await sees(tester, find.text('New conversation'), findsOneWidget);
    await act(tester, () async => tester.tap(find.text('New conversation')));
    await tester.pumpAndSettle();
    await sees(tester, find.textContaining('is damaged'), findsOneWidget);
    await sees(tester, find.text('What do you need help with?'), findsNothing);
  });

  testWidgets('чат не подключён: список пуст, «Спросить AI» — подключение',
      (tester) async {
    await start(tester, on: false);
    await sees(tester, find.text('Chats'), findsOneWidget);
    await act(tester, () async => tester.tap(find.text('Ask AI')));
    await tester.pumpAndSettle();
    await sees(tester, find.text('Enter promo code'), findsOneWidget);
  });

  testWidgets('чат не подключён, а прежние разговоры есть: они читаются',
      (tester) async {
    await start(tester, before: () async {
      await b.talk('one');
      await b.chat.saved;
      await b.store.write(const AiChatDeviceState());
      await b.restart();
    });
    await act(tester, () async => tester.tap(find.text('one')));
    await tester.pumpAndSettle();
    await sees(tester, find.text('ok one'), findsOneWidget);
    await sees(tester, find.textContaining('another promo code'), findsOneWidget);
    await tester.tap(find.text('Start a new one'));
    await tester.pumpAndSettle();
    await sees(tester, find.text('Enter promo code'), findsOneWidget);
  });

  testWidgets('просьба об оценке — не ответ; в оставленном разговоре она не '
      'новость', (tester) async {
    await start(tester, before: () async {
      await b.talk('one');
      b.chat.markSeen();
      await b.talk('two');
      b.chat.markSeen();
      b.clock = b.clock.add(const Duration(minutes: 40));
      b.chat.checkTimers();
      await b.restart();
    });
    expect(b.line('two').answered, isFalse);
    await sees(tester, dots(), findsOneWidget);
    expect(b.line('two').unseen, isTrue);
    await sees(tester, find.textContaining('there is an answer'), findsNothing);
    await act(tester, () async => tester.tap(find.text('one')));
    await tester.pumpAndSettle();
    await sees(tester, find.text('How was the conversation?'), findsOneWidget);
  });

  testWidgets('откат у другого разговора: строка вместо кнопок', (tester) async {
    List<Object?> change(String n) => [
          Bench.runs(n, [Bench.rule(n)]),
          Bench.says('done'),
        ];
    await start(tester, before: () async {
      await b.talk('one', change('a'));
      await b.talk('two', change('b'));
    });
    await act(tester, () async => tester.tap(find.text('one')));
    await tester.pumpAndSettle();
    await sees(tester, find.text('Another conversation has changed the settings since. '
            '“Undo all” is there now.'),
        findsOneWidget);
    await sees(tester, find.text('Undo all'), findsNothing);
    await back(tester);
    await act(tester, () async => tester.tap(find.text('two')));
    await tester.pumpAndSettle();
    await sees(tester, find.text('Undo all'), findsOneWidget);
    b.chat.entered(); // экраны закроются — таймер ухода не нужен
  });

  testWidgets('«Закончить»: командой и долгим нажатием; новое сообщение '
      'открывает снова', (tester) async {
    await start(tester, before: () async {
      await b.talk('one');
      await b.talk('two');
    });
    await act(tester, () async => tester.tap(find.text('two')));
    await tester.pumpAndSettle();
    await type(tester, '/END ');
    await act(tester, () => tester.tap(find.byIcon(Icons.send)));
    await tester.pumpAndSettle();
    await sees(tester, find.text('Conversation ended'), findsOneWidget);
    expect(field(tester), isEmpty);
    // Второй раз — причина в строке, отправка ничего не делает.
    await type(tester, '/en');
    await sees(tester, find.text('End conversation. Already ended'), findsOneWidget);
    await act(tester, () => tester.tap(find.byIcon(Icons.send)));
    expect(field(tester), '/en');
    await type(tester, '');
    await back(tester);
    await sees(tester, find.textContaining('· ended'), findsOneWidget);
    await tester.longPress(find.text('one'));
    await tester.pumpAndSettle();
    await act(tester, () => tester.tap(find.text('End conversation')));
    await tester.pumpAndSettle();
    // Непрочитанный ответ в строке важнее.
    expect(b.line('one').finished, isTrue);
    await tester.longPress(find.text('one'));
    await tester.pumpAndSettle();
    await sees(tester, find.text('End conversation'), findsNothing);
    await sees(tester, find.text('Delete conversation'), findsOneWidget);
    Navigator.of(tester.element(find.text('Delete conversation'))).pop();
    await tester.pumpAndSettle();
    b.replies['two'] = [Bench.says('ok')];
    await act(tester, () => b.chat.send('again'));
    await act(tester, () async => tester.tap(find.text('two')));
    await tester.pumpAndSettle();
    await sees(tester, find.text('Conversation ended'), findsNothing);
  });

  testWidgets('«Сжать»: карточка до нажатия, итог строкой', (tester) async {
    await start(tester, before: () => b.talk('one'));
    await act(tester, () async => tester.tap(find.text('one')));
    await tester.pumpAndSettle();
    b.replies['one'] = [
      {
        'items': <Object?>[], 'done': true,
        'compressed': {'done': true, 'was': 9, 'now': 1},
      },
    ];
    await type(tester, '/');
    await tester.tap(find.text('/compact'));
    await tester.pumpAndSettle();
    expect(field(tester), isEmpty);
    await sees(tester, find.text('Compress the conversation?'), findsOneWidget);
    await sees(tester, find.textContaining('may ask again'), findsOneWidget);
    await sees(tester, find.textContaining('request with your key'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(b.sent, hasLength(1));
    // Из списка, долгим нажатием: открывается разговор и спрашивает.
    await back(tester);
    await tester.longPress(find.text('one'));
    await tester.pumpAndSettle();
    await act(tester, () => tester.tap(find.text('Compress conversation')));
    await tester.pumpAndSettle();
    await act(tester, () => tester.tap(find.text('Compress')));
    await tester.pumpAndSettle();
    await sees(tester, find.text('Conversation compressed'), findsOneWidget);
    expect(b.sent, hasLength(2));
    expect(jsonEncode(b.sent), isNot(contains('/compact')));
  });

  testWidgets('команды: список сужается, стрелки и Enter; путь и незнакомое '
      'слово уходят как есть', (tester) async {
    await start(tester, before: () => b.talk('one'));
    await act(tester, () async => tester.tap(find.text('one')));
    await tester.pumpAndSettle();
    await sees(tester, find.text('Message or /'), findsOneWidget);
    List<String> shown() => [
          for (final t in ['/compact', '/end'])
            if (find.widgetWithText(ListTile, t).evaluate().isNotEmpty) t,
        ];
    bool selected(String t) =>
        tester.widget<ListTile>(find.widgetWithText(ListTile, t)).selected;
    for (final (text, want) in [
      ('/', ['/compact', '/end']), ('/co', ['/compact']), ('/Compact', ['/compact']),
      ('/e', ['/end']), ('/close', <String>[]), ('/etc/hosts', <String>[]),
      ('/help', <String>[]), (' /end', <String>[]), ('see /end', <String>[]),
      ('/end now', <String>[]), ('', <String>[]),
    ]) {
      await type(tester, text);
      expect(shown(), want, reason: text);
    }
    // На одном «/» отправка ничего не выбирает.
    await type(tester, '/');
    expect([selected('/compact'), selected('/end')], [false, false]);
    await act(tester, () => tester.tap(find.byIcon(Icons.send)));
    expect(field(tester), '/');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect([selected('/compact'), selected('/end')], [true, false]);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect([selected('/compact'), selected('/end')], [false, true]);
    await act(tester,
        () => tester.sendKeyEvent(LogicalKeyboardKey.enter));
    await tester.pumpAndSettle();
    expect(b.line('one').finished, isTrue);
    expect(b.sent, hasLength(1));
    // Enter экранной клавиатуры — перевод строки; в обычных словах он и
    // остаётся.
    await type(tester, '/');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await type(tester, '/\n');
    expect(field(tester), '/', reason: 'уже закончен: причина в строке');
    expect(selected('/end'), isTrue);
    await type(tester, '/com');
    await type(tester, '/com\n');
    await tester.pumpAndSettle();
    expect(field(tester), isEmpty);
    await sees(tester, find.text('Compress the conversation?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await type(tester, 'one');
    await type(tester, 'one\n');
    expect(field(tester), 'one\n');
    await type(tester, '');
    // TalkBack: список назван, строка — кнопка с командой и её смыслом.
    final voice = tester.ensureSemantics();
    await type(tester, '/');
    await sees(tester, find.bySemanticsLabel('Commands'), findsOneWidget);
    await sees(tester, find.bySemanticsLabel(RegExp(
            r'^/compact\nCompress conversation: the assistant will remember')),
        findsOneWidget);
    voice.dispose();
    b.replies['one'] = [Bench.says('ok'), Bench.says('ok')];
    for (final text in ['/etc/hosts', '/help']) {
      await type(tester, text);
      await act(tester, () => tester.tap(find.byIcon(Icons.send)));
      await tester.pumpAndSettle();
      expect(jsonEncode(b.sent.last['events']), contains('"$text"'));
    }
  });

  testWidgets('сообщение команды: подпись, время, кнопка; помощник — без '
      'подписи', (tester) async {
    await start(tester, before: () async {
      await b.talk('one');
      b.chat.markSeen();
      b.onPoll = (_) => {
            'v': 1,
            'dialogs': [
              {
                'conversation': b.serverId('one'), 'state': 'open',
                'messages': [
                  {
                    'id': 'm1', 'from': 'team', 'text': 'We **fixed** it',
                    'at': b.clock.millisecondsSinceEpoch ~/ 1000,
                    'button': {'label': 'Update', 'url': 'https://example.com'},
                  },
                  {
                    'id': 'm2', 'from': 'assistant', 'text': 'Hello again',
                    'at': b.clock.millisecondsSinceEpoch ~/ 1000,
                  },
                ],
              },
            ],
          };
      b.clock = b.clock.add(const Duration(minutes: 12));
      b.chat.appShown(true);
      await Bench.until(() => b.chat.unseenAnywhere);
    });
    await sees(tester, find.text('today · there is an answer'), findsOneWidget);
    await act(tester, () async => tester.tap(find.text('one')));
    await tester.pumpAndSettle();
    await sees(tester, find.text('L×Box team'), findsOneWidget);
    await sees(tester, find.text('today, 12:13'), findsOneWidget);
    await sees(tester, find.text('Update'), findsOneWidget);
    await sees(tester, find.text('Hello again', findRichText: true), findsOneWidget);
    await sees(tester, dots(), findsNothing);
    b.chat.appShown(false); // таймер опроса
  });

  for (final lang in ['en', 'ru']) {
    testWidgets('$lang: 360 точек и шрифт 1.3 — всё помещается', (tester) async {
      await start(tester, lang: lang, font: 1.3, before: () async {
        b.clock = DateTime(2026, 11, 1);
        await b.talk('old');
        b.clock = DateTime(2026, 12, 25, 12);
        await b.talk('Добавь подписку и сделай правило для банка, чтобы он '
            'открывался мимо VPN, а остальное шло через него');
        await b.talk('fresh');
      });
      final ru = lang == 'ru';
      await sees(tester, find.text(ru ? 'Чаты' : 'Chats'), findsOneWidget);
      await sees(tester, find.text(ru ? 'сегодня · есть ответ' : 'today · there is an answer'),
          findsNWidgets(2));
      await act(tester, () async => tester.tap(find.text('old')));
      await tester.pumpAndSettle();
      await sees(tester, find.text(ru ? 'Начать новый' : 'Start a new one'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.delete_outline));
      await tester.pumpAndSettle();
      await sees(tester, find.text(ru ? 'Удалить разговор?' : 'Delete the conversation?'),
          findsOneWidget);
      await tester.tap(find.text(ru ? 'Отмена' : 'Cancel'));
      await tester.pumpAndSettle();
      // Стрелка, название, четыре значка по 48 точек. Названию нужно 90 точек:
      // столько оно занимает в Roboto при этом шрифте.
      await tester.tap(find.text(ru ? 'Начать новый' : 'Start a new one'));
      await tester.pumpAndSettle();
      final bar = find.descendant(
          of: find.byType(AppBar), matching: find.byType(IconButton));
      expect(bar, findsNWidgets(5));
      for (var i = 0; i < 5; i++) {
        expect(tester.getSize(bar.at(i)).height, 48);
        expect(tester.getSize(bar.at(i)).width, greaterThanOrEqualTo(48));
      }
      final title = tester.renderObject<RenderBox>(
          find.text(ru ? 'AI-чат' : 'AI chat'));
      expect(title.constraints.maxWidth, greaterThan(100));
      // Команды не уводят курсор из поля и помещаются.
      await tester.enterText(find.byType(TextField), '/');
      await tester.pumpAndSettle();
      for (final t in ['/compact', '/end']) {
        final r = tester.getRect(
            find.ancestor(of: find.text(t), matching: find.byType(ListTile)));
        expect(r.height, greaterThanOrEqualTo(48));
      }
      await sees(tester, find.textContaining(ru ? 'Пока короткий' : 'Too short so far'),
          findsNWidgets(2));
      expect(
          tester.state<EditableTextState>(find.byType(EditableText)).widget
              .focusNode.hasFocus,
          isTrue);
      expect(tester.takeException(), isNull);
    });
  }
}
