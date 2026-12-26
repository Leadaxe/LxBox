import 'dart:io';

import 'rule_set_inspection.dart';

/// 692 — что лежит в наборе правил с точки зрения DNS. Делит наборы так же,
/// как ядро (`buildRuleSetMetadata`): IP-сети и всё остальное.
class RuleSetContents {
  const RuleSetContents({
    this.hasIp = false,
    this.hasOther = false,
    this.hasQueryType = false,
  });

  final bool hasIp;
  final bool hasOther;
  final bool hasQueryType;

  bool get ipOnly => hasIp && !hasOther;
  bool get mixed => hasIp && hasOther;

  /// По счётчикам условий сводки ядра ([RuleSetInspection.counts]).
  factory RuleSetContents.ofCounts(Map<String, int> counts) => RuleSetContents(
        hasIp: (counts['ip_cidr'] ?? 0) > 0,
        hasOther: counts.entries.any((e) => e.key != 'ip_cidr' && e.value > 0),
        hasQueryType: (counts['query_type'] ?? 0) > 0,
      );

  /// Набор `inline`: правила лежат прямо в конфиге.
  factory RuleSetContents.ofRules(Object? rules) {
    final counts = <String, int>{};
    void walk(Object? node) {
      if (node is! List) return;
      for (final r in node) {
        if (r is! Map) continue;
        if (r['type'] == 'logical') {
          walk(r['rules']);
          continue;
        }
        for (final e in r.entries) {
          final v = e.value;
          if (e.key == 'type' || e.key == 'invert') continue;
          if (v == null || v == false || v == '' || (v is List && v.isEmpty)) {
            continue;
          }
          counts['${e.key}'] = 1;
        }
      }
    }

    walk(rules);
    return RuleSetContents.ofCounts(counts);
  }
}

typedef RuleSetInspector = Future<RuleSetInspectResult> Function(String path);

/// Подмена вызова ядра в тестах.
RuleSetInspector ruleSetInspector = inspectRuleSetFile;

/// Ответ ядра по файлу: разбор большого набора идёт секунды, а конфиг
/// собирается на каждую правку. Ключ — путь, размер и время файла.
final _byFile = <String, (int, DateTime, RuleSetContents)>{};

/// Состав файла набора. Читает его только ядро (`Libbox.inspectRuleSet`).
/// `null` — неизвестен: файла нет или ядро его не разобрало.
Future<RuleSetContents?> ruleSetFileContents(String path) async {
  try {
    final stat = await File(path).stat();
    if (stat.type == FileSystemEntityType.notFound) return null;
    final hit = _byFile[path];
    if (hit != null && hit.$1 == stat.size && hit.$2 == stat.modified) {
      return hit.$3;
    }
    final json = (await ruleSetInspector(path)).json;
    if (json == null) return null;
    final contents =
        RuleSetContents.ofCounts(RuleSetInspection.parse(json).counts);
    _byFile[path] = (stat.size, stat.modified, contents);
    return contents;
  } catch (_) {
    return null; // состав неизвестен — правило пишется как есть
  }
}

/// Состав наборов [ruleSets] (`route.rule_set`) с тегами из [tags]. Тега нет в
/// ответе — состав неизвестен.
Future<Map<String, RuleSetContents>> ruleSetContentsByTag(
    Object? ruleSets, Set<String> tags) async {
  final out = <String, RuleSetContents>{};
  if (ruleSets is! List || tags.isEmpty) return out;
  for (final rs in ruleSets) {
    if (rs is! Map) continue;
    final tag = rs['tag'];
    if (tag is! String || !tags.contains(tag)) continue;
    final path = rs['path'];
    final type = rs['type'];
    final contents = type == 'inline' || (type == null && rs['rules'] is List)
        ? RuleSetContents.ofRules(rs['rules'])
        : type == 'local' && path is String
            ? await ruleSetFileContents(path)
            : null;
    if (contents != null) out[tag] = contents;
  }
  return out;
}
