import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/parser/engine/source_space.dart';

/// Задача 772 — индекс по нижнему регистру в [QueryPairs.get] не меняет
/// правило поиска: точное написание в приоритете, иначе первая пара по
/// порядку ссылки без учёта регистра.
void main() {
  test('точное написание побеждает более раннее в другом регистре', () {
    final q = QueryPairs([('SNI', 'a'), ('sni', 'b')]);
    expect(q.get('sni'), 'b');
    expect(q.get('SNI'), 'a');
  });

  test('без точного — первая пара по порядку, без учёта регистра', () {
    final q = QueryPairs([('Fp', 'x'), ('FP', 'y'), ('fP', 'z')]);
    expect(q.get('fp'), 'x');
    expect(q.get('Fp'), 'x');
    expect(q.get('fP'), 'z');
  });

  test('дубли одного написания — первая', () {
    final q = QueryPairs([('fp', 'a'), ('fp', 'b')]);
    expect(q.get('fp'), 'a');
    expect(q.get('FP'), 'a');
  });

  test('промах и пустое значение', () {
    final q = QueryPairs([('alpn', '')]);
    expect(q.get('sni'), isNull);
    expect(q.has('ALPN'), isTrue);
    expect(QueryPairs.empty.get('x'), isNull);
  });
}
