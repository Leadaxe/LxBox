/// Задача 780 — решает, уезжает ли шапка главной вместе со списком.
///
/// Шапка закреплена, пока под ней в обычной раскладке помещается не меньше
/// [minVisibleRows] строк списка. Иначе она становится первым элементом
/// прокрутки и рисуется ужатой.
///
/// Обе раскладки считают одну величину — высоту обычной шапки. В обычном
/// режиме она мерится напрямую. В компактном мерится ужатая шапка, к ней
/// прибавляется разница «обычная − ужатая», снятая на первом компактном
/// кадре. Без этого ужатая шапка, будучи ниже, тут же возвращала бы обычный
/// режим, а тот — снова компактный.
///
/// То же правило держит блок сведений над узлами на экране подписки
/// (`subscription_detail_screen.dart`); ужатого вида у него нет.
class HomeHeaderMode {
  HomeHeaderMode({this.minVisibleRows = 5});

  final int minVisibleRows;

  bool _compact = false;
  double? _lastNormalHeader;
  double? _delta;

  bool get compact => _compact;

  /// Окно или шрифт сменились: следующий замер — с обычной раскладки.
  void reset() {
    _compact = false;
    _lastNormalHeader = null;
    _delta = null;
  }

  /// Учитывает замер очередного кадра и возвращает режим для следующего.
  ///
  /// [measuredHeader] — высота шапки в текущем режиме ([compact]);
  /// [overhead] — всё прочее, что в обычной раскладке закреплено над и под
  /// списком: отступ статус-бара, заголовок приложения, строка ошибок.
  /// [screenHeight] — высота окна без клавиатуры.
  bool update({
    required double screenHeight,
    required double overhead,
    required double measuredHeader,
    required double rowHeight,
  }) {
    final double normalHeader;
    if (_compact) {
      _delta ??= (_lastNormalHeader ?? measuredHeader) - measuredHeader;
      normalHeader = measuredHeader + _delta!;
    } else {
      _lastNormalHeader = measuredHeader;
      _delta = null;
      normalHeader = measuredHeader;
    }
    final listHeight = screenHeight - overhead - normalHeader;
    _compact = listHeight < minVisibleRows * rowHeight;
    return _compact;
  }
}
