part of '../settings_storage.dart';

// Фильтры списка узлов главной (задача 083, изменение 03.12.2026): набор
// match-фильтров на каждое Направление + общие тоглы. Состояние экрана, не
// настройка: в бэкап не идёт, замена из бэкапа его не трогает (как
// `native_prefs`). Не config-significant → без markConfigDirty.

Future<Map<String, dynamic>> _getHomeFilters() async {
  final c = await _load();
  final raw = c[SettingsStorage.homeFiltersKey];
  if (raw is! Map) return <String, dynamic>{};
  return jsonDecode(jsonEncode(raw)) as Map<String, dynamic>;
}

Future<void> _setHomeFilters(Map<String, dynamic> value) async {
  final c = await _load();
  c[SettingsStorage.homeFiltersKey] = value;
  SettingsStorage._cache = c;
  await _save();
}

/// Снять набор фильтров Направления [tag] в документе [c] (без записи).
void _dropHomeFiltersDirection(Map<String, dynamic> c, String tag) {
  final hf = c[SettingsStorage.homeFiltersKey];
  if (hf is! Map) return;
  final dirs = hf['directions'];
  if (dirs is Map) dirs.remove(tag);
}
