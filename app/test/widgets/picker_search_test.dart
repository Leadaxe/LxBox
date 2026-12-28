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

  group('PickerWindow', () {
    Future<void> open(WidgetTester t,
        {double scale = 1,
        Size size = const Size(400, 800),
        double keyboard = 0,
        List<Widget>? idle,
        GlobalKey? current}) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        builder: (ctx, child) => MediaQuery(
          data: MediaQuery.of(ctx).copyWith(
              textScaler: TextScaler.linear(scale),
              viewInsets: EdgeInsets.only(bottom: keyboard)),
          child: child!,
        ),
        home: Builder(
          builder: (ctx) => TextButton(
            onPressed: () => showPickerWindow<String>(
              context: ctx,
              builder: (_) => PickerWindow(
                title: 'Add position',
                sections: _sections(),
                current: current,
                idle: idle ?? const [Text('idle-marker')],
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
    }

    final field = find.byKey(const ValueKey('picker-search-field'));

    for (final scale in [1.0, 1.5]) {
      testWidgets('filter, clear, close (text scale $scale)', (t) async {
        await open(t, scale: scale);
        expect(find.text('Add position'), findsOneWidget);
        expect(find.text('idle-marker'), findsOneWidget);
        // Поле видно сразу, но клавиатуру само не открывает.
        expect(field, findsOneWidget);
        expect(t.testTextInput.isVisible, isFalse);

        await t.enterText(field, 'frank');
        await t.pump();
        expect(find.byKey(const ValueKey('row-de-frankfurt')), findsOneWidget);
        expect(find.byKey(const ValueKey('row-US west')), findsNothing);
        expect(find.text('Servers'), findsOneWidget);
        expect(find.text('Directions'), findsNothing);

        await t.enterText(field, 'nothing-like-this');
        await t.pump();
        expect(find.text('No matches'), findsOneWidget);

        await t.tap(find.byKey(const ValueKey('picker-search-clear')));
        await t.pump();
        expect(find.text('idle-marker'), findsOneWidget);

        await t.tap(find.byKey(const ValueKey('picker-close')));
        await t.pumpAndSettle();
        expect(field, findsNothing);
        expect(t.takeException(), isNull);
      });
    }

    testWidgets('длинный список: окно ниже 3/4 экрана и прокручено к выбранной',
        (t) async {
      final current = GlobalKey();
      await open(t, current: current, idle: [
        for (var i = 0; i < 200; i++)
          SizedBox(
              key: i == 150 ? current : null, height: 40, child: Text('n$i')),
      ]);
      final window = t.getRect(find.byType(PickerWindow));
      expect(window.height, lessThanOrEqualTo(600));
      final row = t.getRect(find.text('n150'));
      expect(row.top, greaterThan(t.getRect(field).bottom));
      expect(row.bottom, lessThan(window.bottom));
      expect(t.takeException(), isNull);
    });

    testWidgets('клавиатура и низкий экран: окно в свободной части', (t) async {
      await open(t, keyboard: 300);
      await t.enterText(field, 'e');
      await t.pump();
      expect(t.getRect(find.byType(PickerWindow)).bottom,
          lessThanOrEqualTo(500));
      expect(t.takeException(), isNull);
      await t.tap(find.byKey(const ValueKey('picker-close')));
      await t.pumpAndSettle();
      // Телефон боком: результат виден целиком и над клавиатурой.
      await open(t, size: const Size(800, 360), keyboard: 200);
      await t.enterText(field, 'frank');
      await t.pump();
      final row = t.getRect(find.byKey(const ValueKey('row-de-frankfurt')));
      expect(row.top, greaterThanOrEqualTo(t.getRect(field).bottom));
      // Первая же строка — находка, а не заголовок раздела.
      expect(row.top + 40, lessThan(160));
      expect(find.text('Servers'), findsNothing);
      expect(find.byKey(const ValueKey('picker-close')), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    // Проход на эмуляторе: заголовок уступал место, поле пересоздавалось,
    // теряло фокус, и клавиатура сразу пряталась.
    testWidgets('телефон боком: поле держит фокус, когда поднялась клавиатура',
        (t) async {
      t.view.physicalSize = const Size(800, 360);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (ctx) => TextButton(
            onPressed: () => showPickerWindow<String>(
              context: ctx,
              builder: (_) => PickerWindow(
                  title: 'Add position',
                  sections: _sections(),
                  idle: const [Text('idle-marker')]),
            ),
            child: const Text('open'),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      expect(find.text('Add position'), findsOneWidget);
      await t.tap(field);
      await t.pump();
      t.view.viewInsets = const FakeViewPadding(bottom: 200);
      await t.pumpAndSettle();
      expect(find.text('Add position'), findsNothing);
      expect(t.testTextInput.isVisible, isTrue);
      expect(
          t.state<EditableTextState>(find.byType(EditableText)).widget.focusNode
              .hasFocus,
          isTrue);
      t.view.viewInsets = FakeViewPadding.zero;
      await t.pumpAndSettle();
      expect(find.text('Add position'), findsOneWidget);
    });
  });
}
