import 'dart:convert';
import 'dart:io';

import 'src/dictionary_tables.dart';

// Статистика использования — пересборка таблиц словаря номеров в документации
// из `assets/usage_stats/dictionary.m.json` (источник правды — JSON).
//
// Запуск (из app/):
//   dart run tool/usage_stats/dictionary_tables.dart          — переписать
//   dart run tool/usage_stats/dictionary_tables.dart --check  — только сверить

const _dict = 'assets/usage_stats/dictionary.m.json';
const _docs = '../docs/spec/features/034-USAGE_STATISTICS/FUNCTIONS';

void main(List<String> args) {
  final check = args.contains('--check');
  final dict =
      jsonDecode(File(_dict).readAsStringSync()) as Map<String, dynamic>;
  var stale = 0;
  for (final (file, lang) in [
    ('$_docs/dictionary.md', DictLang.en),
    ('$_docs/dictionary.ru.md', DictLang.ru),
  ]) {
    final md = File(file).readAsStringSync();
    final next = renderDictionaryTables(md, dict, lang);
    if (next == md) {
      stdout.writeln('OK    $file');
      continue;
    }
    stale++;
    if (check) {
      stdout.writeln('STALE $file');
    } else {
      File(file).writeAsStringSync(next);
      stdout.writeln('WROTE $file');
    }
  }
  if (check && stale > 0) exit(1);
}
