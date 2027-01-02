/// Ссылки на другой сервер (`detour`, `handshake_detour`) во вставленном
/// JSON sing-box (контракт 1.1.278, PARSING_PRINCIPLES §11.1; решение владельца
/// 27.12.2026).
///
/// Сервера с таким тегом в тексте нет — ссылка убирается, сервер добавляется.
/// Сервер есть — добавляются оба: `detour` остаётся цепочкой узла, а
/// `handshake_detour` становится ссылкой записи, как выбранная на экране.
/// Подписок это не касается: их тело пишет провайдер.
library;

import 'dart:convert';

import '../../models/handshake_block.dart';
import '../contract/registry.dart';
import 'body_decoder.dart';
import 'json_comments.dart';

const _kDetour = 'detour';
const _kHandshake = kHandshakeDetourKey;

/// Ссылка, которой в тексте не на кого указывать.
typedef RemovedLink = ({String tag, String field, String target});

/// Сервер WARP, чей помощник есть в том же тексте. [helperText] — текст
/// помощника, если сам по себе он из вставки не добавится (он звено чужой
/// цепочки); иначе `null`.
typedef PastedWarp = ({String text, String helper, String? helperText});

final class PastedLinks {
  const PastedLinks(this.texts, this.preview,
      {this.removed = const [], this.linked = const []});

  /// Тексты для обычного добавления.
  final List<String> texts;

  /// Вся вставка одним текстом, без ссылок, которые разбор не примет.
  final String preview;

  final List<RemovedLink> removed;

  /// Серверы WARP, которые добавляются отдельно, со ссылкой на помощника.
  final List<PastedWarp> linked;
}

/// Группа или служебный выход — не сервер: открыть через него узел из этого
/// текста нельзя.
const _kNotServers = {
  'direct',
  'block',
  'dns',
  'selector',
  'urltest',
};

PastedLinks resolvePastedLinks(String text) {
  final same = PastedLinks([text], text);
  final plain = jsonSourceText(text.trim());
  if (!plain.contains(_kDetour)) return same;
  final decoded = decode(plain);
  if (decoded is! JsonConfig || decoded.source.mapper != 'singbox') return same;
  final Object? value;
  try {
    value = jsonDecode(plain);
  } on FormatException {
    return same;
  }

  final removed = <RemovedLink>[];
  if (value is Map<String, dynamic> && value['type'] is String) {
    // Одно голое тело: других серверов в тексте нет.
    final block = unfoldHandshake(value);
    var out = block ? _indent(value) : text.trim();
    for (final key in const [_kDetour, _kHandshake]) {
      final target = value[key];
      if (target is! String || target.isEmpty) continue;
      removed.add((tag: '${value['tag'] ?? ''}', field: key, target: target));
      value.remove(key);
      out = withoutJsonKey(out, key) ?? _indent(value);
    }
    return removed.isEmpty ? same : PastedLinks([out], out, removed: removed);
  }

  if (value is Map<String, dynamic>) {
    final d = _Scope(_entriesOf(value))..resolve(removed);
    if (!d.changed) return same;
    final preview = _indent(value);
    return PastedLinks(
      d.hasServers ? [_indent(_docWithout(value, d.warps))] : const [],
      preview,
      removed: removed,
      linked: d.linked(),
    );
  }

  if (value is! List) return same;
  final items = value.whereType<Map<String, dynamic>>().toList();
  if (items.length != value.length) return same;
  if (items.every((e) => e['type'] is String)) {
    final d = _Scope(items)..resolve(removed);
    final chained = items.any((e) => d.serverOf(e[_kDetour]) != null);
    if (!d.changed && !chained) return same;
    final preview = _indent(value);
    // Массив добавляется по записи на элемент, поэтому сервер со своим
    // detour едет документом: иначе звену неоткуда взяться.
    final targets = d.detourTargets;
    return PastedLinks(
      [
        for (final e in items)
          if (!d.warps.contains(e) && !targets.contains(e['tag']))
            d.textOf(e),
      ],
      preview,
      removed: removed,
      linked: d.linked(),
    );
  }

  // Массив конфигов: каждый сам по себе.
  final docs = [for (final c in items) (c, _Scope(_entriesOf(c)))];
  for (final (_, d) in docs) {
    d.resolve(removed);
  }
  if (!docs.any((x) => x.$2.changed)) return same;
  final preview = _indent(value);
  return PastedLinks(
    [
      for (final (c, d) in docs)
        if (d.hasServers) _indent(_docWithout(c, d.warps)),
    ],
    preview,
    removed: removed,
    linked: [for (final (_, d) in docs) ...d.linked()],
  );
}

