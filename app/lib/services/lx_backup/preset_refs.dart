/// Контракт 1.1.290 (`registry/presets.json` `read_as`, BACKUP.md) — ссылки на
/// серверы и наборы пресета, который у другого приложения зовётся иначе:
/// `russian:yandex_doh` лаунчера — это `ru-direct:yandex_doh`.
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
String readPresetRefsAs(String raw, List<SelectableRule> presets,
    {Map<String, PresetReadAs>? table}) {
  final own = {for (final p in presets) p.presetId};
  final names = <String, String>{};
  for (final MapEntry(:key, :value)
      in (table ?? ContractRegistry.I.presetReadAs).entries) {
    if (own.contains(key)) continue;
    for (final p in presets) {
      if (p.presetId != value.ref) continue;
      for (final e in [...p.dnsServers, ...p.ruleSets]) {
        if (e['tag'] case final String t when t.isNotEmpty) {
          names['$key:$t'] = '${value.ref}:$t';
        }
      }
    }
  }
  if (!names.keys.any(raw.contains)) return raw;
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
  return jsonEncode(walk(doc));
}
