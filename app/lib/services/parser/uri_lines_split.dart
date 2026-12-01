// §772 (волна 4) — одна большая подписка-список ссылок на нескольких ядрах.
//
// Строки ссылок разбираются независимо: строка не видит соседей, общего
// состояния между строками нет (только кэши планов и регулярок — у каждого
// изолята свои, результат от них не зависит). Поэтому длинный список
// делится на куски по порядку, куски разбираются параллельно, а результат
// склеивается строго в порядке строк: узлы, отбраковки и записи журнала —
// те же и в том же порядке, что у разбора в одном потоке. Всё, что идёт
// после строк (отбраковка по дословной карте, схлопывание повторов,
// аннотации реестра), остаётся как было — в одном потоке, в `parseAll`.
//
// `parseAll` остаётся синхронным для всех вызывающих. Деление делает
// вызывающий, у которого есть `await` (воркер разбора подписки): разбирает
// куски ДО `parseAll` ([preparseUriLines]) и отдаёт результат в его область
// ([withPreparsedUriLines]). `parseAll` берёт готовое только для того же
// самого списка строк (`identical`), иначе разбирает сам.
//
// JSON- и INI-тела не делятся: элементы Xray-документа ссылаются друг на
// друга (`deref`, `dialerProxy`, дедуп внутри документа), а INI-тел в одной
// подписке единицы.
import 'dart:io' show Platform;
import 'dart:isolate';

import '../../models/debug_entry.dart';
import '../../models/node_spec.dart';
import '../../models/node_warning.dart';
import '../app_log.dart';
import 'authored_scope.dart';
import 'body_decoder.dart';
import 'parse_all.dart';
import 'parse_env_snapshot.dart';

/// Запись журнала разбора (та же форма, что у перехвата воркера).
typedef ParseLog = ({DebugLevel level, String message, DebugSource source});

/// Порог деления: список короче разбирается одним куском. Замер на хосте:
/// кусок в 500 строк почти не ускорял разбор, а процессорного времени
/// добавлял до 75 % (запуск изолята и установка реестра в каждом); кусок в
/// 1000 строк — разбор 2000 строк быстрее на ~10 % при +30 % процессора.
const int kUriSplitMinLines = 2000;

/// Наименьший кусок (см. [kUriSplitMinLines]).
const int kUriSplitMinPart = 1000;

/// Сколько кусков разбирается одновременно: ядра минус одно (главный
/// изолят интерфейса), не больше четырёх. Обновление подписок идёт по
/// одной, так что изолятов разбора одновременно не больше этого числа.
int uriSplitParts() => (Platform.numberOfProcessors - 1).clamp(1, 4);

/// Результат разбора строк списка, готовый для `parseAll`.
final class PreparsedUriLines {
  PreparsedUriLines(this.lines, this.nodes, this.dropped, this.logs,
      {this.parts = 1});

  /// Тот самый список строк, для которого результат посчитан.
  final List<String> lines;
  final List<NodeSpec> nodes;
  final List<NodeWarning> dropped;

  /// Журнал разбора кусков по порядку; воспроизводится там, где строки
  /// разбирал бы `parseAll`.
  final List<ParseLog> logs;

  /// Сколько кусков разобрано (для строки времени обновления подписки).
  final int parts;
}

/// Разобрать строки большого списка ссылок кусками на нескольких изолятах.
///
/// `null` — делить нечего (не список ссылок, короче порога, одно ядро) или
/// кусок упал: тогда `parseAll` разберёт строки сам, с прежним исходом.
/// Первый кусок разбирает сам вызывающий изолят, пока остальные идут в
/// дочерних: у него реестр уже установлен.
Future<PreparsedUriLines?> preparseUriLines(
  DecodedBody decoded,
  ParseEnvSnapshot env, {
  int minLines = kUriSplitMinLines,
  int minPart = kUriSplitMinPart,
  int? parts,
}) async {
  if (decoded is! UriLines) return null;
  final lines = decoded.lines;
  if (lines.length < minLines) return null;
  final k = [
    parts ?? uriSplitParts(),
    lines.length ~/ minPart,
  ].reduce((a, b) => a < b ? a : b);
  if (k < 2) return null;
  final bounds = [for (var i = 0; i <= k; i++) lines.length * i ~/ k];
  try {
    final rest = Future.wait([
      for (var i = 1; i < k; i++)
        _spawnPart(lines.sublist(bounds[i], bounds[i + 1]), env),
    ]);
    _Part? first;
    try {
      first = _parsePartHere(lines.sublist(0, bounds[1]));
    } catch (_) {
      // Дочерние дождаться всё равно: их ошибка не должна остаться
      // необработанной.
    }
    final others = await rest;
    if (first == null) return null;
    final all = [first, ...others];
    return PreparsedUriLines(
      lines,
      [for (final p in all) ...p.nodes],
      [for (final p in all) ...p.dropped],
      [for (final p in all) ...p.logs],
      parts: all.length,
    );
  } catch (_) {
    return null;
  }
}

typedef _Part = ({
  List<NodeSpec> nodes,
  List<NodeWarning> dropped,
  List<ParseLog> logs,
});

/// Кусок в дочернем изоляте. Функция верхнего уровня: замыкание берёт
/// только кусок и снимок окружения.
Future<_Part> _spawnPart(List<String> part, ParseEnvSnapshot env) =>
    Isolate.run(() => _partMain(part, env), debugName: 'parse-part');

Future<_Part> _partMain(List<String> part, ParseEnvSnapshot env) async {
  final logs = <ParseLog>[];
  AppLog.I.capture = (level, message, source) =>
      logs.add((level: level, message: message, source: source));
  await env.install();
  // Журнал установки реестра — не журнал разбора: его у одного потока нет.
  logs.clear();
  final dropped = <NodeWarning>[];
  final nodes = parseUriLinesPart(part, dropped);
  return (nodes: nodes, dropped: dropped, logs: logs);
}

/// Кусок в вызывающем изоляте: журнал куска — отдельно, на время разбора.
_Part _parsePartHere(List<String> part) {
  final logs = <ParseLog>[];
  final prev = AppLog.I.capture;
  AppLog.I.capture = (level, message, source) =>
      logs.add((level: level, message: message, source: source));
  try {
    final dropped = <NodeWarning>[];
    final nodes = parseUriLinesPart(part, dropped);
    return (nodes: nodes, dropped: dropped, logs: logs);
  } finally {
    AppLog.I.capture = prev;
  }
}

PreparsedUriLines? _preparsed;

/// Выполнить [body] (синхронный разбор) с готовым результатом строк [pre].
T withPreparsedUriLines<T>(PreparsedUriLines? pre, T Function() body) {
  final prev = _preparsed;
  _preparsed = pre;
  try {
    return body();
  } finally {
    _preparsed = prev;
  }
}

/// Готовый результат для ровно этого списка строк; забирается один раз.
/// Разбор своего источника и авторского тела готовым не пользуется: куски
/// разбирались как тело подписки.
PreparsedUriLines? takePreparsedUriLines(List<String> lines) {
  final pre = _preparsed;
  if (pre == null || !identical(pre.lines, lines)) return null;
  if (parsingOwnSource || parsingAuthoredBody) return null;
  _preparsed = null;
  for (final l in pre.logs) {
    AppLog.I.log(l.level, l.message, source: l.source);
  }
  return pre;
}
