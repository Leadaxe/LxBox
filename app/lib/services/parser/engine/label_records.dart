/// Контракт 1.1.211–1.1.212 (MAPPER_ENGINE §2.2) — распаковщик
/// `label_records`: текст из записей «Метка: значение» (отчёт диагностики
/// приложения) → по объекту ключей контейнера на запись.
///
/// Меток, заголовков и схем здесь нет: где начинается запись, какая метка в
/// какой ключ идёт и что значит «значения нет», объявляет вид источника
/// (`records` ветки реестра). Печать объекта ссылкой — дело вызывающего: тот
/// же путь, что у `container_link` (§2.1).
library;

import 'dart:convert';

/// Предупреждение узла, выведенное из значений записи (`records.warnings`).
final class RecordWarning {
  const RecordWarning(this.code, [this.params = const {}]);

  final String code;
  final Map<String, String> params;
}

/// Исход одной записи документа.
final class LabelRecord {
  const LabelRecord({
    required this.excerpt,
    this.object,
    this.code,
    this.field,
    this.warnings = const [],
  });

  /// Объект ключей контейнера; `null` у отвергнутой записи.
  final Map<String, Object?>? object;

  /// Отказ: код (`records.missing_code`) и метка, которой не хватило.
  final String? code;
  final String? field;

  /// Строка `start` (если запись открыта ею) и прочитанные правилом строки
  /// записи в порядке записи, через перевод строки (§2.2 п. 8). Прочих строк в нём нет: запись может
  /// нести то, чего правило не берёт и что хранить нельзя.
  final String excerpt;

  /// Предупреждения узла; у отвергнутой записи пусто.
  final List<RecordWarning> warnings;

  bool get refused => code != null;
}

/// Строка записи: метка и значение либо заголовок блока.
final class _Line {
  const _Line(this.raw, {this.label, this.value = ''});

  final String raw;
  final String? label;
  final String value;

  bool get isHeader => label == null;
}

/// Записи документа [text] по правилу [spec] (`records` ветки реестра), по
/// порядку. Пусто — в тексте нет ни строки `start`, ни метки `start_label`.
List<LabelRecord> labelRecords(Map<String, dynamic> spec, String text) {
  return [for (final rec in _split(spec, text)) _build(spec, rec)];
}

/// Запись открывает строка `start` (заголовок первого блока: `after` может
/// назвать и её); нет в документе ни одной — строка метки `start_label`
/// (1.1.214, документ без заголовков; она сама — строка данных записи).
List<List<_Line>> _split(Map<String, dynamic> spec, String text) {
  final start = spec['start'] as String? ?? '';
  final startLabel = spec['start_label'] as String? ?? '';
  final sep = spec['separator'] as String? ?? '';
  final skip = _strings(spec['skip_prefixes']);
  final lines = <_Line>[];
  var hasStart = false;
  // `\r` перед переводом строки (вставка из буфера Windows) снимает `trim`.
  for (final raw in text.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty || skip.any(line.startsWith)) continue;
    if (start.isNotEmpty && line == start) {
      hasStart = true;
      lines.add(_Line(line));
      continue;
    }
    final i = sep.isEmpty ? -1 : line.indexOf(sep);
    lines.add(i > 0
        ? _Line(line,
            label: line.substring(0, i).trim(),
            value: line.substring(i + sep.length).trim())
        : _Line(line));
  }
  bool opens(_Line l) => hasStart
      ? l.isHeader && l.raw == start
      : startLabel.isNotEmpty && !l.isHeader && l.label == startLabel;
  final out = <List<_Line>>[];
  List<_Line>? cur;
  for (final l in lines) {
    if (opens(l)) {
      out.add(cur = [l]);
    } else {
      cur?.add(l);
    }
  }
  return out;
}

/// Индекс строки с меткой [from] — первое вхождение после заголовка
/// [after]; нет `after` или такого заголовка в записи (1.1.214, документ
/// без заголовков) — по всей записи; `-1` — метки нет.
int _lookup(List<_Line> rec, String? from, String? after) {
  var i = 0;
  if (after != null && after.isNotEmpty) {
    i = rec.indexWhere((l) => l.isHeader && l.raw == after) + 1;
  }
  for (; i < rec.length; i++) {
    if (!rec[i].isHeader && rec[i].label == from) return i;
  }
  return -1;
}

