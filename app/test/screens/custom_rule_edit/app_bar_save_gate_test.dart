import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/screens/custom_rule_edit_screen.dart';
import 'package:lxbox/widgets/lx_code_editor.dart';

// §447 — Save в AppBar редактора правила идёт через ту же проверку, что Save
// формы: невалидный JSON и массив с ошибкой (пустой, элемент не объект) не
// сохраняются, набранный текст остаётся
// в поле. Проверяется поведение (нет результата, текст на месте), не текст
// сообщения (AGENTS.md).

class _Host {
  CustomRuleEditResult? result;
  bool closed = false;
}

Future<_Host> _open(WidgetTester tester, CustomRule initial) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final host = _Host();
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () async {
            host.result = await openCustomRuleEditor(
              context,
              initial: initial,
              outboundOptions: const [],
              existingNames: const {},
            );
            host.closed = true;
          },
          child: const Text('open'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return host;
}

Finder get _appBarSave => find.descendant(
      of: find.byType(AppBar),
      matching: find.widgetWithIcon(IconButton, Icons.save),
    );

// §614/§624 — поле тела правила — LxTextCodeField (под ним LxCodeEditor);
// под `flutter test` это заглушка на TextField: правка пользователя — ввод
// в неё.
TextEditingController _code(WidgetTester tester) =>
    tester.widget<LxCodeEditor>(find.byType(LxCodeEditor)).controller;

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(
    find.descendant(
        of: find.byType(LxCodeEditor), matching: find.byType(EditableText)),
    text,
  );
  await tester.pump();
}

String _fieldText(WidgetTester tester) => _code(tester).text;

void main() {
  const valid = '{"domain":"a.test","action":"reject"}';

  for (final (label, body) in [
    ('пустой массив', '[]'),
    ('массив с не-объектом', '[{"domain":"a.test","action":"reject"}, 7]'),
    ('невалидный JSON', '{"domain":"c.test",'),
  ]) {
    testWidgets('$label: Save в AppBar заблокирован, текст на месте',
        (tester) async {
      final host = await _open(
          tester, CustomRuleJson(id: 'r1', name: 'Rule 2', json: valid));

      await _type(tester, body);
      await tester.pump();

      expect(tester.widget<IconButton>(_appBarSave).onPressed, isNull,
          reason: 'кнопка AppBar блокируется как кнопка формы');
      await tester.tap(_appBarSave, warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(host.closed, isFalse, reason: 'редактор не закрылся');
      expect(host.result, isNull);
      expect(_fieldText(tester), body, reason: 'набранный текст не теряется');
    });

    testWidgets('$label: Save из диалога несохранённых правок не сохраняет',
        (tester) async {
      final host = await _open(
          tester, CustomRuleJson(id: 'r1', name: 'Rule 2', json: valid));

      await _type(tester, body);
      await tester.pump();

      await tester.tap(find.descendant(
        of: find.byType(AppBar),
        matching: find.byIcon(Icons.arrow_back),
      ));
      await tester.pumpAndSettle();
      // Диалог «Save / Keep editing / Discard» — кнопка сохранения.
      await tester.tap(find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Save'),
      ));
      await tester.pumpAndSettle();

      expect(host.closed, isFalse);
      expect(host.result, isNull);
      expect(_fieldText(tester), body);
    });
  }

  // Правило из нескольких частей (решение владельца 12.12.2026): массив
  // объектов сохраняется одним правилом.
  testWidgets('массив объектов: Save в AppBar сохраняет одно правило',
      (tester) async {
    final host = await _open(
        tester, CustomRuleJson(id: 'r1', name: 'Rule 2', json: valid));

    const edited = '[{"domain":"a.test","action":"reject"},'
        '{"domain":"b.test","action":"reject"}]';
    await _type(tester, edited);
    await tester.pump();

    expect(tester.widget<IconButton>(_appBarSave).onPressed, isNotNull);
    await tester.tap(_appBarSave);
    await tester.pumpAndSettle();

    expect(host.closed, isTrue);
    expect(host.result?.saved?.id, 'r1');
    expect(host.result?.saved?.json, edited);
  });

  testWidgets('валидный объект: Save в AppBar сохраняет', (tester) async {
    final host = await _open(
        tester, CustomRuleJson(id: 'r1', name: 'Rule 2', json: valid));

    const edited = '{"domain":"d.test","action":"reject"}';
    await _type(tester, edited);
    await tester.pump();

    expect(tester.widget<IconButton>(_appBarSave).onPressed, isNotNull);
    await tester.tap(_appBarSave);
    await tester.pumpAndSettle();

    expect(host.closed, isTrue);
    expect(host.result?.saved?.json, edited);
  });
}
