/// Имя SNI узла WARP по MASQUE: чтение и правка в тексте источника.
library;

import 'dart:convert';

import '../../models/codec/source_record.dart' show sourceKindOf;
import '../../models/node_spec.dart';
import '../../models/template_vars.dart';
import '../builder/handshake_detour.dart' show isMasqueBody;
import '../parser/body_decoder.dart' show SourceKind;
import '../parser/json_comments.dart';
import '../tailscale_network.dart' show withBodyFields;
import '../wireguard/masquerade_source.dart' show splitLink;

/// Имя, которое ядро берёт само, когда у узла WARP его нет.
const kMasqueCoreSni = 'www.cloudflare.com';

/// WARP ли это: MASQUE с профилем Cloudflare (у старой формы он по умолчанию).
bool isWarpMasque(NodeSpec node) {
  final body = node.emit(TemplateVars.empty).map;
  if (!isMasqueBody(body)) return false;
  final profile = body['profile'] ?? '';
  return profile == 'cloudflare' || profile == '' && node is MasqueSpec;
}

/// Имя SNI узла; пусто — не задано.
String masqueSniOf(NodeSpec node) {
  final body = node.emit(TemplateVars.empty).map;
  final tls = body['tls'];
  final v = (tls is Map ? tls['server_name'] : null) ?? body['sni'];
  return v is String ? v : '';
}

/// Ссылка [link] с параметром [name]; пустое [value] его убирает. Прочее в
/// ссылке дословно.
String withLinkParam(String link, String name, String value) {
  final p = splitLink(link);
  var pair =
      value.isEmpty ? null : '$name=${Uri.encodeQueryComponent(value)}';
  final out = <String>[];
  for (final q in (p.query ?? '').split('&')) {
    if (q.isEmpty) continue;
    if (q.split('=').first.toLowerCase() != name) {
      out.add(q);
    } else if (pair != null) {
      out.add(pair);
      pair = null;
    }
  }
  if (pair != null) out.add(pair);
  return '${p.head}${out.isEmpty ? '' : '?${out.join('&')}'}${p.fragment}';
}

/// Источник [raw] узла [node] с именем [sni]; пустое — ключ убран. Прочее в
/// ссылке дословно, у JSON — отступ 2, как у Save. Другой вид источника
/// становится телом узла.
String withMasqueSni(String raw, NodeSpec node, String sni) {
  final t = raw.trim();
  if (!t.contains('\n') && t.toLowerCase().startsWith('masque://')) {
    return withLinkParam(t, 'sni', sni);
  }
  final text = sourceKindOf(t) == SourceKind.singboxOutbound
      ? t
      : jsonEncode(node.emit(TemplateVars.empty).map);
  final was = (jsonDecode(jsonSourceText(text)) as Map)['tls'];
  final tls = <String, Object?>{
    if (was is Map)
      for (final e in was.entries)
        if (e.key != 'server_name') '${e.key}': e.value,
    if (sni.isNotEmpty) 'server_name': sni,
  };
  // `sni` — прежнее имя того же поля; вместе с новым ядро его отвергает.
  return withBodyFields(
      text, {'tls': tls.isEmpty ? null : tls, 'sni': null});
}
