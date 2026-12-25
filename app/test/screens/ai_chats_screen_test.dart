// 802 — «Чаты»: список, экран разговора из него, точки непрочитанного,
// удаление, только чтение; английский и русский, узкий экран, крупный шрифт.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lxbox/screens/ai_chat/ai_chat_screen.dart';
import 'package:lxbox/screens/ai_chat/ai_chats_screen.dart';
import 'package:lxbox/screens/home/widgets/home_menu_button.dart';
import 'package:lxbox/services/ai_chat/chat_store.dart';
import 'package:lxbox/services/l10n/locale_controller.dart';

import '../contract_paths.dart';
import '../services/ai_chat/chats_bench.dart';

void main() {
  setUpAll(loadTestRegistry);
  late Bench b;

  Future<void> act(WidgetTester tester, Future<void> Function() f) async {
    await tester.runAsync(f);
    // Чтение и запись файлов, начатые нажатием: звенья очереди идут то в
    // настоящем времени, то во времени теста.
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump();
    }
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
    expect(dots(), findsNWidgets(2));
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
    expect(dots(), findsNWidgets(2));
    await act(tester, () async => tester.tap(find.text('two')));
    await tester.pumpAndSettle();
    expect(find.text('ok two'), findsOneWidget);
    // Второй прочитан, первый ещё нет.
    expect(dots(), findsOneWidget);
    await back(tester);
    expect(find.text('Chats'), findsOneWidget);
    expect(dots(), findsOneWidget);
    await act(tester, () async => tester.tap(find.text('one')));
    await tester.pumpAndSettle();
    expect(dots(), findsNothing);
    await back(tester);
    await back(tester);
    expect(find.byType(HomeMenuButton), findsOneWidget);
    expect(dots(), findsNothing);
    // Ответ пришёл, пока чат закрыт: точка на ≡.
    b.replies['one'] = [Bench.says('later')];
    await act(tester, () => b.chat.send('more'));
    expect(dots(), findsOneWidget);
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
    expect(find.text('What do you need help with?'), findsOneWidget);
    expect(find.text('half'), findsNothing);
    // Удалять нечего.
    expect(
        tester
            .widget<IconButton>(find.widgetWithIcon(
                IconButton, Icons.delete_outline))
            .onPressed,
        isNull);
    await back(tester);
    expect(find.byType(ListTile), findsNWidgets(2), reason: '«L×Box» и one');
    await act(tester, () async => tester.tap(find.text('one')));
    await tester.pumpAndSettle();
    expect(find.text('half'), findsOneWidget);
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
    expect(find.text('Delete the conversation?'), findsOneWidget);
    expect(find.textContaining('It will disappear from this phone.'),
        findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('one'), findsOneWidget);
    await tester.longPress(find.text('one'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete conversation'));
    await tester.pumpAndSettle();
    await act(tester, () => tester.tap(find.text('Delete')));
    await tester.pumpAndSettle();
    expect(find.text('one'), findsNothing);

    await act(tester, () async => tester.tap(find.text('two')));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();
    await act(tester, () => tester.tap(find.text('Delete')));
    await tester.pumpAndSettle();
    expect(find.byType(AiChatScreen), findsNothing);
    expect(find.text('Your conversations with the assistant will be here.'),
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
    expect(find.text('ok old'), findsOneWidget);
    expect(find.textContaining('more than 30 days old'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.text('Start a new one'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('What do you need help with?'), findsOneWidget);
    await back(tester);
    expect(find.text('New conversation'), findsOneWidget);
    await act(tester, () async => tester.tap(find.text('New conversation')));
    await tester.pumpAndSettle();
    expect(find.textContaining('is damaged'), findsOneWidget);
    expect(find.text('What do you need help with?'), findsNothing);
  });

  testWidgets('чат не подключён: список пуст, «Спросить AI» — подключение',
      (tester) async {
    await start(tester, on: false);
    expect(find.text('Chats'), findsOneWidget);
    await act(tester, () async => tester.tap(find.text('Ask AI')));
    await tester.pumpAndSettle();
    expect(find.text('Enter promo code'), findsOneWidget);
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
    expect(find.text('ok one'), findsOneWidget);
    expect(find.textContaining('another promo code'), findsOneWidget);
    await tester.tap(find.text('Start a new one'));
    await tester.pumpAndSettle();
    expect(find.text('Enter promo code'), findsOneWidget);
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
    expect(dots(), findsOneWidget);
    expect(b.line('two').unseen, isTrue);
    expect(find.textContaining('there is an answer'), findsNothing);
    await act(tester, () async => tester.tap(find.text('one')));
    await tester.pumpAndSettle();
    expect(find.text('How was the conversation?'), findsOneWidget);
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
    expect(
        find.text('Another conversation has changed the settings since. '
            '“Undo all” is there now.'),
        findsOneWidget);
    expect(find.text('Undo all'), findsNothing);
    await back(tester);
    await act(tester, () async => tester.tap(find.text('two')));
    await tester.pumpAndSettle();
    expect(find.text('Undo all'), findsOneWidget);
    b.chat.entered(); // экраны закроются — таймер ухода не нужен
  });

  testWidgets('«Закончить»: из шапки и долгим нажатием; новое сообщение '
      'открывает снова', (tester) async {
    await start(tester, before: () async {
      await b.talk('one');
      await b.talk('two');
    });
    await act(tester, () async => tester.tap(find.text('two')));
    await tester.pumpAndSettle();
    await act(tester,
        () => tester.tap(find.byTooltip('End conversation')));
    expect(find.text('Conversation ended'), findsOneWidget);
    expect(
        tester
            .widget<IconButton>(find.ancestor(
                of: find.byTooltip('End conversation'),
                matching: find.byType(IconButton)))
            .onPressed,
        isNull);
    await back(tester);
    expect(find.textContaining('· ended'), findsOneWidget);
    await tester.longPress(find.text('one'));
    await tester.pumpAndSettle();
    await act(tester, () => tester.tap(find.text('End conversation')));
    await tester.pumpAndSettle();
    // Непрочитанный ответ в строке важнее.
    expect(b.line('one').finished, isTrue);
    await tester.longPress(find.text('one'));
    await tester.pumpAndSettle();
    expect(find.text('End conversation'), findsNothing);
    expect(find.text('Delete conversation'), findsOneWidget);
    Navigator.of(tester.element(find.text('Delete conversation'))).pop();
    await tester.pumpAndSettle();
    b.replies['two'] = [Bench.says('ok')];
    await act(tester, () => b.chat.send('again'));
    await act(tester, () async => tester.tap(find.text('two')));
    await tester.pumpAndSettle();
    expect(find.text('Conversation ended'), findsNothing);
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
    await tester.tap(find.byTooltip('Compress conversation'));
    await tester.pumpAndSettle();
    expect(find.text('Compress the conversation?'), findsOneWidget);
    expect(find.textContaining('may ask again'), findsOneWidget);
    expect(find.textContaining('request with your key'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(b.sent, hasLength(1));
    await tester.tap(find.byTooltip('Compress conversation'));
    await tester.pumpAndSettle();
    await act(tester, () => tester.tap(find.text('Compress')));
    await tester.pumpAndSettle();
    expect(find.text('Conversation compressed'), findsOneWidget);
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
    expect(find.text('today · there is an answer'), findsOneWidget);
    await act(tester, () async => tester.tap(find.text('one')));
    await tester.pumpAndSettle();
    expect(find.text('L×Box team'), findsOneWidget);
    expect(find.text('today, 12:13'), findsOneWidget);
    expect(find.text('Update'), findsOneWidget);
    expect(find.text('Hello again', findRichText: true), findsOneWidget);
    expect(dots(), findsNothing);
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
      expect(find.text(ru ? 'Чаты' : 'Chats'), findsOneWidget);
      expect(find.text(ru ? 'сегодня · есть ответ' : 'today · there is an answer'),
          findsNWidgets(2));
      await act(tester, () async => tester.tap(find.text('old')));
      await tester.pumpAndSettle();
      expect(find.text(ru ? 'Начать новый' : 'Start a new one'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.delete_outline));
      await tester.pumpAndSettle();
      expect(find.text(ru ? 'Удалить разговор?' : 'Delete the conversation?'),
          findsOneWidget);
      await tester.tap(find.text(ru ? 'Отмена' : 'Cancel'));
      await tester.pumpAndSettle();
      // Стрелка и шесть значков в одном ряду, каждый 48 точек; название — где
      // помещается целиком. Экран уже — значки делят его поровну.
      await tester.tap(find.text(ru ? 'Начать новый' : 'Start a new one'));
      await tester.pumpAndSettle();
      final name = find.text(ru ? 'AI-чат' : 'AI chat');
      for (final (width, cell, named) in [
        (360.0, 48.0, false), (411.0, 48.0, false), (320.0, 320 / 7, false),
        (600.0, 48.0, true),
      ]) {
        tester.view.physicalSize = Size(width, 800);
        await tester.pumpAndSettle();
        final bar = find.descendant(
            of: find.byType(AppBar), matching: find.byType(IconButton));
        expect(bar, findsNWidgets(7));
        for (var i = 0; i < 7; i++) {
          final r = tester.getRect(bar.at(i));
          expect(r.width, closeTo(cell, 0.01));
          expect(r.height, 48);
          expect(r.left, closeTo(i == 0 ? 0 : width - (7 - i) * cell, 0.01));
        }
        expect(name, named ? findsOneWidget : findsNothing);
      }
      expect(
          find.descendant(
              of: find.byType(AppBar), matching: find.byIcon(Icons.lock_open_outlined)),
          findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
