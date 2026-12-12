// Статистика использования — таблицы словаря номеров в документации
// (`docs/spec/features/034-USAGE_STATISTICS/FUNCTIONS/dictionary{,.ru}.md`)
// строятся из машиночитаемого словаря `assets/usage_stats/dictionary.m.json`.
//
// Заменяются только строки таблиц под заголовками `### … (a–b)` и три строки
// итога; текст между таблицами (правила, списки групп настроек, пояснения)
// пишется руками и остаётся как есть.

/// Язык таблицы.
enum DictLang { en, ru }

const _typeOrder = ['flag', 'choice', 'bucket', 'rate', 'share', 'level'];

String _valuesCell(Map<String, dynamic> e, DictLang lang) {
  final doc = e['doc_values'] as Map<String, dynamic>?;
  if (doc != null) return doc[lang.name] as String;
  final values = e['values'] as List?;
  if (values != null) {
    return values.map((v) {
      final m = v as Map<String, dynamic>;
      final label = lang == DictLang.ru ? (m['ru'] ?? m['label']) : m['label'];
      return '`${m['v']}` $label';
    }).join(' · ');
  }
  switch (e['type']) {
    case 'rate':
      return lang == DictLang.ru
          ? '≥ 0, один знак после запятой'
          : '≥ 0, one decimal';
    case 'share':
      return lang == DictLang.ru ? '0–1, шаг 0,05' : '0–1, step 0.05';
  }
  throw StateError('entry ${e['n']}: no values');
}

String _defaultCell(Map<String, dynamic> e, DictLang lang) {
  final d = e['default'];
  if (d != null) return '`$d`';
  final ru = lang == DictLang.ru;
  return switch (e['send']) {
    'always' => ru ? 'нет умолчания: уходит всегда' : 'no default: always sent',
    'once' => ru ? 'нет умолчания: уходит один раз' : 'no default: sent once',
    'when_read' => ru
        ? 'нет умолчания: уходит, только если прочитано'
        : 'no default: sent only when read',
    _ => throw StateError('entry ${e['n']}: no default and no send rule'),
  };
}

String _sourceCell(Map<String, dynamic> e, DictLang lang) {
  final ru = lang == DictLang.ru;
  final base = e['source'] == 'settings'
      ? (ru ? 'сохранённые настройки' : 'saved settings')
      : (ru ? 'новый счётчик' : 'new counter');
  final note = (e['source_note'] as Map<String, dynamic>?)?[lang.name];
  return note == null ? base : '$base ($note)';
}

String _queueCell(Map<String, dynamic> e, DictLang lang) {
  final ru = lang == DictLang.ru;
  if (e['retired'] == true) return ru ? 'убрана' : 'retired';
  return e['queue'] == 1 ? (ru ? 'первая' : 'first') : (ru ? 'вторая' : 'second');
}

String _sinceCell(Map<String, dynamic> e, DictLang lang) {
  final ru = lang == DictLang.ru;
  final since = e['since'] as String;
  if (since == 'later') return ru ? 'позже' : 'later';
  if (e['planned'] == true) return ru ? '$since (план)' : '$since (planned)';
  return since;
}

/// Одна строка таблицы.
String entryRow(Map<String, dynamic> e, DictLang lang) => '| ${e['n']} | '
    '${e['name']} | `${e['type']}` | ${_valuesCell(e, lang)} | '
    '${_defaultCell(e, lang)} | ${_sourceCell(e, lang)} | '
    '${_queueCell(e, lang)} | ${_sinceCell(e, lang)} |';

final _headingRange = RegExp(r'^### .*\((\d+)–(\d+)\)\s*$');
final _row = RegExp(r'^\| \d+ \|');

/// Пересобирает таблицы и итог в [md] из записей словаря [dict].
String renderDictionaryTables(
  String md,
  Map<String, dynamic> dict,
  DictLang lang,
) {
  final entries = (dict['entries'] as List).cast<Map<String, dynamic>>();
  final out = <String>[];
  final lines = md.split('\n');
  int? lo, hi;
  var i = 0;
  while (i < lines.length) {
    final line = lines[i];
    final h = _headingRange.firstMatch(line);
    if (h != null) {
      lo = int.parse(h.group(1)!);
      hi = int.parse(h.group(2)!);
    } else if (line.startsWith('## ')) {
      lo = hi = null;
    }
    if (lo != null && line.startsWith('| № |')) {
      out
        ..add(line)
        ..add(lines[i + 1]);
      i += 2;
      while (i < lines.length && _row.hasMatch(lines[i])) {
        i++;
      }
      for (final e in entries) {
        final n = e['n'] as int;
        if (n >= lo && n <= hi!) out.add(entryRow(e, lang));
      }
      continue;
    }
    out.add(_totalsLine(line, entries, lang) ?? line);
    i++;
  }
  return out.join('\n');
}

String? _totalsLine(
  String line,
  List<Map<String, dynamic>> entries,
  DictLang lang,
) {
  final ru = lang == DictLang.ru;
  final retired = entries.where((e) => e['retired'] == true).length;
  final live = entries.where((e) => e['retired'] != true).toList();
  if (line.startsWith(ru ? '- Записей всего:' : '- Entries in total:')) {
    final r = ru
        ? (retired == 0 ? 'убранных нет' : 'убранных: $retired')
        : (retired == 0 ? 'none retired' : '$retired retired');
    return ru
        ? '- Записей всего: **${entries.length}** ($r).'
        : '- Entries in total: **${entries.length}** ($r).';
  }
  if (line.startsWith(ru ? '- По типам:' : '- By type:')) {
    final parts = [
      for (final t in _typeOrder)
        '`$t` — ${live.where((e) => e['type'] == t).length}',
    ].join(', ');
    return ru ? '- По типам: $parts.' : '- By type: $parts.';
  }
  if (line.startsWith(ru ? '- По очередям:' : '- By queue:')) {
    final q1 = live.where((e) => e['queue'] == 1).length;
    final q2 = live.where((e) => e['queue'] == 2).length;
    return ru
        ? '- По очередям: первая — $q1, вторая — $q2.'
        : '- By queue: first — $q1, second — $q2.';
  }
  return null;
}
