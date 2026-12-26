import 'connection_test.dart';
import 'diagnostics_history.dart';
import 'route_check.dart';

export 'diagnostics_history.dart' show CheckOutcome;

/// Итог проверки URL Check — уровень строки итога (общий с STUN и Network
/// Quality, §778).
typedef UrlCheckOutcome = CheckOutcome;

/// Одна закончившаяся проверка URL Check.
class UrlCheckRecord {
  const UrlCheckRecord({
    required this.link,
    required this.depth,
    required this.outcome,
    required this.summary,
    required this.at,
    this.packageName = '',
    this.fresh = false,
    this.trace,
    this.route,
    this.went,
  });

  /// Нормализованный адрес — тот, что ушёл в ядро.
  final String link;
  final ConnectionTestDepth depth;
  final UrlCheckOutcome outcome;

  /// Текст строки итога на момент проверки.
  final String summary;

  /// Время окончания проверки.
  final DateTime at;

  /// Приложение, от имени которого шла проверка; пусто — любое.
  final String packageName;
  final bool fresh;

  /// Дерево стадий и находки — показываются из истории без нового запроса.
  /// `null` — глубина «Маршрут»: соединения не было.
  final ConnectionTestTrace? trace;

  /// Ответ `MatchRoute` и путь, которым пошло соединение.
  final RouteCheck? route, went;
}

/// История проверок URL Check (общее хранилище [DiagnosticsHistory], §778).
class UrlCheckHistory extends DiagnosticsHistory<UrlCheckRecord> {
  UrlCheckHistory({super.limit});

  /// Общая история вкладки: переживает уход с экрана Diagnostics.
  static final UrlCheckHistory instance = UrlCheckHistory();

  /// Адреса для подстановки в поле: без повторов, по последней проверке.
  List<String> get links => [
        for (final l in {for (final e in items) e.link}) l,
      ];
}
