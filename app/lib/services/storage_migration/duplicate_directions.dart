import '../../models/direction.dart';
import '../outside_edits.dart';

/// Два Направления с одним тегом: так 2.27.4 записывала каждое созданное, и
/// ядро отвергало конфиг («duplicate outbound/endpoint tag»). В документе
/// [doc] от каждого тега остаётся одна запись, на месте первой. Возвращает
/// теги, у которых убраны лишние.
///
/// Остаётся та, которую человек настраивал: с отличием от нового Направления,
/// затем с отличием только в имени. Равны — первая: её правит редактор
/// (запись ищется по тегу с начала списка).
List<String> dropDuplicateDirectionsIn(Map<String, dynamic> doc) {
  final list = doc['directions'];
  if (list is! List) return const [];
  final at = <String, int>{};
  final kept = <Object?>[];
  final healed = <String>{};
  for (final d in list) {
    final tag = d is Map ? d['tag'] : null;
    if (tag is! String || tag.isEmpty) {
      kept.add(d);
      continue;
    }
    final i = at[tag];
    if (i == null) {
      at[tag] = kept.length;
      kept.add(d);
      continue;
    }
    healed.add(tag);
    if (_edited(d as Map) > _edited(kept[i]! as Map)) kept[i] = d;
  }
  if (healed.isNotEmpty) doc['directions'] = kept;
  return healed.toList();
}

/// 0 — как только что созданное, 1 — своё только имя, 2 — свои настройки.
int _edited(Map d) {
  final Direction own;
  try {
    own = Direction.fromJson(d.cast<String, dynamic>());
  } catch (_) {
    return 0;
  }
  final fresh = Direction(tag: own.tag, label: own.label);
  if (!sameStored(own.toJson(), fresh.toJson())) return 2;
  return own.label == defaultLabelForTag(own.tag) ? 0 : 1;
}
