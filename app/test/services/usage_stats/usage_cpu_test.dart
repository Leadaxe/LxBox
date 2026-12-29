import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/usage_stats/usage_counters.dart';
import 'package:lxbox/services/usage_stats/usage_cpu.dart';

/// Записи 960–962: среднее за полные сутки счёта; чего не хватает — записи нет.
void main() {
  const min = 60000, hour = 3600000;
  List<UsageDay> days({bool vpn = true}) => [
        for (final d in [26, 27, 28])
          UsageDay(DateTime(2026, 12, d))..seconds = vpn ? 100 : 0,
      ];

  test('сутки начала счёта неполные и в среднее не идут', () {
    final f = usageCpuFeatures(
      service: 'a 1 1\nb 2026-12-26\n'
          'd 2026-12-26 ${90 * min} ${9 * hour} ${80 * min}\n'
          'd 2026-12-27 ${10 * min} ${3 * hour} ${3 * min}\n'
          'd 2026-12-28 ${6 * min} ${3 * hour} ${3 * min}\n',
      window: 'b 2026-12-26\nd 2026-12-28 ${4 * min} ${hour ~/ 2} ${2 * min}\n',
      days: days(),
    );
    expect(f, {960: 60, 961: 10, 962: 240});
  });

  test('мало часов — записи нет, «всего» остаётся', () {
    final f = usageCpuFeatures(
      service: 'a 1 1\nb 2026-12-20\nd 2026-12-28 $min ${hour * 2 - 1} $min\n',
      window: 'b 2026-12-20\nd 2026-12-28 0 ${5 * min - 1} 0\n',
      days: days(),
    );
    expect(f.keys, [961]);
  });

  test('счётчика нет — нет записей, а не нули', () {
    expect(usageCpuFeatures(service: null, window: null, days: days()), isEmpty);
    expect(
        usageCpuFeatures(
            service: 'a 1 1\n', window: 'b 2026-12-20\n', days: days()),
        isEmpty,
        reason: 'туннель работал, а служба не считала');
    expect(
        usageCpuFeatures(
            service: null, window: 'b 2026-12-20\n', days: days(vpn: false)),
        {961: 0});
    expect(
        usageCpuFeatures(
            service: null, window: 'b 2026-12-28\n', days: days(vpn: false)),
        isEmpty);
  });

  test('журнал читает отметку «жив» с процессорным временем под ней', () {
    final start = DateTime(2026, 12, 28, 10).millisecondsSinceEpoch;
    final r = reduceUsageJournal(
      journal: 's $start 1000\n',
      alive: 'a ${start + hour} ${1000 + hour}\nb 2026-12-20\n'
          'd 2026-12-28 1 2 3',
      now: DateTime(2026, 12, 29, 12),
    );
    expect(r.last.seconds, 3600);
  });
}
