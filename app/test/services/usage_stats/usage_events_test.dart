import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/usage_stats/usage_counters.dart';
import 'package:lxbox/services/usage_stats/usage_dictionary.dart';
import 'package:lxbox/services/usage_stats/usage_events.dart';
import 'package:lxbox/services/usage_stats/usage_report.dart';

/// Статистика использования, этап 2 — счётчики событий, вид сети, «один раз».
void main() {
  final dictionary =
      UsageDictionary.parse(File(kUsageDictionaryAsset).readAsStringSync());
  int at(int day, int hour, [int minute = 0]) =>
      DateTime(2026, 12, day, hour, minute).millisecondsSinceEpoch;
  const h = 3600 * 1000;
  final now = DateTime(2026, 12, 13, 12);
  List<UsageDay> period([String journal = '']) =>
      reduceUsageJournal(journal: journal, now: now);

  Map<String, num> f(Map<int, num> features, [List<UsageDay>? days]) =>
      (buildUsageReport(
        dictionary: dictionary,
        context: const UsageReportContext(
            version: '2.28.0', channel: 'github', sdk: 35, lang: 'en'),
        days: days ?? period(),
        features: features,
      )['f'] as Map)
          .cast<String, num>();

  group('events by day', () {
    test('only whole days of the period count; today and older days do not',
        () {
      final bg = '2026-12-10 1200 5\n2026-12-11 1200 1\n2026-12-12 1201 3\n'
          '2026-12-13 1200 9\n';
      final ui = '2026-12-11 1200 2\n2026-12-12 1200 1\n';
      final r = usageEventRates([bg, ui], period());
      expect(r[1200], (1 + 2 + 1) / 2);
      expect(r[1201], 3 / 2);
      expect(r.containsKey(1202), isFalse);
    });

    test('rate: one decimal, ceiling 1000, zero is not sent', () {
      final days = period();
      final rates =
          usageEventRates(['2026-12-11 852 1\n2026-12-12 852 0\n'
              '2026-12-11 856 5000\n2026-12-12 856 1\n2026-12-11 2000 1\n'
              '2026-12-12 2000 0\n'], days);
      final out = f(rates, days);
      expect(out['852'], 0.5);
      expect(out['856'], 1000);
      expect(out['2000'], 0.5);
      final third = f({1400: 1 / 3}, days);
      expect(third['1400'], 0.3);
      expect(f({1400: 0}, days).containsKey('1400'), isFalse);
    });

    test('no whole day — no rates', () {
      expect(
          usageEventRates(['2026-12-13 1200 1\n'],
              reduceUsageJournal(journal: '', now: now, since: now)),
          isEmpty);
    });

    test('unreadable file counts as empty', () {
      expect(parseUsageEvents('\u0000\u0001\u0002 binary'), isEmpty);
      expect(parseUsageEvents('2026-12-12 1200\n2026-12-12 x 1\n'), isEmpty);
      expect(parseUsageEvents('2026-12-12 1200 2\ngarbage\n'), {
        '2026-12-12': {1200: 2}
      });
    });

    test('a failure is split by network kind in the screen lines', () {
      final out = f({1200: 1, 1201: 0.5, 1202: 0.5});
      expect(out, {'1200': 1, '1201': 0.5, '1202': 0.5});
    });
  });

  group('network kind', () {
    test('VPN time on Wi-Fi and on mobile data over midnight', () {
      // 11-е 22:00 на Wi-Fi, 12-е 01:00 — мобильная, 12-е 03:00 — стоп.
      final journal = [
        's ${at(11, 22)} 0',
        'W ${at(11, 22)} 0',
        'M ${at(12, 1)} ${3 * h}',
        'e ${at(12, 3)} ${5 * h}',
      ].join('\n');
      final days = period(journal);
      expect(days[0].wifiSeconds, 2 * 3600);
      expect(days[1].wifiSeconds, 3600);
      expect(days[1].cellSeconds, 2 * 3600);
      final shares = usageNetworkShares(days);
      expect(shares[950], 0.6);
      expect(shares[951], 0.4);
      final out = f(shares, days);
      expect(out['950'], 0.6);
      expect(out['951'], 0.4);
    });

    test('a session carried from the window border keeps its kind', () {
      final journal = [
        'c ${at(11, 0)} 100',
        'M ${at(11, 0)} 100',
        'e ${at(11, 6)} ${100 + 6 * h}',
      ].join('\n');
      final days = period(journal);
      expect(days[0].cellSeconds, 6 * 3600);
      expect(days[0].starts, 0);
    });

    test('time before the first mark and on other networks is neither', () {
      final journal = [
        's ${at(12, 9)} 0',
        'O ${at(12, 10)} $h',
        'e ${at(12, 11)} ${2 * h}',
      ].join('\n');
      final d = period(journal).last;
      expect(d.seconds, 7200);
      expect(d.wifiSeconds + d.cellSeconds, 0);
    });

    test('a still running session ends at the alive mark', () {
      final days = reduceUsageJournal(
        journal: 's ${at(12, 9)} 0\nW ${at(12, 10)} $h\n',
        alive: 'a ${at(12, 12)} ${3 * h}',
        now: now,
      );
      expect(days.last.seconds, 3 * 3600);
      expect(days.last.wifiSeconds, 2 * 3600);
    });

    test('no VPN time — no shares', () {
      expect(usageNetworkShares(period()), isEmpty);
    });
  });

  group('sent once', () {
    final install = DateTime(2026, 12, 1, 10).millisecondsSinceEpoch;
    String first(DateTime t) => '${t.millisecondsSinceEpoch} $install';

    test('a new install sends both once facts', () {
      final o = usageOnceFeatures(
        newbie: '1\n',
        firstStart: first(DateTime(2026, 12, 3, 9)),
        state: {'first_server': UsageFirstServer.subscription},
      );
      expect(o, {959: 1, 958: 2});
      expect(f(o), {'958': 2, '959': 1});
    });

    test('day buckets', () {
      int code(DateTime t) => usageOnceFeatures(
          newbie: '1', firstStart: first(t), state: const {})[959]!.toInt();
      expect(code(DateTime(2026, 12, 1, 23)), 0);
      expect(code(DateTime(2026, 12, 4, 1)), 1);
      expect(code(DateTime(2026, 12, 8)), 4);
      expect(code(DateTime(2026, 12, 9)), 8);
    });

    test('an older install sends neither', () {
      expect(
          usageOnceFeatures(
              newbie: '0',
              firstStart: first(DateTime(2026, 12, 3)),
              state: {'first_server': 2}),
          isEmpty);
      expect(
          usageOnceFeatures(
              newbie: null, firstStart: '-', state: {'first_server': 2}),
          isEmpty);
    });

    test('not connected yet — nothing; unknown origin — only 959', () {
      expect(
          usageOnceFeatures(
              newbie: '1', firstStart: null, state: {'first_server': 3}),
          isEmpty);
      expect(
          usageOnceFeatures(
              newbie: '1',
              firstStart: first(DateTime(2026, 12, 1, 12)),
              state: const {}),
          {959: 0});
    });

    test('after the once report is sent it is never sent again', () {
      expect(
          usageOnceFeatures(
            newbie: '1',
            firstStart: first(DateTime(2026, 12, 3)),
            state: {'first_server': 1, kUsageOnceSentKey: 1},
          ),
          isEmpty);
    });
  });

  group('latest values', () {
    test('server pick and non-answering share', () {
      final s = parseUsageState('pick 1\nsilent 2\nfirst_server 4\ngarbage\n');
      expect(usageStateFeatures(s), {10: 1, 953: 2});
      expect(f(usageStateFeatures({'pick': 0, 'silent': 0})), isEmpty);
    });

    test('Auto switches: only Direction auto groups, a real change', () {
      const auto = {'vpn-1-auto', 'vpn-2-auto'};
      expect(
          usageAutoSwitches({
            'vpn-1': 'vpn-1-auto',
            'vpn-2': 'vpn-2-auto',
            'vpn-1-auto': 'a',
            'vpn-2-auto': 'x',
            'sub-auto': 'p'
          }, {
            'vpn-1': 'vpn-1-auto',
            'vpn-2': 'vpn-2-auto',
            'vpn-1-auto': 'b',
            'vpn-2-auto': 'x',
            'sub-auto': 'q'
          }, auto),
          1);
      // Направление на сервере, выбранном руками: автогруппа переключается
      // вхолостую — не в счёт.
      expect(
          usageAutoSwitches({'vpn-1': 'srv', 'vpn-1-auto': 'a'},
              {'vpn-1': 'srv', 'vpn-1-auto': 'b'}, auto),
          0);
      // После остановки снимок пуст; группа без выбора — не переключение.
      expect(usageAutoSwitches({}, {'vpn-1-auto': 'b'}, auto), 0);
      expect(usageAutoSwitches({'vpn-1-auto': ''}, {'vpn-1-auto': 'b'}, auto), 0);
    });

    test('Auto switches carry the group and both servers (urltest event)', () {
      final s = autoGroupSwitches(
          {'vpn-1': 'vpn-1-auto', 'vpn-1-auto': 'a'},
          {'vpn-1': 'vpn-1-auto', 'vpn-1-auto': 'b'},
          {'vpn-1-auto'});
      expect(s, hasLength(1));
      expect((s.single.group, s.single.from, s.single.to),
          ('vpn-1-auto', 'a', 'b'));
    });

    test('server pick: Auto, by hand, direct', () {
      expect(usagePickCode('vpn-1', 'vpn-1-auto'), 0);
      expect(usagePickCode('vpn-1', 'my server'), 1);
      expect(usagePickCode('vpn-1', 'direct-out'), 2);
      expect(usagePickCode('vpn-1', ''), isNull);
      expect(usagePickCode(null, 'x'), isNull);
    });

    test('non-answering share by the last check', () {
      expect(usageSilentShareCode(const []), isNull);
      expect(usageSilentShareCode(const [100, 200, -1, 300]), 0);
      expect(usageSilentShareCode(const [100, -1, -1, 300]), 1);
      expect(usageSilentShareCode(const [-1, -1, -1, 300]), 2);
    });
  });

  test('marker strings never reach the files or the report', () {
    const markers = [
      'connection refused by 203.0.113.7',
      'https://sub.example.com/secret-token',
      'MyHomeWifi-SSID',
      'org.example.app',
    ];
    // Файлы событий и значений хранят только числа: строки с текстом не
    // читаются ни как событие, ни как значение.
    final text = [
      for (final m in markers) '2026-12-12 $m 1',
      for (final m in markers) '$m 1',
      '2026-12-12 1200 1',
    ].join('\n');
    final events = parseUsageEvents(text);
    expect(events, {
      '2026-12-12': {1200: 1}
    });
    final state = parseUsageState(text);
    final out = f({
      ...usageEventRates([text], period()),
      ...usageStateFeatures(state),
    });
    final json = jsonEncode(out);
    for (final m in markers) {
      expect(json.contains(m), isFalse);
    }
  });
}
