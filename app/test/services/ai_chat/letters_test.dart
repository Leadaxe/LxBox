// 802 — письма в чат «L×Box»: согласие и статистика, повтор теми же словами,
// переписанное, выключенная связь, ответы в общем опросе, общий ключ с AI-чатом.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/ai_chat/chat_controller.dart';
import 'package:lxbox/services/ai_chat/letter_details.dart';
import 'package:lxbox/services/app_log.dart';

import '../../contract_paths.dart';
import 'chats_bench.dart';

void main() {
  setUpAll(loadTestRegistry);
  late Bench b;
  setUp(() async => b = await bench());

  AiLetters letters() => b.chat.letters;
  List<MyLetter> mine() => letters().lines.whereType<MyLetter>().toList();
  List<String> team() => [
        for (final l in letters().lines)
          if (l is TeamLetter) l.entry.text,
      ];
  Map state() => jsonDecode(b.store.file.readAsStringSync()) as Map;
  File file() => File('${b.dir.path}/author.json');
  Map<String, Object?> err(String code) => {
        'v': 1, 'error': {'code': code, 'message': 'words of $code'},
      };
  Map<String, Object?> poll(Object? author, [Map<String, Object?>? more]) => {
        'v': 1, 'dialogs': <Object?>[], 'author': ?author,
        'next_s': [600, 1800, 7200], 'spread_s': 0, ...?more,
      };
  Map<String, Object?> msg(String id, String text) =>
      {'id': id, 'at': 1798250000, 'from': 'team', 'text': text};

  Future<void> calm() async {
    await b.quiet();
  }

  /// Согласие дано, письмо [text] ушло; AI-чата нет.
  Future<void> wrote([String text = 'hello']) async {
    await b.chat.load();
    await letters().agree();
    await letters().send(text);
    await calm();
  }

  /// Приложение свернули и открыли снова через [away].
  Future<void> reopen(Duration away) async {
    b.chat.appShown(false);
    b.clock = b.clock.add(away);
    b.chat.appShown(true);
    await calm();
  }

  test('без согласия к серверу не обращаются; «Написать» спрашивает без ключа',
      () async {
    await b.on(); // AI-чат включён, ключ есть
    b.chat.appShown(true);
    await calm();
    await letters().opened();
    await letters().send('hi');
    expect([b.letters.length, mine().length], [0, 0]);
    expect(await letters().mayWrite(), isTrue);
    expect([b.letters.single['check'], b.letters.single['auth']], [true, null]);
    expect([letters().agreed, b.stats], [false, false],
        reason: '«Отмена» ничего не меняет');
    await letters().agree();
    expect([letters().agreed, b.stats], [true, true]);
    await b.restart();
    expect(letters().agreed, isTrue);
  });

  test('с письмом уходят телефон и сводка без номера и дат', () async {
    b.details = letterDetails(device: {
      'manufacturer': 'Google', 'model': 'Pixel 8', 'android_version': '16',
      'sdk_int': 36, 'device': 'shiba', 'abi': 'arm64-v8a', //
      'core_version': '', 'network_type': 'wifi',
      'is_ignoring_battery_optimizations': false,
    }, stats: {
      'p': 'm', 'id': 'secret', 're': 1, 'ch': 'github', 'region': 'DE', 'inst': '2026-12-01',
      'from': '2026-12-26', 'to': '2026-12-26', 'days': 1, 'act': '1', //
      'active_days': 1, 'f': {'600': 11},
    });
    await wrote();
    expect(b.letters.single['device'], {
      'manufacturer': 'Google', 'model': 'Pixel 8', 'android_version': '16',
      'abi': 'arm64-v8a', 'network_type': 'wifi', //
      'is_ignoring_battery_optimizations': false,
    });
    expect(b.letters.single['stats'], {
      'ch': 'github', 'days': 1, 'active_days': 1, //
      'f': {'600': 11},
    });
  });

  test('узнать ничего не удалось: письмо уходит без них', () async {
    b.details = await readLetterDetails(); // в тесте платформы нет
    expect(b.details.containsKey('device'), isFalse);
    await wrote();
    expect(b.letters.single['text'], 'hello');
    expect(b.letters.single.containsKey('device'), isFalse);
  });

  test('связь выключена или устройство заглушено: до согласия — строка до '
      'следующего открытия, нет ответа — писать можно', () async {
    await b.chat.load();
    for (final (why, c) in [
      ('off', LettersClosed.off), ('muted', LettersClosed.muted),
      ('moon', LettersClosed.off),
    ]) {
      b.onLetter = (_) => {'v': 1, 'accepts': false, 'why': why};
      expect(await letters().mayWrite(), isFalse);
      expect(letters().closed, c);
      final n = b.letters.length;
      await letters().opened();
      expect([letters().closed, b.letters.length], [null, n]);
    }
    b.onLetter = (_) => null;
    expect(await letters().mayWrite(), isTrue);
  });

  test('письмо: номер, слова, ключ устройства; подтверждение переживает '
      'перезапуск', () async {
    await wrote('  hello  ');
    final l = b.letters.single;
    expect([l['v'], l['text'], (l['app'] as Map)['platform']],
        [1, 'hello', 'android']);
    expect(l['id'], matches(RegExp(r'^a_[a-z0-9]{8,40}$')));
    expect(l['auth'], 'Bearer ${state()['token']}');
    expect(state()['active'], isFalse, reason: 'AI-чат этим не включается');
    await b.restart();
    expect([mine().single.text, mine().single.sent], ['hello', true]);
    expect(b.letters, hasLength(1));
    expect((jsonDecode(file().readAsStringSync()) as Map)['head']['kind'],
        'author');
  });

  test('обрыв и перезапуск: повтор тем же номером, порядок писем прежний',
      () async {
    b.onLetter = (_) => null;
    await wrote('one');
    expect([mine().single.sent, letters().isSending(mine().single)],
        [false, false]);
    await b.restart();
    await calm();
    expect(b.letters, hasLength(1), reason: 'сам не повторяет');
    final id = b.letters.single['id'];
    b.onLetter = (x) => {'v': 1, 'ok': true, 'id': x['id'], 'at': 1};
    await letters().send('two');
    expect([for (final x in b.letters) x['text']], ['one', 'one', 'two']);
    expect(b.letters[1]['id'], id);
    expect([for (final l in mine()) l.sent], [true, true]);
  });

  test('второе письмо, пока первое в пути, ждёт его', () async {
    final hold = Completer<void>();
    b.onLetter = (x) async {
      await hold.future;
      return {'v': 1, 'ok': true, 'id': x['id'], 'at': 1};
    };
    await b.chat.load();
    await letters().agree();
    final going = letters().send('one');
    await Bench.until(() => b.letters.length == 1);
    await letters().send('two');
    expect([b.letters.length, for (final l in mine()) letters().isSending(l)],
        [1, true, true]);
    hold.complete();
    await going;
    expect([for (final x in b.letters) x['text']], ['one', 'two']);
  });

  test('прямого пути нет — ретранслятором', () async {
    b.relayOnly = true;
    await wrote();
    expect([b.letters.single['relay'], mine().single.sent], [true, true]);
  });

  test('переписано: отправленные слова и строка сервера, набранного нет и на '
      'диске', () async {
    b.onLetter = (x) => {
          'v': 1, 'ok': true, 'id': x['id'], 'at': 1, 'rewritten': true,
          'text': 'Please look', 'note': 'I had to rewrite',
        };
    AppLog.I.clear();
    await wrote('YOU FOOLS');
    expect([mine().single.text, mine().single.note],
        ['Please look', 'I had to rewrite']);
    for (final f in b.dir.listSync(recursive: true).whereType<File>()) {
      expect(f.readAsStringSync(), isNot(contains('FOOLS')), reason: f.path);
    }
    expect([for (final e in AppLog.I.entries) e.message].join(),
        isNot(anyOf(contains('FOOLS'), contains('Please look'))));
    await b.restart();
    expect(mine().single.note, 'I had to rewrite');
  });

  test('отказы: слова сервера; выключенная связь убирает поле, письмо ждёт; '
      'негодное не держит следующих', () async {
    b.onLetter = (_) => err('rate_limited');
    await wrote('one');
    expect([mine().single.error, letters().closed],
        ['words of rate_limited', null]);
    b.onLetter = (_) => err('feedback_off');
    await letters().retry();
    expect(letters().closed, LettersClosed.off);
    b.onLetter = (_) => err('author_blocked');
    // Включили: поле возвращается без перезапуска.
    b.onLetter = (x) => x['check'] == true
        ? {'v': 1, 'accepts': true}
        : x['text'] == 'one'
            ? err('bad_request')
            : {'v': 1, 'ok': true, 'id': x['id'], 'at': 1};
    b.clock = b.clock.add(const Duration(minutes: 11));
    await letters().opened();
    expect(letters().closed, isNull);
    await letters().send('two');
    expect([for (final l in mine()) l.sent], [false, true]);
    final n = b.letters.length;
    await letters().opened();
    expect(b.letters, hasLength(n), reason: 'не чаще раза в 10 минут');
  });

  group('ответы', () {
    test('приходят один раз, ставят точку; без AI-чата, `chat` в ответе — не '
        'отказ', () async {
      b.onPoll = (_) => poll(
          {'open': true, 'messages': [msg('m1', 'thanks')]},
          {'chat': 'code_required'});
      b.chat.appShown(true);
      await wrote();
      expect(b.polls, isEmpty, reason: 'срок с первого числа');
      expect(await b.nextPoll(), 10);
      await reopen(const Duration(minutes: 10));
      expect(b.polls.single['auth'], 'Bearer ${state()['token']}');
      expect([team(), letters().unseen, b.chat.closed],
          [['thanks'], true, false]);
      letters().markSeen();
      await b.restart();
      await reopen(const Duration(minutes: 10));
      expect(b.polls, hasLength(2));
      expect([team(), letters().unseen], [['thanks'], false]);
    });

    test('ждать нечего: раз в сутки; он написал первым — опрос снова частый',
        () async {
      b.onPoll = (_) => poll({'open': false, 'messages': <Object?>[]});
      await wrote();
      await reopen(const Duration(minutes: 11));
      expect(b.polls, hasLength(1));
      await reopen(const Duration(hours: 23));
      expect(b.polls, hasLength(1));
      await reopen(const Duration(days: 20));
      expect(b.polls, hasLength(2));
      // Он написал первым.
      b.onPoll = (_) => poll({'open': true, 'messages': [msg('m', 'news')]});
      await reopen(const Duration(days: 1));
      expect([team(), b.polls.length], [['news'], 3]);
      await reopen(const Duration(minutes: 11));
      expect(b.polls, hasLength(4), reason: 'опрос снова частый');
    });

    test('заглушённому и при выключенной связи ответы приходят', () async {
      await wrote();
      for (final (i, why) in ['off', 'muted'].indexed) {
        b.onPoll = (_) => poll({
              'open': false, 'accepts': false, 'why': why,
              'messages': [msg('m$i', why)],
            });
        await reopen(const Duration(days: 1));
        expect([letters().closed!.name, team().last, letters().unseen],
            [why, why, true]);
        letters().markSeen();
      }
    });

    for (final (name, answer) in [
      ('поля author нет', poll(null)),
      ('code_required', err('code_required')),
    ]) {
      test('прошло 30 дней ($name): раз в сутки, переписка цела; новое '
          'письмо — снова часто', () async {
        await wrote();
        b.onPoll = (_) => answer;
        await reopen(const Duration(days: 31));
        await reopen(const Duration(hours: 20));
        expect([b.polls.length, mine().length, b.chat.closed], [1, 1, false]);
        await reopen(const Duration(hours: 5));
        expect(b.polls, hasLength(2));
        await letters().send('again');
        await reopen(const Duration(minutes: 11));
        expect(b.polls, hasLength(3));
      });
    }
  });

  group('ключ устройства один', () {
    test('AI-чат включают после письма, выключают и включают: ключ тот же, '
        'разговоры стёрты, сообщение в стёртый — сюда', () async {
      await wrote();
      final key = state()['token'];
      b.replies['?'] = [Bench.says('hi'), Bench.says('hi')];
      await b.chat.activate('ab2c3d4e5fgh');
      await b.calm();
      await b.talk('one');
      final gone = b.serverId('one');
      final account = state()['account'];
      expect(state()['token'], key);
      expect(await b.chat.turnOff(), isTrue);
      await calm();
      expect([state()['token'], b.chat.active, b.chat.chats, mine().length],
          [key, false, isEmpty, 1]);
      await letters().send('still here');
      expect(b.letters.last['auth'], 'Bearer $key');
      await b.chat.activate('ab2c3d4e5fgh');
      await b.calm();
      await calm();
      expect(state()['token'], key);
      expect(state()['account'], isNot(account));
      expect([for (final (p, x) in b.others) if (p == '/v1/activate') x],
          everyElement(contains('$key')));
      b.onPoll = (_) => poll({'open': true, 'messages': [msg('m', 'yes')]}, {
            'dialogs': [
              {'conversation': gone, 'state': 'finished',
                'messages': [msg('x', 'lost')]},
              {'conversation': 'c_nobody', 'state': 'open'},
            ],
          });
      final talks = b.chat.chats.length;
      await reopen(const Duration(hours: 3));
      expect([team(), b.chat.chats.length, b.chat.closed],
          [['lost', 'yes'], talks, false]);
    });

    test('промокод отозван: чат закрыт, письма живут', () async {
      await b.on();
      await b.talk('one');
      await letters().agree();
      await letters().send('hello');
      final key = state()['token'];
      b.replies['one']!.add(Bench.fails('code_revoked'));
      await b.chat.send('more');
      await calm();
      expect([b.chat.active, b.chat.closed, state()['token']],
          [false, true, key]);
      b.onPoll = (_) => poll({'open': true, 'messages': [msg('m', 'yes')]},
          {'chat': 'code_revoked'});
      await reopen(const Duration(hours: 3));
      expect(team(), ['yes']);
    });

    test('не писал — ключ с чатом стирается, как раньше', () async {
      await b.on();
      await letters().agree();
      await b.chat.turnOff();
      expect(state()['token'], isNull);
      b.chat.appShown(true);
      await calm();
      expect(b.polls, isEmpty);
    });
  });

  group('статистику выключают', () {
    test('сервер отвязывает, ключ уходит, переписка и черновик целы; снова '
        'писать — новое согласие', () async {
      await wrote();
      letters().draft = 'half';
      expect(await letters().forget(), isTrue);
      expect(b.letters.last['forget'], isTrue);
      expect([letters().agreed, state()['token']], [false, null]);
      await reopen(const Duration(days: 1));
      expect(b.polls, isEmpty);
      await b.restart();
      expect([letters().draft, mine().single.text, letters().agreed],
          ['half', 'hello', false]);
    });

    test('AI-чат включён: ключ остаётся ему', () async {
      await b.on();
      await letters().agree();
      await letters().send('hello');
      expect(await letters().forget(), isTrue);
      expect(state()['token'], isNotNull);
    });

    test('нет связи — ничего не изменилось; не писал — сервер не нужен',
        () async {
      await wrote();
      b.onLetter = (_) => null;
      expect(await letters().forget(), isFalse);
      expect(letters().agreed, isTrue);
      b = await bench();
      await b.chat.load();
      await letters().agree();
      expect(await letters().forget(), isTrue);
      expect(b.letters, isEmpty);
    });
  });
}
