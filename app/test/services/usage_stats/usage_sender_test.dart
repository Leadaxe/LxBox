import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/screens/home/usage_stats_prompt.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/usage_stats/usage_counters.dart';
import 'package:lxbox/services/usage_stats/usage_dictionary.dart';
import 'package:lxbox/services/usage_stats/usage_events.dart';
import 'package:lxbox/services/usage_stats/usage_identity.dart';
import 'package:lxbox/services/usage_stats/usage_sender.dart';

/// Статистика использования, этап 3: ID, условия отправки, ответы сервера,
/// «Delete my data», разовый вопрос. Сеть не трогается: запрос — подменная
/// функция, транспорт — локальный сервер на 127.0.0.1.

final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');

class _Harness {
  _Harness(this.dir) : store = UsageStatsStore(dir);

  final Directory dir;
  final UsageStatsStore store;
  DateTime now = DateTime(2026, 12, 13, 12);
  UsagePath? path = const UsagePath.plain();
  List<UsageDay> days = [UsageDay(DateTime(2026, 12, 12))];
  final answers = <UsageAnswer>[];
  final posts = <(String, Map<String, dynamic>)>[];
  Future<void> Function()? duringPost;
  Future<void> Function()? duringPath;
  int onceMarks = 0;
  final schedules = <(DateTime?, bool)>[];
  final roamingFlags = <bool>[];
  bool roaming = false;

  /// Захват Kotlin (один на процесс `:ui`): общий у всех отправщиков стенда.
  String? claimedBy;

  Future<Map<String, Object?>> report(
          List<UsageDay> d, String id, bool re, DateTime n) async =>
      {
        'p': 'm',
        'id': id,
        if (re) 're': 1,
        if (d.isNotEmpty) 'from': usageDate(d.first.day),
        if (d.isNotEmpty) 'to': usageDate(d.last.day),
        'f': <String, num>{...f},
      };
  Map<String, num> f = {};

  UsageSender make({int seed = 11}) => UsageSender(
        store: () async => store,
        resolvePath: (_) async {
          // Путь — на момент вызова; хук меняет его для следующих проверок.
          final p = path;
          final d = duringPath;
          duringPath = null;
          await d?.call();
          return p;
        },
        period: (s, n) async => days,
        report: report,
        post: (p, api, body) async {
          posts.add((api, jsonDecode(body) as Map<String, dynamic>));
          await duringPost?.call();
          return answers.isEmpty
              ? const UsageAnswer(200, '{"ok":true,"next":1}')
              : answers.removeAt(0);
        },
        clock: () => now,
        random: Random(seed),
        claim: (t) async {
          if (claimedBy != null && claimedBy != t) return false;
          claimedBy = t;
          return true;
        },
        release: (t) async {
          if (claimedBy == t) claimedBy = null;
        },
        schedule: (due, tunnel, notRoaming) async {
          schedules.add((due, tunnel));
          roamingFlags.add(notRoaming);
        },
        roaming: () async => roaming,
        markOnceSent: () async => onceMarks++,
        checkOnChange: false,
      );

  late final sender = make(seed: 7);

  Future<UsageStatsState> get s => store.read();

  /// Включить и пройти задержку: следующая [UsageSender.check] шлёт.
  Future<void> onAndPastDelay() async {
    await sender.setShare(true);
    await sender.check();
    final d = (await s).delayUntil!;
    now = d.add(const Duration(seconds: 1));
  }
}