LabelRecord _build(Map<String, dynamic> spec, List<_Line> rec) {
  final empty = _strings(spec['empty']).toSet();
  bool noValue(String v) => v.isEmpty || empty.contains(v);
  final used = <int>{};

  String? value(Map f) {
    final i = _lookup(rec, f['from'] as String?, f['after'] as String?);
    if (i < 0) return null;
    used.add(i);
    final v = rec[i].value;
    return noValue(v) ? null : v;
  }

  String? code;
  String? field;
  final obj = <String, Object?>{};
  for (final f in (spec['fields'] as List? ?? const []).whereType<Map>()) {
    final key = '${f['key']}';
    final parts = f['parts'];
    if (parts is List && parts.isNotEmpty) {
      final got = <String>[];
      for (final p in parts.whereType<Map>()) {
        final v = value(p);
        if (v == null) continue;
        final d = _decodeSteps(v, _strings(p['decode']));
        if (d != null && d.isNotEmpty) got.add(d);
      }
      var s = got.join(f['join'] as String? ?? '');
      if (s.isEmpty) s = f['fallback'] as String? ?? '';
      if (s.isNotEmpty) obj[key] = s;
      continue;
    }
    var v = value(f);
    if (v == null) {
      if (f['required'] == true && code == null) {
        // 1.1.214 — свой `missing_code` поля сильнее кода записи.
        code = f['missing_code'] as String? ??
            spec['missing_code'] as String? ??
            'field_missing';
        field = f['from'] as String?;
      }
      continue;
    }
    final map = f['map'];
    if (map is Map) {
      final mv = map[v];
      if (mv == null) continue;
      v = '$mv';
    }
    final format = f['format'];
    if (format is String && format.isNotEmpty) v = format.replaceAll('{}', v);
    obj[key] = v;
  }

  final warnings = <RecordWarning>[];
  for (final w in (spec['warnings'] as List? ?? const []).whereType<Map>()) {
    final i = _lookup(rec, w['from'] as String?, w['after'] as String?);
    if (i < 0) continue;
    used.add(i);
    final v = rec[i].value;
    if (noValue(v) || _strings(w['unless']).contains(v)) continue;
    final param = w['param'] as String?;
    warnings.add(RecordWarning('${w['code']}',
        param == null || param.isEmpty ? const {} : {param: v}));
  }

  final excerpt = [
    for (var i = 0; i < rec.length; i++)
      if (used.contains(i) || (i == 0 && rec[i].isHeader)) rec[i].raw,
  ].join('\n');
  if (code != null) {
    return LabelRecord(excerpt: excerpt, code: code, field: field);
  }
  return LabelRecord(excerpt: excerpt, object: obj, warnings: warnings);
}

/// Шаги `decode` части по порядку; `null` — шаг не удался.
String? _decodeSteps(String v, List<String> steps) {
  String? cur = v;
  for (final step in steps) {
    if (cur == null) return null;
    if (step == 'base64') {
      cur = _base64Loose(cur);
    } else if (step.startsWith('before:')) {
      final sep = step.substring('before:'.length);
      final i = sep.isEmpty ? -1 : cur.indexOf(sep);
      cur = i > 0 ? cur.substring(0, i) : null;
    } else if (step == 'flag') {
      cur = _regionFlag(cur);
    } else {
      return null;
    }
  }
  return cur;
}

/// base64 стандартного или url-алфавита, `=` необязательны; результат —
/// UTF-8, иначе `null`.
String? _base64Loose(String s) {
  var t = s.trim();
  while (t.endsWith('=')) {
    t = t.substring(0, t.length - 1);
  }
  t = t.replaceAll('-', '+').replaceAll('_', '/');
  if (t.isEmpty || t.length % 4 == 1) return null;
  t = t.padRight((t.length + 3) ~/ 4 * 4, '=');
  try {
    return utf8.decode(base64.decode(t));
  } catch (_) {
    return null;
  }
}

/// Флаг из двух латинских букв: региональные индикаторы Unicode.
String? _regionFlag(String code) {
  if (code.length != 2) return null;
  final out = StringBuffer();
  for (final c in code.toUpperCase().codeUnits) {
    if (c < 0x41 || c > 0x5A) return null;
    out.writeCharCode(0x1F1E6 + c - 0x41);
  }
  return out.toString();
}

List<String> _strings(Object? v) =>
    v is List ? [for (final e in v) if (e is String) e] : const [];
