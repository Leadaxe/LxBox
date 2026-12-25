// 802 — «Чаты»: несколько разговоров, их файлы и перенос единственного
// разговора прежней сборки. Откат и связь — в chats_guard_test.dart.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/ai_chat/chat_controller.dart';
import 'package:lxbox/services/ai_chat/chat_store.dart';
import 'package:lxbox/services/snapshots/snapshot_service.dart';

import '../../contract_paths.dart';
import 'chat_store_fixture.dart';
import 'chats_bench.dart';

void main() {
  setUpAll(loadTestRegistry);
  late Bench b;
  setUp(() async => b = await bench());

  Map<String, dynamic> read(String key) =>
      jsonDecode(b.store.chatFile(key).readAsStringSync())
          as Map<String, dynamic>;

  group('список', () {
    test('новый разговор прежний не стирает; новые сверху; приветствия нет ни '
        'в списке, ни на диске', () async {
      await b.on();
      final one = await b.talk('one');
      final two = await b.talk('two');
      b.chat.newConversation();
      expect(b.titles, ['two', 'one']);
      expect(b.chat.chatId, isNull);
      await b.chat.saved;
      expect((await b.store.readHeads()).keys, unorderedEquals([one, two]));
      expect(await b.chat.openChat(one), isTrue);
      expect(b.answers, ['ok one']);
      // Ответ сервера поднимает разговор наверх.
      b.replies['one']!.add(Bench.says('more'));
      await b.chat.send('again');
      expect(b.titles, ['one', 'two']);
      expect(await b.chat.openChat('nope'), isFalse);
    });

    test('у каждого свои слова, номер, метки, черновик', () async {
      await b.on();
      final one = await b.talk('one');
      b.chat.draft = 'half';
      final two = await b.talk('two');
      expect(b.chat.draft, '');
      await b.chat.openChat(one);
      expect(b.chat.draft, 'half');
      expect(b.sent[0]['conversation'], isNot(b.sent[1]['conversation']));
      expect(b.sent[0]['delimiter'], isNot(b.sent[1]['delimiter']));
      expect([for (final s in b.sent) s['seq']], [1, 1]);
      expect(one, isNot(two));
    });

    test('ответ приходит в свой разговор, на экране другой', () async {
      await b.on();
      final hold = Completer<void>();
      b.onChat = (t) => t == 'slow' ? hold.future : null;
      b.replies['slow'] = [Bench.says('late')];
      final going = b.chat.send('slow');
      await Bench.until(() => b.sent.isNotEmpty);
      final slow = b.chat.chatId!;
      await b.talk('other');
      b.chat.markSeen();
      expect([b.line('slow').busy, b.chat.busy], [true, false]);
      hold.complete();
      await going;
      expect(b.answers, ['ok other']);
      expect([b.line('slow').unseen, b.line('other').unseen], [true, false]);
      expect([b.chat.unseenAnywhere, b.chat.unseenElsewhere, b.chat.unseen],
          [true, true, false]);
      // Непрочитанное переживает перезапуск.
      await b.restart();
      expect(b.line('slow').unseen, isTrue);
      await b.chat.openChat(slow);
      expect(b.answers, ['late']);
      b.chat.markSeen();
      expect(b.chat.unseenAnywhere, isFalse);
      await b.restart();
      expect(b.chat.unseenAnywhere, isFalse);
    });

    test('карточка ждёт в своём разговоре', () async {
      await b.on(bypass: false);
      await b.talk('ask', [
        Bench.runs('r1', [Bench.rule('a')]),
        Bench.says('done'),
      ]);
      final card = b.cards.single;
      await b.talk('other');
      expect([b.line('ask').waits, b.line('other').waits], [true, false]);
      await b.restart();
      expect(b.line('ask').waits, isTrue);
      await b.chat.openChat(b.line('ask').id);
      expect(b.cards.single.id, card.id);
      await b.chat.approveRun(b.cards.single);
      expect([b.phone.rules, b.answers], [['a'], ['done']]);
    });

    test('чтения продолжаются, когда открыли этот разговор', () async {
      await b.on();
      final hold = Completer<void>();
      Directory? disk;
      b.onApi = (_) async {
        await b.chat.saved;
        disk ??= b.snapshot();
        await hold.future;
      };
      b.replies['read'] = [
        Bench.runs('r1', [Bench.read]),
        Bench.says('was'),
      ];
      unawaited(b.chat.send('read'));
      await Bench.until(() => disk != null);
      hold.complete();
      await b.calm();
      b.onApi = null;
      b.sent.clear();
      await b.restart(killed: disk);
      await b.talk('other');
      await b.chat.resumeReads();
      expect(b.eventsOf('read'), isEmpty);
      b.replies['read'] = [Bench.says('goes on')];
      await b.chat.openChat(b.line('read').id);
      expect(b.eventsOf('read'), isEmpty, reason: 'сам по себе не идёт');
      await b.chat.resumeReads();
      expect(b.eventsOf('read').single['type'], 'results');
      expect(b.answers, ['goes on']);
    });

    test('удаление: запрос оборван, ответа никто не увидит, файла нет',
        () async {
      await b.on();
      final hold = Completer<void>();
      b.onChat = (t) => t == 'slow' ? hold.future : null;
      b.replies['slow'] = [Bench.says('late')];
      final going = b.chat.send('slow');
      await Bench.until(() => b.sent.isNotEmpty);
      final id = b.chat.chatId!;
      await b.chat.saved;
      expect(b.store.chatFile(id).existsSync(), isTrue);
      expect(b.chat.deleteChat(id), isTrue);
      hold.complete();
      await going;
      await b.chat.saved;
      expect([b.chat.chats, b.chat.entries], [isEmpty, isEmpty]);
      expect(b.store.chatFile(id).existsSync(), isFalse);
      expect(b.chat.deleteChat(id), isFalse);
      // Помощнику о нём не напоминают.
      await b.talk('next');
      expect(b.sent.last['recent'], isEmpty);
    });

    test('полные ответы — только у открытого разговора', () async {
      await b.on();
      Set<String> kept() {
        final d = Directory('${b.dir.path}/answers');
        return d.existsSync()
            ? {
                for (final x in d.listSync())
                  utf8.decode(base64Url.decode(x.uri.pathSegments
                      .lastWhere((s) => s.isNotEmpty))),
              }
            : {};
      }

      List<Object?> reads() =>
          [Bench.runs('r', [Bench.read]), Bench.says('ok')];
      final one = await b.talk('one', reads());
      await b.chat.saved;
      expect(kept(), {one});
      final two = await b.talk('two', reads());
      await b.chat.saved;
      expect(kept(), {two});
    });

    test('выключение чата стирает все разговоры, чужой вид остаётся', () async {
      await b.on();
      await b.talk('one');
      await b.talk('two', [
        Bench.runs('r', [Bench.read]),
        Bench.says('ok'),
      ]);
      const foreign = '{"head":{"kind":"author","title":"news"},"x":1}';
      await b.store.writeChat('author', foreign);
      expect(await b.chat.turnOff(), isTrue);
      await b.chat.saved;
      expect(b.chat.chats, isEmpty);
      expect([
        for (final f in b.dir.listSync(recursive: true).whereType<File>())
          f.uri.pathSegments.last,
      ], unorderedEquals(['state.json', 'state.json.bak', 'author.json']));
    });
  });

  group('пятьдесят последних', () {
    /// Полсотни разговоров на диске, от старого к новому.
    Future<void> fill(int n) async {
      await b.on();
      final account = (await b.store.read()).account;
      for (var i = 0; i < n; i++) {
        await b.store.writeChat('c_$i', jsonEncode({
          'head': {
            'conversation': 'c_$i', 'title': 't$i', 'account': account,
            'last': b.clock.millisecondsSinceEpoch - (n - i) * 1000,
          },
          'v': 1,
          'saved': b.clock.millisecondsSinceEpoch,
          'conversation': 'c_$i',
          'seq': 2,
          'labels': {'delimiter': '⟦x⟧', 'secrets': <Object?>[]},
          'consent': <Object?>[],
          'entries': [{'t': 'user', 'text': 't$i'}],
          'asks': <Object?>[],
          'next': <Object?>[],
          'rated': true,
          'used': [0, 0],
        }));
      }
      await b.restart();
      expect(b.chat.chats, hasLength(n));
    }

    test('51-й вытесняет самый старый', () async {
      await fill(50);
      await b.talk('new');
      await b.chat.saved;
      expect(b.chat.chats, hasLength(50));
      expect([b.titles.first, b.titles.last], ['new', 't1']);
      expect(b.store.chatFile('c_0').existsSync(), isFalse);
    });

    test('ждёт ответа, ждёт человека, держит откат — не вытесняются', () async {
      await fill(46);
      await b.chat.setPermissions(const AiPermissions());
      b.clock = b.clock.subtract(const Duration(hours: 1)); // самые старые
      // Держит откат.
      await b.talk('undo', [
        Bench.runs('r1', [Bench.rule('a')]),
        Bench.says('done'),
      ]);
      // Ждёт человека.
      await b.talk('card', [Bench.runs('r2', [Bench.del])]);
      // Ждёт повтора: ответа сервера не было.
      await b.talk('cut', [null]);
      // Ждёт ответа прямо сейчас.
      final hold = Completer<void>();
      b.onChat = (t) => t == 'slow' ? hold.future : null;
      b.chat.newConversation();
      b.replies['slow'] = [Bench.says('late')];
      final going = b.chat.send('slow');
      await Bench.until(() => b.sent.last['talk'] == 'slow');
      expect(b.titles.reversed.take(4), ['undo', 'card', 'cut', 'slow']);
      b.clock = b.clock.add(const Duration(hours: 1));
      await b.talk('n1');
      await b.talk('n2');
      expect(b.chat.chats, hasLength(50));
      expect(b.titles, containsAll(['undo', 'card', 'cut', 'slow']));
      expect(b.titles, isNot(contains('t1')));
      // После перезапуска — так же.
      hold.complete();
      await going;
      await b.restart();
      await b.talk('n3');
      // Откату вышли десять минут: его разговор теперь как все.
      expect(b.titles, containsAll(['card', 'cut', 'n3']));
    });
  });

  group('только чтение', () {
    test('старше тридцати дней: карточка снята, писать нельзя', () async {
      await b.on(bypass: false);
      final id = await b.talk('old', [
        Bench.runs('r1', [Bench.rule('a')]),
      ]);
      b.clock = b.clock.add(const Duration(days: 31));
      await b.restart();
      await b.chat.openChat(id);
      expect([b.line('old').readOnly, b.chat.canWrite],
          [AiReadOnly.old, false]);
      expect(b.cards.single.state, AiCardState.cancelled);
      b.sent.clear();
      await b.chat.send('x');
      await b.chat.retry();
      expect(b.sent, isEmpty);
      b.chat.newConversation();
      expect([b.chat.readOnly, b.chat.canWrite], [null, true]);
    });

    test('чат выключали и включили: прежние — только чтение', () async {
      await b.on();
      final id = await b.talk('before');
      final account = (await b.store.read()).account;
      b.replies['before'] = [Bench.fails('code_revoked')];
      await b.chat.send('x');
      expect(b.chat.closed, isTrue);
      expect(b.chat.chats, hasLength(1));
      await b.chat.activate('AB2C-3D4E-5FGH');
      expect((await b.store.read()).account, isNot(account));
      expect(b.chat.canWrite, isTrue);
      await b.chat.openChat(id);
      expect([b.chat.readOnly, b.chat.canWrite], [AiReadOnly.code, false]);
      // Подключить свою модель поверх промокода — то же включение.
      final now = (await b.store.read()).account;
      await b.chat.setLevel(AiLevel.low);
      expect((await b.store.read()).account, now);
    });

    test('забыт сервером: остаётся для чтения, слова ушли в новый', () async {
      await b.on();
      final id = await b.talk('one');
      b.replies['one'] = [Bench.fails('unknown_conversation')];
      b.replies['two'] = [Bench.says('fresh')];
      await b.chat.send('two');
      expect([b.answers, b.chat.canWrite], [['fresh'], true]);
      expect(b.titles, unorderedEquals(['one', 'two']));
      await b.chat.openChat(id);
      expect(b.chat.readOnly, AiReadOnly.gone);
      expect(b.chat.entries.whereType<AiUserEntry>().single.text, 'one');
      await b.restart();
      expect(b.line('one').readOnly, AiReadOnly.gone);
    });

    test('забыт, пока на экране другой: экран не меняется', () async {
      await b.on();
      final id = await b.talk('one');
      final hold = Completer<void>();
      b.onChat = (t) => b.sent.last['seq'] == 2 ? hold.future : null;
      b.replies['one'] = [Bench.fails('unknown_conversation')];
      b.replies['two'] = [Bench.says('fresh')];
      final going = b.chat.send('two');
      await Bench.until(() => b.sent.length == 2);
      b.chat.newConversation();
      hold.complete();
      await going;
      expect(b.chat.entries, isEmpty);
      expect([b.line('two').unseen, b.line('one').readOnly],
          [true, AiReadOnly.gone]);
      expect(b.line('one').id, id);
    });
  });

  group('файлы', () {
    test('head первый; незнакомое в голове, файле и записях цело', () async {
      await b.on();
      final id = await b.talk('one');
      await b.chat.saved;
      expect(b.store.chatFile(id).readAsStringSync(), startsWith('{"head":'));
      final j = read(id);
      expect((j['head'] as Map).keys,
          containsAll(['kind', 'conversation', 'title', 'last', 'account']));
      (j['head'] as Map)['later_field'] = {'a': 1};
      j['later_list'] = ['m1'];
      final message = {'t': 'message', 'id': 'm1', 'text': 'hi', 'state': 'x'};
      final later = {'t': 'later_kind', 'state': 'x'};
      (j['entries'] as List)
        ..add(message)
        ..add(later);
      await b.store.writeChat(id, jsonEncode(j));
      final s = jsonDecode(b.store.file.readAsStringSync()) as Map;
      s['later_state'] = {'at': 5};
      b.store.file.writeAsStringSync(jsonEncode(s));
      await b.restart();
      await b.chat.setLevel(AiLevel.low);
      b.replies['one'] = [Bench.says('more')];
      await b.chat.send('again');
      await b.chat.saved;
      final after = read(id);
      expect((after['head'] as Map)['later_field'], {'a': 1});
      expect(after['later_list'], ['m1']);
      expect(after['entries'], containsAll([message, later]));
      expect((jsonDecode(b.store.file.readAsStringSync()) as Map)['later_state'],
          {'at': 5});
    });

    test('незнакомый kind не показан, не тронут, не вытеснен', () async {
      await b.on();
      const foreign = '{"head":{"kind":"author","title":"news","last":1},"x":1}';
      await b.store.writeChat('author', foreign);
      await b.restart();
      await b.talk('one');
      await b.chat.saved;
      expect(b.titles, ['one']);
      expect(b.store.chatFile('author').readAsStringSync(), foreign);
    });

    test('испорченный разговор — в списке, для чтения; остальное работает',
        () async {
      await b.on();
      final one = await b.talk('one');
      final two = await b.talk('two');
      await b.chat.saved;
      b.store.chatFile(one).writeAsStringSync('{"head":{"title":"o');
      // Голова цела, а дальше обрыв.
      final text = b.store.chatFile(two).readAsStringSync();
      final cut = text.substring(0, text.indexOf('"entries"') + 12);
      b.store.chatFile(two).writeAsStringSync(cut);
      await b.restart();
      expect(b.chat.chats, hasLength(2));
      for (final id in [one, two]) {
        await b.chat.openChat(id);
        expect([b.chat.readOnly, b.chat.canWrite], [AiReadOnly.broken, false]);
      }
      await b.talk('three');
      expect(b.answers, ['ok three']);
      await b.chat.saved;
      expect(b.store.chatFile(two).readAsStringSync(), cut, reason: 'цел');
      expect(b.chat.deleteChat(one), isTrue);
    });

    test('испорченное состояние чата: доступ и разговоры — из копии', () async {
      await b.on();
      await b.talk('one');
      await b.chat.saved;
      for (final bad in ['', '{"token":"tt', '[]']) {
        b.store.file.writeAsStringSync(bad);
        await b.restart();
        expect([b.chat.active, b.titles, b.chat.canWrite], [true, ['one'], true]);
      }
      // Обоих нет — разговоры не стираются.
      b.store.file.writeAsStringSync('');
      File('${b.store.file.path}.bak').writeAsStringSync('');
      await b.restart();
      expect([b.chat.active, b.titles], [false, ['one']]);
    });

    test('сборка с одним разговором стёрла account: включение то же', () async {
      await b.on();
      await b.talk('one');
      await b.chat.saved;
      final j = jsonDecode(b.store.file.readAsStringSync()) as Map;
      final account = j.remove('account');
      b.store.file.writeAsStringSync(jsonEncode(j));
      await b.restart();
      expect((await b.store.read()).account, account);
      expect(b.line('one').readOnly, isNull);
      // Там чат выключали и включали: токен другой.
      j['token'] = 'n' * 43;
      b.store.file.writeAsStringSync(jsonEncode(j));
      await b.restart();
      expect(b.line('one').readOnly, AiReadOnly.code);
    });
  });

  group('перенос разговора выпуска 2.27.0', () {
    // Файлы записаны кодом самого выпуска.
    Future<void> place(String name) async {
      const from = 'test/fixtures/ai_chat';
      await b.dir.create(recursive: true);
      await File('$from/$name.json').copy('${b.dir.path}/conversation.json');
      await File('$from/$name.state.json').copy(b.store.file.path);
      final saved = jsonDecode(File('$from/$name.json').readAsStringSync())
          ['saved'] as int;
      b.clock = DateTime.fromMillisecondsSinceEpoch(saved + 60000);
      // Состояние до изменений и до последней карточки.
      b.phone.snaps[SnapshotService.aiStart] = [];
      b.phone.snaps[SnapshotService.aiLast] = [];
      b.phone.rules = ['b2'];
    }

    File old([String x = '']) => File('${b.dir.path}/conversation.json$x');
    const title = 'Добавь правило и сохрани сервер vless://';

    test('переписка, карточка, метки, незаконченный шаг, откат', () async {
      await place('v2_27_0_card');
      await b.chat.load();
      expect(b.chat.chats.single.title, startsWith(title));
      expect(b.chat.chats.single.readOnly, isNull);
      expect(b.chat.entries, hasLength(8));
      expect(b.chat.canUndo, isTrue);
      final delimiter = RegExp('⟦.*?⟧')
          .firstMatch(jsonEncode(read(b.chat.chatId!)['labels']))![0]!;
      expect(b.chat.debugRestore('${delimiter}KEY2$delimiter'),
          '11111111-2222-4333-8444-555555555555');
      final card = b.cards.last;
      expect([card.id, card.state], ['b3', AiCardState.waiting]);
      // Жалоба, не дошедшая до сервера, уходит раньше ответа на карточку.
      b.replies['?'] = [
        {'items': <Object?>[], 'done': true},
        Bench.says('gone'),
      ];
      await b.chat.approveRun(card);
      expect([for (final s in b.sent) s['seq']], [5, 6]);
      expect([for (final e in b.eventsOf('?')) e['type']],
          ['report', 'results']);
      expect(b.answers.last, 'gone');
      await b.calm();
    });

    // Сборка владельца до выпуска, своя модель; вторая — ещё старше: ключ
    // модели она писала и в разговор.
    for (final (name, hasKey) in [
      ('rc5_dev232', false),
      ('rc5_own_key', true),
    ]) {
      test('$name: разговор цел, прежний файл лежит до следующего запуска',
          () async {
        const key = 'AIzaSyTEST-abcdefghijklmnop_1234567890';
        await place(name);
        final was = old().readAsStringSync();
        expect(was.contains(key), hasKey);
        await b.chat.load();
        expect([b.chat.entries.length, b.chat.readOnly, b.chat.canUndo],
            [7, null, true]);
        expect([b.chat.ownOn, b.chat.usedInConversation.requests], [true, 4]);
        await b.chat.saved;
        expect(old('.old').readAsStringSync(), was);
        final id = b.chat.chatId!;
        expect(b.store.chatFile(id).readAsStringSync(), isNot(contains(key)));

        // Новый файл испортился: разговор — из прежнего, и он снова лежит.
        b.store.chatFile(id).writeAsStringSync('');
        await b.restart();
        expect([b.chat.entries.length, old('.old').existsSync()], [7, true]);

        b.replies['?'] = [Bench.says('gone'), Bench.says('undone')];
        await b.chat.approveRun(b.cards.last);
        expect(b.answers.last, 'gone');
        await b.chat.undoAll();
        await b.calm();
        expect(b.phone.rules, isEmpty);
        await b.restart();
        expect(old('.old').existsSync(), isFalse);
        expect([
          for (final f in b.dir.listSync(recursive: true).whereType<File>())
            if (f.path.endsWith('.json') && f.readAsStringSync().contains(key))
              f.uri.pathSegments.last,
        ], ['state.json']);
      });
    }

    test('откат после переноса возвращает настройки', () async {
      await place('v2_27_0_card');
      await b.chat.load();
      expect(b.chat.offersUndo(b.cards.first), isTrue);
      b.replies['?'] = [Bench.says('x'), Bench.says('y')];
      await b.chat.undoAll();
      await b.calm();
      expect(b.phone.rules, isEmpty);
      expect(b.cards.first.undone, isTrue);
    });

    test('сообщение без ответа: «Повторить» отправляет его теми же байтами',
        () async {
      await place('v2_27_0_step');
      await b.chat.load();
      expect(b.has(AiNoticeKind.upstream), isTrue);
      b.replies['А теперь?'] = [Bench.says('two')];
      await b.chat.retry();
      expect([b.sent.single['seq'], b.eventsOf('А теперь?').single['text']],
          [4, 'А теперь?']);
      expect(b.answers.last, 'two');
    });

    test('прежний файл лежит до следующего запуска и уходит, когда новый '
        'прочитан ещё раз', () async {
      await place('v2_27_0_card');
      final was = old().readAsStringSync();
      await b.chat.load();
      await b.chat.saved;
      expect([old().existsSync(), old('.old').existsSync()], [false, true]);
      expect(old('.old').readAsStringSync(), was);
      await b.restart();
      expect(old('.old').existsSync(), isFalse);
      expect([b.chat.chats.length, b.chat.entries.length], [1, 8]);
    });

    test('новый файл не читается — разговор берётся из прежнего', () async {
      await place('v2_27_0_card');
      await b.chat.load();
      final id = b.chat.chatId!;
      await b.chat.saved;
      b.store.chatFile(id).writeAsStringSync('{"head":{"tit');
      await b.restart();
      expect([b.chat.chatId, b.chat.readOnly], [id, null]);
      expect(b.chat.entries, hasLength(8));
      expect(old('.old').existsSync(), isTrue, reason: 'ещё до одного запуска');
      await b.restart();
      expect(old('.old').existsSync(), isFalse);
      expect(b.chat.entries, hasLength(8));
    });

    test('убито между записью нового файла и переименованием', () async {
      await place('v2_27_0_card');
      b.store.debugAfterStep = (_) async => throw StateError('killed');
      await expectLater(b.store.adoptOld(), throwsStateError);
      expect(old().existsSync(), isTrue);
      expect(Directory('${b.dir.path}/chats').listSync(), hasLength(1));
      await b.restart();
      expect([b.chat.chats.length, b.chat.entries.length], [1, 8]);
      expect([old().existsSync(), old('.old').existsSync()], [false, true]);
      expect(b.chat.canUndo, isTrue);
    });

    test('новый файл не записать: разговор читается со старого места', () async {
      await place('v2_27_0_card');
      final file = File('${b.dir.path}/chats')..writeAsStringSync('занято');
      await b.chat.load();
      expect([b.chat.chats.length, b.chat.entries.length], [1, 8]);
      await b.chat.saved;
      expect(old().existsSync(), isTrue);
      file.deleteSync();
      await b.restart();
      expect([b.chat.chats.length, b.chat.entries.length], [1, 8]);
      expect(old().existsSync(), isFalse);
    });

    test('удалённый разговор из прежнего файла не возвращается', () async {
      await place('v2_27_0_card');
      await b.chat.load();
      b.chat.deleteChat(b.chat.chatId!);
      await b.restart();
      expect(b.chat.chats, isEmpty);
      expect(old('.old').existsSync(), isFalse);
    });

    test('испорченный прежний файл: разговор только для чтения, чат включён',
        () async {
      await place('v2_27_0_card');
      old().writeAsStringSync('{"v":1,"saved"');
      await b.chat.load();
      expect([b.chat.active, b.chat.chats.single.readOnly],
          [true, AiReadOnly.broken]);
      await b.talk('new');
      expect(b.answers, ['ok new']);
      await b.restart();
      expect(b.chat.chats, hasLength(2));
      expect(old('.old').existsSync(), isFalse);
    });

    test('прежняя сборка поработала после отката новой: её разговор — ещё один',
        () async {
      await b.on();
      await b.talk('mine');
      await b.chat.saved;
      final state = b.store.file.readAsStringSync();
      await place('v2_27_0_card');
      b.store.file.writeAsStringSync(state);
      await b.restart();
      expect(b.chat.chats, hasLength(2));
    });
  });
}
