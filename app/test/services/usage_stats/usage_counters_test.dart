import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/usage_stats/usage_counters.dart';

/// Статистика использования — свод журнала туннеля по суткам.
void main() {
  int at(int day, int hour, [int minute = 0]) =>
      DateTime(2026, 12, day, hour, minute).millisecondsSinceEpoch;
  const h = 3600 * 1000;

  test('four simulated days give exactly two full days', () {
    final lines = <String>[];
    var el = 0;
    for (var d = 9; d <= 12; d++) {
      lines.add('s ${at(d, 9)} $el');
      el += 2 * h;
      lines.add('e ${at(d, 11)} $el');
    }
    final days = reduceUsageJournal(
      journal: lines.join('\n'),
      now: DateTime(2026, 12, 13, 12),
    );
    expect(days.map((d) => d.day.day), [11, 12]);
    for (final d in days) {
      expect(d.seconds, 7200);
      expect(d.starts, 1);
      expect(d.active, isTrue);
    }
  });

  test('a day with no tunnel is in the period with zeros', () {
    final days = reduceUsageJournal(
      journal: 's ${at(12, 9)} 0\ne ${at(12, 10)} $h\n',
      now: DateTime(2026, 12, 13, 8),
    );
    expect(days.map((d) => d.day.day), [11, 12]);
    expect(days.first.active, isFalse);
    expect(days.last.seconds, 3600);
  });

  test('tunnel running over midnight splits by day; start counted once', () {
    final days = reduceUsageJournal(
      journal: 's ${at(11, 22)} 0\ne ${at(12, 2)} ${4 * h}\n',
      now: DateTime(2026, 12, 13, 12),
    );
    expect(days.map((d) => (d.day.day, d.seconds, d.starts)),
        [(11, 7200, 1), (12, 7200, 0)]);
    expect(days.every((d) => d.active), isTrue);
  });

  test('a session still running ends at the last alive mark', () {
    final days = reduceUsageJournal(
      journal: 's ${at(11, 20)} 1000\n',
      alive: 'a ${at(13, 10)} ${1000 + 38 * h}',
      now: DateTime(2026, 12, 13, 10, 0),
    );
    expect(days.map((d) => (d.day.day, d.seconds)),
        [(11, 4 * 3600), (12, 86400)]);
  });

  test('alive mark of another run does not extend the session', () {
    final days = reduceUsageJournal(
      journal: 's ${at(12, 9)} 50000\n',
      alive: 'a ${at(12, 12)} 100',
      now: DateTime(2026, 12, 13, 10),
    );
    expect(days.last.seconds, 0);
    expect(days.last.starts, 1);
  });

  test('clock set back: duration from monotonic time, never negative', () {
    // Стоп записан «раньше» старта по настенным часам, монотонные — час.
    final days = reduceUsageJournal(
      journal: 's ${at(12, 10)} 0\ne ${at(12, 8)} $h\n',
      now: DateTime(2026, 12, 13, 12),
    );
    expect(days.last.seconds, 3600);
    for (final d in days) {
      expect(d.seconds, greaterThanOrEqualTo(0));
    }
  });

  test('clock set back after a reboot: wall delta below zero counts as zero',
      () {
    final days = reduceUsageJournal(
      journal: 's ${at(12, 10)} 90000\ne ${at(12, 8)} 100\n',
      now: DateTime(2026, 12, 13, 12),
    );
    expect(days.last.seconds, 0);
    expect(days.last.starts, 1);
  });

  test('days after today (clock set back by days) are not counted', () {
    final days = reduceUsageJournal(
      journal: 's ${at(20, 10)} 0\ne ${at(20, 11)} $h\n',
      now: DateTime(2026, 12, 13, 12),
    );
    expect(days.every((d) => !d.active), isTrue);
  });

  test('a continued session (c) adds time but no start', () {
    final days = reduceUsageJournal(
      journal: 'c ${at(11, 0)} 0\ne ${at(11, 1)} $h\n',
      now: DateTime(2026, 12, 13, 12),
    );
    expect(days.first.seconds, 3600);
    expect(days.first.starts, 0);
  });

  test('the day counting began is not a full day', () {
    expect(
      reduceUsageJournal(
        journal: '',
        now: DateTime(2026, 12, 13, 12),
        since: DateTime(2026, 12, 12, 15),
      ),
      isEmpty,
    );
    final days = reduceUsageJournal(
      journal: '',
      now: DateTime(2026, 12, 13, 12),
      since: DateTime(2026, 12, 11, 15),
    );
    expect(days.map((d) => d.day.day), [12]);
  });

  test('seconds of a day are capped at a whole day', () {
    final days = reduceUsageJournal(
      journal: 's ${at(12, 0)} 0\ne ${at(12, 23)} ${30 * h}\n',
      now: DateTime(2026, 12, 13, 12),
    );
    expect(days.last.seconds, lessThanOrEqualTo(86400));
  });

  test('garbage lines are ignored', () {
    final days = reduceUsageJournal(
      journal: 'x\ns 1\n\ns ${at(12, 9)} 0\ne ${at(12, 9, 30)} ${h ~/ 2}\n',
      now: DateTime(2026, 12, 13, 12),
    );
    expect(days.last.seconds, 1800);
  });
}
