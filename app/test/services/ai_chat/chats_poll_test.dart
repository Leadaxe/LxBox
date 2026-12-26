// 802 — «Чаты»: опрос сервера, сообщения команды, «Закончить разговор».
import 'dart:async';
import 'dart:convert';
import 'dart:io';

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
    await b.quiet();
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

    Future<void> show([Duration after = Duration.zero]) async {
      b.clock = b.clock.add(after);
      b.chat.appShown(false);
      b.chat.appShown(true);
      await b.quiet();
    }

    /// Закрыть приложение и открыть через [after].
    Future<void> launch(Duration after) async {
      b.clock = b.clock.add(after);
      await b.restart();
      await show();
    }

    test('всё закончено: при запуске, но не чаще раза в два часа, и раз в '
        'сутки; срок называет сервер', () async {
      await b.on();
      await b.talk('one');
      b.chat.finish();
      await polled(1);
      await show();
      await show(const Duration(hours: 23));
      expect(b.polls, hasLength(1));
      await show(const Duration(hours: 1));
      expect(b.polls, hasLength(2), reason: 'сутки');
      expect(b.polls.last, {'v': 1, 'auth': 'Bearer ${'t' * 43}'},
          reason: 'номеров разговоров в запросе нет');
      await launch(const Duration(hours: 1));
      expect(b.polls, hasLength(2), reason: 'два часа не прошли');
      await launch(const Duration(hours: 1));
      expect(b.polls, hasLength(3));
      await show(const Duration(hours: 3));
      expect(b.polls, hasLength(3), reason: 'запуск тот же');
      b.onPoll = (_) => {...reply([]), 'rest_s': 8 * 3600};
      await launch(const Duration(days: 40)); // предела в 30 дней нет
      expect(b.polls, hasLength(4));
      await show(const Duration(hours: 8));
      expect(b.polls, hasLength(5));
      // Удалены все разговоры — всё равно спрашивает.
      b.chat.deleteChat(b.line('one').id);
      await launch(const Duration(hours: 3));
      expect(b.polls, hasLength(6));
    });

    test('чатом не пользовались или выключили — ноль запросов', () async {
      await b.chat.load();
      await launch(const Duration(days: 2));
      expect(b.polls, isEmpty);
      await b.on();
      await b.restart();
      await b.talk('one');
      expect(await b.chat.turnOff(), isTrue);
      final n = b.polls.length;
      await launch(const Duration(days: 2));
      await show(const Duration(days: 2));
      expect(b.polls, hasLength(n));
    });

    test('сервер ничего не помнит: на телефоне всё цело, опрос раз в сутки, '
        'слова — снова часто', () async {
      await b.on();
      await b.talk('one');
      for (final (i, r) in [
        reply([]),
        {'v': 1, 'error': {'code': 'code_required', 'message': 'x'}},
      ].indexed) {
        b.onPoll = (_) => r;
        await show(const Duration(days: 1, minutes: 1));
        expect(b.polls, hasLength(i + 1));
        expect([b.chat.active, b.chat.closed, b.line('one').finished],
            [true, false, false]);
        await show(const Duration(hours: 5));
        expect(b.polls, hasLength(i + 1));
      }
      b.replies['one'] = [Bench.says('ok')];
      await b.chat.send('more');
      expect(await b.nextPoll(), 10);
      await show(const Duration(minutes: 10));
      expect(b.polls, hasLength(3));
    });

    test('не дошло: один повтор после подключения к VPN; остановлен — нет; '
        'свёрнуто — ждёт возврата', () async {
      Future<void> wait() =>
          Future<void>.delayed(const Duration(milliseconds: 500));
      // Свернуть успевают раньше повтора и на занятой машине.
      b.pollAfterVpn = const Duration(milliseconds: 250);
      await b.on();
      await b.talk('one');
      b.chat.finish();
      await polled(1);
      final good = b.onPoll;
      b.chat.vpnConnected();
      await wait();
      expect(b.polls, hasLength(1), reason: 'прошлый дошёл');
      b.onPoll = (_) => null;
      await launch(const Duration(hours: 3));
      expect(b.polls, hasLength(2));
      b.chat.vpnConnected();
      b.chat.vpnStopped();
      await wait();
      expect(b.polls, hasLength(2));
      b.chat.vpnConnected();
      await polled(3);
      expect(b.polls, hasLength(3));
      b.chat.vpnConnected();
      await wait();
      expect(b.polls, hasLength(3), reason: 'повтор один');
      // Подключился раньше, чем запрос оборвался; приложение свернули.
      b.clock = b.clock.add(const Duration(hours: 3));
      await b.restart();
      b.chat.vpnConnected();
      b.chat.appShown(true);
      await Bench.until(() => b.polls.length >= 4);
      b.chat.appShown(false);
      expect(b.polls, hasLength(4));
      await wait();
      expect(b.polls, hasLength(4));
      b.onPoll = good;
      await show();
      expect(b.polls, hasLength(5));
      await show(const Duration(hours: 3));
      expect(b.polls, hasLength(5));
    });

    test('не дошло, а VPN подключён давно: один повтор через тот же срок',
        () async {
      Future<void> wait() =>
          Future<void>.delayed(const Duration(milliseconds: 70));
      await b.on();
      await b.talk('one');
      b.chat.finish();
      await polled(1);
      b.onPoll = (_) => null;
      b.clock = b.clock.add(const Duration(hours: 3));
      await b.restart();
      b.chat.vpnConnected();
      await wait();
      expect(b.polls, hasLength(1), reason: 'приложение ещё не на экране');
      await show();
      await polled(3);
      expect(b.polls, hasLength(3));
      await wait();
      expect(b.polls, hasLength(3), reason: 'повтор один');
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

  group('чего нет на телефоне', () {
    List<TeamLetter> letters() =>
        b.chat.letters.lines.whereType<TeamLetter>().toList();
    Future<void> hear(List<Map<String, Object?>> dialogs) async {
      b.onPoll = (_) => reply(dialogs);
      b.clock = b.clock.add(const Duration(days: 2));
      final n = b.polls.length;
      b.chat.appShown(false);
      b.chat.appShown(true);
      await polled(n + 1);
    }

    test('команда написала в законченный: сообщение и точка, а он закончен и '
        'частого опроса нет', () async {
      await b.on();
      await b.talk('one');
      b.chat.markSeen();
      b.chat.finish();
      await polled(1);
      await hear([
        {
          'conversation': b.serverId('one'), 'state': 'finished',
          'messages': [message('m1', 'Fixed')],
        },
      ]);
      expect([b.line('one').unseen, b.line('one').finished], [true, true]);
      b.clock = b.clock.add(const Duration(hours: 3));
      b.chat.appShown(true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(b.polls, hasLength(2));
    });

    test('разговор удалён: показано в «L×Box» с пометкой, один раз; без '
        'сообщений — пропущен', () async {
      await b.on();
      await b.talk('one');
      final id = b.serverId('one');
      final answer = {
        'conversation': id, 'state': 'finished',
        'about': 'YouTube does not…', 'started': 1798190000,
        'messages': [message('m1', 'Found it')],
      };
      await hear([answer]); // прочитано в самом разговоре
      expect(messages(), hasLength(1));
      b.chat.deleteChat(b.line('one').id);
      await b.restart();
      await hear([answer]);
      expect([letters(), b.chat.letters.unseen], [isEmpty, false]);
      await hear([
        {...answer, 'messages': [message('m1', 'Found it'), message('m2', 'Done')]},
        {'conversation': 'c_none', 'state': 'open'},
        {'conversation': 'c_bare', 'state': 'finished',
          'messages': [message('m3', 'Bare')]},
      ]);
      expect([for (final l in letters()) l.entry.text], ['Done', 'Bare']);
      expect([letters().first.about, letters().last.started],
          ['YouTube does not…', null]);
      expect(letters().first.started,
          DateTime.fromMillisecondsSinceEpoch(1798190000000));
      expect([b.chat.letters.unseen, b.chat.letters.agreed], [true, false]);
      await b.restart();
      await hear([
        {...answer, 'messages': [message('m2', 'Done')]},
      ]);
      expect(letters(), hasLength(2));
    });

    test('разговор с прежним промокодом: сообщение в нём самом, писать нельзя; '
        'ключ прежний', () async {
      await b.on();
      await b.talk('one');
      b.chat.markSeen();
      b.onPoll = (_) => {
            'v': 1, 'error': {'code': 'code_revoked', 'message': 'gone'},
          };
      b.clock = b.clock.add(const Duration(hours: 1));
      b.chat.appShown(true);
      await polled(1);
      await Bench.until(() => b.chat.closed);
      String token() => (jsonDecode(b.store.file.readAsStringSync())
          as Map)['token'] as String;
      expect(token(), 't' * 43);
      // Доступа нет, а в разговор написали.
      final to = {'conversation': b.serverId('one'), 'state': 'finished'};
      await hear([
        {...to, 'messages': [message('m1', 'Fixed')]},
      ]);
      expect([b.line('one').unseen, b.line('one').readOnly, letters()],
          [true, AiReadOnly.code, isEmpty]);
      b.replies['?'] = [Bench.says('hi')];
      await b.chat.activate('new1code2new3');
      await b.calm();
      expect(token(), 't' * 43);
      await hear([
        {...to, 'messages': [message('m1', 'Fixed'), message('m2', 'More')]},
      ]);
      await b.chat.openChat(b.line('one').id);
      expect([for (final m in messages()) m.text], ['Fixed', 'More']);
      expect([b.line('one').readOnly, b.line('one').finished, letters()],
          [AiReadOnly.code, false, isEmpty]);
    });

    test('удалили незаконченный: закрытие уходит с ближайшим опросом, и после '
        'обрыва; спящий — тоже', () async {
      await b.on();
      await b.talk('one');
      await b.talk('two');
      b.chat.markSeen();
      final ids = [b.serverId('one'), b.serverId('two')];
      await b.restart();
      for (final t in ['one', 'two']) {
        b.chat.deleteChat(b.line(t).id);
      }
      await b.chat.saved;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final good = b.onPoll;
      b.onPoll = (_) => null;
      b.clock = b.clock.add(const Duration(days: 2));
      b.chat.appShown(true);
      await polled(1);
      await b.restart();
      b.onPoll = good;
      b.clock = b.clock.add(const Duration(days: 2));
      b.chat.appShown(true);
      await polled(2);
      for (final p in b.polls) {
        expect(p['finish'], unorderedEquals([
          for (final id in ids) {'conversation': id, 'seq': 1},
        ]));
      }
      b.clock = b.clock.add(const Duration(days: 2));
      b.chat.appShown(true);
      await polled(3);
      expect(b.polls.last.containsKey('finish'), isFalse);
    });

    test('показанное из файлов разговоров переходит в общий список; старше 60 '
        'дней забывается', () async {
      await b.on();
      await b.talk('one');
      await b.chat.saved;
      final f = File('${b.dir.path}/chats/${b.line('one').id}.json');
      final j = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      f.writeAsStringSync(jsonEncode({...j, 'shown': ['m1']}));
      final s = jsonDecode(b.store.file.readAsStringSync()) as Map
        ..remove('shown');
      b.store.file.writeAsStringSync(jsonEncode(s));
      await b.restart();
      Map shown() =>
          (jsonDecode(b.store.file.readAsStringSync()) as Map)['shown'] as Map;
      expect(shown().keys, ['m1']);
      final to = {'conversation': b.serverId('one'), 'state': 'open'};
      await hear([
        {...to, 'messages': [message('m1', 'old'), message('m2', 'new')]},
      ]);
      expect([for (final m in messages()) m.text], ['new']);
      b.clock = b.clock.add(const Duration(days: 59));
      await hear([
        {...to, 'messages': [message('m3', 'newer')]},
      ]);
      expect(shown().keys, ['m3']);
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
      await polled(3); // запуск
      expect(b.polls.last.containsKey('finish'), isFalse);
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
