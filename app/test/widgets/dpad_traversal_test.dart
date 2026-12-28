import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/widgets/dpad_traversal.dart';
import 'package:lxbox/widgets/key_focus_style.dart';

// Задача 372 — пульт TV: ←/→ доходят до переключателя и кнопки внутри строки,
// кнопка в фокусе обведена рамкой только при управлении с клавиш.

void main() {
  /// Что сейчас в фокусе: ключ ближайшего виджета с `ValueKey<String>`.
  String focused() {
    String? key;
    void look(Element e) {
      if (key == null && e.widget.key is ValueKey<String>) {
        key = (e.widget.key! as ValueKey<String>).value;
      }
    }

    final context = FocusManager.instance.primaryFocus!.context! as Element;
    look(context);
    context.visitAncestorElements((e) {
      look(e);
      return key == null;
    });
    return key ?? '';
  }

  Future<void> open(WidgetTester tester, Widget body) =>
      tester.pumpWidget(MaterialApp(
        builder: (_, child) => FocusTraversalGroup(
            policy: DpadTraversalPolicy(), child: child!),
        home: Scaffold(body: body),
      ));

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pump();
  }

  testWidgets('строка с переключателем и кнопкой: весь ряд и соседние строки',
      (tester) async {
    Widget row(String name, {bool autofocus = false}) => ListTile(
          key: ValueKey(name),
          autofocus: autofocus,
          leading: Switch(
              key: ValueKey('$name switch'), value: true, onChanged: (_) {}),
          title: Text(name),
          trailing: IconButton(
              key: ValueKey('$name button'),
              onPressed: () {},
              icon: const Icon(Icons.play_arrow)),
          onTap: () {},
        );
    await open(tester,
        Column(children: [row('a', autofocus: true), row('b')]));
    await tester.pump();
    expect(focused(), 'a');
    for (final (key, want) in [
      (LogicalKeyboardKey.arrowRight, 'a button'),
      (LogicalKeyboardKey.arrowLeft, 'a'),
      (LogicalKeyboardKey.arrowLeft, 'a switch'),
      (LogicalKeyboardKey.arrowRight, 'a'),
      (LogicalKeyboardKey.arrowDown, 'b'),
      (LogicalKeyboardKey.arrowLeft, 'b switch'),
    ]) {
      await press(tester, key);
      expect(focused(), want, reason: '${key.keyLabel} → $want');
    }
  });

  testWidgets('сетка: с кнопки строки → в соседнюю колонку', (tester) async {
    Widget cell(String name, {bool autofocus = false}) => Expanded(
          child: InkWell(
            key: ValueKey(name),
            autofocus: autofocus,
            onTap: () {},
            child: Row(children: [
              Expanded(child: Text(name)),
              IconButton(
                  key: ValueKey('$name button'),
                  onPressed: () {},
                  icon: const Icon(Icons.play_arrow)),
            ]),
          ),
        );
    await open(
        tester, Row(children: [cell('a', autofocus: true), cell('b')]));
    await tester.pump();
    for (final want in ['a button', 'b', 'b button']) {
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focused(), want);
    }
  });

  // Один тест на всё: между тестами `FocusManager` пересоздаётся, а
  // `KeyFocusMode` живёт столько, сколько приложение.
  testWidgets('рамка в фокусе: с клавиш есть, на касании нет', (tester) async {
    addTearDown(() => FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.automatic);
    BorderSide? side() => withKeyFocusRing(ThemeData())
        .filledButtonTheme
        .style
        ?.side
        ?.resolve({WidgetState.focused});
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTouch;
    expect(side(), isNull);
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    expect(side()?.width, 3);
    expect(
        withKeyFocusRing(ThemeData())
            .filledButtonTheme
            .style!
            .side!
            .resolve(const {}),
        isNull,
        reason: 'без фокуса кнопка прежняя');
    await open(
        tester,
        KeyFocusCircle(
            child: InkWell(
                autofocus: true,
                onTap: () {},
                child: const SizedBox.square(dimension: 40))));
    await tester.pump();
    double width() => (tester
            .widget<DecoratedBox>(find.descendant(
                of: find.byType(KeyFocusCircle),
                matching: find.byType(DecoratedBox)))
            .decoration as ShapeDecoration)
        .shape
        .dimensions
        .horizontal;

    // Своя круглая кнопка на InkWell.
    expect(width(), greaterThan(0));
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTouch;
    await tester.pump();
    expect(width(), 0);

    // Кнопка на время действия недоступна: фокус возвращается на неё, но не
    // отбирается у того, кто ушёл стрелкой, и на касании не ставится.
    final enabled = ValueNotifier(true);
    var menu = 0;
    addTearDown(enabled.dispose);
    Widget screen() => Row(children: [
          IconButton(
              key: const ValueKey('menu'),
              onPressed: () => menu++,
              icon: const Icon(Icons.menu)),
          ValueListenableBuilder(
            valueListenable: enabled,
            builder: (_, on, _) => KeyFocusReturn(
              enabled: on,
              builder: (_, node) => FilledButton(
                key: const ValueKey('start'),
                focusNode: node,
                autofocus: true,
                onPressed: on ? () {} : null,
                child: const Text('Start'),
              ),
            ),
          ),
        ]);
    Future<void> busy({LogicalKeyboardKey? key}) async {
      enabled.value = false;
      await tester.pump();
      await tester.pump();
      if (key != null) await press(tester, key);
      enabled.value = true;
      await tester.pump();
      await tester.pump();
    }

    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    await open(tester, screen());
    await tester.pump();
    expect(focused(), 'start');
    await busy();
    expect(focused(), 'start');
    await busy(key: LogicalKeyboardKey.enter);
    expect(menu, 0, reason: 'второе OK не открывает меню');
    expect(focused(), 'start');
    await busy(key: LogicalKeyboardKey.arrowLeft);
    expect(focused(), 'menu');

    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTouch;
    await tester.pumpWidget(const SizedBox());
    await open(tester, screen());
    await tester.pump();
    expect(focused(), 'start');
    await busy();
    expect(focused(), isNot('start'));
  });
}
