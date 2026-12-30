/// Контракт 1.1.290 (`registry/presets.json` `read_as`, BACKUP.md §5) — пресет,
/// который у другого приложения зовётся иначе: `russian:yandex_doh` лаунчера —
/// это `ru-direct:yandex_doh`.
library;

import 'dart:convert';

import '../../models/parser_config.dart' show SelectableRule;
import '../contract/registry.dart';

/// Копия [raw] с именами серверов и наборов по пресетам приёмника [presets].
///
/// Переводится имя `<id>:<тег>`, когда пресета `id` у приёмника нет, а у его
/// пары из `read_as` объявлен сервер или набор с этим тегом. Прочее остаётся
/// как в файле. Имя — вся строка значения, поэтому места в файле не
/// перечислены: определение и ссылки на него переводятся одинаково.
///
/// Там же: `ref` DNS-правила пресета-пары и значения `enum`, которых у
/// пресета приёмника нет, — они снимаются. Само правило пресета переводит
/// `applyPresetReadAs`.
String readPresetRefsAs(String raw, List<SelectableRule> presets,
    {Map<String, PresetReadAs>? table}) {
  final own = {for (final p in presets) p.presetId};
  final names = <String, String>{};
  final pairs = <String, (PresetReadAs, SelectableRule)>{};
  for (final MapEntry(:key, :value)
      in (table ?? ContractRegistry.I.presetReadAs).entries) {
    if (own.contains(key)) continue;
    for (final p in presets) {
      if (p.presetId != value.ref) continue;
      pairs[key] = (value, p);
      for (final e in [...p.dnsServers, ...p.ruleSets]) {
        if (e['tag'] case final String t when t.isNotEmpty) {
          names['$key:$t'] = '${value.ref}:$t';
        }
      }
    }
  }
  if (!pairs.keys.any(raw.contains)) return raw;
  final Object? doc;
  try {
    doc = jsonDecode(raw);
  } on FormatException {
    return raw; // текст ошибки даст разбор копии
  }
  Object? walk(Object? v) => switch (v) {
        final String s => names[s] ?? s,
        final List l => [for (final x in l) walk(x)],
        final Map m => {for (final e in m.entries) e.key: walk(e.value)},
        _ => v,
      };
  final out = walk(doc);
  if (out is Map) {
    if (out['dns'] case {'rules': final List rules}) {
      for (final r in rules) {
        if (r is Map && r['kind'] == 'preset') {
          r['ref'] = pairs[r['ref']]?.$1.ref ?? r['ref'];
        }
      }
    }
    if (out['rules'] case final List rules) {
      for (final r in rules) {
        if (r case {'kind': 'preset', 'vars': final Map vars}) {
          final pair = pairs[r['ref']];
          if (pair == null) continue;
          vars.removeWhere((name, v) => pair.$2.vars.any((d) =>
              d.name == (pair.$1.vars[name] ?? name) &&
              d.type == 'enum' &&
              !d.acceptsValue('$v')));
        }
      }
    }
  }
  return jsonEncode(out);
}
