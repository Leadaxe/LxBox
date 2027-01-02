import 'dart:convert';

import '../../models/node_spec.dart';
import '../../models/singbox_entry.dart';
import '../../models/source_dialect.dart';
import '../../vpn/box_vpn_client.dart';
import '../parser/body_decoder.dart';
import '../parser/parse_all.dart';
import 'core_chain_capability.dart' show CoreVersionCache;
import 'handshake_detour.dart' show foldHandshakes;
import 'node_successor.dart';
import 'line_tags_gate.dart';
import 'omit_defaults.dart';
import 'verbatim_body.dart';

/// §455 — ответ ядра на текст узла перед записью: причина отказа или `null`
/// (принят; текст не JSON или не дал узла; мост недоступен — проверять нечем,
/// запись не блокируется). Узлы проверяются в форме, в которой их получит это
/// ядро; невыразимый в ней узел в конфиг не попал бы — это тоже отказ.
Future<String?> coreRejectionOf(String text, SourceDialect dialect) async {
  if (!dialect.isJson) return null;
  final payload = checkPayloadFor(text, dialect);
  if (payload == null) return null;
  final config = jsonDecode(payload) as Map<String, dynamic>;
  final version =
      await CoreVersionCache.ensure(BoxVpnClient.I.getCoreVersion);
  final dropped = promoteNodes(config, coreVersion: version).dropped;
  if (dropped.isNotEmpty) return dropped.first.warning.params['reason'];
  omitDefaults(config, coreVersion: version);
  removeUnreadableLines(config, coreVersion: version);
  foldHandshakes(config, coreVersion: version);
  final check = await BoxVpnClient.I.checkConfig(jsonEncode(config));
  return check == null || check.ok ? null : check.error;
}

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
