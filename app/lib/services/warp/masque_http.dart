/// Версия HTTP узла WARP по MASQUE: чтение и правка в тексте источника.
library;

import 'dart:convert';

import '../../models/codec/source_record.dart' show sourceKindOf;
import '../../models/node_spec.dart';
import '../../models/template_vars.dart';
import '../parser/body_decoder.dart' show SourceKind;
import '../parser/json_comments.dart';
import '../tailscale_network.dart' show withBodyFields;
import 'masque_sni.dart' show withLinkParam;

const kMasqueHttpKey = 'vhttp';

enum MasqueHttp {
  auto,
  h3,
  h2;

  /// По значению Debug API; `null` — такого нет.
  static MasqueHttp? of(Object? v) =>
      values.where((e) => e.name == v).firstOrNull;
}

/// Версия узла. У новой формы (`masque-client`) это `version`; `3` без
/// `disable_version_fallback` ядро само меняет на HTTP/2, то есть Auto.
MasqueHttp masqueHttpOf(NodeSpec node) {
  final body = node.emit(TemplateVars.empty).map;
  final version = '${body['version']}';
  if (body[kMasqueHttpKey] == 'h2' || version == '2') return MasqueHttp.h2;
  return body[kMasqueHttpKey] == 'h3' ||
          version == '3' && body['disable_version_fallback'] == true
      ? MasqueHttp.h3
      : MasqueHttp.auto;
}

/// Источник [raw] узла [node] с версией [to]; прочее не меняется. Auto у
/// старой формы пишется словом: ссылка без ключа значит HTTP/3.
String withMasqueHttp(String raw, NodeSpec node, MasqueHttp to) {
  final t = raw.trim();
  if (!t.contains('\n') && t.toLowerCase().startsWith('masque://')) {
    return withLinkParam(t, kMasqueHttpKey, to.name);
  }
  final text = sourceKindOf(t) == SourceKind.singboxOutbound
      ? t
      : jsonEncode(node.emit(TemplateVars.empty).map);
  final newForm =
      (jsonDecode(jsonSourceText(text)) as Map)['type'] == 'masque-client';
  return withBodyFields(
      text,
      newForm
          ? {
              'version': switch (to) {
                MasqueHttp.auto => null,
                MasqueHttp.h3 => 3,
                MasqueHttp.h2 => 2,
              },
              'disable_version_fallback': to == MasqueHttp.h3 ? true : null,
            }
          : {kMasqueHttpKey: to.name});
}
