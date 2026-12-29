import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/usage_stats/usage_dictionary.dart';

/// Статистика использования, этап 2 — гард: у каждой записи словаря с
/// источником `counter` есть место счёта в коде либо она явно перечислена в
/// [kUsageNotCounted] (рядом со словарём) с причиной.
void main() {
  final dict =
      UsageDictionary.parse(File(kUsageDictionaryAsset).readAsStringSync());

  Iterable<File> sources(String root, String ext) => Directory(root)
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith(ext));

  /// Номера, которые где-то в коде считаются событием. Счёт с разбивкой по
  /// сети покрывает и +1 (Wi-Fi), и +2 (мобильная).
  Set<int> eventSites() {
    final out = <int>{};
    void add(int n, bool split) {
      out.add(n);
      if (split) out.addAll([n + 1, n + 2]);
    }

    final dart = RegExp(r'usageEvent\((\d+)(, split: true)?');
    for (final f in sources('lib', '.dart')) {
      for (final m in dart.allMatches(f.readAsStringSync())) {
        add(int.parse(m[1]!), m[2] != null);
      }
    }
    final kt = RegExp(r'UsageEvents\.count\([^,()]+, (\d+)(, split = true)?');
    // Причины несостоявшегося старта в сервисе: константы, считаются с
    // разбивкой по сети.
    final ktConst = RegExp(r'const val USAGE_\w+ = (\d+)');
    for (final f in sources('android/app/src/main/kotlin', '.kt')) {
      final src = f.readAsStringSync();
      for (final m in kt.allMatches(src)) {
        add(int.parse(m[1]!), m[2] != null);
      }
      for (final m in ktConst.allMatches(src)) {
        add(int.parse(m[1]!), true);
      }
    }
    return out;
  }

  /// Не события, а значения, которые считает сборка отчёта: файл и то, как
  /// номер в нём записан.
  const derived = <int, (String, String)>{
    10: ('lib/services/usage_stats/usage_events.dart', '10: '),
    950: ('lib/services/usage_stats/usage_events.dart', '950: '),
    951: ('lib/services/usage_stats/usage_events.dart', '951: '),
    953: ('lib/services/usage_stats/usage_events.dart', '953: '),
    958: ('lib/services/usage_stats/usage_events.dart', '958: '),
    959: ('lib/services/usage_stats/usage_events.dart', '959: '),
    954: ('lib/services/usage_stats/usage_device.dart', '[954]'),
    955: ('lib/services/usage_stats/usage_device.dart', '[955]'),
    956: ('lib/services/usage_stats/usage_device.dart', '[956]'),
    957: ('lib/services/usage_stats/usage_device.dart', '[957]'),
    960: ('lib/services/usage_stats/usage_cpu.dart', '960: '),
    961: ('lib/services/usage_stats/usage_cpu.dart', '961: '),
    962: ('lib/services/usage_stats/usage_cpu.dart', '962: '),
    720: ('lib/services/usage_stats/usage_formats.dart', ', 720)'),
    721: ('lib/services/usage_stats/usage_formats.dart', ', 721)'),
    722: ('lib/services/usage_stats/usage_formats.dart', ', 722)'),
    723: ('lib/services/usage_stats/usage_formats.dart', ', 723)'),
  };

  test('every counter entry is counted somewhere or listed as not counted',
      () {
    final events = eventSites();
    for (final e in dict.entries) {
      if (e.source != UsageEntrySource.counter || e.retired) continue;
      final n = e.number;
      final d = derived[n];
      final counted = events.contains(n) ||
          (d != null && File(d.$1).readAsStringSync().contains(d.$2));
      final listed = kUsageNotCounted.containsKey(n);
      expect(counted || listed, isTrue,
          reason: 'entry $n has no counting place and is not listed');
      expect(counted && listed, isFalse,
          reason: 'entry $n is counted but listed as not counted');
    }
  });

  test('event numbers in the code exist in the dictionary as rate entries',
      () {
    for (final n in eventSites()) {
      final e = dict[n];
      expect(e, isNotNull, reason: 'event $n is not in the dictionary');
      expect(e!.type, UsageEntryType.rate, reason: 'event $n is not a rate');
    }
  });

  test('the not-counted list names only counter entries', () {
    for (final n in kUsageNotCounted.keys) {
      expect(dict[n]?.source, UsageEntrySource.counter, reason: '$n');
    }
  });
}
