import 'package:collection/collection.dart';

/// Правка человека поверх свежих настроек.
///
/// Экран держит свою копию списка с момента открытия, а настройки в это время
/// меняют и мимо него: AI-чат, Debug API, второй такой же экран. [base] —
/// записанное, с которым экран показан, [mine] — то же с правкой человека,
/// [theirs] — записанное сейчас. Ответ — [theirs] и в нём только правка
/// человека.
///
/// - Поле, которое человек не трогал, берётся из [theirs]; тронули оба —
///   побеждает человек.
/// - Удалённое человеком удалено. Удалённое мимо экрана не возвращается, даже
///   если человек его правил: такая запись уходит в [onLost].
/// - Порядок — человека, если он переставлял, иначе из [theirs].
Object? mergeOutside(
  Object? base,
  Object? mine,
  Object? theirs, {
  void Function(Map<String, dynamic> record)? onLost,
}) {
  if (sameStored(mine, base) || sameStored(mine, theirs)) return theirs;
  if (sameStored(theirs, base)) return mine;
  if (mine is Map && theirs is Map) {
    final b = base is Map ? base : const <String, dynamic>{};
    final out = <String, dynamic>{};
    for (final k in <Object?>{...theirs.keys, ...mine.keys}) {
      final inB = b.containsKey(k);
      final inM = mine.containsKey(k);
      final inT = theirs.containsKey(k);
      if (!inM && (inB || !inT)) continue; // человек снял поле
      if (!inT && inB && sameStored(b[k], mine[k])) continue; // сняли извне
      out['$k'] = !inM
          ? theirs[k]
          : !inT
              ? mine[k]
              : mergeOutside(b[k], mine[k], theirs[k], onLost: onLost);
    }
    return out;
  }
  if (mine is List && theirs is List) {
    return _mergeLists(
        base is List ? base : const <Object?>[], mine, theirs, onLost);
  }
  return mine;
}

/// [mergeOutside] для разделов хранилища: порядок правил — по их `num`, а
/// Направление остаётся ниже тех, что в него входят.
Map<String, Object?> mergeSections(
  Map<String, Object?> base,
  Map<String, Object?> mine,
  Map<String, Object?> theirs, {
  void Function(Map<String, dynamic> record)? onLost,
}) {
  final out = {
    ...?(mergeOutside(base, mine, theirs, onLost: onLost) as Map?)
        ?.cast<String, Object?>(),
  };
  if (out['rules'] case final List<Object?> rules
      when rules.every((r) => r is Map && r['num'] is int)) {
    int at(Object? r) => (r as Map)['num'] as int;
    out['rules'] = [...rules];
    mergeSort(out['rules'] as List<Object?>,
        compare: (a, b) => at(a).compareTo(at(b)));
  }
  if (out['directions'] case final List<Object?> dirs when !_includesUp(dirs)) {
    final tags = [
      for (final d in (theirs['directions'] as List? ?? const []))
        if (d is Map) d['tag'],
    ];
    int at(Object? d) {
      final i = tags.indexOf((d as Map)['tag']);
      return i < 0 ? tags.length : i;
    }

    out['directions'] = [...dirs];
    mergeSort(out['directions'] as List<Object?>,
        compare: (a, b) => at(a).compareTo(at(b)));
  }
  return out;
}

bool _includesUp(List<Object?> dirs) {
  final seen = <Object?>{};
  final all = {
    for (final d in dirs)
      if (d is Map) d['tag'],
  };
  for (final d in dirs) {
    if (d is! Map) return true;
    for (final i in (d['include'] as List? ?? const [])) {
      if (all.contains(i) && !seen.contains(i)) return false;
    }
    seen.add(d['tag']);
  }
  return true;
}

/// Одно и то же ли записано.
bool sameStored(Object? a, Object? b) =>
    const DeepCollectionEquality().equals(a, b);

List<Object?> _mergeLists(List<Object?> base, List<Object?> mine,
    List<Object?> theirs, void Function(Map<String, dynamic>)? onLost) {
  final b = _byKey(base), m = _byKey(mine), t = _byKey(theirs);
  final kept = <String, Object?>{};
  for (final k in <String>{...t.keys, ...m.keys}) {
    if (!m.containsKey(k)) {
      if (!b.containsKey(k)) kept[k] = t[k]; // добавили извне
    } else if (!t.containsKey(k)) {
      if (!b.containsKey(k)) {
        kept[k] = m[k]; // добавил человек
      } else if (!sameStored(b[k], m[k])) {
        if (m[k] case final Map<String, dynamic> r) onLost?.call(r);
      }
    } else {
      kept[k] = mergeOutside(b[k], m[k], t[k], onLost: onLost);
    }
  }
  List<String> common(Map<String, Object?> of, {bool known = true}) => [
        for (final k in of.keys)
          if (m.containsKey(k) && t.containsKey(k) && b.containsKey(k) == known)
            k,
      ];
  // Записи, которых в прежнем списке не было, сравнить можно только между
  // собой: порядок человека.
  final moved = !sameStored(common(m), common(b)) ||
      common(b).isEmpty &&
          !sameStored(common(m, known: false), common(t, known: false));
  final (lead, other) = moved ? (m, t) : (t, m);
  final order = [
    for (final k in lead.keys)
      if (kept.containsKey(k)) k,
  ];
  // Чего нет в ведущем порядке, встаёт за своим прежним соседом.
  String? before;
  for (final k in other.keys) {
    if (!kept.containsKey(k)) continue;
    if (!order.contains(k)) {
      order.insert(before == null ? 0 : order.indexOf(before) + 1, k);
    }
    before = k;
  }
  return [for (final k in order) kept[k]];
}

/// Запись узнают по её имени в хранилище, прочее — по самому значению.
Map<String, Object?> _byKey(List<Object?> list) {
  final out = <String, Object?>{};
  for (final v in list) {
    final name = v is Map
        ? v['id'] ?? v['tag'] ?? v['name'] ?? v['preset_id'] ?? v['ref']
        : null;
    final key = name is String && name.isNotEmpty
        ? ':$name'
        : '=${_text(v)}';
    var unique = key;
    for (var n = 2; out.containsKey(unique); n++) {
      unique = '$key#$n';
    }
    out[unique] = v;
  }
  return out;
}

String _text(Object? v) => switch (v) {
      final Map m => '{${[
          for (final k in m.keys.map((k) => '$k').toList()..sort())
            '$k:${_text(m[k])}',
        ].join(',')}}',
      final List l => '[${l.map(_text).join(',')}]',
      _ => '${v.runtimeType}:$v',
    };
