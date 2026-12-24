import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

/// Ответ приложения на вызов — текстом для экрана: начало и сколько в нём
/// всего строк.
typedef AiAnswerText = ({String head, int shown, int lines, bool cut});

const kAiAnswerLines = 20;
const kAiAnswerChars = 2000;

/// Больше этого разбор на потоке окна заметен: уходит в отдельный.
const _kBig = 64 * 1024;

/// Весь ответ с отступами; текст (журнал) — как есть.
String aiAnswerFull(Object? body) =>
    body is String ? body : const JsonEncoder.withIndent('  ').convert(body);

AiAnswerText aiAnswerHead(String full) {
  final lines = '\n'.allMatches(full).length + 1;
  var end = 0;
  var shown = 0;
  while (shown < kAiAnswerLines && end < full.length) {
    final next = full.indexOf('\n', end);
    final stop = next < 0 ? full.length : next;
    if (stop > kAiAnswerChars) {
      if (shown == 0) {
        end = kAiAnswerChars;
        shown = 1;
      }
      break;
    }
    shown++;
    end = next < 0 ? full.length : next + 1;
  }
  final cut = end < full.length;
  return (
    head: cut ? full.substring(0, end).trimRight() : full,
    shown: shown,
    lines: lines,
    cut: cut,
  );
}

Future<T> _off<T>(bool big, T Function() f) async =>
    big ? await Isolate.run(f) : f();

Future<String> aiAnswerFullOff(Object? body) =>
    _off(_isBig(body, _kBig) <= 0, () => aiAnswerFull(body));

/// Сколько от [left] осталось: считать весь ответ незачем.
int _isBig(Object? v, int left) {
  if (left <= 0) return left;
  if (v is String) return left - v.length;
  if (v is Map) {
    for (final e in v.entries) {
      left = _isBig(e.value, left - '${e.key}'.length);
      if (left <= 0) return left;
    }
  } else if (v is List) {
    for (final x in v) {
      left = _isBig(x, left - 1);
      if (left <= 0) return left;
    }
  }
  return left - 4;
}

/// Ответы шагов разговора: сжатый файл на пачку вызовов рядом с разговором.
/// Живут, пока жив он.
class AiAnswerFiles {
  AiAnswerFiles(Directory chat) : _dir = Directory('${chat.path}/answers');

  final Directory _dir;

  File _file(String conversation, String run) => File('${_dir.path}/'
      '${_safe(conversation)}/${_safe(run)}.json.gz');

  static String _safe(String s) => base64Url.encode(utf8.encode(s));

  /// [json] — список ответов пачки по порядку вызовов.
  Future<void> write(String conversation, String run, String json) async {
    final f = _file(conversation, run);
    await f.parent.create(recursive: true);
    final bytes = await _off(
        json.length > _kBig, () => gzip.encode(utf8.encode(json)));
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(f.path);
  }

  /// `null` — ответов этой пачки нет.
  Future<List<Object?>?> read(String conversation, String run) async {
    try {
      final f = _file(conversation, run);
      if (!await f.exists()) return null;
      final bytes = await f.readAsBytes();
      return await _off(bytes.length > _kBig ~/ 8,
          () => jsonDecode(utf8.decode(gzip.decode(bytes))) as List);
    } catch (_) {
      return null;
    }
  }

  /// Оставить ответы только этого разговора, [runs] — только этих пачек;
  /// `null` — стереть все.
  Future<void> keepOnly(String? conversation, {Set<String>? runs}) async {
    if (!await _dir.exists()) return;
    if (conversation == null) {
      await _dir.delete(recursive: true);
      return;
    }
    final keep = _safe(conversation);
    await for (final d in _dir.list()) {
      if (d.uri.pathSegments.lastWhere((s) => s.isNotEmpty) != keep) {
        await d.delete(recursive: true);
      }
    }
    final own = Directory('${_dir.path}/$keep');
    if (runs == null || !await own.exists()) return;
    final names = {for (final r in runs) '${_safe(r)}.json.gz'};
    await for (final f in own.list()) {
      if (!names.contains(f.uri.pathSegments.last)) await f.delete();
    }
  }
}
