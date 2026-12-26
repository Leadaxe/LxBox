// 802 — чат «L×Box»: сообщения ленты приходят сюда вместо окон, по прежней
// очереди и часам; точки, прочтение, языки, без AI-чата.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/screens/ai_chat/ai_chats_screen.dart';
import 'package:lxbox/screens/home/widgets/home_menu_button.dart';
import 'package:lxbox/screens/lxbox_chat_screen.dart';
import 'package:lxbox/services/l10n/locale_controller.dart';
import 'package:lxbox/services/lxbox_chat/lxbox_chat.dart';
import 'package:lxbox/services/nudges/nudge_nav.dart';
import 'package:lxbox/services/nudges/nudge_service.dart';
import 'package:lxbox/services/nudges/nudge_state.dart';
import 'package:lxbox/services/settings_storage.dart';

import '../contract_paths.dart';
import '../services/ai_chat/chats_bench.dart';
import 'sees.dart';

Map<String, Object?> _m(String id,
        {int hours = 3, String since = '1.0.0', List<Object?> links = const []}) =>
    {
      'id': id, 'min_active_hours': hours, 'since_version': since,
      'i18n': {
        'en': {'title': 'T-$id', 'message': 'body $id', 'links': links},
        'ru': {'title': 'Т-$id', 'message': 'текст $id', 'links': links},
      },
    };

