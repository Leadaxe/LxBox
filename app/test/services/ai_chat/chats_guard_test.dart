// 802 — «Чаты»: настройки у разговоров общие. Кто и когда их меняет, чья защита
// связи и чей откат. Настройки, снимки и связь — модель с содержимым
// (chats_bench.dart): проверяется, что вернулось именно то, что было.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/ai_chat/chat_controller.dart';
import 'package:lxbox/services/app_log.dart';
import 'package:lxbox/services/ai_chat/step_guard.dart';

import '../../contract_paths.dart';
import 'chat_store_fixture.dart';
import 'chats_bench.dart';

void main() {
  setUpAll(loadTestRegistry);
  late Bench b;
  setUp(() async => b = await bench());

  List<Object?> changes(List<String> names, {String id = 'r', String? then}) => [
        Bench.runs(id, [for (final n in names) Bench.rule(n)]),
        Bench.says(then ?? 'done'),
      ];
  const reconnect = {
    'label': 'R', 'method': 'POST', 'api': '/action/reconnect',
  };

  /// Начать разговор [name] и уйти из него; вызов [at] ждёт [hold].
  Future<({Future<void> done})> begin(
      String name, List<Object?> answers, String at, Completer<void> hold) async {
    final was = b.onApi;
    final reached = Completer<void>();
    b.onApi = (call) async {
      await was?.call(call);
      if (call != 'POST $at' || hold.isCompleted) return;
      if (!reached.isCompleted) reached.complete();
      await hold.future;
    };
    b.chat.newConversation();
    b.replies[name] = answers;
    final going = b.chat.send(name);
    await reached.future;
    return (done: going);
  }

  Future<void> show(String title) async =>
      expect(await b.chat.openChat(b.line(title).id), isTrue);

  /// Сколько разговоров держат снимок: по файлам.
  Future<List<String>> keepers(String field) async {
    await b.chat.saved;
    return [
      for (final f in Directory('${b.dir.path}/chats').listSync().cast<File>())
        if ((jsonDecode(f.readAsStringSync()) as Map)[field] != null)
          (jsonDecode(f.readAsStringSync())['head'] as Map)['title'] as String,
    ];
  }

  group('очередь', () {
    test('пока меняет один, другой ждёт; потом меняет он', () async {
      await b.on();
      final hold = Completer<void>();
      final one = (await begin('A', changes(['a']), 'a', hold)).done;
      b.chat.newConversation();
      b.replies['B'] = changes(['b']);
      final two = b.chat.send('B');
      await Bench.until(() => b.chat.phase == AiGuardPhase.inLine);
      expect(b.phone.rules, isEmpty);
      hold.complete();
      await Future.wait([one, two]);
      expect(b.phone.rules, ['a', 'b']);
      expect(b.chat.phase, AiGuardPhase.idle);
      expect(b.answers, ['done']);
    });

    test('«Стоп» и новое сообщение снимают с очереди: изменение не идёт',
        () async {
      for (final stop in [true, false]) {
        b.phone.rules = [];
        await b.on();
        await b.chat.setPermissions(b.chat.permissions);
        final hold = Completer<void>();
        final one = (await begin('A$stop', changes(['a']), 'a', hold)).done;
        b.chat.newConversation();
        b.replies['B$stop'] = [...changes(['b']).take(1), Bench.says('ok')];
        final two = b.chat.send('B$stop');
        await Bench.until(() => b.chat.phase == AiGuardPhase.inLine);
        if (stop) {
          b.chat.stop();
        } else {
          await b.chat.send('wait');
        }
        await two;
        expect(b.cards.single.state, AiCardState.cancelled);
        if (!stop) await Bench.until(() => b.answers.contains('ok'));
        hold.complete();
        await one;
        await b.calm();
        expect(b.phone.rules, ['a']);
        // Очередь не застряла.
        b.onApi = null;
        await b.talk('C$stop', changes(['c']));
        expect(b.phone.rules, ['a', 'c']);
      }
    });

    test('карточку одобрили, пока меняет другой: ждёт своей очереди', () async {
      await b.on();
      await b.talk('B', [
        Bench.runs('d', [Bench.del, Bench.rule('b')]),
        Bench.says('done'),
      ]);
      final hold = Completer<void>();
      final one = (await begin('A', changes(['a']), 'a', hold)).done;
      await show('B');
      final go = b.chat.approveRun(b.cards.first);
      await Bench.until(() => b.chat.phase == AiGuardPhase.inLine);
      expect(b.phone.rules, isEmpty);
      hold.complete();
      await Future.wait([one, go]);
      await b.calm();
      expect(b.phone.rules, ['a', 'b']);
    });

    test('чат выключили, пока один меняет, а другой ждёт', () async {
      await b.on();
      final hold = Completer<void>();
      final one = (await begin('A', changes(['a']), 'a', hold)).done;
      b.chat.newConversation();
      b.replies['B'] = changes(['b']);
      final two = b.chat.send('B');
      await Bench.until(() => b.chat.phase == AiGuardPhase.inLine);
      expect(await b.chat.turnOff(), isTrue);
      hold.complete();
      await Future.wait([one, two]);
      await b.chat.saved;
      expect([b.phone.rules, b.chat.chats, b.chat.busy], [['a'], isEmpty, false]);
      // Чат включили снова: очередь свободна.
      b.replies['?'] = [Bench.says('hello')];
      await b.chat.activate('AB2C-3D4E-5FGH');
      await b.calm();
      b.onApi = null;
      await b.talk('C', changes(['c']));
      expect(b.phone.rules, ['a', 'c']);
    });

    test('код отозвали в одном, пока меняет другой: начатое проверено и '
        'откачено', () async {
      await b.on();
      final hold = Completer<void>();
      final one = (await begin('A', changes(['bad']), 'bad', hold)).done;
      b.chat.newConversation();
      b.replies['B'] = [Bench.fails('code_revoked')];
      await b.chat.send('B');
      expect(b.chat.closed, isTrue);
      hold.complete();
      await one;
      await b.chat.saved;
      expect(b.phone.rules, isEmpty);
      expect(await keepers('held'), isEmpty);
    });
  });

  group('связь', () {
    test('пропала, пока открыт другой: откат в том, кто менял', () async {
      await b.on();
      b.phone.rules = ['mine'];
      await b.talk('B');
      final hold = Completer<void>();
      final one = (await begin('A', changes(['bad'], then: 'sorry'), 'bad', hold)).done;
      await show('B');
      final before = b.chat.entries.length;
      hold.complete();
      await one;
      await b.calm();
      expect(b.phone.rules, ['mine']);
      expect(b.chat.entries, hasLength(before));
      expect([b.line('A').unseen, b.chat.unseenElsewhere], [true, true]);
      await show('A');
      expect(b.cards.single.undone, isTrue);
      expect(b.chat.entries.whereType<AiUndoneEntry>(), hasLength(1));
      final r = b.eventsOf('A').last;
      expect([r['rolled_back'], r['rollback_reason']], [true, 'no_connection']);
      expect(b.eventsOf('B').where((e) => e['type'] != 'message'), isEmpty);
    });

    test('другой просит изменить, пока первого проверяют: его изменение — уже '
        'после отката', () async {
      await b.on();
      final hold = Completer<void>();
      final one = (await begin('A', changes(['bad']), 'bad', hold)).done;
      b.chat.newConversation();
      b.replies['B'] = changes(['b']);
      final two = b.chat.send('B');
      await Bench.until(() => b.chat.phase == AiGuardPhase.inLine);
      hold.complete();
      await Future.wait([one, two]);
      await b.calm();
      expect(b.phone.rules, ['b']);
      expect(b.cards.single.undone, isFalse);
      expect(b.phone.log.where((x) => x.startsWith('restore')),
          ['restore ai_step']);
    });

    test('сеть пропала посреди изменения первого: второй из очереди не меняет '
        'ничего и узнаёт почему; сеть вернулась — меняет', () async {
      await b.on();
      final hold = Completer<void>();
      final one = (await begin('A', [changes(['a']).first, null, Bench.says('x')],
              'a', hold)).done;
      b.chat.newConversation();
      b.replies['B'] = [changes(['b']).first, null, ...changes(['b2'])];
      final two = b.chat.send('B');
      await Bench.until(() => b.chat.phase == AiGuardPhase.inLine);
      b.up = b.phone.network = false;
      hold.complete();
      await Future.wait([one, two]);
      expect(b.phone.rules, ['a']);
      expect(b.cards.single.results.single!.status, 503);
      expect(await keepers('held'), ['A']);
      b.up = b.phone.network = true;
      b.replies['B']!.removeAt(0);
      await b.chat.retry();
      await b.calm();
      final r = b.eventsOf('B').firstWhere((e) => e['type'] == 'results');
      expect('$r', contains('is not checked after the previous changes'));
      expect(b.phone.rules, ['a', 'b2']);
      expect(b.cards.last.undone, isFalse);
    });

    test('первый не проверен, проверить нельзя: карточка второго ждёт',
        () async {
      await b.on(bypass: false);
      await b.chat.setPermissions(b.chat.permissions.copyWith(change: true));
      await b.talk('B', [
        Bench.runs('d', [Bench.del]),
        Bench.says('done'),
      ]);
      b.onApi = (call) {
        if (call == 'POST a') b.up = b.phone.network = false;
      };
      b.chat.newConversation();
      b.replies['A'] = [changes(['a']).first, null];
      await b.chat.send('A');
      await show('B');
      await b.chat.approveRun(b.cards.single);
      expect(b.cards.single.state, AiCardState.waiting);
      expect(b.has(AiNoticeKind.offline), isTrue);
      b.up = b.phone.network = true;
      await b.chat.approveRun(b.cards.single);
      await b.calm();
      expect(b.cards.single.state, AiCardState.done);
      expect(b.phone.rules, ['a']);
    });

    test('изменения двух заработали вместе и оборвали связь: отменены оба, '
        'каждый помощник узнаёт о своих', () async {
      await b.on();
      b.phone
        ..rules = ['mine']
        ..running = ['mine']
        ..live = false; // VPN работает на прежнем до перезапуска
      await b.talk('A', changes(['bad'], id: 'ra'));
      expect(b.phone.rules, ['mine', 'bad']);
      b.replies['A']!.add(Bench.says('i see'));
      await b.talk('B', [
        Bench.runs('rb', [Bench.rule('b')]),
        Bench.runs('rc', [reconnect]),
        Bench.says('sorry'),
      ]);
      await b.calm();
      expect(b.phone.rules, ['mine']);
      expect([for (final e in b.cards) e.undone], [true, true]);
      expect(b.line('A').unseen, isTrue);
      await show('A');
      expect(b.cards.single.undone, isTrue);
      expect(b.chat.canUndo, isFalse);
      // Помощник первого узнаёт со следующим сообщением.
      await b.chat.send('and?');
      final undone =
          b.eventsOf('A').singleWhere((e) => e['type'] == 'undone_all');
      expect([undone['runs'], undone['reason']], [['ra'], 'no_connection']);
      // И второй — только о своих.
      expect(b.eventsOf('B').where((e) => '$e'.contains('ra')), isEmpty);
    });

    test('первый меняет снова после второго: защита вернулась к нему со всем',
        () async {
      await b.on();
      b.phone.live = false;
      await b.talk('A', changes(['a1'], id: 'r1'));
      final a = b.chat.chatId!;
      await b.talk('B', changes(['b1'], id: 'r2'));
      expect(await keepers('held'), ['B']);
      await b.chat.openChat(a);
      b.replies['A'] = [
        Bench.runs('r3', [Bench.rule('bad')]),
        Bench.runs('r4', [reconnect]),
        Bench.says('sorry'),
      ];
      await b.chat.send('go');
      await b.calm();
      expect(b.phone.rules, isEmpty);
      expect([for (final e in b.cards) e.undone], [true, true, true]);
      await show('B');
      expect(b.cards.single.undone, isTrue);
      expect(await keepers('held'), isEmpty);
    });

    test('ответ в другом разговоре уже через новые изменения снимает защиту '
        'первого', () async {
      await b.on();
      b.phone.live = false;
      await b.talk('A', changes(['a']));
      expect(await keepers('held'), ['A']);
      await b.talk('B');
      expect(await keepers('held'), ['A'], reason: 'ещё не действуют');
      b.phone.running = [...b.phone.rules]; // VPN перезапустил человек
      await b.talk('C');
      expect(await keepers('held'), isEmpty);
    });

    test('человек перезапустил VPN на изменениях первого, а пишет во втором: '
        'спрашивает первый', () async {
      await b.on();
      b.phone.live = false;
      await b.talk('A', changes(['bad']));
      b.chat.markSeen();
      b.phone.running = [...b.phone.rules];
      await b.talk('B');
      expect(b.has(AiNoticeKind.offline), isTrue);
      await Bench.until(() => b.line('A').unseen);
      expect(b.phone.rules, ['bad'], reason: 'молча не откатывать');
      await show('A');
      expect(b.has(AiNoticeKind.undoAskPlain), isTrue);
      await b.chat.undoStep();
      await b.calm();
      expect(b.phone.rules, isEmpty);
      await show('B');
      b.replies['B'] = [Bench.says('back')];
      await b.chat.retry();
      expect(b.answers, ['back']);
    });
  });

  group('приложение убито посреди изменения', () {
    /// Диск в миг, когда правило [name] уже в настройках.
    Future<Directory> killed(String name) async {
      await b.talk('B');
      Directory? disk;
      b.onApi = (call) async {
        if (call != 'POST $name') return;
        await b.chat.saved;
        disk = b.snapshot();
      };
      await b.talk('A', changes([name]));
      await b.calm();
      b.onApi = null;
      return disk!;
    }

    test('связи нет: на запуске всё возвращается, открывать разговор не нужно',
        () async {
      await b.on();
      b.phone.rules = ['mine'];
      final disk = await killed('bad');
      b.phone
        ..rules = ['mine', 'bad']
        ..snaps['ai_step'] = ['mine']
        ..snaps['ai_start'] = ['mine'];
      await b.restart(killed: disk);
      await Bench.until(() => b.phone.rules.length == 1);
      await Bench.until(() => b.line('A').unseen);
      expect(b.phone.rules, ['mine']);
      await show('A');
      expect(b.cards.single.undone, isTrue);
      // Откат сказан строкой; «не ответила» и «Повторить» здесь были бы
      // неправдой: результаты ждут следующего сообщения.
      await b.calm();
      expect(b.chat.entries.whereType<AiNoticeEntry>(), isEmpty);
      final had = b.eventsOf('A').length;
      b.replies['A'] = [Bench.says('i see')];
      await b.chat.send('and?');
      expect([for (final e in b.eventsOf('A').skip(had)) e['type']],
          ['results', 'message']);
      expect(b.eventsOf('A')[had]['rolled_back'], isTrue);
    });

    test('связь есть: настройки остаются, изменение не повторяется', () async {
      await b.on();
      final disk = await killed('a');
      b.phone.snaps.addAll({'ai_step': [], 'ai_start': []});
      b.replies['A'] = [Bench.says('checked')];
      final had = b.eventsOf('A').length;
      await b.restart(killed: disk);
      await Bench.until(() => b.chat.phase == AiGuardPhase.idle);
      for (var i = 0; i < 2000 && (await keepers('held')).isNotEmpty; i++) {}
      expect(await keepers('held'), isEmpty, reason: 'проверено');
      expect(b.phone.rules, ['a']);
      await show('A');
      expect([b.has(AiNoticeKind.interrupted), b.has(AiNoticeKind.upstream)],
          [true, false]);
      await b.chat.retry();
      final e = b.eventsOf('A').skip(had).single;
      expect([e['type'], ((e['results'] as List).single as Map)['status']],
          ['results', 0]);
      expect(b.phone.rules, ['a']);
    });

    test('другой просит изменить раньше, чем прошлое проверено', () async {
      await b.on();
      final disk = await killed('bad');
      b.phone
        ..rules = ['bad']
        ..network = false
        ..snaps.addAll({'ai_step': [], 'ai_start': []});
      await b.restart(killed: disk);
      b.phone.network = true;
      await show('B');
      // Связи нет: до ответа сервера второму не дойти, пока первое не
      // откачено.
      b.replies['B'] = changes(['b']);
      await b.chat.send('more');
      await Bench.until(() => b.phone.rules.isEmpty);
      await b.chat.retry();
      await b.calm();
      expect(b.phone.rules, ['b']);
    });

    test('между записью двух файлов при передаче защиты: владелец один',
        () async {
      await b.on();
      b.phone.live = false;
      await b.talk('A', changes(['a'], id: 'ra'));
      final a = b.chat.chatId!;
      await b.chat.saved;
      final old = b.store.chatFile(a).readAsStringSync();
      expect(await keepers('held'), ['A']);
      expect(await keepers('undo'), ['A']);
      await b.talk('B', changes(['b'], id: 'rb'));
      await b.chat.saved;
      // Файл первого записать не успели: оба называют снимки своими.
      b.store.chatFile(a).writeAsStringSync(old);
      await b.restart();
      expect(await keepers('held'), ['B']);
      expect(await keepers('undo'), ['B']);
      expect(b.phone.snaps.keys, containsAll(['ai_step', 'ai_start']));
    });

    test('снимки стёрла прежняя сборка: кнопки отката нет', () async {
      await b.on();
      await b.talk('A', changes(['a']));
      expect(b.chat.canUndo, isTrue);
      await b.chat.saved;
      b.phone.snaps.clear();
      await b.restart();
      expect(b.chat.canUndo, isFalse);
      expect(b.chat.entries.whereType<AiSavedEntry>().single.until, isNotNull);
    });
  });

  group('удаление посреди изменения', () {
    test('начатое доделано и проверено, следующее не начато, файла нет',
        () async {
      await b.on();
      final hold = Completer<void>();
      final one = (await begin('A', changes(['a', 'a2']), 'a', hold)).done;
      final id = b.chat.chatId!;
      expect(b.chat.deleteChat(id), isTrue);
      expect([b.chat.chats, b.chat.entries], [isEmpty, isEmpty]);
      await b.chat.saved;
      expect(b.store.chatFile(id).existsSync(), isTrue, reason: 'ещё идёт');
      hold.complete();
      await one;
      await b.chat.saved;
      expect(b.phone.rules, ['a']);
      expect(b.store.chatFile(id).existsSync(), isFalse);
      expect(b.phone.snaps, isEmpty);
      // Очередь свободна.
      b.onApi = null;
      await b.talk('B', changes(['b']));
      expect(b.phone.rules, ['a', 'b']);
    });

    test('связь пропала — откатывается, хотя разговора уже нет', () async {
      await b.on();
      b.phone.rules = ['mine'];
      for (final other in [false, true]) {
        if (other) await b.talk('B');
        AppLog.I.clear();
        final hold = Completer<void>();
        final one = (await begin('A', changes(['bad']), 'bad', hold)).done;
        b.chat.deleteChat(b.chat.chatId!);
        if (other) await show('B');
        hold.complete();
        await one;
        await b.chat.saved;
        expect(b.phone.rules, ['mine']);
        expect(await b.store.readHeads(), hasLength(other ? 1 : 0));
        // Не бесследно: в журнале и в разговоре, который открыт.
        expect(
            AppLog.I.entries.where((e) => e.message.contains(
                'the changes of a deleted conversation were undone')),
            hasLength(1));
        final lines = b.chat.entries.whereType<AiUndoneEntry>();
        expect([for (final e in lines) e.deleted], [if (other) true]);
      }
      await b.restart();
      expect(b.chat.entries.whereType<AiUndoneEntry>().single.deleted, isTrue);
    });

    test('действует не сразу: защита переходит к другому, и он говорит об '
        'откате', () async {
      await b.on();
      b.phone.live = false;
      await b.talk('A', changes(['bad']));
      b.chat.deleteChat(b.chat.chatId!);
      await b.calm();
      expect(b.phone.snaps.keys, ['ai_step']);
      // Приложение закрыли; потом VPN перезапустился на этих изменениях.
      await b.restart();
      expect(b.phone.snaps.keys, ['ai_step']);
      b.phone.running = [...b.phone.rules];
      await b.talk('B');
      await Bench.until(() => b.has(AiNoticeKind.undoAskPlain));
      await b.chat.undoStep();
      expect(b.phone.rules, isEmpty);
    });

    test('приложение убито раньше, чем доделано: на запуске проверено и стёрто',
        () async {
      await b.on();
      b.phone.rules = ['mine'];
      final hold = Completer<void>();
      final one = (await begin('A', changes(['bad']), 'bad', hold)).done;
      b.chat.deleteChat(b.chat.chatId!);
      await b.chat.saved;
      final disk = b.snapshot();
      hold.complete();
      await one;
      b.phone
        ..rules = ['mine', 'bad']
        ..snaps['ai_step'] = ['mine'];
      await b.restart(killed: disk);
      expect(b.chat.chats, isEmpty);
      await Bench.until(() => b.phone.rules.length == 1);
      await Bench.until(() => !b.chat.busy);
      for (var i = 0; i < 2000 && (await b.store.readHeads()).isNotEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      expect(await b.store.readHeads(), isEmpty);
      expect(b.phone.rules, ['mine']);
    });

    test('ждал в очереди — уходит из неё, ничего не меняя', () async {
      await b.on();
      final hold = Completer<void>();
      final one = (await begin('A', changes(['a']), 'a', hold)).done;
      b.chat.newConversation();
      b.replies['B'] = changes(['b']);
      final two = b.chat.send('B');
      await Bench.until(() => b.chat.phase == AiGuardPhase.inLine);
      b.chat.deleteChat(b.chat.chatId!);
      hold.complete();
      await Future.wait([one, two]);
      await b.calm();
      expect([b.phone.rules, b.titles], [['a'], ['A']]);
    });
  });

  group('чей откат', () {
    test('у того, кто менял последним; у прежнего — строка, где он теперь',
        () async {
      await b.on();
      b.phone.rules = ['mine'];
      await b.talk('A', changes(['a'], id: 'ra'));
      final a = b.chat.chatId!;
      expect([b.chat.canUndo, b.chat.offersUndo(b.cards.single)], [true, true]);
      await b.talk('B', changes(['b'], id: 'rb'));
      expect(await keepers('undo'), ['B']);
      await b.chat.openChat(a);
      final saved = b.chat.entries.whereType<AiSavedEntry>().single;
      expect([saved.elsewhere, saved.until != null], [true, true]);
      expect([b.chat.canUndo, b.chat.offersUndo(b.cards.single)],
          [false, false]);
      await b.chat.undoAll();
      await b.chat.undoLast();
      expect(b.phone.rules, ['mine', 'a', 'b'], reason: 'нечего возвращать');
      // Строка переживает перезапуск.
      await b.restart();
      await b.chat.openChat(a);
      expect(b.chat.entries.whereType<AiSavedEntry>().single.elsewhere, isTrue);
      // Откат второго возвращает к изменениям первого, а не дальше.
      await show('B');
      b.replies['B'] = [Bench.says('ok')];
      await b.chat.undoAll();
      await b.calm();
      expect(b.phone.rules, ['mine', 'a']);
      expect(b.cards.single.undone, isTrue);
      await show('A');
      expect(b.cards.single.undone, isFalse);
    });

    test('первый поменял снова: «Откатить всё» — только его новое', () async {
      await b.on();
      await b.talk('A', changes(['a1'], id: 'r1'));
      final a = b.chat.chatId!;
      await b.talk('B', changes(['b1'], id: 'r2'));
      await b.chat.openChat(a);
      b.replies['A'] = [
        ...changes(['a2'], id: 'r3'),
        ...changes(['a3'], id: 'r4'),
        Bench.says('ok'),
        Bench.says('ok'),
      ];
      await b.chat.send('more');
      await b.chat.send('and more');
      expect(await keepers('undo'), ['A']);
      await b.chat.undoLast();
      await b.calm();
      expect(b.phone.rules, ['a1', 'b1', 'a2']);
      await b.chat.undoAll();
      await b.calm();
      expect(b.phone.rules, ['a1', 'b1']);
      expect([for (final e in b.cards) e.undone], [false, true, true]);
    });

    test('снимок не снялся: второй не меняет ничего', () async {
      await b.on();
      await b.talk('A', changes(['a']));
      b.phone.failTake = true;
      await b.talk('B', changes(['b']));
      expect(b.phone.rules, ['a']);
      expect(b.cards.single.results.single!.status, 507);
      expect(await keepers('undo'), isEmpty);
    });

    test('пока меняет другой, откат недоступен', () async {
      await b.on();
      await b.talk('A', changes(['a']));
      final hold = Completer<void>();
      final two = (await begin('B', changes(['b']), 'b', hold)).done;
      await show('A');
      expect(b.chat.canUndo, isFalse);
      await b.chat.undoAll();
      expect(b.phone.rules, ['a']);
      hold.complete();
      await two;
      expect(b.phone.rules, ['a', 'b']);
    });

    test('десять минут — после ухода с экрана чата, чей бы откат ни был',
        () async {
      await b.on();
      await b.talk('A', changes(['a']));
      await b.talk('B');
      b.chat.left();
      b.clock = b.clock.add(const Duration(minutes: 9));
      await b.restart();
      expect(await keepers('undo'), ['A']);
      b.clock = b.clock.add(const Duration(minutes: 2));
      await b.restart();
      expect(await keepers('undo'), isEmpty);
      expect(b.phone.snaps, isEmpty);
    });
  });

  test('в журнале — строка на каждый откат: что, почему, вышло ли', () async {
    List<String> log() => [
          for (final e in AppLog.I.entries)
            if (e.message.contains('undone:') ||
                e.message.contains('undo failed'))
              e.message.replaceFirst('[ai-chat] ', ''),
        ]..sort();
    await b.on();
    AppLog.I.clear();
    await b.talk('A', changes(['bad'], id: 'r1'));
    expect(log().single, 'undone: batches r1, the connection was lost; '
        'the settings are back; the connection is checked: ok');
    b.replies['A'] = [
      ...changes(['a'], id: 'r2'), ...changes(['b'], id: 'r3'),
      Bench.says('x'), Bench.says('y'),
    ];
    await b.chat.send('1');
    await b.chat.send('2');
    AppLog.I.clear();
    await b.chat.undoLast();
    await b.calm();
    expect(log().single, 'undone: batches r3, the person, the last card; '
        'the settings are back; the connection is checked: ok');
    AppLog.I.clear();
    b.phone.snaps.remove('ai_start');
    await b.chat.undoAll();
    expect(log().single, startsWith('undo failed: batches r2, the person, all'));
  });

  test('вперемешку: сорок действий наугад в нескольких разговорах, связь '
      'рвётся сама', () async {
    for (var seed = 0; seed < 25; seed++) {
      final r = Random(seed);
      b = await bench();
      b.phone.rules = ['mine'];
      await b.on();
      Future<void> pause() =>
          Future<void>.delayed(Duration(milliseconds: r.nextInt(4)));
      b
        ..onApi = ((_) => pause())
        ..onChat = ((_) => pause());
      final going = <Future<void>>[];
      for (var i = 0; i < 40; i++) {
        final all = b.chat.chats;
        switch (r.nextInt(8)) {
          case 0 || 1 || 2:
            b.chat.newConversation();
            final name = 't$i';
            b.replies[name] = [
              ...changes(['${r.nextInt(3) == 0 ? 'bad' : 'r'}$i', 'x$i'],
                  id: 'b$i'),
              for (var k = 0; k < 20; k++) Bench.says('more'),
            ];
            going.add(b.chat.send(name));
          case 3 when all.isNotEmpty:
            await b.chat.openChat(all[r.nextInt(all.length)].id);
          case 4 when all.isNotEmpty:
            b.chat.deleteChat(all[r.nextInt(all.length)].id);
          case 5:
            b.chat.stop();
          case 6:
            going.add(b.chat.undoAll());
          case 7:
            going.add(b.chat.send('and'));
        }
        if (r.nextBool()) await pause();
      }
      await Future.wait(going);
      await b.calm();
      final why = 'seed $seed, ${b.phone.log.join(', ')}';
      expect(b.phone.rules.first, 'mine', reason: why);
      expect(b.phone.rules.where((x) => x.contains('bad')), isEmpty,
          reason: why);
      expect((await keepers('held')).length, lessThan(2), reason: why);
      expect((await keepers('undo')).length, lessThan(2), reason: why);
      // На диске — ровно то, что в списке.
      expect((await b.store.readHeads()).values.where((h) => h.title.isNotEmpty),
          hasLength(b.chat.chats.length), reason: why);
      // Очередь свободна.
      b
        ..onApi = null
        ..onChat = null;
      await b.talk('last', changes(['last']));
      expect(b.phone.rules.last, 'last', reason: why);
    }
  });
}
