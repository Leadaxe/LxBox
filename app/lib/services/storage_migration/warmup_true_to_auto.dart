/// `handshake_detour_warmup: true` в тексте узлов (`storage_version` 3 → 4).
///
/// До ядра rc.18 `true` значило то же, что и отсутствие ключа: прогрев через
/// раз. С rc.18 `true` — прогрев при каждом открытии (Always). Старое явное
/// `true` снимается, чтобы поведение не сменилось само; `false` остаётся.
/// Приложение само `true` не писало: он есть только там, где его вписали в
/// JSON узла руками или принесла копия из лаунчера.
///
/// Решается версией документа: `true` в документе формы 4 — выбор человека.
library;

import 'dart:convert';

import '../parser/json_comments.dart' show jsonSourceText;
import '../settings_storage_keys.dart' show kSourcesKey;

/// `storage_version`, с которой `true` значит «при каждом открытии».
const int kWarmupThreeStatesStorageVersion = 4;

const String _key = '"handshake_detour_warmup"';
final RegExp _leading = RegExp(',\\s*$_key\\s*:\\s*true\\b');
final RegExp _trailing = RegExp('$_key\\s*:\\s*true\\b\\s*,\\s*');
final RegExp _alone = RegExp('$_key\\s*:\\s*true\\b');

/// Текст узла без `true`; прочие байты на месте. `null` — снимать нечего.
String? withoutWarmupTrue(String raw) {
  if (!_alone.hasMatch(raw)) return null;
  final cut = raw
      .replaceAll(_leading, '')
      .replaceAll(_trailing, '')
      .replaceAll(_alone, '');
  try {
    jsonDecode(jsonSourceText(cut));
    return cut;
  } on FormatException {
    // Комментарий между ключом и запятой: значение меняется на месте.
    return raw.replaceAll(_alone, '$_key: "auto"');
  }
}

/// Снимает `true` в записях своих серверов и папок документа [doc] на месте.
/// Тело подписки не хранится здесь. Возвращает, сколько узлов изменилось.
int migrateWarmupTrue(Map<String, dynamic> doc, List<String> info) {
  var count = 0;
  void walk(Object? v) {
    if (v is List) {
      v.forEach(walk);
    } else if (v is Map) {
      final raw = v['raw'];
      if (raw is String) {
        final next = withoutWarmupTrue(raw);
        if (next != null) {
          v['raw'] = next;
          count++;
        }
      }
      v.values.toList().forEach(walk);
    }
  }

  walk(doc[kSourcesKey]);
  if (count > 0) info.add('handshake_detour_warmup true -> auto: $count');
  return count;
}
