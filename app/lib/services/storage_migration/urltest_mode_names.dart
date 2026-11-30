/// §773 — перевод режима авто-группы со значений хранения до lx.40 на имена
/// ядра плюс `hold`:
///
/// | было | стало |
/// |---|---|
/// | `least_test` | ключ снимается (`fastest` — умолчание) |
/// | `round_robin` | `balancer` |
/// | `failover` (удержание до отказа) | `hold` |
///
/// Значение `failover` с §773 — упорядоченный режим ядра, поэтому перевод
/// решается версией документа (`storage_version` < 2, `lx_backup` ≤ 3), а не
/// значением: документ новой формы сюда не подаётся.
library;

import '../../models/direction.dart' show UrltestMode;
import '../settings_storage_keys.dart' show kSourcesKey;

/// `storage_version`, с которой `mode` авто-групп пишется по §773.
const int kUrltestModeNamesStorageVersion = 2;

/// Переводит режимы авто-групп документа [doc] (хранение, блок `storage`
/// внутреннего бэкапа, LX Backup старого формата) на месте: автовыбор
/// Направлений (`directions[].auto.mode`), автовыбор свёрток
/// (`sources[].replace.auto.mode`), авто-группы папок
/// (`sources[].nodes[kind=auto].group.strategy.mode`). Отсутствующий `mode`
/// не пишется: умолчание (`fastest`) у обеих форм одно. Возвращает число
/// переведённых групп. Идемпотентна на значениях новой формы, кроме
/// `failover`, — поэтому подаётся только документ старой формы.
int renameLegacyUrltestModes(Map<String, dynamic> doc) {
  var n = 0;
  void fix(Object? holder) {
    if (holder is! Map) return;
    final mode = holder['mode'];
    // Только три прежних значения: незнакомое остаётся как лежало.
    if (mode != 'least_test' && mode != 'round_robin' && mode != 'failover') {
      return;
    }
    final m = UrltestMode.fromLegacyWire(mode as String);
    // Fastest хранится без ключа (контракт 1.1.190).
    if (m.storedWire case final w?) {
      holder['mode'] = w;
    } else {
      holder.remove('mode');
    }
    n++;
  }

  final directions = doc['directions'];
  if (directions is List) {
    for (final d in directions) {
      if (d is Map) fix(d['auto']);
    }
  }
  final sources = doc[kSourcesKey];
  if (sources is List) {
    for (final src in sources) {
      if (src is! Map) continue;
      final replace = src['replace'];
      if (replace is Map) fix(replace['auto']);
      final nodes = src['nodes'];
      if (nodes is! List) continue;
      for (final node in nodes) {
        if (node is! Map || node['kind'] != 'auto') continue;
        final group = node['group'];
        if (group is Map) fix(group['strategy']);
      }
    }
  }
  return n;
}
