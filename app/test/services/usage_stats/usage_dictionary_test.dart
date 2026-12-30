import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/usage_stats/usage_dictionary.dart';

import '../../../tool/usage_stats/src/dictionary_tables.dart';

/// Статистика использования — сторож словаря номеров: номер даётся один раз
/// и навсегда, у записи есть всё, что нужно серверу, таблицы в документации
/// собраны из того же файла.

/// Все номера, когда-либо выданные. Номер не удаляется из словаря: убранная
/// запись остаётся с `retired`. Новый номер дописывается сюда.
const _everIssued = <int>{
  1, 2, 3, 4, 10, 100, 101, 102, 103, 110, 200, 201, 202, 250, 251, 300, 301,
  302, 303, 400, 401, 402, 403, 404, 405, 406, 407, 408, 409, 410, 411, 412,
  413, 414, 415, 450, 451, 452, 460, 461, 462, 463, 464, 465, 466, 467, 468, 469,
  470, 471, 472, 473, 474, 475, 476, 477, 478, 479, 480, 481, 482, 483, 500,
  501, 600, 601, 602, 603, 604, 605, 620, 621, 622, 623, 624, 625, 626, 627,
  628, 629, 630, 631, 632, 633, 634, 635, 636, 637, 700, 701, 702, 703, 704,
  705, 706, 707, 710, 720, 721, 722, 723, 750, 751, 752, 800, 801, 802, 850, 851,
  852, 853, 854, 855, 856, 900, 901, 902, 903, 904, 905, 906, 907, 908, 909,
  910, 920, 921, 922, 923, 924, 950, 951, 952, 953, 954, 955, 956, 957, 958,
  960, 961, 962,
  959, 1000, 1001, 1002, 1010, 1011, 1012, 1020, 1021, 1022, 1030, 1031, 1032,
  1040, 1041, 1042, 1050, 1051, 1052, 1100, 1101, 1102, 1200, 1201, 1202,
  1300, 1301, 1302, 1400, 1401, 1402, 2000, 2001, 2002, 2003,
};

/// Убранные номера: остаются в словаре с `retired` и не оживают.
const _retired = <int>{};

const _docs = '../docs/spec/features/034-USAGE_STATISTICS/FUNCTIONS';

void main() {
  final text = File(kUsageDictionaryAsset).readAsStringSync();
  final dict = UsageDictionary.parse(text);
  final raw = jsonDecode(text) as Map<String, dynamic>;

  test('product and format', () {
    expect(dict.product, 'm');
    expect(dict.format, 1);
  });

  test('numbers are unique and inside their ranges', () {
    final seen = <int>{};
    for (final e in dict.entries) {
      expect(seen.add(e.number), isTrue, reason: 'duplicate ${e.number}');
      expect(e.number >= 1 && e.number <= 2999, isTrue, reason: '${e.number}');
      if (e.number >= 1000 && e.number <= 1999) {
        expect(e.type, UsageEntryType.rate, reason: 'failure ${e.number}');
      }
    }
  });

  test('no issued number is dropped or given twice; retired stay retired', () {
    final numbers = dict.entries.map((e) => e.number).toSet();
    expect(numbers.containsAll(_everIssued), isTrue,
        reason: 'missing: ${_everIssued.difference(numbers)} — '
            'mark an entry retired instead of removing it');
    expect(numbers.difference(_everIssued), isEmpty,
        reason: 'a new number goes into _everIssued too');
    for (final e in dict.entries) {
      expect(e.retired, _retired.contains(e.number),
          reason: 'entry ${e.number}: retired is final, add it to _retired');
    }
  });

  test('every entry has a type, values, a default rule and since', () {
    for (final e in dict.entries) {
      final why = 'entry ${e.number}';
      expect(e.name.trim(), isNotEmpty, reason: why);
      expect(e.since, isNotEmpty, reason: why);
      switch (e.type) {
        case UsageEntryType.flag:
          expect(e.values.map((v) => v.code), [0, 1], reason: why);
        case UsageEntryType.choice:
        case UsageEntryType.bucket:
        case UsageEntryType.level:
          expect(e.values, isNotEmpty, reason: why);
        case UsageEntryType.rate:
          expect(e.max, 1000, reason: why);
        case UsageEntryType.share:
          break;
      }
      if (e.hasDefault) {
        if (e.values.isNotEmpty) {
          expect(e.values.map((v) => v.code), contains(e.defaultValue),
              reason: why);
        }
      } else {
        expect(e.send, anyOf('always', 'once', 'when_read'), reason: why);
      }
      final codes = e.values.map((v) => v.code).toList();
      expect(codes, [...codes]..sort(), reason: '$why: codes ascending');
    }
    expect(dict[600]!.max, 50001);
  });

  test('field `same` is in the schema for every entry', () {
    for (final e in (raw['entries'] as List).cast<Map<String, dynamic>>()) {
      expect(e.containsKey('same'), isTrue, reason: 'entry ${e['n']}');
    }
  });

  test('entry count equals the table in the docs', () {
    final md = File('$_docs/dictionary.md').readAsStringSync();
    final rows = RegExp(r'^\| \d+ \| .* \| `\w+` \|', multiLine: true)
        .allMatches(md)
        .length;
    expect(dict.entries.length, rows);
    expect(dict.entries.length, 177);
  });

  test('the doc tables are built from the JSON (EN and RU)', () {
    for (final (file, lang) in [
      ('$_docs/dictionary.md', DictLang.en),
      ('$_docs/dictionary.ru.md', DictLang.ru),
    ]) {
      final md = File(file).readAsStringSync();
      expect(renderDictionaryTables(md, raw, lang), md,
          reason: '$file is stale: dart run tool/usage_stats/dictionary_tables.dart');
    }
  });

  test('the generator really rewrites rows from the JSON', () {
    final md = File('$_docs/dictionary.md').readAsStringSync();
    final changed = jsonDecode(text) as Map<String, dynamic>;
    (changed['entries'] as List).first['name'] = 'Renamed entry';
    expect(renderDictionaryTables(md, changed, DictLang.en),
        contains('| 1 | Renamed entry | `bucket` |'));
  });
}
