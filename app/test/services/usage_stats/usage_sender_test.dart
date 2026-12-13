import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/screens/home/usage_stats_prompt.dart';
import 'package:lxbox/services/usage_stats/usage_counters.dart';
import 'package:lxbox/services/usage_stats/usage_dictionary.dart';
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

  late final sender = UsageSender(
    store: () async => store,
    resolvePath: (_) async => path,
    period: (s, n) async => days,
    report: (d, id, re, n) async => {
      'p': 'm',
      'id': id,
      if (re) 're': 1,
      'from': usageDate(d.first.day),
      'to': usageDate(d.last.day),
      'f': <String, num>{},
    },
    post: (p, api, body) async {
      posts.add((api, jsonDecode(body) as Map<String, dynamic>));
      await duringPost?.call();
      return answers.isEmpty ? const UsageAnswer(200, '{"ok":true,"next":1}') : answers.removeAt(0);
    },
    clock: () => now,
    random: Random(7),
    checkOnChange: false,
  );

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
      expect(h.store.file.path, endsWith('no_backup/usage_stats/state.json'));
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

    test('only through the tunnel: no tunnel — no request, delay re-rolled '
        'when it comes up', () async {
      await h.onAndPastDelay();
      h.path = null;
      expect(await h.sender.check(), UsageCheck.noPath);
      expect((await h.s).delayUntil, isNull);
      expect(h.posts, isEmpty);
      h.path = const UsagePath.plain();
      expect(await h.sender.check(), UsageCheck.delay);
    });

    test('no whole day — no request at all', () async {
      await h.onAndPastDelay();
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
