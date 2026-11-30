import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/config/config_parse.dart';

/// Задача 772 — быстрый путь канонизации (строгий `jsonDecode`) обязан
/// давать то же, что прежний путь через JSON5: ту же строку или ту же ошибку.
void main() {
  String outcome(String Function(String) f, String text) {
    try {
      return 'ok ${f(text)}';
    } on FormatException catch (e) {
      return 'format ${e.message}';
    } catch (e) {
      return 'error ${e.runtimeType}';
    }
  }

  void same(String text) {
    expect(outcome(canonicalJsonForSingbox, text),
        outcome(canonicalJsonViaJson5, text),
        reason: text.length > 200 ? text.substring(0, 200) : text);
  }

  test('числа', () {
    for (final n in const [
      '0', '-0', '0.0', '-0.0', '1', '-1', '1.0', '-1.5', '1e3', '1E3',
      '1e+2', '1E+2', '1e-2', '-1E-7', '0.1', '123.456e10', '5e-324',
      '1.7976931348623157e308', '1e309', '-1e309', '9007199254740993',
      '9223372036854775807', '-9223372036854775807', '9223372036854775808',
      '-9223372036854775808', '-9223372036854775809',
      '9223372036854775807.0', '9.3e18', '-9.3e18', '9223372036854775806e0',
      '123456789012345678901234567890', '1e400',
    ]) {
      same(n);
      same('[$n]');
      same('{"v":$n}');
    }
  });

  test('дробные: случайные литералы', () {
    final r = Random(772);
    String digits(int n) =>
        [for (var i = 0; i < n; i++) r.nextInt(10)].join();
    final lits = <String>[];
    for (var i = 0; i < 20000; i++) {
      final sign = r.nextBool() ? '-' : '';
      final intPart = '${1 + r.nextInt(9)}${digits(r.nextInt(17))}';
      final frac = r.nextBool() ? '.${digits(1 + r.nextInt(18))}' : '';
      final exp = r.nextInt(3) == 0
          ? ''
          : '${r.nextBool() ? 'e' : 'E'}${['', '+', '-'][r.nextInt(3)]}'
              '${r.nextInt(330)}';
      lits.add('$sign$intPart$frac$exp');
    }
    for (var i = 0; i < lits.length; i += 500) {
      same('[${lits.sublist(i, min(i + 500, lits.length)).join(',')}]');
    }
    for (final l in lits.take(2000)) {
      same(l);
    }
  });

  test('ключи, строки, пустые объекты', () {
    for (final t in const [
      '{"a":1,"a":2,"b":3}',
      '{"a":1,"b":2,"a":3}',
      '{"b":{"x":1},"a":[],"b":{"y":2}}',
      r'"é\/x😀\u0000\b\f\n\r\t\"\\"',
      r'"\ud800"',
      r'"\udc00x"',
      '"  "',
      '{" ":" "}',
      r'{"a\"#b":"c\\","#":"//","/*":"*/"}',
      r'{"x":"a\\"} ',
      r'["\\", "#", "\\\"#", "// not", "/* no */"]',
      '{}',
      '[]',
      '{"a":{}}',
      '[{},[],[[]],{"":""}]',
      '""',
      'null',
      'true',
      '  {"a" : 1 }  ',
      '﻿{"a":1}',
      ' {"a":1}',
      '{"a":1}\n',
      '{"a":1,}',
      '{"a":1} // c',
      '# c\n{"a":1}',
      "{'a':1}",
      '{a:1}',
      '[1,]',
      '{"a":NaN}',
      '{"a":Infinity}',
      '{"a":0x10}',
      '{"a":.5}',
      '{"a":01}',
      '{"a":"\t"}',
      '{"a":1',
      '',
      '   ',
    ]) {
      same(t);
    }
  });

  test('глубокая вложенность', () {
    same('${'[' * 500}1${']' * 500}');
    same('${'{"a":' * 300}1${'}' * 300}');
  });

  test('корпус JSON репозитория', () {
    var n = 0;
    for (final root in const ['test', 'assets', 'contract']) {
      final dir = Directory(root);
      if (!dir.existsSync()) continue;
      for (final f in dir.listSync(recursive: true).whereType<File>()) {
        final p = f.path;
        if (!(p.endsWith('.json') ||
            p.endsWith('.jsonc') ||
            p.endsWith('.json5'))) {
          continue;
        }
        same(f.readAsStringSync());
        n++;
      }
    }
    expect(n, greaterThan(100));
  });
}
