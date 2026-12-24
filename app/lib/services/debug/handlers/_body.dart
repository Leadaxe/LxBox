import 'package:collection/collection.dart';

import '../contract/errors.dart';
import '../transport/request.dart';

/// 031F — поле тела, которое маршрут не применит, отклоняется до записи: иначе
/// ответ об успехе скрывал бы потерянную настройку.
///
/// Единственное чтение JSON-тела в хендлерах. Исключения сверяют поля сами:
/// `rules.dart` (набор полей зависит от вида правила) и `/impair/{tag}/set`
/// (тело целиком уходит в ядро).

/// Поля, которые `?rebuild=true` добавляет к ответу записи.
const kRebuildReplyFields = {'rebuilt', 'config_bytes', 'rebuild_error'};

/// Тело запроса из полей [known]. Чтобы ответ `GET` можно было отправить
/// обратно, снимаются:
/// - [ignored] — вычисляемое: могло измениться после чтения, не сравнивается;
/// - поле не из [known], равное значению в одном из ответов [shown] (с
///   `reveal` и без).
///
/// Прочее — 400: текст из [notes], для поля ответа — «только для чтения»,
/// иначе «неизвестное поле» и список допустимых.
Map<String, dynamic> strictBody(
  DebugRequest req,
  Set<String> known, {
  Set<String> ignored = const {},
  List<Map<String, Object?>> shown = const [],
  Map<String, String> notes = const {},
}) {
  final body = <String, dynamic>{
    for (final e in _json(req).entries)
      if (known.contains(e.key) ||
          !ignored.contains(e.key) && !isShown(shown, e.key, e.value))
        e.key: e.value,
  };
  for (final k in body.keys) {
    if (known.contains(k)) continue;
    final note = notes[k];
    if (note != null) throw BadRequest(note);
    if (shown.any((s) => s.containsKey(k))) {
      throw BadRequest('field "$k" is read-only here; '
          'allowed: ${known.join(', ')}');
    }
  }
  checkFields(body, known);
  return body;
}

Map<String, dynamic> _json(DebugRequest req) => req.jsonBodyAsMap();

/// Тело вызова, у которого его раньше не читали: чужой скрипт с лишним полем не
/// ломается, но что не понято — названо в [ignored].
({Map<String, dynamic> body, List<String> ignored}) looseBody(
    DebugRequest req, Set<String> known) {
  final Map<String, dynamic> all;
  try {
    all = _json(req);
  } on BadRequest {
    return (body: const {}, ignored: const ['the body: not a JSON object']);
  }
  return (
    body: {
      for (final e in all.entries)
        if (known.contains(e.key)) e.key: e.value,
    },
    ignored: [
      for (final k in all.keys)
        if (!known.contains(k)) k,
    ],
  );
}

/// Неизвестные ключи объекта [v] → 400. [at] — путь вложенного объекта.
void checkFields(Map<dynamic, dynamic> v, Set<String> known, {String? at}) {
  final unknown = v.keys.where((k) => !known.contains(k)).toList();
  if (unknown.isEmpty) return;
  throw BadRequest('${at == null ? '' : '$at: '}'
      'unknown field(s) ${unknown.join(', ')}; allowed: ${known.join(', ')}');
}

/// Текст узла, прочитанный с `reveal=true` и присланный вместе с другими
/// полями, не сохраняется заново: разбор и ядро могли бы его отклонить. Один
/// `raw` (и `force` к нему) — просьба сохранить, остаётся.
///
/// `force` относится только к `raw`: без него — 400.
void dropShownRaw(
    Map<String, dynamic> body, List<Map<String, Object?>> shown) {
  if (body.containsKey('force') && !body.containsKey('raw')) {
    throw const BadRequest('field "force" applies only together with "raw"');
  }
  if (body.keys.any((k) => k != 'raw' && k != 'force') &&
      isShown(shown, 'raw', body['raw'])) {
    body.remove('raw');
  }
}

/// Значение [v] поля [key] — то, что уже стоит в одном из ответов [shown].
bool isShown(List<Map<String, Object?>> shown, String key, Object? v) =>
    shown.any((s) =>
        s.containsKey(key) && const DeepCollectionEquality().equals(s[key], v));
