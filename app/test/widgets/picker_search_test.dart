import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/widgets/picker_search.dart';

PickerItem _row(String title, [String sub = '']) => PickerItem(
      search: [title, sub],
      build: (ctx) => ListTile(
        key: ValueKey('row-$title'),
        title: Text(title),
        subtitle: sub.isEmpty ? null : Text(sub),
        onTap: () => Navigator.pop(ctx, title),
      ),
    );

List<PickerSection> _sections() => [
      PickerSection(items: [_row('None (direct)')]),
      PickerSection(title: 'Directions', items: [
        _row('⚙ Proxy', 'Switchable detour direction'),
      ]),
      PickerSection(title: 'Servers', items: [
        _row('NL-Amsterdam-01', 'VLESS · 1.2.3.4:443'),
        _row('de-frankfurt', 'Hysteria2 · 5.6.7.8:8443'),
        _row('US west', 'WireGuard'),
      ]),
    ];

List<String> _titles(List<PickerSection> s) => [
      for (final x in s) ...[
        if (x.title != null) '#${x.title}',
        for (final i in x.items) _hay(i),
      ],
    ];

// Заголовок строки — первое поле поиска; достаём через совпадение.
String _hay(PickerItem i) {
  for (final t in [
    'None (direct)',
    '⚙ Proxy',
    'NL-Amsterdam-01',
    'de-frankfurt',
    'US west',
  ]) {
    if (i.matches(t.toLowerCase())) return t;
  }
  return '?';
}

void main() {
  group('filterPickerSections', () {
    test('empty or blank query keeps every section as is', () {
      expect(_titles(filterPickerSections(_sections(), '')),
          _titles(_sections()));
      expect(_titles(filterPickerSections(_sections(), '   ')),
          _titles(_sections()));
    });

    test('matches the name regardless of case and drops empty sections', () {
      expect(_titles(filterPickerSections(_sections(), 'AMSTER')),
          ['#Servers', 'NL-Amsterdam-01']);
    });

    test('matches the subline: protocol, address', () {
      expect(_titles(filterPickerSections(_sections(), 'hysteria')),
          ['#Servers', 'de-frankfurt']);
      expect(_titles(filterPickerSections(_sections(), '1.2.3.4')),
          ['#Servers', 'NL-Amsterdam-01']);
      expect(_titles(filterPickerSections(_sections(), 'switchable')),
          ['#Directions', '⚙ Proxy']);
    });

    test('untitled rows are filtered like any other', () {
      expect(_titles(filterPickerSections(_sections(), 'direct')), [
        'None (direct)',
        '#Directions',
        '⚙ Proxy',
      ]);
    });

    test('nothing found gives no sections; spaces at the edges are ignored',
        () {
      expect(filterPickerSections(_sections(), 'zzz'), isEmpty);
      expect(_titles(filterPickerSections(_sections(), '  us WEST ')),
          ['#Servers', 'US west']);
    });
  });

  group('SearchablePickerSheet', () {
    Future<void> pump(WidgetTester t, {double scale = 1}) async {
      await t.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
              size: const Size(400, 800), textScaler: TextScaler.linear(scale)),
          child: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: SearchablePickerSheet(
                title: 'Add position',
                sections: _sections(),
                idle: [
                  const Text('idle-marker'),
                  for (final s in _sections())
                    for (final i in s.items) Builder(builder: i.build),
                ],
              ),
            ),
          ),
        ),
      ));
    }

    for (final scale in [1.0, 1.5]) {
      testWidgets('search icon opens a focused field; filter, clear, close '
          '(text scale $scale)', (t) async {
        await pump(t, scale: scale);
        expect(find.text('Add position'), findsOneWidget);
        expect(find.text('idle-marker'), findsOneWidget);

        await t.tap(find.byKey(const ValueKey('picker-search-open')));
        await t.pump();
        final field = find.byKey(const ValueKey('picker-search-field'));
        expect(field, findsOneWidget);
        await t.pump();
        expect(
            FocusManager.instance.primaryFocus?.context
                ?.findAncestorWidgetOfExactType<EditableText>(),
            isNotNull);

        await t.enterText(field, 'frank');
        await t.pump();
        expect(find.byKey(const ValueKey('row-de-frankfurt')), findsOneWidget);
        expect(find.byKey(const ValueKey('row-US west')), findsNothing);
        expect(find.text('Servers'), findsOneWidget);
        expect(find.text('Directions'), findsNothing);

        await t.enterText(field, 'nothing-like-this');
        await t.pump();
        expect(find.text('No matches'), findsOneWidget);

        // Очистка — полный список (плоский, с заголовками).
        await t.tap(find.byKey(const ValueKey('picker-search-clear')));
        await t.pump();
        expect(find.text('No matches'), findsNothing);
        expect(find.text('Directions'), findsOneWidget);
        expect(find.byKey(const ValueKey('row-US west')), findsOneWidget);

        // Закрытие — прежний список окна.
        await t.tap(find.byKey(const ValueKey('picker-search-close')));
        await t.pump();
        expect(find.byKey(const ValueKey('picker-search-field')), findsNothing);
        expect(find.text('idle-marker'), findsOneWidget);
        expect(t.takeException(), isNull);
      });
    }
  });
}
