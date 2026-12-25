// 802 — «Чаты»: опрос сервера, сообщения команды, «Закончить разговор».
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/ai_chat/chat_controller.dart';

import '../../contract_paths.dart';
import 'chats_bench.dart';

void main() {
  setUpAll(loadTestRegistry);
  late Bench b;
  setUp(() async => b = await bench());

  Map<String, Object?> reply(List<Map<String, Object?>> dialogs) => {
        'v': 1, 'dialogs': dialogs, 'next_s': [600, 1800, 7200], 'spread_s': 0,
      };
  Map<String, Object?> message(String id, String text,
          {String from = 'team', Object? button}) =>
      {
        'id': id, 'at': 1798230000, 'from': from, 'text': text,
        'button': ?button,
      };

  /// Дать прошедшему сроку сработать.
  Future<void> polled(int n) async {
    await Bench.until(() => b.polls.length >= n, 'опрос $n');
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await b.chat.saved;
  }

  List<AiMessageEntry> messages() =>
      b.chat.entries.whereType<AiMessageEntry>().toList();

  group('сроки', () {
    test('10 минут, 30, дальше по два часа; слова и ответ — снова с первого',
        () async {
      await b.on();
      await b.talk('one');
      b.clock = b.clock.subtract(const Duration(minutes: 1));
      b.chat.appShown(true);
      expect(await b.nextPoll(), 10);
      expect(b.polls, isEmpty, reason: 'срок ещё не прошёл');
      for (final (i, wait) in [10, 30, 120, 120].indexed) {
        expect(await b.nextPoll(), wait);
        b.clock = b.clock.add(Duration(minutes: wait));
        b.chat.appShown(true);
        await polled(i + 1);
      }
      expect(b.polls, hasLength(4));
      expect(b.polls.last, {'v': 1, 'auth': 'Bearer ${'t' * 43}'});
      b.replies['one'] = [Bench.says('ok')];
      await b.chat.send('more');
      expect(await b.nextPoll(), 10);
    });

    test('пришло новое — снова 10 минут; числа берёт из последнего ответа',
        () async {
      await b.on();
      await b.talk('one');
      b.onPoll = (_) => {
            'v': 1,
            'dialogs': [
              {
                'conversation': b.serverId('one'), 'state': 'open',
                'messages': [message('m1', 'hi')],
              },
            ],
            'next_s': [300, 900],
            'spread_s': 0,
          };
      b.clock = b.clock.add(const Duration(minutes: 10));
      b.chat.appShown(true);
      await polled(1);
      expect(await b.nextPoll(), 5);
      b.clock = b.clock.add(const Duration(minutes: 5));
      b.chat.appShown(true);
      await polled(2);
      expect(await b.nextPoll(), 15, reason: 'то же сообщение — не новое');
      await b.restart();
      expect(b.savedPoll['next_s'], [300, 900]);
    });

    test('таймер спрашивает сам; свёрнутое приложение — нет', () async {
      await b.on();
      await b.talk('one');
      Future<void> soon() async {
        b.clock = DateTime.fromMillisecondsSinceEpoch(
            b.savedPoll['next'] as int).subtract(const Duration(milliseconds: 40));
      }

      await b.chat.saved;
      await soon();
      b.chat.appShown(true);
      b.chat.appShown(false);
      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(b.polls, isEmpty);
      b.chat.appShown(true);
      await polled(1);
    });

    test('срок прошёл, пока приложение было закрыто: спрашивает на запуске, '
        'но только когда оно на экране', () async {
      await b.on();
      await b.talk('one');
      b.clock = b.clock.add(const Duration(hours: 5));
      await b.restart();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(b.polls, isEmpty);
      b.chat.appShown(true);
      await polled(1);
    });

    test('часы перевели назад: ждёт не дольше самого длинного срока', () async {
      await b.on();
      await b.talk('one');
      b.clock = b.clock.subtract(const Duration(days: 400));
      b.chat.appShown(true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(b.polls, isEmpty);
    });

    test('нет открытых — ноль запросов', () async {
      await b.on();
      b.chat.appShown(true); // ни одного разговора
      await b.talk('one');
      b.chat.finish();
      await polled(1);
      b.clock = b.clock.add(const Duration(days: 1));
      b.chat.appShown(true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(b.polls, hasLength(1));
      // Старше тридцати дней — тоже не открыт.
      await b.talk('two');
      b.clock = b.clock.add(const Duration(days: 31));
      b.chat.appShown(true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(b.polls, hasLength(1));
    });

    test('ошибка, обрыв и сервер без опроса — молча до следующего срока',
        () async {
      await b.on();
      await b.talk('one');
      b.chat.markSeen();
      for (final (i, r) in <Map<String, Object?>?>[
        null,
        {'ok': false},
        {'v': 1, 'error': {'code': 'bad_request', 'message': 'x'}},
        {'v': 1, 'error': {'code': 'budget_exhausted', 'message': 'x'}},
      ].indexed) {
        b.onPoll = (_) => r;
        b.clock = b.clock.add(const Duration(hours: 3));
        b.chat.appShown(true);
        await polled(i + 1);
        expect(await b.nextPoll(), greaterThanOrEqualTo(10));
      }
      // Прибавилась только просьба об оценке: прошло полчаса.
      expect(b.chat.entries.whereType<AiNoticeEntry>(), isEmpty);
      expect(b.line('one').answered, isFalse);
      expect(b.chat.canWrite, isTrue);
    });

    test('напрямую не дошло — через ретранслятор', () async {
      await b.on();
      await b.talk('one');
      b
        ..relayOnly = true
        ..onPoll = (_) => reply([
              {
                'conversation': b.serverId('one'), 'state': 'open',
                'messages': [message('m1', 'by relay')],
              },
            ]);
      b.clock = b.clock.add(const Duration(hours: 1));
      b.chat.appShown(true);
      await polled(1);
      await Bench.until(() => messages().isNotEmpty);
      expect(b.polls.single, {'v': 1, 'relay': true});
    });

    test('идёт шаг модели: опрос его не отменяет', () async {
      await b.on();
      final hold = Completer<void>();
      b.onChat = (_) => hold.future;
      b.replies['one'] = [Bench.says('late')];
      final going = b.chat.send('one');
      await Bench.until(() => b.sent.isNotEmpty);
      b.clock = b.clock.add(const Duration(hours: 1));
      b.chat.appShown(true);
      await polled(1);
      expect(b.chat.busy, isTrue);
      hold.complete();
      await going;
      expect(b.answers, ['late']);
    });

    test('код отозван: как в обычном шаге', () async {
      await b.on();
      await b.talk('one');
      b.onPoll = (_) => {
            'v': 1, 'error': {'code': 'code_revoked', 'message': 'gone'},
          };
      b.clock = b.clock.add(const Duration(hours: 1));
      b.chat.appShown(true);
      await polled(1);
      await Bench.until(() => b.chat.closed);
      expect([b.chat.active, b.has(AiNoticeKind.revoked)], [false, true]);
      expect(b.titles, ['one']);
      b.clock = b.clock.add(const Duration(hours: 5));
      b.chat.appShown(true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(b.polls, hasLength(1));
    });
  });

  group('сообщения', () {
    test('в неоткрытый разговор: один раз, и после перезапуска; разговор '
        'наверху и непрочитан', () async {
      await b.on();
      final one = await b.talk('one');
      await b.talk('two');
      b.chat.markSeen();
      await b.chat.openChat(one);
      b.chat.markSeen();
      await b.chat.openChat(b.line('two').id);
      b.onPoll = (_) => reply([
            {
              'conversation': b.serverId('one'), 'state': 'open',
              'messages': [message('m1', 'Found it'), message('m2', 'Fixed')],
            },
            {'conversation': 'c_deleted', 'state': 'open',
             'messages': [message('m3', 'nobody')]},
          ]);
      b.clock = b.clock.add(const Duration(hours: 1));
      await b.restart(); // оба спят
      b.chat.appShown(true);
      await polled(1);
      await Bench.until(() => b.line('one').unseen);
      expect(b.titles, ['one', 'two']);
      expect([b.line('one').answered, b.line('two').answered], [true, false]);
      await b.chat.openChat(one);
      expect([for (final m in messages()) m.text], ['Found it', 'Fixed']);
      b.chat.markSeen();
      b.clock = b.clock.add(const Duration(hours: 3));
      await b.restart();
      b.chat.appShown(true);
      await polled(2);
      await b.chat.openChat(one);
      expect(messages(), hasLength(2));
      expect(b.line('one').answered, isFalse);
    });

    test('подпись, ссылки и кнопка', () async {
      await b.on();
      await b.talk('one');
      Map<String, Object?> button(String url) => {'label': 'Go', 'url': url};
      b.onPoll = (_) => reply([
            {
              'conversation': b.serverId('one'), 'state': 'open',
              'messages': [
                message('1', 'a', from: 'assistant'),
                message('2', 'b', from: 'robot'),
                message('3', 'See [DNS](lxbox://route:dns) or '
                    '[site](https://example.com)',
                    button: button('https://example.com/x')),
                message('4', 'd', button: button('lxbox://route:routing')),
                for (final (i, url) in [
                  'http://example.com', 'lxbox://nope:1', 'javascript:x', '',
                ].indexed)
                  message('bad$i', 'e', button: button(url)),
                {'id': 5, 'text': 'нет номера'},
              ],
            },
          ]);
      b.clock = b.clock.add(const Duration(hours: 1));
      b.chat.appShown(true);
      await polled(1);
      await Bench.until(() => messages().isNotEmpty);
      final m = messages();
      expect(m, hasLength(8));
      expect([for (final x in m.take(3)) x.team], [false, true, true]);
      expect(m[2].text, 'See DNS or site (https://example.com)');
      expect(m[2].opens.single.action.payload, 'dns');
      expect(m[2].button!.url, 'https://example.com/x');
      expect(m[3].button!.action!.payload, 'routing');
      expect([for (final x in m.skip(4)) x.button], everyElement(isNull));
      expect(m[0].at, DateTime.fromMillisecondsSinceEpoch(1798230000000));
    });
  });

  test('непрочитанный ответ остаётся ответом и под просьбой об оценке',
      () async {
    await b.on();
    await b.talk('one');
    b.clock = b.clock.add(const Duration(minutes: 40));
    b.chat.checkTimers();
    expect(b.chat.entries.last, isA<AiRatingEntry>());
    expect(b.line('one').answered, isTrue);
  });

  group('«Закончить»', () {
    test('уходит сразу, с номером последнего шага; новое сообщение открывает',
        () async {
      await b.on();
      await b.talk('one');
      expect(b.chat.canFinish, isTrue);
      b.chat.finish();
      expect([b.chat.finished, b.chat.canFinish], [true, false]);
      await polled(1);
      expect(b.polls.single['finish'], [
        {'conversation': b.serverId('one'), 'seq': 1},
      ]);
      await b.restart();
      expect(b.line('one').finished, isTrue);
      b.replies['one'] = [Bench.says('ok')];
      await b.chat.send('again');
      expect(b.chat.finished, isFalse);
      b.clock = b.clock.add(const Duration(hours: 1));
      b.chat.appShown(true);
      await polled(2);
      expect(b.polls.last.containsKey('finish'), isFalse);
    });

    test('без сети: уходит со следующим опросом, и после перезапуска',
        () async {
      await b.on();
      await b.talk('one');
      b.onPoll = (_) => null;
      b.chat.finish();
      await polled(1);
      await b.restart();
      b.onPoll = (_) => reply([
            {'conversation': b.serverId('one'), 'state': 'finished', 'by': 'person'},
          ]);
      b.clock = b.clock.add(const Duration(hours: 1));
      b.chat.appShown(true);
      await polled(2);
      expect(b.polls.last['finish'], b.polls.first['finish']);
      await b.chat.saved;
      // Сервер знает — больше не шлём, открытых нет.
      await b.restart();
      b.clock = b.clock.add(const Duration(hours: 5));
      b.chat.appShown(true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(b.polls, hasLength(2));
    });

    test('закрытие не ушло, а человек написал: выброшено', () async {
      await b.on();
      await b.talk('one');
      b.onPoll = (_) => null;
      b.chat.finish();
      await polled(1);
      b.replies['one'] = [Bench.says('ok')];
      await b.chat.send('wait');
      b.clock = b.clock.add(const Duration(hours: 1));
      b.chat.appShown(true);
      await polled(2);
      expect(b.polls.last.containsKey('finish'), isFalse);
    });

    test('гонка: написал, пока закрытие в пути, — разговор открыт', () async {
      await b.on();
      await b.talk('one');
      final hold = Completer<void>();
      b.onPoll = (_) async {
        await hold.future;
        return reply([
          {'conversation': b.serverId('one'), 'state': 'finished', 'by': 'person'},
        ]);
      };
      b.chat.finish();
      await Bench.until(() => b.polls.isNotEmpty);
      b.replies['one'] = [Bench.says('ok')];
      await b.chat.send('wait');
      hold.complete();
      await polled(1);
      expect(b.chat.finished, isFalse);
    });

    test('слово сервера главнее: закрыл и снова открыл; незнакомое by', () async {
      await b.on();
      await b.talk('one');
      for (final (i, (state, by)) in [
        ('finished', 'silence'), ('open', null), ('finished', 'robot'),
      ].indexed) {
        b.onPoll = (_) => reply([
              {'conversation': b.serverId('one'), 'state': state, 'by': ?by},
            ]);
        if (b.chat.finished) {
          // Закрытый сам не спрашивает: рядом открытый.
          await b.talk('two$i');
          await b.chat.openChat(b.line('one').id);
        }
        b.clock = b.clock.add(const Duration(hours: 3));
        b.chat.appShown(true);
        await polled(i + 1);
        expect(b.chat.finished, state == 'finished', reason: '$state $by');
      }
    });

    test('недоступно, пока помощник работает и пока ждёт карточка', () async {
      await b.on();
      final hold = Completer<void>();
      b.onChat = (_) => hold.future;
      b.replies['one'] = [Bench.runs('r', [Bench.del])];
      final going = b.chat.send('one');
      await Bench.until(() => b.sent.isNotEmpty);
      expect(b.chat.canFinish, isFalse);
      hold.complete();
      await going;
      expect([b.line('one').waits, b.chat.canFinish], [true, false]);
      b.chat.finish();
      expect(b.chat.finished, isFalse);
    });

    test('👍 заканчивает, 👎 — нет', () async {
      await b.on();
      for (final good in [true, false]) {
        await b.talk('t$good', [
          Bench.says('ok'),
          {'items': <Object?>[], 'done': true},
        ]);
        b.clock = b.clock.add(const Duration(minutes: 31));
        b.chat.checkTimers();
        final card = b.chat.entries.last as AiRatingEntry;
        expect(await b.chat.rate(card, good: good), isTrue);
        expect(b.chat.finished, good);
      }
    });

    test('из списка, разговор ещё не прочитан', () async {
      await b.on();
      await b.talk('one');
      b.chat.markSeen();
      await b.talk('two');
      b.clock = b.clock.add(const Duration(hours: 2));
      await b.restart();
      await b.chat.finishChat(b.line('one').id);
      await polled(1);
      expect(b.polls.single['finish'], [
        {'conversation': b.serverId('one'), 'seq': 1},
      ]);
      expect([b.line('one').finished, b.line('two').finished], [true, false]);
    });
  });
}
