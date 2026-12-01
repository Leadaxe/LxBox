/// §765/§778 — история проверок вкладок раздела Diagnostics (URL Check, STUN,
/// Network Quality): последние [limit] проверок, новые первыми; каждая проверка —
/// своя запись, и повтор тоже. Живёт только в памяти процесса — ни диска, ни
/// бэкапа; после перезапуска приложения пустая.
class DiagnosticsHistory<T> {
  DiagnosticsHistory({this.limit = 20});

  final int limit;
  final List<T> _items = [];

  /// Записи, новые первыми.
  List<T> get items => List.unmodifiable(_items);

  bool get isEmpty => _items.isEmpty;

  /// Добавляет запись первой. Сверх [limit] вытесняются самые старые.
  void add(T r) {
    _items.insert(0, r);
    if (_items.length > limit) _items.removeRange(limit, _items.length);
  }

  void clear() => _items.clear();
}

/// Итог проверки в строке истории — значок и цвет.
enum CheckOutcome { success, warning, error, stopped }
