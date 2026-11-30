import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:json5/json5.dart';

import '../services/parser/json_comments.dart';

/// Преобразует JSON / JSON5 / JSONC-подобный текст в канонический JSON-строку для sing-box/libbox.
///
/// Используется парсер [json5Decode] (комментарии, хвостовые запятые и т.д. по спецификации JSON5);
/// `#`-комментарии ядра снимаются до него ([withoutHashComments]).
String canonicalJsonForSingbox(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) {
    throw const FormatException('Empty input');
  }
  final strict = _strictCanonical(trimmed);
  if (strict != null) return strict;
  final dynamic parsed = _json5DecodeNormalized(trimmed);
  return jsonEncode(_toJsonEncodable(parsed));
}

/// Задача 772 — быстрый путь канонизации: строгий JSON разбирает встроенный
/// `jsonDecode`, а не разборщик JSON5 на Dart (на конфиге в 2 МБ — доли
/// секунды против секунды). `null` — текст не строгий JSON или в дереве есть
/// число, на котором пути расходятся; тогда работает прежний путь JSON5.
///
/// На строгом JSON оба пути дают одно дерево с одним исключением: целое
/// вне int64. `jsonDecode` отдаёт его дробным (`9223372036854775808` →
/// `9223372036854776000.0`), а JSON5 падает с ошибкой разбора — как и на
/// `-9223372036854775808` (он разбирает модуль, а потом знак). Такие числа
/// уводят на прежний путь: дробное с модулем от 2⁶³ или бесконечное и
/// наименьшее int64. Комментариев в строгом JSON нет, так что прежнее снятие
/// `#`-комментариев текст не меняет. Равенство путей держит
/// `test/config_canonical_fast_path_test.dart`.
String? _strictCanonical(String text) {
  final Object? parsed;
  try {
    parsed = jsonDecode(text);
  } on FormatException {
    return null;
  }
  if (!_sameUnderJson5(parsed)) return null;
  // Дерево `jsonDecode` уже из JSON-типов с ключами-строками: копия
  // [_toJsonEncodable] дала бы ту же строку.
  return jsonEncode(parsed);
}

const _minInt64 = -9223372036854775807 - 1;

bool _sameUnderJson5(Object? v) {
  if (v is Map) {
    for (final e in v.values) {
      if (!_sameUnderJson5(e)) return false;
    }
    return true;
  }
  if (v is List) {
    for (final e in v) {
      if (!_sameUnderJson5(e)) return false;
    }
    return true;
  }
  if (v is double) return v.isFinite && v.abs() < 9223372036854775808.0;
  if (v is int) return v != _minInt64;
  return true;
}

/// Прежний путь [canonicalJsonForSingbox] целиком через JSON5, без быстрого
/// пути — эталон для теста равенства путей.
@visibleForTesting
String canonicalJsonViaJson5(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) {
    throw const FormatException('Empty input');
  }
  return jsonEncode(_toJsonEncodable(_json5DecodeNormalized(trimmed)));
}

/// §333 — json5 на синтакс-ошибке бросает свой `SyntaxException`
/// (implements Exception, НЕ FormatException, и не экспортирован из пакета).
/// До нормализации он пролетал мимо `on FormatException` у вызывающих —
/// Save битого JSON5 падал unhandled вместо показа ошибки. Message
/// сохраняем: там уже есть координаты («… at line:col»).
dynamic _json5DecodeNormalized(String text) {
  try {
    return json5Decode(withoutHashComments(text));
  } on FormatException {
    rethrow;
  } on Exception catch (e) {
    String msg;
    try {
      msg = (e as dynamic).message as String;
    } catch (_) {
      msg = e.toString();
    }
    throw FormatException(msg);
  }
}

/// Форматирует JSON / JSON5 / JSONC с отступами для отображения в редакторе.
/// При ошибке парсинга возвращает исходную строку as-is.
String prettyJsonForDisplay(String raw) {
  try {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return raw;
    final dynamic parsed = json5Decode(withoutHashComments(trimmed));
    return const JsonEncoder.withIndent('  ').convert(_toJsonEncodable(parsed));
  } catch (_) {
    return raw;
  }
}

/// §624 — кнопка Format JSON-полей: тот же разбор JSON5, что Save Config
/// ([canonicalJsonForSingbox]), вывод — с отступом 2 пробела, как Config
/// при открытии ([prettyJsonForDisplay]). Ошибка разбора — [FormatException]
/// с позицией в сообщении.
String formatJson5(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) {
    throw const FormatException('Empty input');
  }
  final dynamic parsed = _json5DecodeNormalized(trimmed);
  return const JsonEncoder.withIndent('  ').convert(_toJsonEncodable(parsed));
}

/// §686 п.11 — ядро (sing `contextjson`) читает `#` как строчный комментарий,
/// в JSON5 его нет: перед [json5Decode] `#` вне строк снимается тем же
/// сканером, что у вставки ([stripJsonComments], режим JSON5); `//` и `/* */`
/// остаются пакету `json5`. Перевод строки остаётся — номера строк в ошибке
/// разбора не сдвигаются.
String withoutHashComments(String text) =>
    stripJsonComments(text, json5: true) ?? text;

/// Есть ли в тексте комментарии (`//`, `/*`, `#`) вне строк — Format их
/// теряет, перед заменой нужен диалог.
bool hasJson5Comments(String text) => stripJsonComments(text) != null;

// §333 — off-main-thread версии для больших конфигов (сотни КБ json5-парса
// фризят UI). Sync-версии выше остаются для мелких вызовов и тестов.

Future<String> prettyJsonForDisplayAsync(String raw) =>
    compute(prettyJsonForDisplay, raw);

/// Ошибка парса пересекает границу изолята как plain message, а не как
/// FormatException: json5 кладёт в [FormatException.source] весь входной
/// текст — гонять сотни КБ между изолятами и держать их в state незачем.
({String? result, String? error}) _canonicalEntry(String text) {
  try {
    return (result: canonicalJsonForSingbox(text), error: null);
  } on FormatException catch (e) {
    return (result: null, error: e.message);
  }
}

/// Как [canonicalJsonForSingbox], но парс в изоляте. Контракт тот же:
/// бросает [FormatException] с message при невалидном входе.
Future<String> canonicalJsonForSingboxAsync(String text) async {
  final r = await compute(_canonicalEntry, text);
  if (r.error != null) throw FormatException(r.error!);
  return r.result!;
}

dynamic _toJsonEncodable(dynamic value) {
  if (value == null || value is num || value is String || value is bool) {
    return value;
  }
  if (value is Map) {
    return value.map((k, v) => MapEntry(k.toString(), _toJsonEncodable(v)));
  }
  if (value is List) {
    return value.map(_toJsonEncodable).toList();
  }
  throw FormatException('Unsupported type: ${value.runtimeType}');
}
