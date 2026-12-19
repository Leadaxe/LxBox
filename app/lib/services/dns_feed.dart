import '../vpn/cc_channel.dart';

/// §816 — DNS-запросы вкладки Conns. Одинаковые запросы (приложение, имя,
/// тип, исход) — одна строка со счётчиком и последним ответом.
class DnsFeed {
  /// Больше строк не держим: вытесняется та, что молчит дольше всех.
  static const maxRows = 500;

  final Map<(String, String, int, bool, int), DnsFeedRow> _rows = {};

  Iterable<DnsFeedRow> get rows => _rows.values;

  void add(List<CcDnsQuery> queries, DateTime now) {
    for (final q in queries) {
      final app = q.packageName.isNotEmpty ? q.packageName : q.processPath;
      final key = (app, q.domain, q.queryType, q.failed, q.rcode);
      // Повтор переезжает в конец: порядок ключей = давность.
      final count = (_rows.remove(key)?.count ?? 0) + 1;
      _rows[key] = DnsFeedRow(query: q, count: count, lastAt: now);
      if (_rows.length > maxRows) _rows.remove(_rows.keys.first);
    }
  }

  /// Убирает строки, молчащие дольше [window].
  void prune(DateTime now, Duration window) =>
      _rows.removeWhere((_, r) => now.difference(r.lastAt) > window);

  void clear() => _rows.clear();
}

class DnsFeedRow {
  const DnsFeedRow({
    required this.query,
    required this.count,
    required this.lastAt,
  });

  /// Последний из одинаковых запросов.
  final CcDnsQuery query;
  final int count;
  final DateTime lastAt;
}
