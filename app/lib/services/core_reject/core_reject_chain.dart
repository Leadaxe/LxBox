/// Чей отказ: сервера или цепочки, которая его переписывает (контракт 1.1.274,
/// PARSING_PRINCIPLES §9.3).
///
/// Своей копии сервера цепочка не держит: до создания узлов ядро ставит ему
/// `detour` на позицию ниже и накладывает `rewrite` цепочки, а отказ пишет его
/// тегом. Сервер при этом исправен, и выключать надо цепочку.
library;

import 'dart:convert';

import '../../models/source_chain.dart' show kChainOutboundType;

/// Цепочка конфига, которая переписывает узел: он стоит в ней не первым, сам
/// или в группе. [rewrites] — она меняет и его настройки, а не только `detour`.
typedef ChainOver = ({String chain, bool rewrites});

ChainOver? chainOver(String configJson, String tag) {
  final doc = _decode(configJson);
  if (doc == null) return null;
  final outbounds = _records(doc, 'outbounds');
  final groups = <String, List<String>>{};
  var type = '';
  for (final o in outbounds) {
    if (o['type'] == 'selector' || o['type'] == 'urltest') {
      groups['${o['tag']}'] = _members(o);
    }
  }
  for (final o in [...outbounds, ..._records(doc, 'endpoints')]) {
    if (o['tag'] == tag) type = '${o['type']}';
  }
  for (final o in outbounds) {
    if (o['type'] != kChainOutboundType || o['tag'] == tag) continue;
    final seen = <String>{};
    final queue = _members(o).skip(1).toList();
    for (var i = 0; i < queue.length; i++) {
      if (queue[i] == tag) {
        final rewrite = o['rewrite'];
        return (
          chain: '${o['tag']}',
          rewrites: rewrite is Map && rewrite.containsKey(type),
        );
      }
      if (seen.add(queue[i])) queue.addAll(groups[queue[i]] ?? const []);
    }
  }
  return null;
}

/// Тот же конфиг, где на месте цепочки [chain] стоит `direct` с её тегом: ссылки
/// на неё целы, а её серверы такие, какими их задали.
String withoutChain(String configJson, String chain) {
  final doc = _decode(configJson)!;
  return jsonEncode({
    ...doc,
    'outbounds': [
      for (final o in doc['outbounds'] as List)
        if (o is Map && o['tag'] == chain)
          {'type': 'direct', 'tag': chain}
        else
          o,
    ],
  });
}

Map<String, dynamic>? _decode(String text) {
  try {
    final doc = jsonDecode(text);
    return doc is Map<String, dynamic> ? doc : null;
  } on FormatException {
    return null;
  }
}

List<Map<String, dynamic>> _records(Map<String, dynamic> doc, String key) => [
      if (doc[key] case final List list)
        for (final e in list)
          if (e is Map<String, dynamic>) e,
    ];

List<String> _members(Map<String, dynamic> o) => [
      if (o['outbounds'] case final List list)
        for (final m in list)
          if (m is String) m,
    ];
