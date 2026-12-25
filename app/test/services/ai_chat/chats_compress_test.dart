// 802 — «Сжать разговор»: одно событие в шаге, повтор теми же байтами, слова
// человека ждут, отказ ничего не меняет.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/ai_chat/chat_controller.dart';

import '../../contract_paths.dart';
import 'chats_bench.dart';

void main() {
  setUpAll(loadTestRegistry);
  late Bench b;
  setUp(() async => b = await bench());

  Map<String, Object?> compressed(Map<String, Object?> r) =>
      {'items': <Object?>[], 'done': true, 'compressed': r};
  final done = compressed({'done': true, 'was': 61000, 'now': 2400});
  List<AiCompressOutcome> outcomes() => [
        for (final e in b.chat.entries)
          if (e is AiCompressedEntry) e.outcome,
      ];
  List<Object?> types(int i) =>
      [for (final e in b.sent[i]['events'] as List) (e as Map)['type']];

  /// Разговор, в котором сжатие ждёт [hold].
  Future<Future<void> Function()> compressing(Completer<void> hold,
      [Object? reply]) async {
    await b.on();
    await b.talk('one');
    b.onChat = (_) => hold.future;
    b.replies['one'] = [reply ?? done];
    final going = b.chat.compress();
    await Bench.until(() => b.sent.length == 2);
    return () => going;
  }

  test('уходит одним событием следующим номером; итог — строкой, и после '
      'перезапуска', () async {
    await b.on();
    expect(b.chat.canCompress, isFalse, reason: 'сжимать нечего');
    await b.talk('one');
    b.chat.markSeen();
    b.replies['one'] = [done, Bench.says('ok')];
    await b.chat.compress();
    expect([types(1), b.sent[1]['seq']], [['compress'], 2]);
    expect(outcomes(), [AiCompressOutcome.done]);
    expect(b.chat.unseen, isFalse, reason: 'это не ответ');
    await b.chat.send('next');
    expect([b.sent[2]['seq'], b.sent[2]['delimiter']],
        [3, b.sent[0]['delimiter']]);
    await b.restart();
    expect(outcomes(), [AiCompressOutcome.done]);
  });

  test('сжимать нечего или нельзя: слова на каждый случай, строка одна, на '
      'диск не идёт', () async {
    await b.on();
    await b.talk('one');
    for (final (r, o) in [
      ({'done': false, 'why': 'short'}, AiCompressOutcome.short),
      ({'done': false, 'why': 'already'}, AiCompressOutcome.already),
      ({'done': false, 'why': 'busy'}, AiCompressOutcome.busy),
      ({'done': false, 'why': 'robots'}, AiCompressOutcome.short),
    ]) {
      b.replies['one'] = [compressed(r)];
      await b.chat.compress();
      expect(outcomes(), [o]);
    }
    expect(b.sent.last['seq'], 5);
    await b.restart();
    expect(outcomes(), isEmpty);
  });

  test('отказ: разговор прежний, следующее сообщение — тем же номером',
      () async {
    await b.on();
    await b.talk('one');
    for (final code in [
      'upstream', 'bad_request', 'code_limit', 'budget_exhausted',
      'own_model_key',
    ]) {
      b.replies['one'] = [Bench.fails(code)];
      await b.chat.compress();
      expect(outcomes(), [AiCompressOutcome.failed], reason: code);
      expect(b.chat.canWrite, isTrue, reason: code);
    }
    b.replies['one'] = [Bench.says('ok')];
    await b.chat.send('next');
    expect([b.sent.last['seq'], b.sent.last['conversation']],
        [2, b.sent.first['conversation']]);
    expect(b.answers.last, 'ok');
  });

  test('сообщение во время сжатия ждёт и уходит следующим', () async {
    final hold = Completer<void>();
    final going = await compressing(hold);
    expect([b.chat.compressing, b.chat.canCompress, b.chat.canFinish],
        [true, false, false]);
    b.replies['one']!.add(Bench.says('ok'));
    await b.chat.send('wait');
    expect(b.sent, hasLength(2));
    hold.complete();
    await going();
    await b.calm();
    expect([types(2), b.sent[2]['seq']], [['message'], 3]);
    // Строка — там, где сжали: до нового сообщения.
    final all = b.chat.entries;
    expect(all.indexWhere((e) => e is AiCompressedEntry),
        lessThan(all.lastIndexWhere((e) => e is AiUserEntry)));
  });

  test('«Стоп»: перед следующим сообщением — тот же шаг теми же байтами',
      () async {
    final hold = Completer<void>();
    final going = await compressing(hold);
    b.chat.stop();
    await going();
    hold.complete();
    await pumpEventQueue(); // оборванный запрос берёт свой ответ
    b.onChat = null;
    expect([b.chat.busy, b.chat.canCompress], [false, false]);
    expect(b.chat.canFinish, isTrue);
    b.replies['one'] = [done, Bench.says('ok')];
    await b.chat.send('next');
    await b.calm();
    expect([for (var i = 1; i < 4; i++) types(i)],
        [['compress'], ['compress'], ['message']]);
    expect({...b.sent[2]}, {...b.sent[1]});
    expect(b.sent[3]['seq'], 3);
    expect(outcomes(), [AiCompressOutcome.done]);
    expect(b.answers.last, 'ok');
  });

  test('«Стоп», а сервер шага не закончил: сжатие выброшено, слова уходят',
      () async {
    final hold = Completer<void>();
    final going = await compressing(hold);
    b.chat.stop();
    await going();
    hold.complete();
    await pumpEventQueue(); // оборванный запрос берёт свой ответ
    b.onChat = null;
    b.replies['one'] = [
      {'items': <Object?>[], 'done': false, 'model_requests': [
        {'id': 'q', 'path': 'x', 'body': <String, Object?>{}},
      ]},
      Bench.says('ok'),
    ];
    await b.chat.send('next');
    await b.calm();
    expect([types(3), b.sent[3]['seq']], [['message'], 2]);
    expect(outcomes(), isEmpty);
  });

  test('связь пропала: «Повторить» берёт готовый итог', () async {
    await b.on();
    await b.talk('one');
    b.replies['one'] = [null];
    await b.chat.compress();
    final n = b.chat.entries.last as AiNoticeEntry;
    expect([n.kind, n.compress], [AiNoticeKind.offline, true]);
    b.replies['one'] = [done];
    await b.chat.retry();
    expect(b.sent[2]['seq'], b.sent[1]['seq']);
    expect(outcomes(), [AiCompressOutcome.done]);
    expect(b.has(AiNoticeKind.offline), isFalse);
  });

  test('приложение закрыли посреди: повтор — когда открыли этот разговор',
      () async {
    final hold = Completer<void>();
    final going = await compressing(hold);
    await b.chat.saved;
    final Directory disk = b.snapshot();
    hold.complete();
    await going();
    b.onChat = null;
    await b.restart(killed: disk);
    expect([b.sent.length, b.has(AiNoticeKind.upstream)], [2, false]);
    b.replies['one'] = [done];
    await b.chat.resumeReads();
    expect([b.sent.length, b.sent[2]['seq']], [3, 2]);
    expect(outcomes(), [AiCompressOutcome.done]);
  });

  test('недоступно, пока в очереди что-то лежит', () async {
    await b.on(bypass: false);
    await b.talk('one', [
      Bench.runs('r', [Bench.rule('a')]),
    ]);
    expect(b.chat.canCompress, isFalse, reason: 'ждёт карточка');
    b.replies['one'] = [null];
    await b.chat.approveRun(b.cards.single);
    expect(b.chat.canCompress, isFalse, reason: 'результаты не ушли');
    b.replies['one'] = [Bench.says('ok')];
    await b.chat.retry();
    expect(b.chat.canCompress, isTrue);
    // Остановили ответ: отметка об этом ждёт следующего сообщения.
    final hold = Completer<void>();
    b.onChat = (_) => hold.future;
    b.replies['one'] = [Bench.says('late')];
    final going = b.chat.send('more');
    await Bench.until(() => b.chat.busy);
    b.chat.stop();
    await going;
    hold.complete();
    expect(b.chat.canCompress, isFalse);
  });

  test('сжали из админки: строка один раз, и после перезапуска', () async {
    await b.on();
    await b.talk('one');
    b.chat.markSeen();
    var at = 1798230000;
    b.onPoll = (_) => {
          'v': 1,
          'dialogs': [
            {
              'conversation': b.serverId('one'), 'state': 'open',
              'compressed_at': at,
            },
          ],
        };
    Future<void> poll(int n) async {
      b.clock = b.clock.add(const Duration(hours: 3));
      b.chat.appShown(true);
      await Bench.until(() => b.polls.length >= n);
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }

    await poll(1);
    expect(outcomes(), hasLength(1));
    await b.restart();
    await poll(2);
    expect(outcomes(), hasLength(1));
    at++;
    await poll(3);
    expect(outcomes(), hasLength(2));
    // Своё сжатие в опросе не появится и отметку не двигает.
    b.replies['one'] = [done];
    await b.chat.compress();
    await poll(4);
    expect(outcomes(), hasLength(3));
  });
}
