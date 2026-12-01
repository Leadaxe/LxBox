/// Строки текста по одной, без разреза всего документа.
///
/// Задача 772: разбору нужна первая значащая строка тела подписки, а
/// `split(RegExp(r'\r?\n'))` резал весь документ (мегабайты на 5 тыс.
/// узлов) ради неё. Здесь строка отдаётся по запросу, и цикл, который
/// выходит на первой значащей, дальше документ не читает.
///
/// Разрез по `\n`; `\r` перед ним остаётся в конце строки. Вызывающие
/// строку `trim()`-ят, а `trim` снимает `\r` так же, как его съедал разрез
/// по `\r?\n`, — значащая часть строк та же.
Iterable<String> lazyLines(String text) sync* {
  var start = 0;
  while (true) {
    final nl = text.indexOf('\n', start);
    if (nl < 0) {
      yield text.substring(start);
      return;
    }
    yield text.substring(start, nl);
    start = nl + 1;
  }
}

/// Единицы UTF-16, которые регулярка `\s` считает пробелом (ECMAScript:
/// WhiteSpace + LineTerminator).
bool isRegExpSpace(int c) =>
    (c >= 0x09 && c <= 0x0D) ||
    c == 0x20 ||
    c == 0xA0 ||
    c == 0x1680 ||
    (c >= 0x2000 && c <= 0x200A) ||
    c == 0x2028 ||
    c == 0x2029 ||
    c == 0x202F ||
    c == 0x205F ||
    c == 0x3000 ||
    c == 0xFEFF;

/// `s.replaceAll(RegExp(r'\s+'), '')` — без регулярки: строка без пробелов
/// (обычный случай) возвращается как есть.
String stripRegExpSpaces(String s) {
  var i = 0;
  while (i < s.length && !isRegExpSpace(s.codeUnitAt(i))) {
    i++;
  }
  if (i == s.length) return s;
  final out = StringBuffer(s.substring(0, i));
  for (; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (!isRegExpSpace(c)) out.writeCharCode(c);
  }
  return out.toString();
}

/// `s.replaceAll(RegExp(r'=+$'), '')` — хвостовой паддинг base64 без
/// регулярки.
String trimBase64Padding(String s) {
  var end = s.length;
  while (end > 0 && s.codeUnitAt(end - 1) == 0x3D) {
    end--;
  }
  return end == s.length ? s : s.substring(0, end);
}