/// Записи одного документа: ссылки разрешаются только внутри него.
final class _Scope {
  _Scope(this.entries) {
    for (final e in entries) {
      unfoldHandshake(e);
      final tag = e['tag'];
      if (tag is! String || tag.isEmpty) continue;
      if (e['type'] == 'direct') _exits.add(tag);
      if (!_kNotServers.contains(e['type'])) {
        _servers.putIfAbsent(tag, () => e);
      }
    }
  }

  final List<Map<String, dynamic>> entries;
  final _servers = <String, Map<String, dynamic>>{};
  final _exits = <String>{};

  /// Записи WARP, чей помощник здесь же, → его тег. Ключ из записи убран.
  final _helpers = <Map<String, dynamic>, String>{};
  bool changed = false;

  Iterable<Map<String, dynamic>> get warps => _helpers.keys;

  /// Есть ли кого добавлять обычным путём.
  bool get hasServers => entries.any(
      (e) => !_kNotServers.contains(e['type']) && !_helpers.containsKey(e));

  Map<String, dynamic>? serverOf(Object? tag) => _servers[tag];

  Set<Object?> get detourTargets => {
        for (final e in entries)
          if (serverOf(e[_kDetour]) != null) e[_kDetour],
      };

  void resolve(List<RemovedLink> removed) {
    for (final e in entries) {
      for (final key in const [_kDetour, _kHandshake]) {
        final target = e[key];
        if (target is! String || target.isEmpty) continue;
        if (key == _kDetour && _exits.contains(target)) continue; // напрямую
        final server = _servers[target];
        if (server != null &&
            (key == _kDetour
                ? !_closesRing(e, server)
                : ContractRegistry.I
                    .describesRootField('${e['type']}', _kHandshake))) {
          if (key == _kDetour) continue; // цепочка узла, её собирает разбор
          _helpers[e] = target;
        } else {
          removed.add((tag: '${e['tag'] ?? ''}', field: key, target: target));
        }
        e.remove(key);
        changed = true;
      }
      _settled.add(e);
    }
  }

  /// Ведёт ли detour от [target] обратно к [e]. Записи идут по порядку, и
  /// снимается ссылка, на которой кольцо замкнулось: остальные остаются.
  bool _closesRing(Map<String, dynamic> e, Map<String, dynamic> target) {
    Map<String, dynamic>? at = target;
    while (!identical(at, e)) {
      // Ссылки ещё не разобранных записей проверятся в свою очередь.
      if (at == null || !_settled.contains(at)) return false;
      at = serverOf(at[_kDetour]);
    }
    return true;
  }

  /// Записи, чей detour уже разобран.
  final _settled = Set<Map<String, dynamic>>.identity();

  List<PastedWarp> linked() {
    final hops = detourTargets;
    return [
      for (final MapEntry(key: e, value: tag) in _helpers.entries)
        (
          text: textOf(e),
          helper: tag,
          helperText: hops.contains(tag) ? textOf(_servers[tag]!) : null,
        ),
    ];
  }

  /// Текст одного сервера: голое тело, а с detour — документ со всей цепочкой.
  String textOf(Map<String, dynamic> e) {
    final chain = [e];
    for (var next = serverOf(e[_kDetour]);
        next != null && !chain.contains(next);
        next = serverOf(next[_kDetour])) {
      chain.add(next);
    }
    if (chain.length == 1) return _indent(e);
    bool endpoint(Map<String, dynamic> x) =>
        ContractRegistry.I.isEndpointType('${x['type']}');
    return _indent({
      'outbounds': [for (final x in chain) if (!endpoint(x)) x],
      'endpoints': [for (final x in chain) if (endpoint(x)) x],
    }..removeWhere((_, v) => v.isEmpty));
  }
}

List<Map<String, dynamic>> _entriesOf(Map<String, dynamic> doc) => [
      for (final k in const ['endpoints', 'outbounds'])
        if (doc[k] case final List<Object?> list)
          ...list.whereType<Map<String, dynamic>>(),
    ];

Map<String, dynamic> _docWithout(
        Map<String, dynamic> doc, Iterable<Map<String, dynamic>> gone) =>
    {
      for (final e in doc.entries)
        e.key: e.value is List && (e.key == 'outbounds' || e.key == 'endpoints')
            ? [
                for (final x in e.value as List)
                  if (!gone.any((g) => identical(g, x))) x,
              ]
            : e.value,
    };

String _indent(Object? v) => const JsonEncoder.withIndent('  ').convert(v);