void main() {
  setUpAll(loadTestRegistry);
  final chat = LxboxChat.I;
  late Bench b;

  /// Телефон с лентой [feed]; прочитано [read] на версии 2.27.0.
  Future<void> phone(List<Object?> feed,
      {List<String> read = const [], String was = '2.27.0'}) async {
    b = await bench();
    chat.resetForTesting();
    NudgeState.I.resetCacheForTesting();
    SettingsStorage.resetCacheForTesting();
    await SettingsStorage.setAutoCheckUpdates(false); // без сети: из кэша
    NudgeService.I.appVersionForTesting = '2.28.0';
    await NudgeState.I.setAll({
      'cache_json': jsonEncode({'messages': feed}),
      'read': {for (final r in read) r: was},
      'baseline_version': was,
      'active_seconds': 1000 * 3600,
    });
    await chat.load();
  }

  /// VPN проработал ещё [h] часов при открытом приложении.
  Future<void> hours(int h) async {
    await NudgeState.I.set('active_seconds',
        await NudgeState.I.getInt('active_seconds') + h * 3600);
    await chat.tick(currentSessionSeconds: 3600);
  }

  List<String> seen() => [
        for (final n in chat.news) '${n.message.id}${n.unseen ? '*' : ''}',
      ];

  group('лента', () {
    test('чистая установка: пусто; первое — по часам, следующее — после '
        'прочтения и своих часов', () async {
      await phone([_m('a'), _m('b', hours: 12)]);
      await hours(0); // точка отсчёта новой версии
      expect(seen(), isEmpty);
      await hours(2);
      expect(seen(), isEmpty, reason: 'будущих не показывать');
      await hours(1);
      expect([seen(), chat.unseen], [['a*'], true]);
      await hours(100);
      expect(seen(), ['a*'], reason: 'непрочитанное держит очередь');
      await chat.markSeen();
      expect([seen(), chat.unseen], [['a'], false]);
      await hours(11);
      expect(seen(), ['a']);
      await hours(1);
      expect(seen(), ['a', 'b*']);
      // Перезапуск: пришедшее на месте и всё ещё не прочитано.
      chat.resetForTesting();
      NudgeState.I.resetCacheForTesting();
      await chat.load();
      expect(seen(), ['a', 'b*']);
    });

    for (final (n, read) in [
      (0, <String>[]), (3, ['a', 'b', 'c']), (4, ['a', 'b', 'c', 'd']),
    ]) {
      test('обновление, прочитано $n из 4: они в чате без точек', () async {
        await phone([_m('a'), _m('b'), _m('c'), _m('d')], read: read);
        expect([seen(), chat.unseen], [read, false]);
        await hours(0);
        expect(seen(), read, reason: 'само обновление точек не даёт');
        await hours(3);
        expect(seen(), [...read, if (n == 0) 'a*', if (n == 3) 'd*']);
      });
    }

    test('since_version подняли: снова придёт, по очереди и в конец',
        () async {
      await phone([_m('a', since: '2.28.0'), _m('b')], read: ['a', 'b']);
      expect(seen(), ['a', 'b']);
      await hours(0);
      await hours(3);
      expect(seen(), ['b', 'a*']);
      await chat.markSeen();
      await hours(100);
      expect(seen(), ['b', 'a']);
    });

    test('версии, до которой приложение не доросло, и снятого не видно',
        () async {
      await phone([
        _m('a', since: '3.0.0'), {..._m('b'), 'skip': true}, _m('c'),
      ], read: ['a', 'b', 'c']);
      expect(seen(), ['c']);
    });

    test('файл ни разу не скачан: лента из приложения', () async {
      await phone([]);
      await NudgeState.I.set('cache_json', '');
      chat.resetForTesting();
      await hours(0);
      await hours(3);
      expect(seen(), ['001-welcome-guide*']);
    });
  });

  group('экран', () {
    Future<void> start(WidgetTester tester, List<Object?> feed,
        {List<String> read = const [], int up = 0, String? lang,
        double font = 1, List<String>? opened}) async {
      tester.view.physicalSize = const Size(360, 720);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = font;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.runAsync(() async {
        await phone(feed, read: read);
        if (lang != null) await LocaleController.I.bootstrap(lang);
        await b.chat.load();
        await hours(0);
        if (up > 0) await hours(up);
      });
      if (lang != null) addTearDown(LocaleController.I.resetForTesting);
      Widget? screen(NudgeLinkAction a) {
        if (routeSegments(a).first == 'stats') return null; // VPN выключен
        opened?.add(a.payload);
        return const Scaffold(body: Text('TARGET'));
      }

      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            appBar: AppBar(leading: HomeMenuButton(chat: b.chat)),
            drawer: const Drawer(),
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                      builder: (_) =>
                          AiChatsScreen(chat: b.chat, buildScreen: screen))),
              child: const Text('CHATS'),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    Future<void> tap(WidgetTester tester, Finder f) async {
      await soon(tester, () => f.evaluate().length == 1);
      await tester.runAsync(() => tester.tap(f));
      // Начатое нажатием и смена экрана.
      await settled(tester, b);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    Finder dots() => find.byWidgetPredicate((w) =>
        w is Icon && w.icon == Icons.circle && w.color == Colors.orange ||
        w is Badge && w.isLabelVisible);

    testWidgets('окна нет, есть точки; прочитано, когда было на экране; '
        'без AI-чата', (tester) async {
      await start(tester, [_m('a'), _m('b')], read: ['a'], up: 3);
      expect(b.chat.active, isFalse);
      await sees(tester, find.text('T-b'), findsNothing, reason: 'окна не всплывают');
      await sees(tester, dots(), findsOneWidget); // у ≡
      await tap(tester, find.text('CHATS'));
      await sees(tester, find.text('L×Box'), findsOneWidget);
      await sees(tester, find.text('T-b'), findsOneWidget); // последнее пришедшее
      await sees(tester, dots(), findsOneWidget);
      // Закреплён: долгое нажатие ничего не предлагает.
      await tester.longPress(find.text('L×Box'));
      await tester.pumpAndSettle();
      await sees(tester, find.text('Delete conversation'), findsNothing);
      await tap(tester, find.text('L×Box'));
      await sees(tester, find.text('body a'), findsOneWidget);
      await sees(tester, find.textContaining('T-b'), findsOneWidget);
      await sees(tester, dots(), findsOneWidget, reason: 'видно, что нового');
      await soon(tester, () => !chat.unseen);
      expect(chat.unseen, isFalse);
      await tap(tester, find.byType(BackButtonIcon));
      await sees(tester, dots(), findsNothing);
    });

    testWidgets('кнопки: ссылка и экран; незнакомая и недоступная скрыты',
        (tester) async {
      final opened = <String>[];
      await start(tester, [
        _m('a', links: [
          {'label': 'ext', 'url': 'https://example.com'},
          {'label': 'share', 'url': 'lxbox://share:text'},
          {'label': 'future', 'url': 'lxbox://teleport:mars'},
          {'label': 'stats', 'url': 'lxbox://route:stats'},
          {'label': 'dns', 'url': 'lxbox://route:dns', 'mark_read': false},
        ]),
      ], up: 3, opened: opened);
      await tap(tester, find.text('CHATS'));
      await tap(tester, find.text('L×Box'));
      expect([
        for (final l in ['ext', 'share', 'future', 'stats', 'dns'])
          find.text(l).evaluate().length,
      ], [1, 1, 0, 0, 1]);
      await tap(tester, find.text('dns'));
      await sees(tester, find.text('TARGET'), findsOneWidget);
      expect(opened, contains('dns'));
    });

    testWidgets('предпросмотр из Debug API: проба прочитанным не отмечает',
        (tester) async {
      await start(tester, [_m('a')]);
      Future<void> preview({required bool dry}) async {
        final m = Nudge.fromJson(_m('x'))!;
        await tester.runAsync(() async {
          await tester.pumpWidget(MaterialApp(
              key: UniqueKey(),
              home: LxboxChatScreen(
                  buildScreen: (_) => null,
                  preview: NudgePreviewRequest(message: m, dryRun: dry))));
          await Future<void>.delayed(const Duration(milliseconds: 30));
        });
        await tester.pump();
        await sees(tester, find.text('body x'), findsOneWidget);
      }

      Future<Map<String, String>> read() async =>
          (await tester.runAsync(() => NudgeState.I.getStringMap('read')))!;
      await preview(dry: true);
      expect(await read(), isEmpty);
      await preview(dry: false);
      for (var i = 0; i < 200 && (await read()).isEmpty; i++) {
        await tester.pump();
      }
      expect(await read(), {'x': '2.28.0'});
    });

    testWidgets('«Написать» → согласие → поле; отказ, выключенная связь',
        (tester) async {
      await start(tester, [_m('a')], read: ['a']);
      await tap(tester, find.text('CHATS'));
      await tap(tester, find.text('L×Box'));
      await sees(tester, find.text('A person answers here, not an AI'), findsOneWidget);
      expect([find.byType(TextField).evaluate().length, b.letters.length],
          [0, 0], reason: 'новости читают без сервера');
      b.onLetter = (_) => {'v': 1, 'accepts': false, 'why': 'off'};
      await tap(tester, find.text('Write'));
      await sees(tester, find.text('Messages are not accepted now'), findsOneWidget);
      await sees(tester, find.byType(AlertDialog), findsNothing);
      await sees(tester, find.text('body a'), findsOneWidget);
      await tap(tester, find.byType(BackButtonIcon));
      await tap(tester, find.text('L×Box'));
      b.onLetter = (_) => {'v': 1, 'accepts': true};
      await tap(tester, find.text('Write'));
      await sees(tester, find.textContaining('Usage statistics will be turned on.'),
          findsOneWidget);
      await tap(tester, find.text('Cancel'));
      expect([find.byType(TextField).evaluate().length, b.stats], [0, false]);
      b.stats = true; // включена и так: лишнего не говорить
      await tap(tester, find.text('Write'));
      await sees(tester, find.textContaining('will be turned on'), findsNothing);
      await sees(tester, find.textContaining('rewrites a rude one'), findsOneWidget);
      await tap(tester, find.text('I agree'));
      await sees(tester, find.byType(TextField), findsOneWidget);
      bool focused() =>
          tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus;
      await soon(tester, focused);
      expect(focused(), isTrue);
    });

    testWidgets('сообщение в удалённый разговор: строка, о каком он; без права '
        'писать', (tester) async {
      await start(tester, [_m('a')], read: ['a']);
      await tester.runAsync(() async {
        await b.on(); // чатом пользовались
        await b.restart();
        Map<String, Object?> to(String id, [Map<String, Object?>? more]) => {
              'conversation': 'c_$id', 'state': 'finished', ...?more,
              'messages': [
                {'id': id, 'at': 1798250000, 'from': 'team', 'text': 'text $id'},
              ],
            };
        b.onPoll = (_) => {
              'v': 1,
              'dialogs': [
                to('one', {
                  'about': 'YouTube does not…',
                  'started': DateTime(2026, 12, 21, 12).millisecondsSinceEpoch ~/
                      1000,
                }),
                to('two'),
              ],
            };
        b.chat.appShown(true);
        await Bench.until(() => b.chat.letters.lines.length == 2);
        await b.quiet();
        b.chat.appShown(false);
      });
      await tester.pumpWidget(MaterialApp(
          home: LxboxChatScreen(chat: b.chat, buildScreen: (_) => null)));
      await tester.pumpAndSettle();
      await sees(tester, find.text('About your conversation of December 21: '
              '“YouTube does not…”'),
          findsOneWidget);
      await sees(tester, find.text('About an earlier conversation'), findsOneWidget);
      await sees(tester, find.text('text one'), findsOneWidget);
      await sees(tester, find.text('Write'), findsOneWidget);
    });

    testWidgets('письмо: отправлено, переписано, не отправлено; длина; '
        'черновик; ответ с точкой', (tester) async {
      await start(tester, [_m('a')], read: ['a']);
      await tester.runAsync(() => b.chat.letters.agree());
      await tap(tester, find.text('CHATS'));
      await tap(tester, find.text('L×Box'));
      Future<void> write(String text) async {
        await tester.enterText(find.byType(TextField), text);
        await tap(tester, find.byIcon(Icons.send));
      }

      await write('hello');
      await sees(tester, find.text('hello'), findsOneWidget);
      await sees(tester, find.text('Sent. A person will answer, not at once'),
          findsOneWidget);
      b.onLetter = (x) => {
            'v': 1, 'ok': true, 'id': x['id'], 'at': 1, 'rewritten': true,
            'text': 'Please look', 'note': 'NOTE',
          };
      await write('rude');
      await sees(tester, find.text('rude'), findsNothing);
      await sees(tester, find.text('Please look'), findsOneWidget);
      await sees(tester, find.text('NOTE'), findsOneWidget);
      await sees(tester, find.text('Sent. A person will answer, not at once'),
          findsOneWidget, reason: 'только под последним');
      b.onLetter = (_) => null;
      await write('lost');
      await sees(tester, find.text('Not sent'), findsOneWidget);
      b.onLetter = (x) => {'v': 1, 'ok': true, 'id': x['id'], 'at': 1};
      await tap(tester, find.text('Try again'));
      await sees(tester, find.text('Not sent'), findsNothing);
      await sees(tester, find.text('Try again'), findsNothing);

      await tester.enterText(find.byType(TextField), 'я' * 2100);
      expect(
          tester
              .widget<TextField>(find.byType(TextField))
              .controller!
              .text
              .length,
          2000);
      await tester.enterText(find.byType(TextField), 'half');
      await tap(tester, find.byType(BackButtonIcon));
      await sees(tester, find.text('lost'), findsOneWidget); // под именем чата
      await tester.runAsync(() async {
        b.onPoll = (_) => {
              'v': 1, 'dialogs': <Object?>[],
              'author': {
                'open': true, 'accepts': false, 'why': 'muted',
                'messages': [
                  {
                    'id': 'm', 'at': 1798250000, 'from': 'team', 'text': 'hi!',
                    'button': {'label': 'site', 'url': 'https://example.com'},
                  },
                ],
              },
            };
        b.clock = b.clock.add(const Duration(minutes: 11));
        b.chat.appShown(true);
        await Bench.until(() => b.chat.letters.unseen);
      });
      await settled(tester, b);
      await tester.pumpAndSettle();
      await sees(tester, dots(), findsOneWidget);
      await tap(tester, find.text('L×Box'));
      await sees(tester, find.text('hi!'), findsOneWidget);
      await sees(tester, find.text('site'), findsOneWidget);
      await sees(tester, dots(), findsOneWidget);
      await sees(tester, find.text('You cannot write from this device'), findsOneWidget);
      expect(b.chat.letters.draft, 'half');
      await tap(tester, find.byType(BackButtonIcon));
      await sees(tester, dots(), findsNothing);
      // Следом ещё одно: точка только у него.
      await tester.runAsync(() async {
        b.onPoll = (_) => {
              'v': 1, 'dialogs': <Object?>[],
              'author': {
                'open': true,
                'messages': [
                  for (final id in ['m', 'n'])
                    {'id': id, 'at': 1798250000, 'from': 'team', 'text': 't-$id'},
                ],
              },
            };
        b.clock = b.clock.add(const Duration(minutes: 11));
        b.chat.appShown(true);
        await Bench.until(() => b.chat.letters.unseen);
      });
      await settled(tester, b);
      await tester.pumpAndSettle();
      await tap(tester, find.text('L×Box'));
      await sees(tester, find.text('hi!'), findsOneWidget);
      await sees(tester, find.text('t-n'), findsOneWidget);
      await sees(tester, dots(), findsOneWidget);
      await tap(tester, find.byType(BackButtonIcon));
      await sees(tester, dots(), findsNothing);
      b.chat.appShown(false);
    });

    for (final lang in ['en', 'ru']) {
      testWidgets('узкий экран и крупный шрифт: $lang', (tester) async {
        await start(tester, [for (var i = 0; i < 9; i++) _m('$i')],
            read: ['0', '1', '2', '3', '4', '5', '6', '7'],
            up: 3, lang: lang, font: 1.3);
        await tap(tester, find.text('CHATS'));
        await tap(tester, find.text('L×Box'));
        // Открыт на последнем, хотя всё не помещается.
        await sees(tester, find.text(lang == 'ru' ? 'текст 8' : 'body 8'), findsOneWidget);
        await sees(tester, find.text(lang == 'ru' ? 'текст 0' : 'body 0'), findsNothing);
        await tap(tester, find.text(lang == 'ru' ? 'Написать' : 'Write'));
        await sees(tester, find.byType(AlertDialog), findsOneWidget);
        await tap(tester, find.text(lang == 'ru' ? 'Согласен' : 'I agree'));
        b.onLetter = (_) => null;
        await tester.enterText(find.byType(TextField), 'слово ' * 40);
        await tap(tester, find.byIcon(Icons.send));
        await sees(tester, find.text(lang == 'ru' ? 'Повторить' : 'Try again'),
            findsOneWidget);
      });
    }
  });
}
