import 'dart:convert';

import '../../models/node_spec.dart';
import '../../models/singbox_entry.dart';
import '../../models/source_dialect.dart';
import '../parser/body_decoder.dart';
import '../parser/parse_all.dart';
import 'verbatim_body.dart';

/// §455 — полезная нагрузка для `Libbox.checkConfig()`: минимальный конфиг из
/// ВСЕХ узлов записи (§722: владельцы документа и звенья их цепочек, `main +
/// detours`) без `detour` (ссылки решает сборка) под `outbounds` или
/// `endpoints` по типу. `null` — текст не дал узла; об этом скажет
/// контроллер при сохранении.
///
/// Проверяется РОВНО ТО, ЧТО УЙДЁТ В ЯДРО: у вида `singbox` тело владельца —
/// дословное ([verbatimBodyOf]), у прочих видов и у звеньев — эмиссия модели.
String? checkPayloadFor(String text, SourceDialect dialect) {
  final List<NodeSpec> nodes;
  try {
    // §585 — разбор своего источника: узел незнакомого типа тоже проверяется.
    nodes = parseAll(decode(text), own: true);
  } catch (_) {
    return null;
  }
  if (nodes.isEmpty) return null;
  final outbounds = <Map<String, dynamic>>[];
  final endpoints = <Map<String, dynamic>>[];
  void add(SingboxEntry entry, Map<String, dynamic> body) {
    body.remove('detour');
    (entry is Endpoint ? endpoints : outbounds).add(body);
  }

  for (final node in nodes) {
    final entries = node.getEntries(null);
    final main =
        verbatimBodyOf(dialect, node) ??
        Map<String, dynamic>.from(entries.main.map);
    add(entries.main, main);
    for (final d in entries.detours) {
      add(d, Map<String, dynamic>.from(d.map));
    }
  }
  return jsonEncode({
    if (outbounds.isNotEmpty) 'outbounds': outbounds,
    if (endpoints.isNotEmpty) 'endpoints': endpoints,
  });
}
