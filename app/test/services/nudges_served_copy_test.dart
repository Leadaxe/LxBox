import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// §776 — лента раздаётся с GitHub (ветка main) по двум адресам:
/// `app/assets/nudges.json` (бандл и адрес новых версий) и
/// `app/assets/support.json` (адрес версий до переименования, в APK не
/// входит). Правка ленты — оба файла в одном коммите.
void main() {
  test('assets/support.json побайтово равен assets/nudges.json', () {
    final source = File('assets/nudges.json').readAsBytesSync();
    final served = File('assets/support.json').readAsBytesSync();
    expect(served, source,
        reason: 'app/assets/support.json — копия app/assets/nudges.json для '
            'старых версий: скопируйте nudges.json поверх support.json');
  });
}
