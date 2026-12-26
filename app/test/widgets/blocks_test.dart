import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/widgets/blocks.dart';

// Общие блоки экранов: пояснение раскрывается на месте, строка растёт со
// шрифтом, касание не меньше 48 точек, TalkBack читает текст целиком.
void main() {
  const long = 'Applies any config change to the running tunnel on its own, so '
      'that no banner is left. Every change breaks the tunnel for about three '
      'seconds and drops the open connections. The end.';

  Future<void> host(WidgetTester tester, List<Widget> rows,
      {double scale = 1,
      double width = 360,
      Brightness brightness = Brightness.light}) async {
    tester.view.physicalSize = Size(width, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
              seedColor: Colors.indigo, brightness: brightness)),
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(scale)),
        child: Scaffold(body: ListView(children: [Block(children: rows)])),
      ),
    ));
  }

  String shown(WidgetTester tester, Finder scope) => tester
      .widgetList<RichText>(
          find.descendant(of: scope, matching: find.byType(RichText)))
      .map((r) => r.text.toPlainText())
      .join('\n');

  testWidgets('длинное пояснение: две строки и more, нажатие раскрывает',
      (tester) async {
    await host(tester, [const BlockRow(title: 'Restart', subtitle: long)]);
    final hint = find.byType(BlockHint);
    expect(shown(tester, hint), endsWith('… more'));
    final closed = tester.getSize(hint).height;
    await tester.tap(hint);
    await tester.pump();
    expect(shown(tester, hint), long);
    expect(tester.getSize(hint).height, greaterThan(closed));
    await tester.tap(hint);
    await tester.pump();
    expect(shown(tester, hint), endsWith('… more'));
  });

  testWidgets('короткое пояснение показано целиком, без more', (tester) async {
    await host(tester, [const BlockRow(title: 'Port', subtitle: 'Short.')]);
    expect(find.text('Short.'), findsOneWidget);
    expect(shown(tester, find.byType(BlockHint)), isNot(contains('more')));
  });

  testWidgets('значение — справа, а тесно — целиком под названием; адрес одной '
      'строкой; стрелка у края', (tester) async {
    const long = 'com.example.a.very.long.package.name.of.an.app';
    for (final (title, value, below) in [
      ('Headers', '0', false),
      ('Address from DNS', '185.65.148.89', true),
      ('Address', '2001:db8:1234:5678:9abc:def0:1234:5678', true),
      ('Rule set', long, true),
    ]) {
      for (final width in [360.0, 320.0]) {
        for (final tap in [true, false]) {
          await host(tester, [
            BlockValueRow(
                title: title, value: value, onTap: tap ? () {} : null),
          ], scale: 1.5, width: width);
          final why = '$width $value $tap';
          expect(tester.takeException(), isNull, reason: why);
          // Поле блока 10 и поле строки 14.
          var edge = width - 24;
          if (tap) {
            final arrow = tester.getRect(find.byIcon(Icons.chevron_right));
            expect(arrow.right, closeTo(edge, 0.5), reason: why);
            edge = arrow.left;
          }
          final at = tester.getRect(find.text(value));
          final name = tester.getRect(find.text(title));
          expect(at.right, lessThanOrEqualTo(edge + 0.5), reason: why);
          expect(at.top >= name.bottom, below, reason: why);
          if (!below) expect(at.right, closeTo(edge, 0.5), reason: why);
          final text = tester.renderObject<RenderParagraph>(find.descendant(
              of: find.text(value), matching: find.byType(RichText)));
          expect(text.didExceedMaxLines, isFalse, reason: why);
          final lines = {
            for (final b in text.getBoxesForSelection(TextSelection(
                baseOffset: 0, extentOffset: value.length)))
              b.top.round(),
          };
          if (value != long) expect(lines, hasLength(1), reason: why);
        }
      }
    }
  });

  for (final (name, row) in [
    ('обычная', const BlockRow(title: 'Restart', subtitle: long)),
    (
      'с переключателем',
      BlockSwitchRow(
          title: 'Restart', subtitle: long, value: true, onChanged: (_) {})
    ),
  ]) {
    testWidgets('TalkBack читает свёрнутое пояснение целиком: $name',
        (tester) async {
      final handle = tester.ensureSemantics();
      await host(tester, [row]);
      final node = tester.getSemantics(find.bySemanticsLabel(long));
      expect(node.label, long);
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      handle.dispose();
    });
  }

  testWidgets('строка и переключатель меняют значение; «ещё» — нет',
      (tester) async {
    final calls = <bool>[];
    await host(tester, [
      BlockSwitchRow(
          title: 'Restart',
          subtitle: long,
          value: false,
          onChanged: calls.add),
    ]);
    await tester.tap(find.byType(BlockHint));
    await tester.pump();
    expect(calls, isEmpty);
    await tester.tap(find.text('Restart'));
    expect(calls, [true]);
    await tester.tap(find.byType(Switch));
    expect(calls, [true, true]);
  });

  testWidgets('переключатель без onChanged не нажимается', (tester) async {
    await host(tester, [
      const BlockSwitchRow(
          title: 'Traffic', subtitle: 'Always on', value: true, onChanged: null),
    ]);
    expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNull);
    expect(find.byType(InkWell), findsNothing);
  });

  for (final scale in [1.0, 1.5, 2.0]) {
    testWidgets('шрифт ×$scale на 360: ничего не режется, касание ≥ 48',
        (tester) async {
      await host(
          tester,
          [
            BlockSwitchRow(
                title: 'Auto-restart VPN on settings change',
                subtitle: long,
                value: true,
                onChanged: (_) {}),
            BlockValueRow(
                title: 'Direct connection timeout',
                value: '172.16.0.1/30',
                subtitle: long,
                onTap: () {}),
            BlockPickRow(title: 'Lazy sleep', selected: true, onTap: () {}),
            BlockLinkRow(
                title: 'Address check',
                subtitle: 'Where a site goes',
                icon: Icons.public,
                onTap: () {}),
          ],
          scale: scale);
      expect(tester.takeException(), isNull);
      for (final t in [
        BlockSwitchRow,
        BlockValueRow,
        BlockPickRow,
        BlockLinkRow
      ]) {
        expect(tester.getSize(find.byType(t)).height,
            greaterThanOrEqualTo(48));
      }
    });
  }

  testWidgets('главная кнопка и «добавить» не ниже 48', (tester) async {
    await host(tester, [
      BlockMainButton(label: 'Check', onPressed: () {}),
      BlockAddButton(label: 'Add rule', onPressed: () {}),
    ]);
    expect(tester.getSize(find.text('Check')).height, lessThan(48));
    for (final b in find.byWidgetPredicate((w) => w is FilledButton).evaluate()) {
      expect(b.size!.height, greaterThanOrEqualTo(48));
    }
  });

  for (final brightness in Brightness.values) {
    testWidgets('слова-состояния читаются на блоке: $brightness',
        (tester) async {
      late BuildContext ctx;
      await host(
          tester,
          [
            Builder(builder: (c) {
              ctx = c;
              return const SizedBox(height: 1);
            }),
          ],
          brightness: brightness);
      final back = Theme.of(ctx).colorScheme.surfaceContainer;
      for (final tone in BlockTone.values) {
        final a = blockToneColor(ctx, tone).computeLuminance();
        final b = back.computeLuminance();
        final ratio =
            ((a > b ? a : b) + 0.05) / ((a > b ? b : a) + 0.05);
        expect(ratio, greaterThanOrEqualTo(4.5), reason: '$tone');
      }
    });
  }
}
