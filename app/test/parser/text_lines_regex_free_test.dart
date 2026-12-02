// §772 (волна 4) — снятие пробелов и хвостового паддинга без регулярки
// совпадает с прежней регуляркой на каждом пробельном символе Unicode.
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/parser/text_lines.dart';

void main() {
  final spaces = [
    for (var c = 0; c <= 0xFFFF; c++)
      if (RegExp(r'\s').hasMatch(String.fromCharCode(c))) c,
  ];

  test('isRegExpSpace = \\s регулярки на всём BMP', () {
    for (var c = 0; c <= 0xFFFF; c++) {
      expect(
        isRegExpSpace(c),
        spaces.contains(c),
        reason: 'U+${c.toRadixString(16)}',
      );
    }
  });

  test('stripRegExpSpaces = replaceAll(\\s+)', () {
    final inputs = [
      '',
      'abc',
      ' a b ',
      'YWJj\nZGVm\r\n',
      for (final c in spaces)
        'a${String.fromCharCode(c)}b${String.fromCharCode(c)}',
    ];
    for (final s in inputs) {
      expect(stripRegExpSpaces(s), s.replaceAll(RegExp(r'\s+'), ''));
    }
    const plain = 'YWJjZGVm';
    expect(identical(stripRegExpSpaces(plain), plain), isTrue);
  });

  test(r'trimBase64Padding = replaceAll(=+$)', () {
    for (final s in ['', '=', '===', 'ab', 'ab==', 'a=b=', 'a==b', '=a=']) {
      expect(trimBase64Padding(s), s.replaceAll(RegExp(r'=+$'), ''));
    }
  });
}
