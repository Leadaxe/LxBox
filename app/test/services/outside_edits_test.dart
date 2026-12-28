import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/outside_edits.dart';

// Правка человека поверх настроек, которые успели сменить мимо экрана.
Map<String, dynamic> r(String id, [Map<String, dynamic> more = const {}]) =>
    {'id': id, 'name': id, ...more};

void main() {
  List<Object?> ids(Object? l) =>
      [for (final e in l! as List) e is Map ? e['id'] ?? e['tag'] : e];

  test('одна сторона не менялась — берётся другая', () {
    expect(mergeOutside(1, 1, 2), 2);
    expect(mergeOutside(1, 3, 1), 3);
    expect(mergeOutside(1, 3, 2), 3, reason: 'тронули оба — человек');
  });

  test('добавленное обеими сторонами остаётся', () {
    final base = [r('a'), r('b')];
    final out = mergeOutside(
        base, [r('a'), r('mine'), r('b')], [r('a'), r('b'), r('theirs')]);
    expect(ids(out), ['a', 'mine', 'b', 'theirs']);
  });

  test('разные поля одной записи сходятся, удалённое поле не возвращается',
      () {
    final out = mergeOutside(
      [r('a', {'enabled': true, 'out': 'x', 'old': 1})],
      [r('a', {'enabled': false, 'out': 'x', 'old': 1})],
      [r('a', {'enabled': true, 'out': 'y'})],
    );
    expect(out, [r('a', {'enabled': false, 'out': 'y'})]);
  });

  test('удалённое человеком удалено, даже если его меняли', () {
    expect(
        ids(mergeOutside([r('a'), r('b')], [r('a')],
            [r('a'), r('b', {'out': 'y'})])),
        ['a']);
  });

  test('правка удалённого его не возвращает и называется', () {
    final lost = <Object?>[];
    final out = mergeOutside([r('a'), r('b')],
        [r('a'), r('b', {'out': 'y'})], [r('a')],
        onLost: (x) => lost.add(x['name']));
    expect(ids(out), ['a']);
    expect(lost, ['b']);
  });

  test('нетронутое и удалённое извне уходит молча', () {
    final lost = <Object?>[];
    expect(
        ids(mergeOutside([r('a'), r('b')],
            [r('a', {'out': 'y'}), r('b')], [r('a')],
            onLost: lost.add)),
        ['a']);
    expect(lost, isEmpty);
  });

  test('порядок: переставляли оба — человека, иначе извне', () {
    final base = [r('a'), r('b'), r('c')];
    expect(
        ids(mergeOutside(base, [r('c'), r('a'), r('b')],
            [r('b'), r('new'), r('a'), r('c')])),
        ['c', 'a', 'b', 'new']);
    expect(
        ids(mergeOutside(base, [r('a', {'x': 1}), r('b'), r('c')],
            [r('c'), r('b'), r('a')])),
        ['c', 'b', 'a']);
  });

  test('прежнего списка нет — порядок человека', () {
    expect(
        ids(mergeOutside(null, [r('b'), r('a')], [r('a'), r('b')])),
        ['b', 'a']);
    expect(
        ids((mergeOutside(<String, dynamic>{}, {'x': [r('b'), r('a')]},
            {'x': [r('a'), r('b')]})! as Map)['x']),
        ['b', 'a']);
  });

  test('список строк', () {
    expect(mergeOutside(['a', 'b'], ['a', 'c'], ['a', 'b', 'd']),
        ['a', 'c', 'd']);
  });

  test('правила — по num, Направление — ниже тех, что в него входят', () {
    final rules = mergeSections(
      {'rules': [r('a', {'num': 1}), r('b', {'num': 2})]},
      {'rules': [r('b', {'num': 1}), r('a', {'num': 2})]},
      {'rules': [r('a', {'num': 1}), r('n', {'num': 1}), r('b', {'num': 2})]},
    );
    expect(ids(rules['rules']), ['b', 'n', 'a']);
    Map<String, dynamic> d(String t, [List<String> i = const []]) =>
        {'tag': t, 'include': i};
    final dirs = mergeSections(
      {'directions': [d('a'), d('b'), d('c')]},
      {'directions': [d('c'), d('a'), d('b')]},
      {'directions': [d('a'), d('b'), d('c', ['a'])]},
    );
    expect(ids(dirs['directions']), ['a', 'b', 'c']);
  });
}
