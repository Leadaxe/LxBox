import '../../../models/direction.dart' show StickyHashKey, UrltestMode, kNewAutoMode;
import '../../core_duration.dart';
import '../contract/errors.dart';
import '_body.dart';

/// Поля автовыбора формы записи: `strategy` группы и `auto` свёртки.
const kStrategyFields = {
  'mode',
  'url',
  'interval',
  'tolerance',
  'idle_timeout',
  'interrupt_exist_connections',
  'pool',
  'pool_tolerance',
  'sticky_hash',
};

/// Параметры автовыбора [current] с полями [raw] поверх. Чужое поле, тип или
/// значение — 400: чтение записи терпимо и молча взяло бы умолчание. `null` —
/// вернуть умолчание.
Map<String, dynamic> strategyPatch(
    Object? raw, Map<String, dynamic> current, String at,
    {UrltestMode newMode = kNewAutoMode}) {
  if (raw is! Map) {
    throw BadRequest('field "$at" must be object, got ${raw.runtimeType}');
  }
  checkFields(raw, kStrategyFields, at: at);
  Never bad(String key, String want) =>
      throw BadRequest('field "$at.$key" must be $want, got ${raw[key]}');
  for (final MapEntry(:key, :value) in raw.entries) {
    if (value == null) continue;
    switch (key) {
      case 'mode':
        final modes = [for (final m in UrltestMode.values) m.wire];
        if (!modes.contains(value)) bad(key, modes.join('|'));
      case 'url':
        if (value is! String || value.trim().isEmpty) bad(key, 'a URL');
      case 'interval' || 'idle_timeout':
        // `@имя` — ссылка на общую настройку, как в умолчаниях.
        if (value is! String ||
            !value.startsWith('@') && parseCoreDurationNanos(value) == null) {
          bad(key, 'a duration such as "15m"');
        }
      case 'tolerance' || 'pool' || 'pool_tolerance':
        if (value is! int || value < 0) bad(key, 'a number from 0');
      case 'interrupt_exist_connections':
        if (value is! bool) bad(key, 'true or false');
      case 'sticky_hash':
        if (value is! List ||
            value.any((k) =>
                k != 'none' &&
                StickyHashKey.fromWire(k is String ? k : null) == null)) {
          bad(key, 'a list of ${[
            for (final k in StickyHashKey.values) k.wire,
          ].join(', ')} or ["none"]');
        }
    }
  }
  return {
    ...current,
    ...raw.cast<String, dynamic>(),
    // Режим по умолчанию — у нового автовыбора, а не у записи без `mode`.
    if (raw.containsKey('mode') && raw['mode'] == null) 'mode': newMode.wire,
  }..removeWhere((_, v) => v == null);
}