void main() {
  late Directory tmp;
  late _Harness h;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('lxbox_usage_send_');
    h = _Harness(Directory('${tmp.path}/no_backup/$kUsageStatsDir'));
  });
  tearDown(() async {
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  group('ID', () {
    test('UUID v4 from a secure random', () {
      final a = newUsageId();
      expect(a, matches(_uuid));
      expect(newUsageId(), isNot(a));
    });

    test('turning on creates the ID and the 30-day marker; off erases both '
        'and cuts the counters to 2 days', () async {
      await h.sender.setShare(true);
      var s = await h.s;
      expect(s.share, isTrue);
      expect(s.id, matches(_uuid));
      expect(s.windowDays, 30);
      expect(h.store.windowMarker.readAsStringSync(), '30');

      await h.sender.setShare(false);
      s = await h.s;
      expect(s.share, isFalse);
      expect(s.id, isNull);
      expect(s.windowDays, 2);
      expect(s.floor, '2026-12-10'); // остаются 11-е и 12-е
      expect(h.store.windowMarker.existsSync(), isFalse);

      await h.sender.setShare(true);
      expect((await h.s).id, matches(_uuid));
    });

    test('turning off never moves the cut back', () async {
      await h.store.write(const UsageStatsState(share: true, floor: '2026-12-12'));
      await h.sender.setShare(false);
      expect((await h.s).floor, '2026-12-12');
    });

    test('replaced after 12 months, without the re mark', () async {
      await h.onAndPastDelay();
      final old = (await h.s).id;
      await h.store.write((await h.s).copyWith(
          idCreated: h.now.subtract(const Duration(days: 366))));
      await h.sender.check();
      final sent = h.posts.single.$2;
      expect(sent['id'], isNot(old));
      expect(sent['id'], (await h.s).id);
      expect(sent.containsKey('re'), isFalse);
    });

    test('the state file lives in no_backup next to the counters', () async {
      await h.sender.setShare(true);
      expect(h.store.file.path, endsWith('no_backup/usage_stats/share.json'));
    });
  });

  group('when a report is sent', () {
    test('switch off — nothing', () async {
      expect(await h.sender.check(), UsageCheck.off);
      expect(h.posts, isEmpty);
    });

    test('random delay of 5–60 minutes once the conditions are first met',
        () async {
      await h.sender.setShare(true);
      expect(await h.sender.check(), UsageCheck.delay);
      final d = (await h.s).delayUntil!;
      final m = d.difference(h.now).inMinutes;
      expect(m, inInclusiveRange(5, 60));
      h.now = d.subtract(const Duration(minutes: 1));
      expect(await h.sender.check(), UsageCheck.delay);
      expect((await h.s).delayUntil, d, reason: 'not re-rolled on every check');
      h.now = d;
      expect(await h.sender.check(), UsageCheck.sent);
      expect(h.posts, hasLength(1));
    });

    test('only through the tunnel: the delay expired while the tunnel was '
        'down — sent at the first check with the tunnel', () async {
      await h.onAndPastDelay();
      final d = (await h.s).delayUntil!;
      h.path = null;
      expect(await h.sender.check(), UsageCheck.noPath);
      expect((await h.s).delayUntil, d, reason: 'kept without a path');
      expect(h.posts, isEmpty);
      h.now = h.now.add(const Duration(hours: 5));
      expect(await h.sender.check(), UsageCheck.noPath);
      h.path = const UsagePath.plain();
      expect(await h.sender.check(), UsageCheck.sent);
      expect(h.posts, hasLength(1));
    });

    test('roaming with "Don\'t send while roaming" on (the default): '
        'nothing is sent, the delay and data stay; sent once out of roaming',
        () async {
      await h.onAndPastDelay();
      final before = await h.s;
      h.roaming = true;
      expect(await h.sender.check(), UsageCheck.roaming);
      expect(h.posts, isEmpty);
      final after = await h.s;
      expect(after.delayUntil, before.delayUntil, reason: 'delay kept');
      expect(after.notBefore, before.notBefore, reason: 'schedule kept');
      expect(after.floor, before.floor, reason: 'period kept');
      expect(h.roamingFlags.last, isTrue,
          reason: 'the background job is told to wait out roaming');
      h.roaming = false;
      expect(await h.sender.check(), UsageCheck.sent);
      expect(h.posts, hasLength(1));
    });

    test('roaming with "Don\'t send while roaming" off — sent', () async {
      await h.onAndPastDelay();
      await h.sender.setNoRoaming(false);
      h.roaming = true;
      expect(await h.sender.check(), UsageCheck.sent);
      expect(h.roamingFlags.last, isFalse);
    });

    test('"Don\'t send while roaming": a file without the key reads as on; '
        'the value is written', () async {
      expect(UsageStatsState.fromJson({'share': true}).noRoaming, isTrue);
      expect(UsageStatsState.fromJson({'no_roaming': false}).noRoaming, isFalse);
      expect(const UsageStatsState().toJson()['no_roaming'], isTrue);
    });

    test('the delay survives a disconnect: not re-rolled when the tunnel '
        'comes back, sent at its end', () async {
      await h.sender.setShare(true);
      expect(await h.sender.check(), UsageCheck.delay);
      final d = (await h.s).delayUntil!;
      h.now = h.now.add(const Duration(minutes: 2));
      h.path = null;
      expect(await h.sender.check(), UsageCheck.noPath);
      expect((await h.s).delayUntil, d);
      // Срок без пути уходит Android-заданию как есть.
      expect(h.schedules.last.$1, d);
      h.path = const UsagePath.plain();
      expect(await h.sender.check(), UsageCheck.delay);
      expect((await h.s).delayUntil, d, reason: 'not re-rolled');
      expect(h.posts, isEmpty);
      h.now = d;
      expect(await h.sender.check(), UsageCheck.sent);
      expect(h.posts, hasLength(1));
      expect((await h.s).delayUntil, isNull);
    });

    test('a delay more than 60 minutes ahead (clock set back) is rolled again',
        () async {
      await h.sender.setShare(true);
      await h.store.write((await h.s)
          .copyWith(delayUntil: h.now.add(const Duration(days: 2))));
      h.path = null;
      expect(await h.sender.check(), UsageCheck.noPath);
      expect(h.schedules.last.$1, h.now,
          reason: 'the background job is not held for two days');
      h.path = const UsagePath.plain();
      expect(await h.sender.check(), UsageCheck.delay);
      final m = (await h.s).delayUntil!.difference(h.now).inMinutes;
      expect(m, inInclusiveRange(5, 60));
    });

    test('no whole day and the registration is done — no request at all',
        () async {
      await h.onAndPastDelay();
      await h.store.write((await h.s).copyWith(registered: true));
      h.days = [];
      expect(await h.sender.check(), UsageCheck.noDays);
      expect(h.posts, isEmpty);
    });

    test('accepted: the period is cleared, next in `next` days', () async {
      await h.onAndPastDelay();
      h.answers.add(const UsageAnswer(200, '{"ok":true,"next":3}'));
      await h.sender.check();
      final s = await h.s;
      expect(s.floor, '2026-12-12');
      expect(s.lastSent, h.now);
      expect(s.notBefore, h.now.add(const Duration(days: 3)));
      expect(s.lastResult, 'accepted');
      h.now = h.now.add(const Duration(days: 2));
      expect(await h.sender.check(), UsageCheck.wait);
      expect(h.posts, hasLength(1));
    });

    test('skipDelay (Debug API "send now") lifts only the delay', () async {
      await h.sender.setShare(true);
      expect(await h.sender.check(skipDelay: true), UsageCheck.sent);
      expect(await h.sender.check(skipDelay: true), UsageCheck.wait);
      h.path = null;
      expect(await h.sender.check(skipDelay: true, skipWait: true),
          UsageCheck.noPath);
    });

    test('a next-attempt time further than 7 days (clock set back) is not '
        'waited for', () async {
      await h.onAndPastDelay();
      await h.store.write((await h.s)
          .copyWith(notBefore: h.now.add(const Duration(days: 30))));
      expect(await h.sender.check(), UsageCheck.sent);
    });

    test('switch turned off while the request was out — the answer is not '
        'applied over it', () async {
      await h.onAndPastDelay();
      h.duringPost = () => h.store.write(const UsageStatsState());
      h.answers.add(const UsageAnswer(200, '{"ok":true,"newid":1}'));
      await h.sender.check();
      final s = await h.s;
      expect(s.share, isFalse);
      expect(s.id, isNull);
    });

    test('the next-attempt time is written before the request', () async {
      await h.onAndPastDelay();
      UsageStatsState? seen;
      h.duringPost = () async => seen = await h.s;
      h.answers.add(const UsageAnswer.none());
      await h.sender.check();
      expect(seen?.notBefore, isNotNull);
    });
  });

  group('server answers', () {
    const s0 = UsageStatsState(share: true, id: 'x', floor: '2026-12-01');
    final now = DateTime(2026, 12, 13, 12);
    UsageStatsState apply(UsageAnswer a, [UsageStatsState s = s0]) =>
        applyUsageAnswer(s, a, now: now, periodTo: '2026-12-12', random: Random(1));

    test('`next` outside 1…7 or not a whole number means one day', () {
      for (final body in [
        '{"ok":true}',
        '{"ok":true,"next":0}',
        '{"ok":true,"next":8}',
        '{"ok":true,"next":"2"}',
        '{"ok":true,"next":2.5}',
      ]) {
        expect(apply(UsageAnswer(200, body)).notBefore,
            now.add(const Duration(days: 1)),
            reason: body);
      }
      expect(apply(const UsageAnswer(200, '{"ok":true,"next":7}')).notBefore,
          now.add(const Duration(days: 7)));
    });

    test('503 pause: keep the period, come back in N days', () {
      final s = apply(const UsageAnswer(503, '{"ok":false,"next":2}'));
      expect(s.floor, '2026-12-01');
      expect(s.notBefore, now.add(const Duration(days: 2)));
      expect(s.id, 'x');
      expect(s.lastResult, 'refused');
    });

    test('429 with newid: same period, new ID marked re', () {
      final s =
          apply(const UsageAnswer(429, '{"ok":false,"next":1,"newid":1}'));
      expect(s.floor, '2026-12-01');
      expect(s.id, matches(_uuid));
      expect(s.re, isTrue);
      expect(s.idCreated, now);
    });

    test('200 with newid: period cleared, the next report goes with a new ID',
        () {
      final s = apply(const UsageAnswer(200, '{"ok":true,"next":1,"newid":1}'));
      expect(s.floor, '2026-12-12');
      expect(s.id, isNot('x'));
      expect(s.re, isTrue);
    });

    test('unknown codes and a non-JSON body: keep, retry no earlier than a day',
        () {
      for (final a in [
        const UsageAnswer(500, 'oops'),
        const UsageAnswer(520, '<html>cloudflare</html>'),
        const UsageAnswer(403, ''),
        const UsageAnswer(502, null),
        const UsageAnswer(200, '<html>portal</html>'),
        const UsageAnswer(200, '{"ok":false}'),
      ]) {
        final s = apply(a);
        expect(s.floor, '2026-12-01', reason: '${a.code} ${a.body}');
        expect(s.notBefore, now.add(const Duration(days: 1)));
        expect(s.share, isTrue);
      }
    });

    test('400 and 413: the period is dropped', () {
      for (final code in [400, 413]) {
        final s = apply(UsageAnswer(code, '{"ok":false}'));
        expect(s.floor, '2026-12-12');
        expect(s.lastResult, 'dropped');
        expect(s.notBefore, now.add(const Duration(days: 1)));
      }
    });

    test('no answer: retry no earlier than an hour', () {
      final s = apply(const UsageAnswer.none());
      expect(s.notBefore, now.add(const Duration(hours: 1)));
      expect(s.floor, '2026-12-01');
      expect(s.lastResult, 'no_answer');
      expect(s.lastCode, isNull);
    });

    test('stop: off, ID and period erased, never back by itself', () {
      final s = apply(const UsageAnswer(200, '{"ok":true,"stop":true}'));
      expect(s.share, isFalse);
      expect(s.id, isNull);
      expect(s.stopped, isTrue);
      expect(s.floor, '2026-12-10');
      expect(shouldAskUsageStats(s.copyWith(asked: false)), isFalse);
    });

    test('stop through the sender: no more reports until turned on', () async {
      await h.onAndPastDelay();
      h.answers.add(const UsageAnswer(200, '{"ok":true,"stop":true}'));
      await h.sender.check();
      h.now = h.now.add(const Duration(days: 10));
      expect(await h.sender.check(skipDelay: true, skipWait: true),
          UsageCheck.off);
      expect(h.posts, hasLength(1));
      expect(h.store.windowMarker.existsSync(), isFalse);
      await h.sender.setShare(true);
      expect((await h.s).stopped, isFalse);
    });

    test('re goes in exactly one accepted report', () async {
      await h.onAndPastDelay();
      h.answers
        ..add(const UsageAnswer(429, '{"ok":false,"next":1,"newid":1}'))
        ..add(const UsageAnswer(503, '{"ok":false,"next":1}'))
        ..add(const UsageAnswer(200, '{"ok":true,"next":1}'))
        ..add(const UsageAnswer(200, '{"ok":true,"next":1}'));
      for (var i = 0; i < 4; i++) {
        await h.sender.check(skipDelay: true);
        h.now = h.now.add(const Duration(days: 1, minutes: 1));
      }
      final res = h.posts.map((p) => p.$2['re']).toList();
      expect(res, [null, 1, 1, null]);
      expect(h.posts[1].$2['id'], isNot(h.posts[0].$2['id']));
      expect(h.posts[3].$2['id'], h.posts[1].$2['id']);
    });
  });


  group('registration — a report without days', () {
    const period = [
      'from', 'to', 'days', 'active_days', 'act', 'on_share', 'starts_per_day'
    ];

    test('no whole day, nothing settled: one request at once, no period '
        'fields, the sent-through day stays, next in a day', () async {
      h.days = [];
      await h.sender.setShare(true);
      expect(await h.sender.check(), UsageCheck.registration,
          reason: 'no random delay');
      expect(h.posts, hasLength(1));
      final (api, body) = h.posts.single;
      expect(api, kUsageReportPath);
      for (final k in period) {
        expect(body.containsKey(k), isFalse, reason: k);
      }
      expect(body['id'], (await h.s).id);
      final s = await h.s;
      expect(s.registered, isTrue);
      expect(s.floor, isNull);
      expect(s.notBefore, h.now.add(const Duration(days: 1)));
      expect(s.delayUntil, isNull);
    });

    test('the sent-through day does not move on 200 or 400', () async {
      for (final code in [200, 400]) {
        h.days = [];
        h.posts.clear();
        await h.store.write(const UsageStatsState(floor: '2026-12-10'));
        h.answers.add(UsageAnswer(code, '{"ok":true}'));
        await h.sender.setShare(true);
        expect(await h.sender.check(), UsageCheck.registration);
        expect((await h.s).floor, '2026-12-10', reason: '$code');
        expect((await h.s).registered, isTrue);
      }
    });

    test('sent once: not again for the same ID', () async {
      h.days = [];
      await h.sender.setShare(true);
      await h.sender.check();
      h.now = h.now.add(const Duration(days: 1, minutes: 1));
      expect(await h.sender.check(), UsageCheck.noDays);
      expect(h.posts, hasLength(1));
    });

    test('an accepted regular report settles it too', () async {
      await h.onAndPastDelay();
      expect(await h.sender.check(), UsageCheck.sent);
      expect((await h.s).registered, isTrue);
      h.days = [];
      h.now = h.now.add(const Duration(days: 2));
      expect(await h.sender.check(), UsageCheck.noDays);
      expect(h.posts, hasLength(1));
    });

    test('a person who agrees with whole days already sends a regular report',
        () async {
      await h.sender.setShare(true);
      expect(await h.sender.check(), UsageCheck.delay);
      expect(h.posts, isEmpty);
    });

    for (final code in [400, 413]) {
      test('$code: settled, never repeated', () async {
        h.days = [];
        h.answers.add(UsageAnswer(code, '{"error":"bad"}'));
        await h.sender.setShare(true);
        await h.sender.check();
        final s = await h.s;
        expect(s.registered, isTrue);
        expect(s.floor, isNull);
        h.now = h.now.add(const Duration(days: 3));
        expect(await h.sender.check(), UsageCheck.noDays);
        expect(h.posts, hasLength(1));
      });
    }

    test('no answer: again in an hour', () async {
      h.days = [];
      h.answers.add(const UsageAnswer.none());
      await h.sender.setShare(true);
      await h.sender.check();
      final s = await h.s;
      expect(s.registered, isFalse);
      expect(s.notBefore, h.now.add(const Duration(hours: 1)));
      h.now = h.now.add(const Duration(minutes: 59));
      expect(await h.sender.check(), UsageCheck.wait);
      h.now = h.now.add(const Duration(minutes: 2));
      expect(await h.sender.check(), UsageCheck.registration);
      expect(h.posts, hasLength(2));
      expect((await h.s).registered, isTrue);
    });

    test('429 and 503: not settled, again after `next` days as a report',
        () async {
      h.days = [];
      h.answers.add(const UsageAnswer(503, '{"next":2}'));
      await h.sender.setShare(true);
      await h.sender.check();
      final s = await h.s;
      expect(s.registered, isFalse);
      expect(s.notBefore, h.now.add(const Duration(days: 2)));
      h.now = h.now.add(const Duration(days: 2, minutes: 1));
      expect(await h.sender.check(), UsageCheck.registration);
    });

    test('an answer that is not the server (502, 520, not JSON): again in an '
        'hour; the server\'s 503 with a body: after `next` days', () async {
      h.days = [];
      h.answers.add(const UsageAnswer(502, '<html>Bad gateway</html>'));
      await h.sender.setShare(true);
      await h.sender.check();
      expect((await h.s).notBefore, h.now.add(const Duration(hours: 1)));
      expect((await h.s).registered, isFalse);
      h.now = h.now.add(const Duration(hours: 1, minutes: 1));
      h.answers.add(const UsageAnswer(503, '{"next":3}'));
      expect(await h.sender.check(), UsageCheck.registration);
      expect((await h.s).notBefore, h.now.add(const Duration(days: 3)));
    });

    test('updated from an older version whose ID the server already accepted '
        '— no registration', () async {
      h.days = [];
      await h.store.dir.create(recursive: true);
      await h.store.file.writeAsString(jsonEncode({
        'share': true,
        'only_tunnel': true,
        'id': '7f3c9a52-0000-4000-8000-000000000000',
        'id_at': '2026-12-01T10:00:00.000',
        'floor': '2026-12-11',
        'last_sent': '2026-12-12T09:00:00.000',
        'not_before': '2026-12-13T09:00:00.000',
        'last_result': 'accepted',
      }));
      expect((await h.s).registered, isTrue);
      expect(await h.sender.check(), UsageCheck.noDays);
      expect(h.posts, isEmpty);
      // Без отправок в прежней версии — регистрация нужна.
      await h.store.file.writeAsString(jsonEncode({
        'share': true,
        'id': '7f3c9a52-0000-4000-8000-000000000000',
        'id_at': '2026-12-12T10:00:00.000',
      }));
      expect((await h.s).registered, isFalse);
      // Отправки прежнего ID не в счёт: выключили и включили до обновления —
      // ID выдан после последней отправки.
      await h.store.file.writeAsString(jsonEncode({
        'share': true,
        'id': '7f3c9a52-0000-4000-8000-000000000001',
        'id_at': '2026-12-12T12:00:00.000',
        'floor': '2026-12-11',
        'last_sent': '2026-12-12T09:00:00.000',
        'last_result': 'accepted',
      }));
      expect((await h.s).registered, isFalse);
      // Сброшенная сервером (400) сводка этого ID — тоже знакомство.
      await h.store.file.writeAsString(jsonEncode({
        'share': true,
        'id': '7f3c9a52-0000-4000-8000-000000000001',
        'id_at': '2026-12-12T12:00:00.000',
        'last_result': 'dropped',
        'last_at': '2026-12-12T13:00:00.000',
      }));
      expect((await h.s).registered, isTrue);
      // Новый файл пишет ключ всегда: «нет ключа» значит только прежнюю версию.
      await h.store.write((await h.s).copyWith(registered: false));
      expect(jsonDecode(await h.store.file.readAsString())['reg'], isFalse);
    });

    test('no path — no registration', () async {
      h.days = [];
      h.path = null;
      await h.sender.setShare(true);
      expect(await h.sender.check(), UsageCheck.noPath);
      expect(h.posts, isEmpty);
    });

    test('switch off and on, or Delete my data: a new ID registers again, '
        'after the next-attempt time', () async {
      h.days = [];
      await h.sender.setShare(true);
      await h.sender.check();
      final first = (await h.s).id;
      await h.sender.setShare(false);
      await h.sender.setShare(true);
      expect((await h.s).registered, isFalse);
      expect(await h.sender.check(), UsageCheck.wait,
          reason: 'the next-attempt time still holds');
      h.now = h.now.add(const Duration(days: 1, minutes: 1));
      expect(await h.sender.check(), UsageCheck.registration);
      expect(h.posts.last.$2['id'], isNot(first));

      await h.sender.deleteMyData();
      await h.sender.setShare(true);
      h.now = h.now.add(const Duration(days: 1, minutes: 1));
      expect(await h.sender.check(), UsageCheck.registration);
      expect(h.posts.where((p) => p.$1 == kUsageReportPath), hasLength(3));
    });

    test('newid in the answer: a new ID marked re, and no registration for it',
        () async {
      h.days = [];
      h.answers.add(const UsageAnswer(200, '{"ok":true,"newid":1}'));
      await h.sender.setShare(true);
      await h.sender.check();
      final s = await h.s;
      expect(s.re, isTrue);
      expect(usageRegistrationDue(s), isFalse);
      h.now = h.now.add(const Duration(days: 1, minutes: 1));
      expect(await h.sender.check(), UsageCheck.noDays);
      expect(h.posts, hasLength(1));
    });

    test('an ID replaced by the server before any registration waits for the '
        'regular report', () async {
      h.days = [];
      await h.sender.setShare(true);
      await h.store.write((await h.s).copyWith(re: true));
      expect(await h.sender.check(), UsageCheck.noDays);
      expect(h.posts, isEmpty);
    });

    test('the body equals what "See what is sent" builds at that moment',
        () async {
      h.days = [];
      await h.sender.setShare(true);
      h.f = {'959': 0, '1': 1};
      final p = await h.sender.previewInputs();
      final shown = await h.report(p.days, p.id!, p.re, h.now);
      await h.sender.check();
      expect(h.posts.single.$2, shown);
    });

    test('a check asked for while one runs is not lost', () async {
      h.days = [];
      h.path = null;
      await h.store.write(const UsageStatsState()
          .turnedOn(h.now, Random(1))
          .copyWith(asked: true));
      // Проверка на «подключается» ещё идёт, когда приходит «подключён».
      h.duringPath = () async {
        h.path = const UsagePath.plain();
        expect(await h.sender.check(), UsageCheck.busy);
      };
      expect(await h.sender.check(), UsageCheck.registration);
      expect(h.posts, hasLength(1));
    });

    test('the window and the windowless pass never send at once', () async {
      h.days = [];
      await h.sender.setShare(true);
      final other = h.make();
      h.claimedBy = 'the other engine';
      expect(await other.check(), UsageCheck.busy);
      expect(await h.sender.check(), UsageCheck.busy);
      expect(h.posts, isEmpty);
      h.claimedBy = null;
      expect(await other.check(), UsageCheck.registration);
      expect(h.claimedBy, isNull, reason: 'released after the check');
      expect(await h.sender.check(skipWait: true), UsageCheck.noDays,
          reason: 'the state is read inside the claim: already registered');
      expect(await h.sender.check(), UsageCheck.wait);
      expect(h.posts, hasLength(1));
    });
  });

  group('sent once (958, 959)', () {
    test('before: with no mark the values go in every report', () {
      const first = '1765612800000 1765526400000';
      final a = usageOnceFeatures(newbie: '1', firstStart: first, state: {});
      final b = usageOnceFeatures(newbie: '1', firstStart: first, state: {});
      expect(a, isNotEmpty);
      expect(b, a, reason: 'nothing marked them sent');
      expect(
          usageOnceFeatures(
              newbie: '1', firstStart: first, state: {kUsageOnceSentKey: 1}),
          isEmpty);
    });

    test('was: every accepted report carried 959; now: only the first',
        () async {
      // Файл последних значений — как его ведёт Kotlin; `f` — из него.
      Future<int> run({required bool mark}) async {
        final state = <String, int>{};
        final hh = _Harness(Directory('${tmp.path}/m$mark/no_backup/u'));
        final s = UsageSender(
          store: () async => hh.store,
          resolvePath: (_) async => const UsagePath.plain(),
          period: (s, n) async => [UsageDay(DateTime(n.year, n.month, n.day - 1))],
          report: (d, id, re, n) async => {
            'p': 'm',
            'id': id,
            'from': usageDate(d.first.day),
            'to': usageDate(d.last.day),
            'f': {
              for (final e in usageOnceFeatures(
                newbie: '1',
                firstStart: '1765612800000 1765526400000',
                state: state,
              ).entries)
                '${e.key}': e.value,
            },
          },
          post: (p, api, body) async {
            hh.posts.add((api, jsonDecode(body) as Map<String, dynamic>));
            return const UsageAnswer(200, '{"ok":true}');
          },
          clock: () => hh.now,
          random: Random(3),
          claim: (_) async => true,
          release: (_) async {},
          schedule: (_, _, _) async {},
          markOnceSent: mark
              ? () async => state[kUsageOnceSentKey] = 1
              : () async {},
          checkOnChange: false,
        );
        await s.setShare(true);
        for (var i = 0; i < 3; i++) {
          await s.check(skipDelay: true);
          hh.now = hh.now.add(const Duration(days: 1, minutes: 1));
        }
        return hh.posts.where((p) => (p.$2['f'] as Map).containsKey('959')).length;
      }

      expect(await run(mark: false), 3, reason: 'before: no writer of the mark');
      expect(await run(mark: true), 1);
    });

    test('marked once, after an accepted regular report that carried them',
        () async {
      await h.onAndPastDelay();
      h.f = {'959': 1};
      await h.sender.check();
      expect(h.onceMarks, 1);
    });

    test('not marked after a registration, a refused or a dropped report',
        () async {
      h.days = [];
      h.f = {'959': 1, '958': 2};
      await h.sender.setShare(true);
      expect(await h.sender.check(), UsageCheck.registration);
      expect(h.onceMarks, 0, reason: 'the server keeps no f of a registration');
      h.days = [UsageDay(DateTime(2026, 12, 13))];
      h.now = h.now.add(const Duration(days: 1, minutes: 1));
      h.answers
        ..add(const UsageAnswer(400))
        ..add(const UsageAnswer(503));
      await h.sender.check(skipDelay: true);
      h.now = h.now.add(const Duration(days: 1, minutes: 1));
      h.days = [UsageDay(DateTime(2026, 12, 14))];
      await h.sender.check(skipDelay: true);
      expect(h.posts, hasLength(3));
      expect(h.onceMarks, 0);
    });

    test('not marked when the report did not carry them', () async {
      await h.onAndPastDelay();
      await h.sender.check();
      expect(h.onceMarks, 0);
    });
  });

  group('windowless check', () {
    test('due time handed to the background job', () async {
      final now = DateTime(2026, 12, 13, 12);
      const off = UsageStatsState();
      expect(usageDueAt(off, now, hasDays: true), isNull);
      final on = off.turnedOn(now, Random(1));
      expect(usageDueAt(on, now, hasDays: false), now,
          reason: 'registration pending');
      expect(usageDueAt(on.copyWith(registered: true), now, hasDays: false),
          DateTime(2026, 12, 14), reason: 'nothing until local midnight');
      expect(usageDueAt(on.copyWith(registered: true), now, hasDays: true), now);
      final nb = now.add(const Duration(hours: 5));
      expect(usageDueAt(on.copyWith(notBefore: nb), now, hasDays: true), nb);
      expect(
          usageDueAt(on.copyWith(stopped: true), now, hasDays: true), isNull);
    });

    test('proxy-only mode on SOCKS with "only through the tunnel": never wake '
        'the job for statistics', () async {
      final hh = _Harness(Directory('${tmp.path}/socks/no_backup/u'));
      final schedules = <DateTime?>[];
      var socks = true;
      final s = UsageSender(
        store: () async => hh.store,
        resolvePath: (_) async => null,
        period: (_, _) async => const [],
        modeHasPath: (onlyTunnel) async => !onlyTunnel || !socks,
        schedule: (due, _, _) async => schedules.add(due),
        claim: (_) async => true,
        release: (_) async {},
        clock: () => hh.now,
        checkOnChange: false,
      );
      await s.setShare(true);
      expect(await s.check(), UsageCheck.noPath);
      expect(schedules.last, isNull);
      // Режим сохранили (ушли с SOCKS) — срок для фона сразу, без проверки.
      socks = false;
      await s.rescheduleBackground();
      expect(schedules.last, isNotNull);
      socks = true;
      await s.rescheduleBackground();
      expect(schedules.last, isNull);
      await s.setOnlyTunnel(false);
      await s.check();
      expect(schedules.last, isNotNull);
      expect(usageDueAt((await hh.store.read()), hh.now,
          hasDays: false, pathPossible: false), isNull);
    });

    test('every check hands the job the next due time and the tunnel rule',
        () async {
      h.days = [];
      await h.sender.setShare(true);
      await h.sender.check();
      expect(h.schedules.last,
          (h.now.add(const Duration(days: 1)), true));
      await h.sender.setShare(false);
      await h.sender.check();
      expect(h.schedules.last.$1, isNull);
    });

    test('the background pass runs the same check and send', () async {
      h.days = [];
      await h.sender.setShare(true);
      expect(await usageBackgroundCheck(due: false, sender: h.sender), isNull);
      expect(h.posts, isEmpty);
      expect(await usageBackgroundCheck(due: true, sender: h.sender),
          UsageCheck.registration);
      expect(h.posts, hasLength(1));
    });
  });

  group('Delete my data', () {
    test('accepted: the ID and the period are erased, the switch is off',
        () async {
      await h.sender.setShare(true);
      final id = (await h.s).id;
      h.answers.add(const UsageAnswer(200, '{"ok":true}'));
      expect(await h.sender.deleteMyData(), UsageDeleteResult.deleted);
      final (api, body) = h.posts.single;
      expect(api, kUsageDeletePath);
      expect(body, {'p': 'm', 'id': id});
      final s = await h.s;
      expect(s.id, isNull);
      expect(s.share, isFalse);
      expect(s.floor, '2026-12-10');
    });

    test('no tunnel or no answer: nothing erased', () async {
      await h.sender.setShare(true);
      final id = (await h.s).id;
      h.path = null;
      expect(await h.sender.deleteMyData(), UsageDeleteResult.unreachable);
      expect(h.posts, isEmpty);
      h.path = const UsagePath.plain();
      h.answers.add(const UsageAnswer.none());
      expect(await h.sender.deleteMyData(), UsageDeleteResult.unreachable);
      h.answers.add(const UsageAnswer(503, '{"ok":false}'));
      expect(await h.sender.deleteMyData(), UsageDeleteResult.refused);
      expect((await h.s).id, id);
      expect((await h.s).share, isTrue);
    });

    test('no ID — no request', () async {
      expect(await h.sender.deleteMyData(), UsageDeleteResult.noId);
      expect(h.posts, isEmpty);
    });

    test('the product letter equals the dictionary', () {
      final dict =
          UsageDictionary.parse(File(kUsageDictionaryAsset).readAsStringSync());
      expect(kUsageProduct, dict.product);
    });
  });

  group('one-time question', () {
    test('asked once; not after a stop; not when already on', () async {
      expect(shouldAskUsageStats(await h.s), isTrue);
      await h.sender.markAsked();
      expect(shouldAskUsageStats(await h.s), isFalse);
      expect(shouldAskUsageStats(const UsageStatsState(stopped: true)), isFalse);
      expect(shouldAskUsageStats(const UsageStatsState(share: true)), isFalse);
    });

    test('turning the switch in Settings also counts as answered', () async {
      await h.sender.setShare(false);
      expect(shouldAskUsageStats(await h.s), isFalse);
    });
  });

  group('period window', () {
    // Журнал: туннель работал по часу каждый день с 1 по 12 декабря.
    late UsageCounterFiles files;
    final now = DateTime(2026, 12, 13, 12);
    setUp(() async {
      files = UsageCounterFiles(h.dir);
      await files.dir.create(recursive: true);
      final lines = StringBuffer();
      for (var d = 1; d <= 12; d++) {
        final t = DateTime(2026, 12, d, 10).millisecondsSinceEpoch;
        lines
          ..writeln('s $t ${d * 100000000}')
          ..writeln('e ${t + 3600000} ${d * 100000000 + 3600000}');
      }
      await files.journal.writeAsString(lines.toString());
      await files.since.writeAsString(DateTime(2026, 11, 1).toIso8601String());
    });

    test('off: the last 2 days; on: up to 30; floor cuts the sent days', () async {
      var days = await readUsagePeriod(files, const UsageStatsState(), now);
      expect(days.map((d) => d.day.day), [11, 12]);
      days = await readUsagePeriod(files, const UsageStatsState(share: true), now);
      expect(days.first.day, DateTime(2026, 11, 13));
      expect(days.where((d) => d.active), hasLength(12));
      days = await readUsagePeriod(
          files, const UsageStatsState(share: true, floor: '2026-12-09'), now);
      expect(days.map((d) => d.day.day), [10, 11, 12]);
      days = await readUsagePeriod(
          files, const UsageStatsState(share: true, floor: '2026-12-12'), now);
      expect(days, isEmpty);
      // Отметка в будущем (часы переведены назад) не глушит статистику.
      days = await readUsagePeriod(
          files, const UsageStatsState(share: true, floor: '2026-12-20'), now);
      expect(days, hasLength(30));
    });
  });

  group('path', () {
    test('proxy-only: through the local proxy, never SOCKS-only', () {
      expect(
          usageProxyFor(
                  protocol: 'mixed',
                  listen: '0.0.0.0',
                  port: 2080,
                  auth: true,
                  user: 'u',
                  password: 'p@ss')
              ?.proxy,
          '127.0.0.1:2080');
      final authed = usageProxyFor(
          protocol: 'mixed',
          listen: '0.0.0.0',
          port: 2080,
          auth: true,
          user: 'u',
          password: 'p@ss');
      expect(authed?.user, 'u');
      expect(authed?.password, 'p@ss');
      expect(
          usageProxyFor(
                  protocol: 'http',
                  listen: '127.0.0.1',
                  port: 3000,
                  auth: false,
                  user: 'u',
                  password: 'p')
              ?.proxy,
          '127.0.0.1:3000');
      expect(
          usageProxyFor(
              protocol: 'socks',
              listen: '127.0.0.1',
              port: 2080,
              auth: false,
              user: '',
              password: ''),
          isNull);
    });

    test('server constant and paths carry no "vpn" or "proxy"', () {
      for (final s in [kUsageStatsServer, kUsageReportPath, kUsageDeletePath]) {
        expect(s.toLowerCase(), isNot(contains('vpn')));
        expect(s.toLowerCase(), isNot(contains('proxy')));
      }
      expect(kUsageStatsServer, 'https://stats.lxbox-bot.workers.dev');
    });
  });

  group('path by the running tunnel, not by saved settings', () {
    String cfg({required String type, bool tun = false, bool auth = false}) =>
        jsonEncode({
          'inbounds': [
            if (tun) {'type': 'tun', 'tag': 'tun-in'},
            {
              'type': type,
              'tag': 'mixed-in',
              'listen': '127.0.0.1',
              'listen_port': 2080,
              if (auth) 'users': [
                {'username': 'u', 'password': 'p w'}
              ],
            },
            {'type': 'http', 'tag': 'sysproxy-in', 'listen_port': 2090},
          ],
        });
    const savedHttp = VpnModeConfig(
        mode: 'proxy',
        proxyProtocol: 'http',
        proxyPort: 3128,
        proxyListen: '127.0.0.1',
        proxyAuthEnabled: false,
        proxyUsername: '',
        proxyPassword: '');
    final savedSocks = savedHttp.copyWith(proxyProtocol: 'socks');

    /// Отправщик стенда, у которого путь и признак «путь бывает» берутся
    /// настоящей цепочкой: ядро → файл → настройки.
    Future<(UsageCheck, DateTime?)> runWith({
      String? running,
      String? file,
      required VpnModeConfig saved,
    }) async {
      final hh = _Harness(Directory('${tmp.path}/p${running.hashCode}${file.hashCode}/no_backup/u'));
      Future<UsagePath?> tunnelPath() => usageTunnelPath(
          running: () async => running,
          file: () async => file,
          saved: () async => saved);
      DateTime? due = DateTime(2000);
      final s = UsageSender(
        store: () async => hh.store,
        resolvePath: (_) => tunnelPath(),
        period: (_, _) async => const [],
        report: hh.report,
        post: (p, api, body) async => const UsageAnswer.none(),
        modeHasPath: (o) => usageModeHasPath(o, tunnelPath: tunnelPath),
        schedule: (d, _, _) async => due = d,
        claim: (_) async => true,
        release: (_) async {},
        clock: () => hh.now,
        checkOnChange: false,
      );
      await s.setShare(true);
      return (await s.check(), due);
    }

    test('saved http, running socks: no send into the SOCKS listener, and the '
        'background job is handed no due time', () async {
      final (r, due) =
          await runWith(running: cfg(type: 'socks'), saved: savedHttp);
      expect(r, UsageCheck.noPath);
      expect(due, isNull);
    });

    test('saved socks, running http: sent, and the job keeps a due time',
        () async {
      final (r, due) =
          await runWith(running: cfg(type: 'http'), saved: savedSocks);
      expect(r, UsageCheck.registration);
      expect(due, isNotNull, reason: 'no answer — retry in an hour');
    });

    test('source order: the kernel, then the config file, then the settings',
        () async {
      // Ядро отвечает — файл и настройки не решают.
      expect((await usageTunnelPath(
              running: () async => cfg(type: 'http'),
              file: () async => cfg(type: 'socks'),
              saved: () async => savedSocks))
          ?.proxy, '127.0.0.1:2080');
      // Ядра нет — файл.
      expect(
          await usageTunnelPath(
              running: () async => null,
              file: () async => cfg(type: 'socks'),
              saved: () async => savedHttp),
          isNull);
      // Ни ядра, ни файла — настройки.
      expect((await usageTunnelPath(
              running: () async => null,
              file: () async => null,
              saved: () async => savedHttp))
          ?.proxy, '127.0.0.1:3128');
      expect((await usageTunnelPath(
              running: () async => throw StateError('no channel'),
              file: () async => throw const FileSystemException('none'),
              saved: () async => savedHttp))
          ?.proxy, '127.0.0.1:3128');
    });

    test('only the inbounds are parsed: a node list after them is not read',
        () {
      final raw = '{"log":{},"inbounds":[{"type":"http","tag":"mixed-in",'
          '"listen":"127.0.0.1","listen_port":2080,"x":"a]b\\"c["}],'
          '"outbounds":[{"broken json';
      expect(usageInboundsSlice(raw), startsWith('[{"type":"http"'));
      expect(usagePathFromConfig(raw)?.path?.proxy, '127.0.0.1:2080');
    });

    test('"inbounds" as a value before the real key is skipped; a slice '
        'without tun or mixed-in falls back to the full parse', () {
      const listener = '{"type":"socks","tag":"mixed-in","listen":"127.0.0.1",'
          '"listen_port":2080}';
      const asValue = '{"log":{"output":"inbounds"},"tag":"inbounds" ,'
          '"inbounds" : [$listener]}';
      expect(usageInboundsSlice(asValue), startsWith('[{"type":"socks"'));
      expect(usagePathFromConfig(asValue), isNotNull);
      expect(usagePathFromConfig(asValue)!.path, isNull, reason: 'SOCKS');
      // Первый настоящий ключ — чужой массив без приёмников (вложенный
      // объект раньше верхнего ключа): решает полный разбор.
      const nested = '{"x":{"inbounds":[{"type":"direct"}]},"inbounds":[{"type":'
          '"http","tag":"mixed-in","listen":"127.0.0.1","listen_port":2081}]}';
      expect(usagePathFromConfig(nested)?.path?.proxy, '127.0.0.1:2081');
    });

    test('statistics off: the tunnel config is not read at all', () async {
      var reads = 0;
      final s = UsageSender(
        store: () async => h.store,
        resolvePath: (_) async => null,
        period: (_, _) async => const [],
        modeHasPath: (_) async {
          reads++;
          return true;
        },
        schedule: (_, _, _) async {},
        claim: (_) async => true,
        release: (_) async {},
        clock: () => h.now,
        checkOnChange: false,
      );
      expect(await s.check(), UsageCheck.off);
      await s.rescheduleBackground();
      expect(reads, 0);
    });

    test('saved socks, running http: a path through the running listener',
        () async {
      final p = await usagePathChoose(
          cfg(type: 'http', auth: true), () async => savedSocks);
      expect(p?.proxy, '127.0.0.1:2080');
      expect(p?.user, 'u');
      expect(p?.password, 'p w');
      final mixed =
          await usagePathChoose(cfg(type: 'mixed'), () async => savedSocks);
      expect(mixed?.proxy, '127.0.0.1:2080');
      expect(mixed?.user, isNull);
    });

    test('a tunnel with tun: plain app traffic, whatever the saved mode',
        () async {
      final p = await usagePathChoose(
          cfg(type: 'socks', tun: true), () async => savedSocks);
      expect(p, isNotNull);
      expect(p!.viaProxy, isFalse);
    });

    test('config unreadable: the saved settings decide', () async {
      for (final raw in [null, '', 'not json', '{"inbounds":[]}']) {
        final p = await usagePathChoose(raw, () async => savedHttp);
        expect(p?.proxy, '127.0.0.1:3128', reason: '$raw');
        expect(await usagePathChoose(raw, () async => savedSocks), isNull);
      }
    });
  });

  group('transport (local server only)', () {
    late HttpServer server;
    late String base;
    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = 'http://127.0.0.1:${server.port}';
    });
    tearDown(() => server.close(force: true));

    test('posts JSON, reads at most 4 KB, does not follow redirects', () async {
      String? got;
      server.listen((req) async {
        got = await utf8.decoder.bind(req).join();
        if (req.uri.path == '/v1/report') {
          req.response
            ..statusCode = 200
            ..write('{"ok":true,"next":2}${' ' * 10000}');
        } else {
          req.response
            ..statusCode = 302
            ..headers.set('location', '$base/v1/report');
        }
        await req.response.close();
      });
      final a = await postUsage(
          const UsagePath.plain(), kUsageReportPath, '{"p":"m"}',
          server: base);
      expect(got, '{"p":"m"}');
      expect(a.code, 200);
      expect(a.body!.length, lessThanOrEqualTo(4096));
      final r = await postUsage(const UsagePath.plain(), '/moved', '{}',
          server: base);
      expect(r.code, 302);
    });

    test('through the local proxy: login and password reach it as they are',
        () async {
      String? auth;
      String? target;
      server.listen((req) async {
        final h = req.headers.value('proxy-authorization');
        auth = h == null ? null : utf8.decode(base64.decode(h.split(' ').last));
        target = req.uri.toString();
        req.response.write('{"ok":true}');
        await req.response.close();
      });
      final a = await postUsage(
          UsagePath.localProxy('127.0.0.1:${server.port}',
              user: 'u', password: 'p@s%s:x'),
          kUsageReportPath,
          '{}',
          server: 'http://stats.example.invalid');
      expect(a.accepted, isTrue);
      expect(auth, 'u:p@s%s:x');
      expect(target, 'http://stats.example.invalid/v1/report');
    });

    test('nothing listening — no answer', () async {
      final port = server.port;
      await server.close(force: true);
      final a = await postUsage(const UsagePath.plain(), kUsageReportPath, '{}',
          server: 'http://127.0.0.1:$port');
      expect(a.code, isNull);
    });
  });
}
