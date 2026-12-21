import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lxbox/models/ui_msg.dart';
import 'package:lxbox/services/server_names.dart';
import 'package:lxbox/widgets/name_taken_dialog.dart';

/// Окно «Имя уже занято» (NODE_LINK §3): сохранить можно только свободное имя,
/// отмена возвращает к правке без записи.
void main() {
  const holder = ServerNameHolder('NL', ServerNameHolderKind.folder,
      folder: 'Work');

  /// Открывает окно: запись отказывает, пока имя занято.
  Future<({List<String?> tried, List<({bool saved, UiMsg? error})> result})>
      open(WidgetTester tester) async {
    final tried = <String?>[];
    final result = <({bool saved, UiMsg? error})>[];
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => result.add(await saveWithFreeName(
            context,
            (name) async {
              tried.add(name);
              return name == null
                  ? ServerNameTaken(holder,
                      suggested: 'NL-2',
                      holderOf: (raw) => raw.trim() == 'NL' ? holder : null)
                  : null;
            },
          )),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return (tried: tried, result: result);
  }

  bool canSave(WidgetTester tester) => tester
      .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'))
      .enabled;

  testWidgets('показывает, кто носит имя; занятое и пустое не сохранить',
      (tester) async {
    final run = await open(tester);
    expect(find.text('Name already taken'), findsOneWidget);
    expect(find.textContaining('“NL” is already in the folder “Work”.'),
        findsOneWidget);
    expect(find.text('NL-2'), findsOneWidget);
    expect(canSave(tester), isTrue);
    for (final name in ['NL', '  ']) {
      await tester.enterText(find.byType(TextField), name);
      await tester.pump();
      expect(canSave(tester), isFalse);
    }
    await tester.enterText(find.byType(TextField), ' Home ');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(run.tried, [null, 'Home']);
    expect(run.result.single.saved, isTrue);
  });

  testWidgets('отмена: ничего не записано, ошибки нет', (tester) async {
    final run = await open(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(run.tried, [null]);
    expect(run.result.single, (saved: false, error: null));
  });
}
