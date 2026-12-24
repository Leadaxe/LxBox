/// Замена адреса сервера в исходнике узла — правка текста, а не пересборка:
/// порт, параметры и пометки автора остаются как написаны.
library;

import 'dart:convert';

import '../models/node_spec.dart';
import '../models/template_vars.dart';
import 'parser/body_decoder.dart';
import 'parser/parse_all.dart';

/// Исходник [raw], в котором у первого узла адрес [from] заменён на [to].
/// Годится только замена, после которой разбор отличается ровно этим адресом:
/// прочие поля и узлы те же. `null` — такой замены нет (адреса в тексте не
/// видно, текст не разбирается).
String? withServerAddress(String raw, String from, String to) {
  final before = _bodies(raw);
  if (before.isEmpty || before.first['server'] != from) return null;
  before.first['server'] = to;
  final want = jsonEncode(before);
  final at = RegExp('(?<![0-9.])${RegExp.escape(from)}(?![0-9.])');
  for (final m in at.allMatches(raw)) {
    final text = raw.replaceRange(m.start, m.end, to);
    if (jsonEncode(_bodies(text)) == want) return text;
  }
  return null;
}

List<Map<String, dynamic>> _bodies(String raw) {
  try {
    return [
      for (final NodeSpec n in parseAll(decode(raw), own: true))
        n.emit(TemplateVars.empty).map,
    ];
  } catch (_) {
    return const [];
  }
}
